package Plugins::Cassette::Plugin;

# Settings of the Cassette applet (a cassette on a Jivelite screen), kept on
# the server so that a phone can change them.
#
# The values are player preferences plugin.cassette:NAME. The requests:
#
#   PLAYERID cassette settings [applet:N] [subscribe:S]
#       from the applet: the values that are set. applet:N says "this player
#       has the applet" (N = its version of this interface). With subscribe
#       the answer comes again after every change. It can also hold
#       beatfix (a number, new when a song's beats were corrected, see Beats.pm),
#       fx (which entry of lightsRound runs, as last reported, 0 = none of
#       them), lit (1: the rings are lit, 0: dark) and show ("NUMBER ENTRY": the last order to show an entry).
#   PLAYERID cassette state fx:N [lit:0|1]
#       from the applet: entry N runs now; the rings are dark or lit.
#   cassette show player:ID entry:N
#       from the page: show entry N (1 = the first) now. A one-time order, not stored.
#   cassette players
#       from the page: every player that has the applet, on or off.
#   cassette set player:ID name:NAME value:VALUE
#       from the page. Works for a player that is switched off too: unlike
#       "playerpref" it needs no connected player.
#   cassette spot cover:COVERID
#       from the applet: where the "Full cover" label puts this cover, as
#       spot "ZOOM X Y" (the 480 px cover zoomed, its top left at X, Y on the
#       480x320 screen); no spot: show its middle.
#   cassette setspot cover:COVERID [place:"ZOOM X Y"|place:middle]
#       from the BoomBox repo's tools/cover_spots.py (the cover-spots skill
#       chooses them); middle: checked, its middle is best (spot gives
#       nothing); without place: the entry is removed (not checked). Kept per
#       cover id, for all players, as preferences plugin.cassettespots:COVERID.
#   cassette spotcount
#       from the page: covers (albums of the library with a cover, counted by
#       cover id) and open (those without an entry: new or not checked yet).
#
#   cassette beats | setbeats | setlevels | levels | setfix | song | beatcount
#       song beats for the lights (tempo memory): see Beats.pm.
#
#   cassette found | finds
#       songs recognised on the radio, into the playlist "Radio finds": see Finds.pm.
#
#   cassette presets | setpreset | choices
#       the preset keys CrO2 and NORMAL: see Presets.pm.
#
# The lights (LED rings) need version 2 of the applet and its Pico.

use strict;

use base qw(Slim::Plugin::Base);

use Slim::Control::Request;
use Slim::Player::Client;
use Slim::Utils::Log;
use Slim::Utils::PluginManager;
use Slim::Utils::Prefs;
use Slim::Utils::Prefs::Client;
use Slim::Utils::Timers;

use Time::HiRes;

use constant NAMESPACE => 'plugin.cassette';

my $log = Slim::Utils::Log->addLogCategory({
	category     => 'plugin.cassette',
	description  => 'PLUGIN_CASSETTE_NAME',
	defaultLevel => 'INFO',         # while we work on it (user, 2026-12-30); before: WARN
});

my $prefs       = preferences(NAMESPACE);
my $spots       = preferences('plugin.cassettespots');
my $serverPrefs = preferences('server');

# The settings and their allowed values, the standard first. The same list is
# in the applet (Settings.lua), which takes nothing else over.
my %VALUES = (
	albumStyle     => [qw(cover thumb nowindow)],
	font           => [qw(marker kalam caveat)],
	blankAfterStop => [qw(10 1 5 30 0)],      # minutes, 0 = never
	lightsRound    => ['bar/album,sparkle/album/near,flow/one,bar/meter'],   # others: see _allowedRound
	lightsSpeed    => [ qw(normal calm quick), 0 .. 100 ],     # a name, or a place on the slider: 50 = normal (applet 12)
	lightsBright   => [ 10, 3 .. 9, 11 .. 25 ],    # %
	lightsMove     => [ qw(normal calm lively), 0 .. 100 ],
	counterRadio   => [qw(zero minutes)],
);

# The EJECT key steps through lightsRound: up to 6 entries, each an effect with
# all its settings: "bar/meter,flow/one". The same list is in the applet
# (Lights.lua), the Pico (lights.py) and the page.
my $COMBINED = [ [qw(album lyrion rainbow warm evening)], [qw(near light)] ];
my %OPTIONS  = (
	'bar'           => [ [qw(album lyrion meter rainbow warm evening)] ],
	'flow'          => [ [qw(one every)] ],
	'sparkle'       => [ [qw(album lyrion rainbow)], [qw(near light)], [qw(fixed note)], [ map { $_ * 5 } 0 .. 20 ] ],      # the last two may be missing: fixed, 50
	'layer-flow'    => [ @$COMBINED, [qw(beat plain)], [qw(one two)] ],     # after the first two the rest may be missing (before
	                                                                       # 1.0.0b25): the standard, the first of each
	'pulse'         => [ [qw(rainbow album lyrion warm evening)], [qw(swell flash)], [qw(slow step)], [qw(beat plain)] ],      # all may be missing: the first of each
);
use constant ROUND_MAX => 6;

# What the player says of itself, for the page: the running entry, the rings lit or
# dark, the cover's two colours, the tape counter ("12", "12 part|moving|lost"),
# the tempo of the music (beats a minute), what the lights go by (stored beats, or the box's own)
my %STATE = (
	fx    => qr/\A[0-6]\z/,
	lit   => qr/\A[01]\z/,
	cover => qr/\A(?:(?:1?\d?\d|2[0-4]\d|25[0-5])(?:,(?!\z)|\z)){6}\z/,
	count => qr/\A\d{1,3}(?: (?:part|moving|lost))?\z/,
	tempo => qr/\A(?:[4-9]\d|1\d\d|2[0-4]\d)\z/,
	beats => qr/\A(?:stored|wait|dropped|own)\z/,
);

# Per player id, not stored: these, and the last orders to show an entry and to set the counter
my ( %state, %show, %setcount );

# Also guards "playerpref plugin.cassette:...", which the applet's menu uses
$prefs->setValidate( sub { _allowed( $_[0], $_[1] ) }, keys %VALUES );

# Effects that are gone or have another name, in saved rounds (as layered() in the player's lights.py):
# 1.0.0b25: beat-flow and beat-sparkle; 1.0.0b28: flash is a look of pulse, layer-sparkle is sparkle, album-glow and album-rise.
# (all players at once: migrateClient waits until a player connects, and the page shows the others too)
$prefs->migrate( $_, \&_newNames ) for 1, 2;

sub _newNames {
	for my $cprefs ( shift->allClients ) {
		my $old = $cprefs->get('lightsRound');
		next if !defined $old;

		my @new;

		for my $entry ( split /,/, $old ) {
			next if $entry =~ /^album-(?:glow|rise)$/;
			$entry =~ s{^beat-}{layer-};
			$entry =~ s{^flash(?=/|$)}{pulse/rainbow/flash/step};
			$entry =~ s{^pulse/(?=(?:beat|plain)$)}{pulse/rainbow/swell/slow/};
			$entry =~ s{^layer-sparkle/(?:warm|evening)/}{layer-sparkle/album/};      # sparkle does not have these colours
			$entry =~ s{^layer-sparkle/(\w+)/(\w+).*}{sparkle/$1/$2};
			push @new, $entry;
		}

		my $round = join( ',', @new ) || 'bar/album';
		$cprefs->set( 'lightsRound', $round ) if $round ne $old;
	}

	return 1;
}

sub getDisplayName { 'PLUGIN_CASSETTE_NAME' }

# No entry in the menus of the players: the page is for a browser
sub playerMenu { }

sub initPlugin {
	my $class = shift;

	#                                                  needs client, query, tags, function
	Slim::Control::Request::addDispatch( [ 'cassette', 'settings' ], [ 1, 1, 1, \&settingsQuery ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'players' ],  [ 0, 1, 1, \&playersQuery ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'set' ],      [ 0, 0, 1, \&setCommand ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'show' ],     [ 0, 0, 1, \&showCommand ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'count' ],    [ 0, 0, 1, \&countCommand ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'state' ],    [ 1, 0, 1, \&stateCommand ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'spot' ],     [ 0, 1, 1, \&spotQuery ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'setspot' ],  [ 0, 0, 1, \&setspotCommand ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'spotcount' ], [ 0, 1, 0, \&spotcountQuery ] );

	# Song beats for the lights (Beats.pm)
	require Plugins::Cassette::Beats;
	Slim::Control::Request::addDispatch( [ 'cassette', 'beats' ],     [ 0, 1, 1, \&Plugins::Cassette::Beats::beatsQuery ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'setbeats' ],  [ 0, 0, 1, \&Plugins::Cassette::Beats::setbeatsCommand ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'setlevels' ], [ 0, 0, 1, \&Plugins::Cassette::Beats::setlevelsCommand ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'levels' ],    [ 0, 1, 1, \&Plugins::Cassette::Beats::levelsQuery ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'setfix' ],    [ 0, 0, 1, \&Plugins::Cassette::Beats::setfixCommand ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'song' ],      [ 0, 1, 1, \&Plugins::Cassette::Beats::songQuery ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'beatcount' ], [ 0, 1, 0, \&Plugins::Cassette::Beats::beatcountQuery ] );

	# Songs recognised on the radio (Finds.pm)
	require Plugins::Cassette::Finds;
	Slim::Control::Request::addDispatch( [ 'cassette', 'found' ],     [ 0, 1, 1, \&Plugins::Cassette::Finds::foundQuery ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'finds', '_index', '_quantity' ], [ 0, 1, 1, \&Plugins::Cassette::Finds::findsQuery ] );

	# The preset keys (Presets.pm)
	require Plugins::Cassette::Presets;
	Slim::Control::Request::addDispatch( [ 'cassette', 'presets' ],   [ 0, 1, 1, \&Plugins::Cassette::Presets::presetsQuery ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'setpreset' ], [ 0, 0, 1, \&Plugins::Cassette::Presets::setpresetCommand ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'choices' ],   [ 0, 1, 1, \&Plugins::Cassette::Presets::choicesQuery ] );

	# Levels that came before a restart: their beats, once Lyrion has settled
	Slim::Utils::Timers::setTimer( undef, time() + 60, \&Plugins::Cassette::Beats::start );

	if (main::WEBUI) {
		require Plugins::Cassette::Settings;
		Plugins::Cassette::Settings->new;
	}

	$class->SUPER::initPlugin(@_);
}

# Material Skin: a button in its player settings (html/material.js)
sub postinitPlugin {
	my $class = shift;

	if ( Slim::Utils::PluginManager->isEnabled('Plugins::MaterialSkin::Plugin') && Plugins::MaterialSkin::Plugin->can('registerPluginJS') ) {
		eval {
			Plugins::MaterialSkin::Plugin::registerPluginJS( 'plugins/Cassette/html/material.js?v=' . ( $class->_pluginDataFor('version') || 0 ) );
			1;
		} or $log->warn("No button in Material Skin: $@");
	}
}

sub _allowed {
	my ( $name, $value ) = @_;

	return _allowedRound($value) if $name eq 'lightsRound';
	return defined $value && $VALUES{$name} && grep { $_ eq $value } @{ $VALUES{$name} };
}

sub _allowedRound {
	my $value = shift;

	return 0 if !defined $value || $value !~ m{\A[a-z0-9,/-]+\z};

	my @entries = split /,/, $value, -1;

	return @entries <= ROUND_MAX && !grep { !_allowedEntry($_) } @entries;
}

sub _allowedEntry {
	my ( $effect, @settings ) = split m{/}, shift, -1;

	my $options = $OPTIONS{ $effect // '' } || return 0;
	return 0 if @settings != @$options && !( $effect =~ /^(?:layer-|sparkle$)/ && @settings >= 2 && @settings < @$options ) && !( $effect eq 'pulse' && @settings < @$options );

	for my $i ( 0 .. $#settings ) {
		return 0 if !grep { $_ eq $settings[$i] } @{ $options->[$i] };
	}

	return 1;
}

# Has this player (an id) the applet?
sub hasApplet {
	my $id = shift || return;

	return Slim::Utils::Prefs::Client->hasPrefs( $prefs, $id )
		&& Slim::Utils::Prefs::Client->new( $prefs, $id )->get('applet');
}

sub settingsQuery {
	my $request = shift;

	if ( $request->isNotQuery( [ ['cassette'], ['settings'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my $cprefs = $prefs->client( $request->client );

	if ( my $applet = $request->getParam('applet') ) {
		$cprefs->set( 'applet', $applet ) if $applet =~ /^\d+$/;
	}

	for my $name ( sort keys %VALUES ) {
		my $value = $cprefs->get($name);
		$request->addResult( $name, $value ) if _allowed( $name, $value );
	}

	my $id = $request->client->id;
	$request->addResult( $_, $state{$id}->{$_} ) for sort keys %{ $state{$id} || {} };
	$request->addResult( 'show',     $show{$id} )     if $show{$id};
	$request->addResult( 'setcount', $setcount{$id} ) if $setcount{$id};

	# a song's beats were corrected: the applet asks for them again (whichever player it was)
	my $fixed = Plugins::Cassette::Beats::fixed();
	$request->addResult( 'beatfix', $fixed ) if $fixed;

	if ( defined( my $timeout = $request->getParam('subscribe') ) ) {
		$request->registerAutoExecute( $timeout, \&_settingsFilter );
	}

	$request->setStatusDone();
}

# Is this notification a change of one of our settings of the same player, or an order (show, count)?
sub _settingsFilter {
	my ( $self, $request ) = @_;

	if ( $request->isCommand( [ ['cassette'], [ 'show', 'count' ] ] ) ) {
		return ( $request->getParam('player') || '' ) eq ( $self->clientid || '-' ) ? 1 : 0;
	}

	return 1 if $request->isCommand( [ ['cassette'], ['setfix'] ] );

	return 0 if $request->isNotCommand( [ ['prefset'] ] );
	return 0 if ( $request->getParam('_namespace') || '' ) ne NAMESPACE;
	return 0 if !$VALUES{ $request->getParam('_prefname') || '' };
	return 0 if ( $request->clientid || '' ) ne ( $self->clientid || '-' );

	return 1;
}

sub playersQuery {
	my $request = shift;

	if ( $request->isNotQuery( [ ['cassette'], ['players'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my $cnt = 0;

	for my $cprefs ( sort { $a->{clientid} cmp $b->{clientid} } $prefs->allClients ) {
		next if !$cprefs->get('applet');

		my $id     = $cprefs->{clientid};
		my $client = Slim::Player::Client::getClient($id);

		my $name = $client && $client->name;

		if ( !$name && Slim::Utils::Prefs::Client->hasPrefs( $serverPrefs, $id ) ) {
			$name = Slim::Utils::Prefs::Client->new( $serverPrefs, $id )->get('playername');
		}

		$request->addResultLoop( 'players_loop', $cnt, 'id',        $id );
		$request->addResultLoop( 'players_loop', $cnt, 'name',      $name || $id );
		$request->addResultLoop( 'players_loop', $cnt, 'connected', $client && $client->connected ? 1 : 0 );

		$request->addResultLoop( 'players_loop', $cnt, 'applet',    $cprefs->get('applet') );
		$request->addResultLoop( 'players_loop', $cnt, $_, $state{$id}->{$_} ) for sort keys %{ $state{$id} || {} };

		for my $setting ( sort keys %VALUES ) {
			my $value = $cprefs->get($setting);
			$value = $VALUES{$setting}->[0] if !_allowed( $setting, $value );
			$request->addResultLoop( 'players_loop', $cnt, $setting, $value );
		}

		$cnt++;
	}

	$request->addResult( 'count', $cnt );
	$request->setStatusDone();
}

sub setCommand {
	my $request = shift;

	if ( $request->isNotCommand( [ ['cassette'], ['set'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my $id    = $request->getParam('player');
	my $name  = $request->getParam('name');
	my $value = $request->getParam('value');

	if ( !defined $name || !hasApplet($id) || !_allowed( $name, $value ) ) {
		$log->warn('cassette set: unknown player, setting or value');
		$request->setStatusBadParams();
		return;
	}

	# a connected player's cached preferences share this data, see
	# Slim/Utils/Prefs/Client.pm, new()
	Slim::Utils::Prefs::Client->new( $prefs, $id )->set( $name, $value );

	$request->setStatusDone();
}

sub showCommand {
	my $request = shift;

	if ( $request->isNotCommand( [ ['cassette'], ['show'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my $id     = $request->getParam('player');
	my $entry  = $request->getParam('entry') || '';
	my $client = $id && Slim::Player::Client::getClient($id);

	if ( !hasApplet($id) || !$client || !$client->connected || $entry !~ /\A[1-6]\z/ ) {
		$log->warn('cassette show: player away or unknown, or bad entry');
		$request->setStatusBadParams();
		return;
	}

	# the time as its number: also new after a restart of the server
	$show{$id} = sprintf( '%.0f %s', Time::HiRes::time() * 1000, $entry );

	$request->setStatusDone();
}

# The user read this number off the counter
sub countCommand {
	my $request = shift;

	if ( $request->isNotCommand( [ ['cassette'], ['count'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my $id     = $request->getParam('player');
	my $value  = $request->getParam('value') // '';
	my $client = $id && Slim::Player::Client::getClient($id);

	if ( !hasApplet($id) || !$client || !$client->connected || $value !~ /\A\d{1,3}\z/ ) {
		$log->warn('cassette count: player away or unknown, or bad number');
		$request->setStatusBadParams();
		return;
	}

	$setcount{$id} = sprintf( '%.0f %d', Time::HiRes::time() * 1000, $value );

	$request->setStatusDone();
}

sub stateCommand {
	my $request = shift;

	if ( $request->isNotCommand( [ ['cassette'], ['state'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my %new;

	for my $name ( keys %STATE ) {
		my $value = $request->getParam($name) // next;

		if ( $value !~ $STATE{$name} ) {
			$request->setStatusBadParams();
			return;
		}

		$new{$name} = $value;
	}

	if ( !defined $new{fx} ) {
		$request->setStatusBadParams();
		return;
	}

	# all of it at once: what is missing is not known any more
	$state{ $request->client->id } = \%new;

	$request->setStatusDone();
}

# Cover spots: a cover id (Lyrion's: hex, or a negative number for remote
# covers) and its place, "ZOOM X Y" (zoom 1 to 2, the cover covering the shown rows)
my $COVER = qr/\A-?[0-9a-zA-Z]{1,40}\z/;
my $PLACE = qr/\A(?:1|1\.\d{1,3}|2) -?\d{1,3} -?\d{1,3}\z/;
my $MIDDLE = 'middle';      # checked: the middle is best

sub spotQuery {
	my $request = shift;

	if ( $request->isNotQuery( [ ['cassette'], ['spot'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my $cover = $request->getParam('cover') // '';

	if ( $cover !~ $COVER ) {
		$request->setStatusBadParams();
		return;
	}

	my $place = $spots->get($cover);
	$request->addResult( 'spot', $place ) if defined $place && $place =~ $PLACE;

	$request->setStatusDone();
}

sub setspotCommand {
	my $request = shift;

	if ( $request->isNotCommand( [ ['cassette'], ['setspot'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my $cover = $request->getParam('cover') // '';
	my $place = $request->getParam('place');

	if ( $cover !~ $COVER || ( defined $place && $place !~ $PLACE && $place ne $MIDDLE ) ) {
		$log->warn('cassette setspot: bad cover id or place');
		$request->setStatusBadParams();
		return;
	}

	if ( defined $place ) {
		$spots->set( $cover, $place );
	}
	else {
		$spots->remove($cover);
	}

	$request->setStatusDone();
}

# How many covers of the library have no entry yet
sub spotcountQuery {
	my $request = shift;

	if ( $request->isNotQuery( [ ['cassette'], ['spotcount'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my $covers = eval {
		Slim::Schema->dbh->selectcol_arrayref(q{SELECT DISTINCT artwork FROM albums WHERE artwork IS NOT NULL AND artwork <> ''});
	} || [];
	my $known = $spots->all;
	my $open  = grep { !defined $known->{$_} } @$covers;

	$request->addResult( 'covers', scalar @$covers );
	$request->addResult( 'open',   $open );

	$request->setStatusDone();
}

1;

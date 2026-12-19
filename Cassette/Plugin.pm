package Plugins::Cassette::Plugin;

# Settings of the Cassette applet (a cassette on a Jivelite screen), kept on
# the server so that a phone can change them.
#
# The values are player preferences plugin.cassette:NAME. Three requests:
#
#   PLAYERID cassette settings [applet:N] [subscribe:S]
#       from the applet: the values that are set. applet:N says "this player
#       has the applet" (N = its version of this interface). With subscribe
#       the answer comes again after every change.
#   cassette players
#       from the page: every player that has the applet, on or off.
#   cassette set player:ID name:NAME value:VALUE
#       from the page. Works for a player that is switched off too: unlike
#       "playerpref" it needs no connected player.

use strict;

use base qw(Slim::Plugin::Base);

use Slim::Control::Request;
use Slim::Player::Client;
use Slim::Utils::Log;
use Slim::Utils::Prefs;
use Slim::Utils::Prefs::Client;
use Slim::Utils::Strings qw(string);

use constant NAMESPACE => 'plugin.cassette';

my $log = Slim::Utils::Log->addLogCategory({
	category     => 'plugin.cassette',
	description  => 'PLUGIN_CASSETTE_NAME',
	defaultLevel => 'WARN',
});

my $prefs       = preferences(NAMESPACE);
my $serverPrefs = preferences('server');

# The settings and their allowed values, the standard first. The same list is
# in the applet (Settings.lua), which takes nothing else over.
my %VALUES = (
	albumStyle     => [qw(cover thumb nowindow)],
	font           => [qw(marker kalam caveat)],
	blankAfterStop => [qw(10 1 5 30 0)],      # minutes, 0 = never
);

# Also guards "playerpref plugin.cassette:...", which the applet's menu uses
$prefs->setValidate( sub { _allowed( $_[0], $_[1] ) }, keys %VALUES );

sub getDisplayName { 'PLUGIN_CASSETTE_NAME' }

# No entry in the menus of the players: the page is for a browser
sub playerMenu { }

sub initPlugin {
	my $class = shift;

	#                                                  needs client, query, tags, function
	Slim::Control::Request::addDispatch( [ 'cassette', 'settings' ], [ 1, 1, 1, \&settingsQuery ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'players' ],  [ 0, 1, 1, \&playersQuery ] );
	Slim::Control::Request::addDispatch( [ 'cassette', 'set' ],      [ 0, 0, 1, \&setCommand ] );

	if (main::WEBUI) {
		require Plugins::Cassette::Settings;
		Plugins::Cassette::Settings->new;
	}

	$class->SUPER::initPlugin(@_);
}

# Once all plugins are loaded: an entry of our own in Material's main menu. Its
# list of player pages (Extra settings) hides the link in a drop-down.
sub postinitPlugin {
	return if !main::WEBUI;

	my $register = Plugins::MaterialSkin::Plugin->can('registerCustomAction') || return;

	eval {
		$register->( 'settings', {
			title  => string('PLUGIN_CASSETTE_NAME'),
			icon   => 'voicemail',               # two reels
			iframe => '/plugins/Cassette/index.html',
		} );
	};

	$log->error("No entry in Material's menu: $@") if $@;
}

sub _allowed {
	my ( $name, $value ) = @_;

	return defined $value && $VALUES{$name} && grep { $_ eq $value } @{ $VALUES{$name} };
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

	if ( defined( my $timeout = $request->getParam('subscribe') ) ) {
		$request->registerAutoExecute( $timeout, \&_settingsFilter );
	}

	$request->setStatusDone();
}

# Is this notification a change of one of our settings of the same player?
sub _settingsFilter {
	my ( $self, $request ) = @_;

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

1;

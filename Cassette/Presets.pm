package Plugins::Cassette::Presets;

# The two preset keys of the BoomBox on the page: CrO2 is preset #1, NORMAL #2.
# In Lyrion they are the player's presets 2 and 3 (preset 1 is METAL's place,
# which plays the Mixtape instead).
#
#   cassette presets player:ID
#       what is on them: presets_loop with key (1, 2) and, unless empty, name,
#       kind (queue, playlist, album, song, station) and, if known, by, songs, cover.
#       Also what could be saved now: songs (in the queue), title and by.
#   cassette setpreset player:ID key:1|2 what:song|queue
#       save the playing song, or the whole queue, as the keys of the box do.
#   cassette setpreset player:ID key:1|2 what:choice url:URL name:NAME
#       save one from the list below. A playlist is not copied: the preset follows it.
#   cassette choices kind:albums|playlists|stations [search:WORDS]
#       to choose from: choices_loop with name, url and, if known, by, cover;
#       count: how many. All of them, or those with every word in the name or the
#       artist: albums of the library, Lyrion's playlists, radio stations among
#       Lyrion's favourites.
#
# Own commands and not Lyrion's "jivefavorites set_preset": that one shows
# "Preset 2" on the box, for the key that is #1 there.
#
# A queue is copied into the playlist "BoomBox Preset #1" or "#2", as in the
# applet's Keys.lua. It is known by its address: Lyrion gives it the preset's
# text as its title each time the preset is played.

use strict;

use Slim::Control::Request;
use Slim::Player::Client;
use Slim::Player::Playlist;
use Slim::Schema;
use Slim::Utils::Log;
use Slim::Utils::Prefs;
use Slim::Utils::Prefs::Client;

use constant LIST => 'BoomBox Preset #';

my $log   = logger('plugin.cassette');
my $prefs = preferences('server');
my $QUEUE = qr{/BoomBox%20Preset%20%23\d\.m3u\z};

sub _ask {
	my ( $client, @cmd ) = @_;
	my $r = Slim::Control::Request::executeRequest( $client, \@cmd );
	return $r && !$r->isStatusError ? $r->getResults : {};
}

sub _presets {
	my $id = shift;
	return [] if !Slim::Utils::Prefs::Client->hasPrefs( $prefs, $id );
	return Slim::Utils::Prefs::Client->new( $prefs, $id )->get('presets') || [];
}

sub _picture {
	my $t = shift;
	return $t->{artwork_url} if $t->{artwork_url};
	my $id = $t->{artwork_track_id} || $t->{coverid};
	return $id ? "/music/$id/cover_150x150_o" : undef;
}

# As in Keys.lua
sub _kind {
	my $p   = shift;
	my $url = $p->{URL} || '';
	return 'queue' if $url =~ $QUEUE;
	return 'album' if $url =~ m{\A(?:db:album|spotify:/*album:)};
	return 'playlist' if $url =~ m{\A(?:db:playlist|spotify:/*playlist:|file:.*\.m3u8?\z)}i;
	return 'song' if $url =~ m{\A(?:db:track|file:|spotify:/*track:)};
	return 'station' if $url =~ m{\Ahttps?:};
	return ( $p->{type} || '' ) eq 'playlist' ? 'playlist' : 'song';
}

sub _about {
	my $p = shift;
	my %r = ( name => $p->{text}, kind => _kind($p) );
	my $url = $p->{URL} || '';

	if ( $r{kind} eq 'album' ) {
		my ($album) = grep { ( $_->{favorites_url} || '' ) eq $url } @{ _ask( undef, 'albums', 0, 200, 'tags:laj', "search:$p->{text}" )->{albums_loop} || [] };
		@r{qw(by cover)} = ( $album->{artist}, _picture($album) ) if $album;
	}
	elsif ( $r{kind} eq 'queue' || $r{kind} eq 'playlist' ) {
		my $list = Slim::Schema->objectForUrl( { url => $url, playlist => 1 } );
		if ($list) {
			my $t = _ask( undef, 'playlists', 'tracks', 0, 1, 'playlist_id:' . $list->id, 'tags:Kc' );
			$r{songs} = $t->{count} if $t->{count};
			$r{cover} = _picture( $t->{playlisttracks_loop}[0] ) if $t->{playlisttracks_loop};
		}
	}
	elsif ( $r{kind} eq 'song' ) {
		my %t = map { %$_ } @{ _ask( undef, 'songinfo', 0, 20, "url:$url", 'tags:aKc' )->{songinfo_loop} || [] };
		@r{qw(by cover)} = ( $t{artist}, _picture( \%t ) );
	}

	return \%r;
}

sub presetsQuery {
	my $request = shift;

	if ( $request->isNotQuery( [ ['cassette'], ['presets'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my $id = $request->getParam('player');
	if ( !Plugins::Cassette::Plugin::hasApplet($id) ) {
		$request->setStatusBadParams();
		return;
	}

	my $presets = _presets($id);
	for my $key ( 1, 2 ) {
		my $p = $presets->[$key];           # Lyrion's 2 and 3, counted from 0
		$request->addResultLoop( 'presets_loop', $key - 1, 'key', $key );
		next if ref $p ne 'HASH' || !$p->{URL};
		my $about = _about($p);
		$request->addResultLoop( 'presets_loop', $key - 1, $_, $about->{$_} ) for grep { defined $about->{$_} } sort keys %$about;
	}

	my $client = Slim::Player::Client::getClient($id);
	my $songs = $client && $client->connected ? Slim::Player::Playlist::count($client) : 0;
	$request->addResult( 'songs', $songs );
	if ($songs) {
		my $st = _ask( $client, 'status', '-', 1, 'tags:a' );
		my $t = $st->{playlist_loop} && $st->{playlist_loop}[0] || {};
		$request->addResult( 'title', $t->{title} ) if defined $t->{title};
		$request->addResult( 'by', $t->{artist} ) if defined $t->{artist};
	}

	$request->setStatusDone();
}

# The queue into its playlist: its address and the preset's text, or nothing
sub _saveQueue {
	my ( $client, $key ) = @_;

	my $st = _ask( $client, 'status', 0, 9999, 'tags:l' );
	my @songs = @{ $st->{playlist_loop} || [] } or return;

	# the text: the playlist it came from, the album, or neither
	my $text = $st->{playlist_name};
	if ( defined $text && $text =~ /\A\Q${\LIST}\E([12])\z/ ) {        # a saved queue keeps its text
		my $old = _presets( $client->id )->[$1];
		$text = ref $old eq 'HASH' && _kind($old) eq 'queue' ? $old->{text} : 'Mixed songs';
	}
	elsif ( !defined $text || $text eq '' ) {
		my %albums = map { ( $_->{album} // '' ) => 1 } @songs;
		($text) = keys %albums;
		$text = 'Mixed songs' if keys %albums > 1 || $text eq '' || $text eq 'No Album';
	}

	my $r = _ask( $client, 'playlist', 'save', LIST . $key, 'silent:1' );
	my $list = !$r->{writeError} && $r->{__playlist_id} && Slim::Schema->find( 'Playlist', $r->{__playlist_id} );
	return $list ? ( $list->url, $text ) : ();
}

sub setpresetCommand {
	my $request = shift;

	if ( $request->isNotCommand( [ ['cassette'], ['setpreset'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my $id     = $request->getParam('player');
	my $key    = $request->getParam('key')  // '';
	my $what   = $request->getParam('what') // '';
	my $client = $id && Slim::Player::Client::getClient($id);

	if ( !Plugins::Cassette::Plugin::hasApplet($id) || $key !~ /\A[12]\z/ || $what !~ /\A(?:song|queue|choice)\z/ ) {
		$log->warn('cassette setpreset: unknown player, key or order');
		$request->setStatusBadParams();
		return;
	}

	my ( $url, $text );
	if ( $what eq 'choice' ) {        # also for a player that is switched off
		( $url, $text ) = map { $request->getParam($_) // '' } qw(url name);
	}
	elsif ( $client && $client->connected && $what eq 'song' ) {
		my $track = Slim::Player::Playlist::track($client);
		( $url, $text ) = ( $track->url, $track->title ) if $track;
	}
	elsif ( $client && $client->connected ) {
		( $url, $text ) = _saveQueue( $client, $key );
	}

	if ( !length( $url // '' ) || !length( $text // '' ) || $url !~ /\A[a-z][a-z0-9+.-]*:/i ) {
		$log->warn("cassette setpreset: nothing to save ($what)");
		$request->setStatusBadParams();
		return;
	}

	# "playlist" only for Lyrion's own: it would read an address on the web as a list of links
	my @presets = @{ _presets($id) };
	$presets[$key] = { URL => $url, text => $text, type => $url =~ /\A(?:db|file):/ && _kind( { URL => $url } ) ne 'song' ? 'playlist' : 'audio' };
	Slim::Utils::Prefs::Client->new( $prefs, $id )->set( 'presets', \@presets );

	$request->setStatusDone();
}

# The radio stations among Lyrion's favourites, folders included
sub _stations {
	my ( $level, $found ) = @_;
	for my $e (@$level) {
		my $url = $e->{URL} || $e->{url} || '';
		push @$found, { name => $e->{text}, url => $url, cover => $e->{icon} }
			if ( $e->{type} || '' ) eq 'audio' && $url =~ m{\Ahttps?:} && defined $e->{text};
		_stations( $e->{outline}, $found ) if $e->{outline};
	}
	return $found;
}

sub choicesQuery {
	my $request = shift;

	if ( $request->isNotQuery( [ ['cassette'], ['choices'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my $kind   = $request->getParam('kind')   // '';
	my $search = $request->getParam('search') // '';
	$search =~ s/^\s+|\s+$//g;
	my @all;

	if ( $kind eq 'albums' ) {
		# not Lyrion's own search: it knows the titles only; and its "newest" stops at a number set in Lyrion
		my $r = _ask( undef, 'albums', 0, 99999, 'tags:laj' );
		@all = map { { name => $_->{album}, by => $_->{artist}, url => $_->{favorites_url}, cover => _picture($_) } } @{ $r->{albums_loop} || [] };
	}
	elsif ( $kind eq 'playlists' ) {
		@all = map { { name => $_->{playlist}, url => $_->{url} } } grep { ( $_->{url} || '' ) !~ $QUEUE }
			@{ _ask( undef, 'playlists', 0, 9999, 'tags:u' )->{playlists_loop} || [] };
	}
	elsif ( $kind eq 'stations' ) {
		my $fav = eval { require Slim::Utils::Favorites; Slim::Utils::Favorites->new };
		@all = @{ _stations( $fav && $fav->can('toplevel') ? $fav->toplevel || [] : [], [] ) };
	}
	else {
		$request->setStatusBadParams();
		return;
	}

	@all = grep { length( $_->{url} // '' ) && length( $_->{name} // '' ) } @all;
	if ( my @words = grep { length } map { Plugins::Cassette::Finds::_plain($_) } split /\s+/, $search ) {
		@all = grep {
			my $text = join ' ', map { Plugins::Cassette::Finds::_plain($_) } split /\s+/, $_->{name} . ' ' . ( $_->{by} // '' );
			!grep { index( $text, $_ ) < 0 } @words;
		} @all;
	}

	$request->addResult( 'count', scalar @all );
	my $n = 0;
	for my $c (@all) {
		$request->addResultLoop( 'choices_loop', $n, $_, $c->{$_} ) for grep { defined $c->{$_} } sort keys %$c;
		$n++;
	}
	$request->setStatusDone();
}

1;

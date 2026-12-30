package Plugins::Cassette::Finds;

# Radio finds (BoomBox repo docs/plans/conversion-ideas.md): a song that was recognised on the radio goes into the playlist
# "Radio finds", from the user's library if it is there, else from Spotify (Spotty plugin). Every find is logged.
#
#   cassette found artist:A title:T [player:ID] [stream:1]
#       answer: src library | spotify | none (neither has it) | unknown (not in the library, Spotify could not be asked);
#       with library and spotify also url, name, by (the song that was taken), other (1: another version, a live one or a
#       remix, say, because the right one is nowhere) and added (0: it was in the playlist already).
#       player: whose Spotify account to ask; without it that of any connected player.
#       stream: artist and title are what a web station sends. Some send them the wrong way round (JOE, 2026-12-30), so both
#       orders are tried; and with src none or unknown nothing is logged: the box then listens and asks again.
#   cassette finds [START COUNT]
#       the log, newest first: count, finds_loop (time, artist, title, src, url, name, by, other).
#
# The log is in the plugin's database (Beats.pm).

use strict;

use Time::HiRes;
use Unicode::Normalize qw(NFKD);

use Slim::Control::Request;
use Slim::Player::Client;
use Slim::Utils::Log;
use Slim::Utils::Text;
use Slim::Utils::Timers;

use Plugins::Cassette::Beats;

use constant {
	PLAYLIST => 'Radio finds',
	WAIT_S   => 20,            # for Spotify
	LIMIT    => 30,            # songs to ask Spotify for
};

my $log = logger('plugin.cassette');

# Words that make it another recording. Not "remaster", "edit", "single version": the same song to the ear.
my $OTHER = qr/\b(live|remix|mix|instrumental|karaoke|acoustic|unplugged|demo|cover|tribute)\b/;

# Letters and digits only, small, without accents: "I.O.S." = "IOS", "Beyoncé" = "Beyonce"
sub _plain {
	my $s = lc( NFKD( $_[0] // '' ) );
	$s =~ s/&/and/g;
	$s =~ s/[^\p{L}\p{N}]//g;
	return $s;
}

# The title without "(...)", "[...]" and " - ..."; if nothing is left, all of it
sub _core {
	my $t = $_[0] // '';
	( my $c = $t ) =~ s/\([^)]*\)|\[[^\]]*\]//g;
	$c =~ s/\s-\s.*//;
	return _plain($c) || _plain($t);
}

# What stands in those brackets and after the dash
sub _extra {
	my $t = $_[0] // '';
	my @x = $t =~ /\(([^)]*)\)|\[([^\]]*)\]|\s-\s(.*)/g;
	return lc join ' ', grep { defined } @x;
}

# Other recording or not: the words above, each once, in order
sub _kind {
	my %w = map { $_ => 1 } _extra( $_[0] ) =~ /$OTHER/g;
	return join ' ', sort keys %w;
}

# The artists in a name: "Simon & Garfunkel feat. X" is simonandgarfunkel, simon, garfunkel, x
sub _artists {
	my %a;
	for my $name ( grep { defined && length } @_ ) {
		for my $p ( $name, split /\s*(?:,|;|\/|&|\+|\b(?:feat|ft|featuring|with|and|und|en|x|vs)\b\.?)\s*/i, $name ) {
			( my $q = $p ) =~ s/^\s*the\s+//i;
			$q = _plain($q);
			$a{$q} = 1 if length $q;
		}
	}
	return \%a;
}

# The best of the songs ({ name, artists => [], url }) for this find; $loose: another version will do
sub _pick {
	my ( $artist, $title, $songs, $loose ) = @_;
	my ( $core, $full, $kind, $by ) = ( _core($title), _plain($title), _kind($title), _artists($artist) );

	my ( $best, $top );
	for my $s (@$songs) {
		next unless $s->{url} && _core( $s->{name} ) eq $core;
		next unless grep { $by->{$_} } keys %{ _artists( @{ $s->{artists} } ) };
		next unless $loose || _kind( $s->{name} ) eq $kind;
		my $points = _plain( $s->{name} ) eq $full ? 2 : _extra( $s->{name} ) eq '' ? 1 : 0;
		( $best, $top ) = ( $s, $points ) if !defined $top || $points > $top;      # the first of equals
	}
	return $best;
}

# Songs of the library with the longest word of the title in theirs
sub _library {
	my $title = shift;

	( my $c = $title ) =~ s/\([^)]*\)|\[[^\]]*\]//g;
	$c =~ s/\s-\s.*//;
	my ($word) = sort { length $b <=> length $a } ( $c =~ /[\p{L}\p{N}]+/g );
	($word) = sort { length $b <=> length $a } ( $title =~ /[\p{L}\p{N}]+/g ) if !defined $word;
	return [] if !defined $word;

	my $rows = Slim::Schema->dbh->selectall_arrayref( q{
		SELECT DISTINCT tracks.id, tracks.title, tracks.url, contributors.name
		FROM tracks
		JOIN contributor_track ON contributor_track.track = tracks.id
		JOIN contributors ON contributors.id = contributor_track.contributor
		WHERE tracks.audio = 1 AND tracks.remote = 0 AND (tracks.titlesearch LIKE ? OR tracks.title LIKE ?)
		ORDER BY tracks.id
	}, undef, '%' . Slim::Utils::Text::ignoreCase( $word, 1 ) . '%', "%$word%" );

	my ( %s, @songs );
	for my $r (@$rows) {
		my ( $id, $name, $url, $artist ) = @$r;
		utf8::decode($_) for $name, $artist;
		push @songs, $s{$id} = { name => $name, url => $url, artists => [] } if !$s{$id};
		push @{ $s{$id}->{artists} }, $artist;
	}
	return \@songs;
}

# Spotify's answer to the callback: a list of songs, or undef if it could not be asked
sub _spotify {
	my ( $player, $artist, $title, $cb ) = @_;

	my $api;
	if ( Plugins::Spotty::Plugin->can('getAPIHandler') ) {
		my $wanted = $player && Slim::Player::Client::getClient($player);
		for my $client ( $wanted || (), Slim::Player::Client::clients() ) {
			$api = eval { Plugins::Spotty::Plugin->getAPIHandler($client) } and last;
		}
	}
	return $cb->(undef) if !$api;

	# One answer only: Spotify's, or none after WAIT_S
	my $open = 1;
	my $done = sub {
		return if !$open;
		$open = 0;
		$cb->( $_[0] );
	};
	my $late = Slim::Utils::Timers::setTimer( undef, time() + WAIT_S, sub {
		$log->warn('cassette found: no answer from Spotify') if $open;
		$done->(undef);
	} );

	( my $short = $title ) =~ s/\s*[\(\[].*//;
	my $query = ( length $short ? $short : $title ) . ' ' . $artist;
	my $ok = eval {
		$api->search( sub {
			my $items = shift;
			Slim::Utils::Timers::killSpecific($late);
			return $done->(undef) if ref $items ne 'ARRAY';
			$done->( [ map { {
				name    => $_->{name},
				url     => ( $_->{uri} || '' ) =~ /\A(spotify):(track:\w+)\z/ ? "$1://$2" : '',
				artists => [ map { $_->{name} } @{ $_->{artists} || [] } ],
			} } grep { ref $_ eq 'HASH' } @$items ] );
		}, { query => $query, type => 'track', limit => LIMIT } );
		1;
	};
	if ( !$ok ) {
		$log->error("cassette found: Spotify search: $@");
		Slim::Utils::Timers::killSpecific($late);
		$done->(undef);
	}
}

# Into the playlist (made if missing): 1 added, 0 there already, undef: it did not work
sub _add {
	my ( $song, $src ) = @_;

	my $new = Slim::Control::Request::executeRequest( undef, [ 'playlists', 'new', 'name:' . PLAYLIST ] );
	my $id  = $new && ( $new->getResult('playlist_id') || $new->getResult('overwritten_playlist_id') );
	if ( !$id ) {
		$log->error('cassette found: no playlist "' . PLAYLIST . '" (is the playlist folder set?)');
		return;
	}

	my $there = sub {
		my $list = Slim::Schema->find( 'Playlist', $id ) or return 0;
		return scalar grep { Plugins::Cassette::Beats::_norm( $_->url ) eq Plugins::Cassette::Beats::_norm( $song->{url} ) } $list->tracks;
	};
	return 0 if $there->();

	my @cmd = ( 'playlists', 'edit', 'cmd:add', "playlist_id:$id", "url:$song->{url}" );
	push @cmd, "title:$song->{name}" if $src eq 'spotify';       # a library song keeps its own
	Slim::Control::Request::executeRequest( undef, \@cmd );
	return 1 if $there->();

	$log->error("cassette found: $song->{url} did not get into the playlist");
	return;
}

sub foundQuery {
	my $request = shift;

	if ( $request->isNotQuery( [ ['cassette'], ['found'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my ( $artist, $title ) = map { my $v = $request->getParam($_) // ''; $v =~ s/^\s+|\s+$//g; $v } qw(artist title);
	if ( !length $artist || !length $title || length $artist > 500 || length $title > 500 ) {
		$request->setStatusBadParams();
		return;
	}

	my $stream = $request->getParam('stream');
	my $t0     = Time::HiRes::time();
	main::INFOLOG && $log->is_info && $log->info( "found: \"$artist\" / \"$title\"" . ( $stream ? ' (from the station)' : '' ) );
	my @ways = ( [ $artist, $title ], $stream ? [ $title, $artist ] : () );

	my $finish = sub {
		my ( $src, $song, $other, $way ) = @_;

		my $added = $song && _add( $song, $src );
		my %r = ( src => $src );
		if ($song) {
			%r = ( %r, url => $song->{url}, name => $song->{name}, by => join( ', ', @{ $song->{artists} } ), $other ? ( other => 1 ) : () );
		}

		if ( $song || !$stream ) {
			my $db  = Plugins::Cassette::Beats::_db();
			my @row = ( @{ $way || $ways[0] }, @r{qw(src url name by other)} );
			utf8::encode($_) for grep { defined } @row;            # the database holds bytes
			$db && eval {
				$db->do( 'INSERT INTO finds (time, artist, title, src, url, name, by, other) VALUES (?, ?, ?, ?, ?, ?, ?, ?)', undef,
					time(), @row );
				1;
			} or $log->error( 'cassette found: not logged: ' . ( $@ || 'no database' ) );
		}

		main::INFOLOG && $log->is_info && $log->info( sprintf 'found: %s%s%s, %.1f s', $src,
			$song ? " \"$r{by}\" / \"$r{name}\" $r{url}" : '',
			!$song ? '' : !defined $added ? ', NOT in the playlist' : $added ? ', added' : ', in the playlist already',
			Time::HiRes::time() - $t0 );

		$request->addResult( $_, $r{$_} ) for grep { defined $r{$_} } qw(src url name by other);
		$request->addResult( 'added', $added ) if defined $added;
		$request->setStatusDone();
	};

	my @mine = map {
		my $songs = eval { _library( $_->[1] ) };
		$log->error("cassette found: library: $@") if !$songs;
		$songs || [];
	} @ways;

	for my $n ( 0 .. $#ways ) {
		my $song = _pick( @{ $ways[$n] }, $mine[$n] );
		return $finish->( 'library', $song, 0, $ways[$n] ) if $song;
	}

	main::DEBUGLOG && $log->is_debug && $log->debug( 'found: library has ' . join( ' + ', map { scalar @$_ } @mine ) . ' songs with that word, asking Spotify' );
	$request->setStatusProcessing();
	_spotify( scalar $request->getParam('player'), $artist, $title, sub {      # the same words, so one question for both orders
		my $theirs = shift;
		main::DEBUGLOG && $log->is_debug && $log->debug( 'found: Spotify gave ' . ( $theirs ? scalar @$theirs : 'no answer,' ) . ' songs' );

		for my $loose ( 0, 1 ) {
			for my $src ( $loose ? 'library' : (), 'spotify' ) {
				for my $n ( 0 .. $#ways ) {
					my $song = _pick( @{ $ways[$n] }, $src eq 'library' ? $mine[$n] : $theirs || [], $loose );
					return $finish->( $src, $song, $loose, $ways[$n] ) if $song;
				}
			}
		}
		$finish->( $theirs ? 'none' : 'unknown' );
	} );
}

sub findsQuery {
	my $request = shift;

	if ( $request->isNotQuery( [ ['cassette'], ['finds'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my ( $start, $count ) = map { ( $request->getParam( $_->[0] ) // '' ) =~ /\A(\d{1,9})\z/ ? $1 : $_->[1] } [ '_index', 0 ], [ '_quantity', 50 ];

	my $db = Plugins::Cassette::Beats::_db();
	my $ok = $db && eval {
		my ($all) = $db->selectrow_array('SELECT COUNT(*) FROM finds');
		my $rows = $db->selectall_arrayref( 'SELECT time, artist, title, src, url, name, by, other FROM finds ORDER BY id DESC LIMIT ? OFFSET ?',
			{ Slice => {} }, $count, $start );
		$request->addResult( 'count', $all );
		my $n = 0;
		for my $row (@$rows) {
			utf8::decode($_) for grep { defined } values %$row;
			$request->addResultLoop( 'finds_loop', $n, $_, $row->{$_} ) for grep { defined $row->{$_} } qw(time artist title src url name by other);
			$n++;
		}
		1;
	};
	$log->error( 'cassette finds: ' . ( $@ || 'no database' ) ) if !$ok;

	$request->setStatusDone();
}

1;

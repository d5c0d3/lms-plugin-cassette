package Plugins::Cassette::Beats;

# Song beats for the BoomBox lights ("tempo memory", BoomBox repo docs/plans/tempo-memory-format.md).
#
# The BoomBox repo scans the library on a PC (madmom: beats and which beat of the bar; librosa until madmom
# gets there) and pushes the result here; the applet asks per song and sends the beats to the lights' Pico,
# which then flashes on them from the first moment.
#
#   cassette setbeats url:URL src:madmom|librosa beats:"MS GAP GAP ..." [bar:"2341..."] [force:1]
#       from the PC: the first beat in ms from the track start, then the gaps in ms; bar: madmom's position of
#       each beat in its bar, one digit per beat. librosa never replaces madmom unless force:1. Without beats:
#       the song's entry is removed. Keeps the user's fix.
#   cassette beats track_id:N | url:URL
#       from the applet: src, beats, bar (madmom), fix; nothing when the song has none.
#   cassette setfix track_id:N | url:URL fix:none|half|double|2of3|3|3half|3double[+N][!][~]
#       from the page: the user's correction where the scan slipped: half / double the beats, 3 beats a bar (3...), or
#       2 beats where the scan counted 3; +N: at the N-th other place (none+1: 1 and 3 one beat on); !: tapped from a 1 on, so
#       1 and 3 are known for librosa beats too; ~: the strong lights on 2 and 4 (not with 3...). The applet's
#       Beats.lua knows what they mean. The applets hear of it ("beatfix" in cassette settings) and ask for the beats again.
#   cassette song player:ID
#       from the page: the song that plays: url, title, artist, playing (0: paused, stopped), time (s), and when it has
#       beats src, beats (how many), stored (when they came, unix time), bpm (as stored, without the fix), bar
#       (1: beats 1 and 3 are known) and fix.
#   cassette beatcount
#       songs with beats: total, madmom, librosa, fixed.
#
# Storage, as SqueezeWax does it (its docs/squeezewax-v1-decisions.md §2): a database of the plugin's own,
# cassette-beats.db in Lyrion's preferences folder (not library.db, which a rescan or wipe rebuilds; never in the
# plugin's folder, which every update replaces). Keyed by the md5 of the url as Lyrion's tracks_persistent is:
# track ids change with a full rescan, the url stays. Its own connection, not ATTACHed to Lyrion's: there is no
# scanner part and nothing to join.

use strict;

use DBI;
use Digest::MD5 qw(md5_hex);
use Time::HiRes;

use Slim::Utils::Log;
use Slim::Utils::OSDetect;

use constant DB_NAME => 'cassette-beats.db';

my $log = logger('plugin.cassette');

# Migrations: index n gives user_version n+1. Append only; each must be safe to run twice.
my @MIGRATIONS = (
	sub {
		$_[0]->do(q{
			CREATE TABLE IF NOT EXISTS beats (
				urlmd5  TEXT PRIMARY KEY,           -- md5 of the url, as Lyrion's tracks.urlmd5
				url     TEXT NOT NULL,
				src     TEXT NOT NULL,              -- madmom | librosa
				beats   TEXT NOT NULL,              -- first beat ms, then the gaps ms
				bar     TEXT,                       -- madmom: position in the bar per beat, one digit each
				fix     TEXT,                       -- the user's, see setfix
				updated INTEGER NOT NULL            -- when the beats came (a fix does not change it)
			)
		});
	},
);

my $SRC   = qr/\A(?:madmom|librosa)\z/;
my $BEATS = qr/\A\d{1,9}(?: \d{1,6})*\z/;
my $BAR   = qr/\A[1-9]*\z/;
my $FIX   = qr/\A(?:none|half|double|2of3|3|3half|3double)(?:\+[1-5])?!?~?\z/;

my $dbh;

# The last correction, a number that grows (also after a restart of the server); undef: none since the start
my $fixed;
sub fixed { $fixed }

sub _db {
	return $dbh if $dbh && $dbh->ping;

	my $file = Slim::Utils::OSDetect->getOS()->sqlHelperClass()->dbFile( DB_NAME, 1 );

	$dbh = eval {
		DBI->connect( "dbi:SQLite:dbname=$file", '', '', { RaiseError => 1, PrintError => 0, AutoCommit => 1 } );
	};
	if ( !$dbh ) {
		$log->error("cassette beats: cannot open $file: " . ( $@ || $DBI::errstr ));
		return;
	}

	my $ok = eval {
		$dbh->do('PRAGMA journal_mode = WAL');
		my ($version) = $dbh->selectrow_array('PRAGMA user_version');
		for my $n ( $version .. $#MIGRATIONS ) {
			$MIGRATIONS[$n]->($dbh);
			$dbh->do( 'PRAGMA user_version = ' . ( $n + 1 ) );
		}
		1;
	};
	if ( !$ok ) {
		$log->error("cassette beats: cannot prepare $file: $@");
		$dbh = undef;
	}

	return $dbh;
}

# The song's url from track_id:N or url:URL; undef when neither names a song
sub _url {
	my $request = shift;

	my $url = $request->getParam('url');
	return $url if defined $url && length $url;

	my $id = $request->getParam('track_id') // '';
	return unless $id =~ /\A\d+\z/;

	my $track = Slim::Schema->find( 'Track', $id );
	return $track && $track->url;
}

sub beatsQuery {
	my $request = shift;

	if ( $request->isNotQuery( [ ['cassette'], ['beats'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my $url = _url($request);
	my $db  = _db();

	if ( defined $url && $db ) {
		my $row = eval {
			$db->selectrow_hashref( 'SELECT src, beats, bar, fix FROM beats WHERE urlmd5 = ?', undef, md5_hex($url) );
		};
		if ($row) {
			for my $k (qw(src beats bar fix)) {
				$request->addResult( $k, $row->{$k} ) if defined $row->{$k} && length $row->{$k};
			}
		}
	}

	$request->setStatusDone();
}

sub setbeatsCommand {
	my $request = shift;

	if ( $request->isNotCommand( [ ['cassette'], ['setbeats'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my $url   = $request->getParam('url') // '';
	my $src   = $request->getParam('src') // '';
	my $beats = $request->getParam('beats');
	my $bar   = $request->getParam('bar');
	my $db    = _db();

	if ( !length $url || !$db ) {
		$request->setStatusBadParams();
		return;
	}

	my $key = md5_hex($url);

	if ( !defined $beats ) {
		eval { $db->do( 'DELETE FROM beats WHERE urlmd5 = ?', undef, $key ) };
		$request->setStatusDone();
		return;
	}

	my $n = () = $beats =~ / /g;
	if ( $src !~ $SRC || $beats !~ $BEATS || ( defined $bar && ( $bar !~ $BAR || length($bar) != $n + 1 ) ) ) {
		$log->warn("cassette setbeats: bad src, beats or bar for $url");
		$request->setStatusBadParams();
		return;
	}

	my $ok = eval {
		if ( $src eq 'librosa' && !$request->getParam('force') ) {
			my ($have) = $db->selectrow_array( 'SELECT src FROM beats WHERE urlmd5 = ?', undef, $key );
			if ( ( $have // '' ) eq 'madmom' ) {
				$request->addResult( 'kept', 'madmom' );
				return 1;
			}
		}
		# UPDATE, else INSERT, not ON CONFLICT DO UPDATE (SQLite 3.24; SqueezeWax found Lyrion installs from 3.22:
		# its decisions §15.42), and not INSERT OR REPLACE (it would drop the user's fix)
		my $now = time();
		my $n   = $db->do( 'UPDATE beats SET url = ?, src = ?, beats = ?, bar = ?, updated = ? WHERE urlmd5 = ?',
			undef, $url, $src, $beats, $bar, $now, $key );
		if ( $n == 0 ) {
			$db->do( 'INSERT INTO beats (urlmd5, url, src, beats, bar, updated) VALUES (?, ?, ?, ?, ?, ?)',
				undef, $key, $url, $src, $beats, $bar, $now );
		}
		1;
	};
	if ( !$ok ) {
		$log->error("cassette setbeats: $@");
		$request->setStatusBadParams();
		return;
	}

	$request->setStatusDone();
}

sub setfixCommand {
	my $request = shift;

	if ( $request->isNotCommand( [ ['cassette'], ['setfix'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my $url = _url($request);
	my $fix = $request->getParam('fix') // '';
	my $db  = _db();

	if ( !defined $url || $fix !~ $FIX || !$db ) {
		$request->setStatusBadParams();
		return;
	}

	my $rows = eval {
		$db->do( 'UPDATE beats SET fix = ? WHERE urlmd5 = ?',
			undef, ( $fix eq 'none' ? undef : $fix ), md5_hex($url) );
	};
	$request->addResult( 'found', ( $rows && $rows > 0 ) ? 1 : 0 );
	$fixed = sprintf( '%.0f', Time::HiRes::time() * 1000 ) if $rows && $rows > 0;

	$request->setStatusDone();
}

sub songQuery {
	my $request = shift;

	if ( $request->isNotQuery( [ ['cassette'], ['song'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	# the entry of the queue, as the applet asks for it: its url is the key of the beats
	my $client = Slim::Player::Client::getClient( $request->getParam('player') // '' );
	my $track  = $client && Slim::Player::Playlist::track($client);
	my $url    = $track && $track->url;

	if ($url) {
		$request->addResult( 'playing', $client->isPlaying ? 1 : 0 );
		$request->addResult( 'time',    Slim::Player::Source::songTime($client) || 0 );
		my $handler = $track->remote && Slim::Player::ProtocolHandlers->handlerForURL($url);
		my $meta    = $handler && $handler->can('getMetadataFor') && eval { $handler->getMetadataFor( $client, $url ) } || {};
		my $title   = $meta->{title} || $track->title;
		my $artist  = $meta->{artist} || $track->artistName;

		$request->addResult( 'url',    $url );
		$request->addResult( 'title',  $title )  if defined $title && length $title;
		$request->addResult( 'artist', $artist ) if defined $artist && length $artist && $artist ne Slim::Utils::Strings::string('NO_ARTIST');

		my $db  = _db();
		my $row = $db && eval {
			$db->selectrow_hashref( 'SELECT src, beats, bar, fix, updated FROM beats WHERE urlmd5 = ?', undef, md5_hex($url) );
		};
		if ($row) {
			my ( undef, @gaps ) = split / /, $row->{beats};
			@gaps = sort { $a <=> $b } @gaps;
			my $gap = @gaps ? $gaps[ $#gaps / 2 ] : 0;

			$request->addResult( 'src',    $row->{src} );
			$request->addResult( 'beats',  @gaps + 1 );
			$request->addResult( 'stored', $row->{updated} );
			$request->addResult( 'bpm', sprintf( '%.0f', 60000 / $gap ) ) if $gap;
			$request->addResult( 'bar', length( $row->{bar} // '' ) ? 1 : 0 );
			$request->addResult( 'fix', $row->{fix} ) if $row->{fix};
		}
	}

	$request->setStatusDone();
}

sub beatcountQuery {
	my $request = shift;

	if ( $request->isNotQuery( [ ['cassette'], ['beatcount'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my %n = ( total => 0, madmom => 0, librosa => 0, fixed => 0 );
	if ( my $db = _db() ) {
		my $rows = eval { $db->selectall_arrayref('SELECT src, COUNT(*), COUNT(fix) FROM beats GROUP BY src') } || [];
		for (@$rows) {
			$n{ $_->[0] } = $_->[1];
			$n{total} += $_->[1];
			$n{fixed} += $_->[2];
		}
	}
	$request->addResult( $_, $n{$_} ) for qw(total madmom librosa fixed);

	$request->setStatusDone();
}

1;

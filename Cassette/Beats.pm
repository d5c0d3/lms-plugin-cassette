package Plugins::Cassette::Beats;

# Song beats for the BoomBox lights ("tempo memory", BoomBox repo docs/plans/tempo-memory-format.md).
#
# The BoomBox repo scans the library on a PC (madmom: beats and which beat of the bar; librosa until madmom
# gets there) and pushes the result here; the applet asks per song and sends the beats to the lights' Pico,
# which then flashes on them from the first moment.
#
#   cassette setbeats url:URL src:madmom|librosa|heard beats:"MS GAP GAP ..." [bar:"2341..."] [force:1]
#       from the PC: the first beat in ms from the track start, then the gaps in ms; bar: madmom's position of
#       each beat in its bar, one digit per beat. librosa never replaces madmom unless force:1, heard
#       (worked out from the levels of a play, see setlevels) neither of them. Without beats: the song's entry is
#       removed. Keeps the user's fix.
#   cassette beats track_id:N | url:URL
#       from the applet: src, beats, bar (madmom), fix; when the song has none, nothing, or hear (1) for a
#       music file (a new album, not scanned yet) or a Spotify song: the applet should send its levels.
#   cassette setlevels track_id:N | url:URL secs:S zero:MS delay:MS levels:"T0 T1 TEXT TEXT2,..."
#       from the applet, after a play from start to end: how loud the song was, and its bass against its treble, 21 times
#       a second as the lights' Pico measures it (no sound; its class Hear knows the format). The beats, and which are 1
#       and 3, are then worked out here (Heard.pm), a little at a time, and stored as src heard. A song whose beats do not
#       fit well is kept as poor: no beats, and the applet does not listen again.
#   cassette setlevels url:URL state:keep|poor|again
#       by hand: keep: store a poor song's beats all the same; poor: do not use this song; again: listen at the next play.
#   cassette levels [url:URL]
#       by hand: the songs whose levels are here (songs_loop: url, state, fit, updated); with url: that song's secs, zero,
#       delay, levels.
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
#       songs with beats: total, madmom, librosa, heard, fixed; waiting: songs whose beats are still to be
#       worked out, poor: those without good beats.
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
use Slim::Utils::Scheduler;

use Plugins::Cassette::Heard;

use constant {
	DB_NAME  => 'cassette-beats.db',
	FIT      => 0.3,       # the beats fit well enough (BoomBox repo, tools/pico/heard_check.py: 39 of 57 songs)
	HEARD_S  => 30,        # with fewer seconds of levels, or a hole of more than HOLE_S: poor
	HOLE_S   => 3,
	SLICE_S  => 0.005,     # a piece of the work, between Lyrion's other jobs
};

my $log = logger('plugin.cassette');

# Migrations: index n gives user_version n+1. Append only; each must be safe to run twice.
my @MIGRATIONS = (
	sub {
		$_[0]->do(q{
			CREATE TABLE IF NOT EXISTS beats (
				urlmd5  TEXT PRIMARY KEY,           -- md5 of the url, as Lyrion's tracks.urlmd5
				url     TEXT NOT NULL,
				src     TEXT NOT NULL,              -- madmom | librosa | heard
				beats   TEXT NOT NULL,              -- first beat ms, then the gaps ms
				bar     TEXT,                       -- madmom: position in the bar per beat, one digit each
				fix     TEXT,                       -- the user's, see setfix
				updated INTEGER NOT NULL            -- when the beats came (a fix does not change it)
			)
		});
	},
	sub {
		$_[0]->do(q{
			CREATE TABLE IF NOT EXISTS levels (
				urlmd5  TEXT PRIMARY KEY,
				url     TEXT NOT NULL,
				state   TEXT NOT NULL,              -- new, keep: to work out | poor: no good beats in it
				secs    INTEGER,                    -- the song's length
				zero    INTEGER,                    -- Pico ms at song time 0, as the applet knows it
				delay   INTEGER,                    -- the sound's delay as the Pico learned it, ms
				levels  TEXT,
				updated INTEGER NOT NULL
			)
		});
	},
	sub {
		my $has = grep { $_->[1] eq 'fit' } @{ $_[0]->selectall_arrayref('PRAGMA table_info(levels)') };
		$_[0]->do('ALTER TABLE levels ADD COLUMN fit REAL') if !$has;      # how well the beats fit (Heard.pm), poor below FIT
	},
	sub {
		$_[0]->do(q{
			CREATE TABLE IF NOT EXISTS finds (
				id      INTEGER PRIMARY KEY,
				time    INTEGER NOT NULL,           -- when it was heard (Finds.pm)
				artist  TEXT NOT NULL,              -- as recognised
				title   TEXT NOT NULL,
				src     TEXT NOT NULL,              -- library | spotify | none | unknown
				url     TEXT,                       -- the song that went into the playlist, its title and artists
				name    TEXT,
				by      TEXT,
				other   INTEGER                     -- 1: another version than the one heard
			)
		});
	},
);

my $LEVELS_MAX = 100_000;          # characters: 20 minutes are about 45,000
my $SRC   = qr/\A(?:madmom|librosa|heard)\z/;
my $HEAR  = qr/\A(?:file:|spotify:track:)/;    # songs the box may measure; not radio and web streams: one address, many songs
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

# Lyrion gives a Spotify song as spotify:track:ID or spotify://track:ID: one song, one entry
sub _norm {
	my $url = shift;
	$url =~ s{\Aspotify://track:}{spotify:track:} if defined $url;
	return $url;
}

# The song's url from track_id:N or url:URL; undef when neither names a song
sub _url {
	my $request = shift;

	my $url = $request->getParam('url');
	return _norm($url) if defined $url && length $url;

	my $id = $request->getParam('track_id') // '';
	return unless $id =~ /\A\d+\z/;

	my $track = Slim::Schema->find( 'Track', $id );
	return $track && _norm( $track->url );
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
		elsif ( $url =~ $HEAR ) {
			my ($known) = eval { $db->selectrow_array( 'SELECT 1 FROM levels WHERE urlmd5 = ?', undef, md5_hex($url) ) };
			$request->addResult( 'hear', 1 ) if !$known && !$@;
		}
	}

	$request->setStatusDone();
}

# Writes a song's beats; returns the better source that is there already, if that one stays
sub _store {
	my ( $db, $url, $src, $beats, $bar, $force ) = @_;
	my $key = md5_hex($url);

	if ( $src ne 'madmom' && !$force ) {
		my ($have) = $db->selectrow_array( 'SELECT src FROM beats WHERE urlmd5 = ?', undef, $key );
		return $have if defined $have && ( $have eq 'madmom' || ( $src eq 'heard' && $have eq 'librosa' ) );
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
	$db->do( 'DELETE FROM levels WHERE urlmd5 = ?', undef, $key );
	return;
}

sub setbeatsCommand {
	my $request = shift;

	if ( $request->isNotCommand( [ ['cassette'], ['setbeats'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my $url   = _norm( $request->getParam('url') ) // '';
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
		my $kept = _store( $db, $url, $src, $beats, $bar, $request->getParam('force') );
		$request->addResult( 'kept', $kept ) if $kept;
		1;
	};
	if ( !$ok ) {
		$log->error("cassette setbeats: $@");
		$request->setStatusBadParams();
		return;
	}

	$request->setStatusDone();
}

sub setlevelsCommand {
	my $request = shift;

	if ( $request->isNotCommand( [ ['cassette'], ['setlevels'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my $url   = _url($request);
	my $state = $request->getParam('state') // 'new';
	my $db    = _db();
	my @v     = map { $request->getParam($_) // '' } qw(secs zero delay levels);

	if (   !$db || !defined $url || $state !~ /\A(?:new|keep|poor|again)\z/
		|| ( $state eq 'new' && ( ( grep { !/\A-?\d{1,9}(?:\.\d+)?\z/ } @v[ 0 .. 2 ] )
			|| length $v[3] > $LEVELS_MAX || $v[3] !~ /\A(?:\d+ \d+ [0-~]+ [0-~]+(?:,|\z))+\z/ ) ) )
	{
		$log->warn( 'cassette setlevels: bad values for ' . ( $url // '?' ) );
		$request->setStatusBadParams();
		return;
	}
	my $ok = eval {
		my $key = md5_hex($url);
		if ( $state eq 'new' ) {
			$db->do( 'DELETE FROM levels WHERE urlmd5 = ?', undef, $key );
			$db->do( 'INSERT INTO levels (urlmd5, url, state, secs, zero, delay, levels, updated) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
				undef, $key, $url, $state, @v, time() );
		}
		elsif ( $state eq 'again' ) {
			$db->do( 'DELETE FROM levels WHERE urlmd5 = ?', undef, $key );
		}
		elsif ( !( $db->do( 'UPDATE levels SET state = ? WHERE urlmd5 = ?', undef, $state, $key ) > 0 ) && $state eq 'poor' ) {
			$db->do( 'INSERT INTO levels (urlmd5, url, state, updated) VALUES (?, ?, ?, ?)', undef, $key, $url, $state, time() );
		}
		1;
	};
	if ( !$ok ) {
		$log->error("cassette setlevels: $@");
		$request->setStatusBadParams();
		return;
	}

	start() if $state eq 'new' || $state eq 'keep';
	$request->setStatusDone();
}

# Working the beats out: one song after the other, SLICE_S at a time when Lyrion has nothing else to do.
# $work: the song under way; the levels stay in the database until its beats are stored, so a restart loses nothing.
my ( $busy, $work );

sub start {
	return if $busy;
	$busy = 1;
	Slim::Utils::Scheduler::add_task( \&_work );
}

# Returns 1: more to do
sub _work {
	my $more = eval { _slice() };
	if ($@) {
		$log->error( 'cassette: beats of ' . ( $work ? $work->{url} : '?' ) . ": $@" );
		# not again and again: this song counts as poor
		my $db = $work && _db();
		eval { $db->do( q{UPDATE levels SET state = 'poor' WHERE urlmd5 = ?}, undef, md5_hex( $work->{url} ) ) } if $db;
		$more = $work && !$@ ? 1 : 0;
		$work = undef;
	}
	$busy = 0 if !$more;
	return $more ? 1 : 0;
}

sub _slice {
	my $db = _db() or return 0;

	if ( !$work ) {
		my $row = $db->selectrow_hashref(
			q{SELECT url, state, secs, zero, delay, levels, updated FROM levels WHERE state IN ('new', 'keep') ORDER BY updated LIMIT 1})
			or return 0;
		$work = { url => $row->{url}, state => $row->{state}, updated => $row->{updated} };
		my ( $frames, $bars ) = _frames($row);
		my ( $hole, $last ) = (0);
		for (@$frames) {
			$hole = $_->[0] - $last if defined $last && $_->[0] - $last > $hole;
			$last = $_->[0];
		}
		if ( @$frames < 2 || $last - $frames->[0][0] < HEARD_S || $hole > HOLE_S ) {
			_poor( $db, 0 );
			return 1;
		}
		$work->{bars} = $bars;
		$work->{job}  = Plugins::Cassette::Heard->new($frames);
		return 1;
	}

	my $job = $work->{job};
	return 1 if $job->step(SLICE_S);

	if ( $job->{fit} < FIT && $work->{state} ne 'keep' ) {
		_poor( $db, $job->{fit} );
		return 1;
	}

	my ( $prev, @gaps );
	for ( map { sprintf '%.0f', $_ * 1000 } @{ $job->{beats} } ) {
		push @gaps, defined $prev ? $_ - $prev : $_;
		$prev = $_;
	}
	# Which of the two is the 1 is not known: the first one is
	my $bar = $work->{bars} ? join( '', map { ( $_ - $job->{first} ) % 4 + 1 } 0 .. $#gaps ) : undef;
	_store( $db, $work->{url}, 'heard', join( ' ', @gaps ), $bar );
	$db->do( 'DELETE FROM levels WHERE urlmd5 = ?', undef, md5_hex( $work->{url} ) );       # also when better beats stayed
	main::INFOLOG && $log->is_info && $log->info( sprintf 'beats of %s: %d, fit %.2f, lean %.2f', $work->{url}, scalar @gaps, $job->{fit}, $job->{lean} );
	$work = undef;
	return 1;
}

sub _poor {
	my ( $db, $fit ) = @_;
	$db->do( q{UPDATE levels SET state = 'poor', fit = ? WHERE urlmd5 = ? AND updated = ?}, undef, $fit, md5_hex( $work->{url} ), $work->{updated} );
	$work = undef;
}

# The applet's levels -> [ s in the song, mV, bass less treble in dB ], as the lights' Hear packed them; the sound's delay is
# off, so the times are those of the music, as for the scanned files. Second value: with bass and treble (b22 had none)?
sub _frames {
	my $row = shift;
	my @w;
	if ( $row->{levels} =~ /,/ ) {
		@w = map { [ split / / ] } split /,/, $row->{levels};
	}
	else {                                 # b22
		my @old = split / /, $row->{levels};
		push @w, [ splice @old, 0, 3 ] while @old >= 3;
	}
	my $bars = !grep { !defined $_->[3] || length $_->[3] != length $_->[2] } @w;
	my @f;
	for (@w) {
		my ( $t0, $t1, $loud, $low ) = @$_;
		my $n = length $loud;
		for my $k ( 0 .. $n - 1 ) {
			my $s = ( $t0 + ( $t1 - $t0 ) * $k / ( $n > 1 ? $n - 1 : 1 ) - $row->{zero} - $row->{delay} ) / 1000;
			next if $s < 0 || $s > $row->{secs};
			push @f, [ $s, 50 * 10**( ( ord( substr $loud, $k, 1 ) - 48 ) * 0.02 ), $bars ? ord( substr $low, $k, 1 ) - 87 : 0 ];
		}
	}
	return ( \@f, $bars );
}

sub levelsQuery {
	my $request = shift;

	if ( $request->isNotQuery( [ ['cassette'], ['levels'] ] ) ) {
		$request->setStatusBadDispatch();
		return;
	}

	my $url = _url($request);
	if ( my $db = _db() ) {
		if ( defined $url ) {
			my $row = eval {
				$db->selectrow_hashref( q{SELECT state, fit, secs, zero, delay, levels FROM levels WHERE urlmd5 = ?},
					undef, md5_hex($url) );
			};
			if ($row) {
				defined $row->{$_} && $request->addResult( $_, $row->{$_} ) for qw(state fit secs zero delay levels);
			}
		}
		else {
			my $rows = eval { $db->selectall_arrayref(q{SELECT url, updated, state, fit FROM levels ORDER BY updated}) } || [];
			$request->addResult( 'count', scalar @$rows );
			my $i = 0;
			for (@$rows) {
				$request->addResultLoop( 'songs_loop', $i,   'url',     $_->[0] );
				$request->addResultLoop( 'songs_loop', $i,   'state',   $_->[2] );
				$request->addResultLoop( 'songs_loop', $i,   'fit',     sprintf '%.2f', $_->[3] ) if defined $_->[3];
				$request->addResultLoop( 'songs_loop', $i++, 'updated', $_->[1] );
			}
		}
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
	my $url    = $track && _norm( $track->url );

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

	my %n = ( total => 0, madmom => 0, librosa => 0, heard => 0, fixed => 0, waiting => 0, poor => 0 );
	if ( my $db = _db() ) {
		my $rows = eval { $db->selectall_arrayref('SELECT src, COUNT(*), COUNT(fix) FROM beats GROUP BY src') } || [];
		for (@$rows) {
			$n{ $_->[0] } = $_->[1];
			$n{total} += $_->[1];
			$n{fixed} += $_->[2];
		}
		my $levels = eval { $db->selectall_arrayref(q{SELECT state = 'poor', COUNT(*) FROM levels GROUP BY 1}) } || [];
		$n{ $_->[0] ? 'poor' : 'waiting' } = $_->[1] for @$levels;
	}
	$request->addResult( $_, $n{$_} ) for qw(total madmom librosa heard fixed waiting poor);

	$request->setStatusDone();
}

1;

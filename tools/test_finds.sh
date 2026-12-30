#!/bin/sh
# Radio finds (Finds.pm): library first, then Spotify (a stand-in plugin), other versions last, nothing twice, the log.
#   tools/test_finds.sh        about half a minute; its own server (INSTANCE 7) with a made-up library
set -eu
cd "$(dirname "$0")/.."
export INSTANCE=7
W="$PWD/work/test-server-7"
if [ "${1:-}" != inside ]; then
	rm -rf "$W"
	mkdir -p "$W/music" "$W/playlists" "$W/prefs" "$W/cache/InstalledPlugins/Plugins/Spotty"
	song() { ffmpeg -v error -f lavfi -i "sine=d=2" -metadata artist="$2" -metadata title="$3" -metadata album="$4" "$W/music/$1.flac"; }
	song 1 "Portishead" "Roads" "Dummy"
	song 2 "I.O.S." "Hier Zijn" "4"
	song 3 "Die Ärzte" "Schrei nach Liebe" "Die Bestie"
	song 4 "Nirvana" "Lithium (Live)" "Live"
	song 5 "Somebody Else" "Angels" "Covers"
	song 6 "Massive Attack" "(Exchange)" "Mezzanine"
	song 7 "Prodigy" "Firestarter" "Fat"
	song 8 "Björk" "Crying" "Debut"
	song 9 "Tribute Band" "One (Live)" "Tribute"
	song 10 "U2" "One (Live)" "Live too"
	cat > "$W/cache/InstalledPlugins/Plugins/Spotty/install.xml" <<'X'
<?xml version='1.0' standalone='yes'?>
<extension><name>Spotty</name><module>Plugins::Spotty::Plugin</module><version>1</version><defaultState>enabled</defaultState>
<id>21cbb80e-67b8-44a8-a662-21c6c7ae5260</id><type>2</type>
<targetApplication><id>SqueezeCenter</id><minVersion>7.7</minVersion><maxVersion>*</maxVersion></targetApplication></extension>
X
	cat > "$W/cache/InstalledPlugins/Plugins/Spotty/Plugin.pm" <<'X'
package Plugins::Spotty::Plugin;
use strict;
use base qw(Slim::Plugin::Base);
use Slim::Utils::Timers;
sub getDisplayName { 'Spotty' }
sub playerMenu { }
sub getAPIHandler { return $_[1] ? bless {}, 'Plugins::Spotty::Plugin' : undef }
sub search {
	my ( $self, $cb, $args ) = @_;
	die "broken\n" if $args->{query} =~ /Broken/;
	return if $args->{query} =~ /Silence/;            # never answers
	my @all = ( [ 'Angels - Remastered', 'a1', 'Robbie Williams' ], [ 'Lithium - Remastered 2021', 'l1', 'Nirvana' ], [ 'Lithium - Live', 'l2', 'Nirvana' ],
		[ 'Hello', 'h1', 'Adele' ], [ 'Hello', 'h2', 'Lionel Richie' ], [ 'Déjà Vu (Karaoke)', 'd1', 'Beyoncé' ] );
	my @r = map { { name => $_->[0], uri => "spotify:track:$_->[1]", artists => [ { name => $_->[2] } ] } } @all;
	Slim::Utils::Timers::setTimer( undef, time() + 0.2, sub { $cb->( \@r ) } );
}
1;
X
	exec tools/test_server.sh "$PWD/tools/test_finds.sh" inside
fi
python3 - "$W" <<'EOF2'
import json, sys, threading, time, urllib.request
W = sys.argv[1]; bad = 0
def q(*c, t=30):
    b = json.dumps({"id": 1, "method": "slim.request", "params": ["", list(c)]}).encode()
    try: return json.load(urllib.request.urlopen("http://127.0.0.1:9000/jsonrpc.js", b, timeout=t)).get("result")
    except Exception as e: return "refused"
def check(name, ok, info=""):
    global bad; bad += not ok
    print(("ok   " if ok else "FAIL ") + name, "" if ok else info, flush=True)
def found(a, t): return q("cassette", "found", "artist:" + a, "title:" + t)
def file(r): return r.get("url", "").rsplit("/", 1)[-1] if isinstance(r, dict) else r
q("pref", "playlistdir", W + "/playlists"); q("pref", "mediadirs", [W + "/music"]); q("rescan")
for _ in range(60):
    time.sleep(.5)
    n, r = q("info", "total", "songs", "?"), q("rescan", "?")          # a busy PC: no answer now and then, ask again
    if "refused" not in (n, r) and n.get("_songs", 0) >= 10 and not r.get("_rescan"): break
check("library scanned", q("info", "total", "songs", "?").get("_songs") == 10, q("info", "total", "songs", "?"))
r = found("Robbie Williams", "Angels"); check("no player with Spotify: unknown", r == {"src": "unknown"}, r)
def listen():
    try: urllib.request.urlopen("http://127.0.0.1:9000/stream.mp3", timeout=100).read()
    except Exception: pass
threading.Thread(target=listen, daemon=True).start()
for _ in range(20):
    if q("players", 0, 9).get("count"): break
    time.sleep(.3)
r = found("Portishead", "Roads"); check("library", file(r) == "1.flac" and r["src"] == "library" and r["added"] == 1, r)
r = found("Portishead", "Roads"); check("a second time: not added again", r.get("added") == 0, r)
r = found("IOS", "Hier zijn"); check("I.O.S. = IOS", file(r) == "2.flac", r)
r = found("Die Arzte", "Schrei Nach Liebe (Remastered)"); check("accents, (Remastered)", file(r) == "3.flac" and "other" not in r, r)
r = found("Björk", "Crying"); check("artist with an accent, name comes back whole", file(r) == "8.flac" and r["by"] == "Björk", r)
r = found("The Prodigy", "Firestarter (Edit)"); check("The Prodigy (Edit)", file(r) == "7.flac", r)
r = found("Massive Attack", "(Exchange)"); check("title all in brackets", file(r) == "6.flac", r)
r = found("Robbie Williams", "Angels"); check("same title by somebody else: from Spotify", r.get("src") == "spotify" and r["url"] == "spotify://track:a1" and r["added"] == 1, r)
r = found("Robbie Williams", "Angels"); check("Spotify song not added again", r.get("added") == 0, r)
r = found("Nirvana", "Lithium"); check("live in the library, right one on Spotify", r.get("url") == "spotify://track:l1" and "other" not in r, r)
r = found("Nirvana", "Lithium (Live)"); check("live one heard: from the library", file(r) == "4.flac", r)
r = found("U2 & Mary J. Blige", "One"); check("only live anywhere: that, marked other", file(r) == "10.flac" and r.get("other") == 1, r)
r = found("Lionel Richie", "Hello"); check("right artist of two", r.get("url") == "spotify://track:h2", r)
r = found("Nobody", "Nothing at All"); check("nowhere: none", r == {"src": "none"}, r)
r = found("Broken", "Broken"); check("Spotify fails: unknown", r == {"src": "unknown"}, r)
t = time.time(); r = found("Silence", "Silence"); check("Spotify never answers: unknown after 20 s", r == {"src": "unknown"} and 18 < time.time() - t < 25, (r, time.time() - t))
check("without title: refused", q("cassette", "found", "artist:A") in ("refused", None, {}), q("cassette", "found", "artist:A"))
l = q("cassette", "finds", 0, 3); check("log: newest first, all of them", l["count"] == 17 and [x["title"] for x in l["finds_loop"]] == ["Silence", "Broken", "Nothing at All"], l)
l = q("cassette", "finds", 12, 9)["finds_loop"]; check("log: from 12 on, with url and accents", len(l) == 5 and "Die Arzte" == l[0]["artist"] and l[0]["by"] == "Die Ärzte", l)
check("log: accents as recognised", [x["artist"] for x in q("cassette", "finds", 0, 99)["finds_loop"]].count("Björk") == 1)
def heard(a, t): return q("cassette", "found", "artist:" + a, "title:" + t, "stream:1")
n = q("cassette", "finds", 0, 1)["count"]
r = heard("Roads", "PORTISHEAD"); check("station, wrong way round: library", file(r) == "1.flac" and r["by"] == "Portishead", r)
l = q("cassette", "finds", 0, 1); check("  logged the right way", l["count"] == n + 1 and (l["finds_loop"][0]["artist"], l["finds_loop"][0]["title"]) == ("PORTISHEAD", "Roads"), l)
r = heard("Hello", "ADELE"); check("station, wrong way round: Spotify", r.get("url") == "spotify://track:h1", r)
r = heard("Adele", "Hello"); check("station, right way", r.get("url") == "spotify://track:h1" and r["added"] == 0, r)
r = heard("JOE Nederland", "Your 80s station"); check("station's own words: none", r == {"src": "none"}, r)
check("  and not logged", q("cassette", "finds", 0, 1)["count"] == n + 3, n)
p = [x for x in q("playlists", 0, 99)["playlists_loop"] if x["playlist"] == "Radio finds"]
t = q("playlists", "tracks", 0, 99, "playlist_id:%s" % p[0]["id"], "tags:u").get("playlisttracks_loop", []) if len(p) == 1 else []
check("one playlist, 12 songs, titles", len(t) == 12 and "Angels - Remastered" in [x["title"] for x in t], (p, t))
sys.exit(bad > 0)
EOF2

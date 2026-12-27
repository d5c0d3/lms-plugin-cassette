#!/bin/sh
# Song beats in the plugin (Beats.pm): set, read, refuse bad values, librosa never over madmom, the user's fix kept,
# count, remove, a 75-minute set (10,685 beats), and the database file in the preferences folder.
#   tools/test_server.sh tools/test_beats.sh
set -eu
q() { { curl -s http://127.0.0.1:9000/jsonrpc.js -d "{\"id\":1,\"method\":\"slim.request\",\"params\":[\"\",$1]}" | cut -c1-300; echo; } || echo "(refused)"; }
U=file:///media/Audio/Music/test%20song.flac
echo "-- madmom, read back"
q "[\"cassette\",\"setbeats\",\"url:$U\",\"src:madmom\",\"beats:1270 480 500 490\",\"bar:2341\"]"
q "[\"cassette\",\"beats\",\"url:$U\"]"
echo "-- refused: bar of another length, letters in beats, unknown source"
q "[\"cassette\",\"setbeats\",\"url:$U\",\"src:madmom\",\"beats:1270 480 500\",\"bar:2341\"]"
q "[\"cassette\",\"setbeats\",\"url:$U\",\"src:madmom\",\"beats:1270 4x0\"]"
q "[\"cassette\",\"setbeats\",\"url:$U\",\"src:aubio\",\"beats:1270 480\"]"
echo "-- librosa does not replace madmom (kept), unless force"
q "[\"cassette\",\"setbeats\",\"url:$U\",\"src:librosa\",\"beats:1000 600 600\"]"
q "[\"cassette\",\"beats\",\"url:$U\"]"
echo "-- the user's fix, kept through a new push; none removes it; refused: bad fix"
q "[\"cassette\",\"setfix\",\"url:$U\",\"fix:half\"]"
q "[\"cassette\",\"setbeats\",\"url:$U\",\"src:madmom\",\"beats:1271 480 500 490\",\"bar:2341\"]"
q "[\"cassette\",\"beats\",\"url:$U\"]"
q "[\"cassette\",\"setfix\",\"url:$U\",\"fix:quarter\"]"
q "[\"cassette\",\"setfix\",\"url:$U\",\"fix:2of3+1!\"]"
q "[\"cassette\",\"beats\",\"url:$U\"]"
echo "-- strong lights on 2 and 4: stored; refused: ~ before the !"
q "[\"cassette\",\"setfix\",\"url:$U\",\"fix:half+1!~\"]"
q "[\"cassette\",\"beats\",\"url:$U\"]"
q "[\"cassette\",\"setfix\",\"url:$U\",\"fix:none~!\"]"
echo "-- song of an unknown player: empty"
q "[\"cassette\",\"song\",\"player:aa\"]"
echo "-- refused: a place too far, an unknown word"
q "[\"cassette\",\"setfix\",\"url:$U\",\"fix:3half+6\"]"
q "[\"cassette\",\"setfix\",\"url:$U\",\"fix:shift\"]"
q "[\"cassette\",\"setfix\",\"url:file:///nothing.flac\",\"fix:3\"]"
echo "-- librosa song, count"
q "[\"cassette\",\"setbeats\",\"url:file:///media/Audio/other.mp3\",\"src:librosa\",\"beats:80 710 710 620\"]"
q "[\"cassette\",\"beatcount\"]"
echo "-- a song without beats, a track id that is not in the library"
q "[\"cassette\",\"beats\",\"url:file:///none.flac\"]"
q "[\"cassette\",\"beats\",\"track_id:999999\"]"
echo "-- 75-minute set: 10,685 beats"
B=$(python3 -c "print(' '.join(['211']+['394']*10684))")
R=$(python3 -c "print('1234'*2671+'1')")
curl -s http://127.0.0.1:9000/jsonrpc.js -d "{\"id\":1,\"method\":\"slim.request\",\"params\":[\"\",[\"cassette\",\"setbeats\",\"url:file:///long.flac\",\"src:madmom\",\"beats:$B\",\"bar:$R\"]]}" | cut -c1-120; echo
curl -s http://127.0.0.1:9000/jsonrpc.js -d '{"id":1,"method":"slim.request","params":["",["cassette","beats","url:file:///long.flac"]]}' | python3 -c "import json,sys; r=json.load(sys.stdin)['result']; print('long: src', r['src'], 'beats', len(r['beats'].split()), 'bar', len(r['bar']))"
echo "-- remove"
q "[\"cassette\",\"setbeats\",\"url:$U\"]"
q "[\"cassette\",\"beats\",\"url:$U\"]"
q "[\"cassette\",\"beatcount\"]"
ls -la "$W"/prefs/cassette-beats.db* | awk '{print $5, $NF}'

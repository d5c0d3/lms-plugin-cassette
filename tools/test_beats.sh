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
cat > "$W/heard.py" <<'EOF'
# Heard songs: made-up levels of 60 s at 120 BPM, bass drum on every second beat, snare on the others, the sound 215 ms late
import json, math, time, urllib.request
def q(*c):
    b = json.dumps({"id": 1, "method": "slim.request", "params": ["", ["cassette"] + list(c)]}).encode()
    try: return json.load(urllib.request.urlopen("http://127.0.0.1:9000/jsonrpc.js", b, timeout=10)).get("result")
    except Exception: return "refused"
def check(name, ok, info=""): print(("ok   " if ok else "FAIL ") + name, info if not ok else "")
def levels(even=0, old=False, flat=False, secs=60):
    out = []
    for n in range(int(secs / .987)):
        loud = low = ""
        for k in range(21):
            t = (n * 987 + k * 47) / 1000 - .3 + -.215 + .43      # song time of this frame: Pico ms - zero - delay
            x = (t - .25) / .5; b = round(x); near = 0 <= (x - b) * .5 < .047
            loud += chr(48 + (30 if flat else 60 if near else 20)); low += chr(87 + ((20 if b % 2 == even else -20) if near else 0))
        out.append("%d %d %s" % (n * 987, n * 987 + 940, loud) + ("" if old else " " + low))
    return (" " if old else ",").join(out)
V = ["secs:%d" % 60, "zero:300", "delay:-215"]
def wait(u):
    for _ in range(100):
        if not q("beatcount")["waiting"]: break
        time.sleep(.1)
    return q("beats", "url:" + u)
S, O = "spotify:track:4uLU6hMCjMI75M1A2tKUQC", "spotify://track:4uLU6hMCjMI75M1A2tKUQC"
check("Spotify song: hear 1, also under its other address", q("beats", "url:" + S) == {"hear": 1} == q("beats", "url:" + O))
check("levels of a wrong form: refused", q("setlevels", "url:" + S, *V, "levels:0 950 AB CD,0 950 A\"") == "refused")
q("setlevels", "url:" + O, *V, "levels:" + levels(0))
r = wait(S); g = [int(x) for x in r.get("beats", "0").split()]; at = [sum(g[:k + 1]) for k in range(len(g))]
check("beats worked out, src heard, no hear", r.get("src") == "heard" and "hear" not in r, r)
check("120 BPM", len(g) > 100 and abs(sorted(g)[len(g) // 2] - 500) <= 10, g[:9])
late = [(a - 250 + 250) % 500 - 250 for a in at[3:-3]]           # a frame every 47 ms: seen up to that much late
check("at the right moments: 250 ms and on", min(late) >= -20 and max(late) <= 50 and -5 <= sum(late) / len(late) <= 35, (min(late), max(late), sum(late) / len(late)))
check("1 and 3 are the bass drum's", all((round((a - 250) / 500) % 2 == 0) == (d in "13") for a, d in zip(at, r["bar"])), (at[:4], r["bar"][:4]))
a0 = r["bar"]
q("setbeats", "url:" + S); q("setlevels", "url:" + S, *V, "levels:" + levels(1))
b0 = wait(S)["bar"]
check("bass drum one beat on: 1 and 3 one beat on", a0[:4] != b0[:4] and (int(a0[0]) - int(b0[0])) % 2 == 1, (a0[:8], b0[:8]))
q("setbeats", "url:" + S)
q("setlevels", "url:" + S, *V, "levels:" + levels(flat=True))
check("no beat in it: poor, no beats, no hear", wait(S) == {} and q("beatcount")["poor"] == 1, q("levels"))
q("setlevels", "url:" + S, "state:keep"); check("kept by hand: beats", wait(S).get("src") == "heard" and q("beatcount")["poor"] == 0)
q("setbeats", "url:" + S); q("setlevels", "url:" + S, *V, "levels:" + levels(secs=12)); check("only 12 s: poor", wait(S) == {})
q("setlevels", "url:" + S, "state:again"); check("again: hear", q("beats", "url:" + S) == {"hear": 1})
F = "file:///media/Audio/Music/new%20album/01.flac"
check("music file without beats: hear", q("beats", "url:" + F) == {"hear": 1})
q("setlevels", "url:" + F, *V, "levels:" + levels(0)); r = wait(F)
check("its beats worked out, with 1 and 3", r.get("src") == "heard" and "bar" in r and "hear" not in r, r)
q("setbeats", "url:" + F, "src:madmom", "beats:250 500 500", "bar:123"); check("a scan later replaces them", q("beats", "url:" + F).get("src") == "madmom")
check("radio and web streams: no hear", all(q("beats", "url:" + x) == {} for x in ("http://radio.example/live.mp3", "https://radio.example/a", "spotify:episode:4uLU6hMCjMI75M1A2tKUQC")))
check("heard does not replace librosa", q("setbeats", "url:file:///media/Audio/other.mp3", "src:heard", "beats:500 600 600") == {"kept": "librosa"})
check("nor madmom", (q("setbeats", "url:" + S, "src:madmom", "beats:1 500 500", "bar:123"), q("setlevels", "url:" + S, *V, "levels:" + levels()), wait(S))[2].get("src") == "madmom")
check("nothing left over", q("beatcount")["waiting"] == 0, q("levels"))
EOF
echo "-- heard songs"
python3 "$W/heard.py"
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

#!/bin/sh
# Page request -> plugin -> applet, inside tools/test_server.sh, with SqueezePlay as the player.
#   tools/test_server.sh tools/test_chain.sh [APPLET_REPO] [KEEP_SECONDS]
# SqueezePlay opens a small window (its SDL has no working windowless mode), without sound, with its own settings folder (work/squeezeplay).
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BOX=${1:-$ROOT/../BoomBox}
KEEP=${2:-0}
H="$ROOT/work/squeezeplay"; [ "${INSTANCE:-0}" = 0 ] || H="$H-$INSTANCE"
U="$H/.squeezeplay/userpath"
rm -rf "$H"
mkdir -p "$U/applets/Cassette/images" "$U/applets/Cassette/fonts" "$U/settings"
cp "$BOX"/applet/Cassette/*.lua "$BOX/applet/Cassette/strings.txt" "$U/applets/Cassette/"
# no Pico here: note the orders that reach the applet
sed -i 's#^local math, string.*#&\nlocal io = require("io")#' "$U/applets/Cassette/Counter.lua"
sed -i "s#^function set(n)#&\n\tlocal f = io.open(\"$H/counted\", \"a\"); f:write(n, \"\\\\n\"); f:close()#" "$U/applets/Cassette/Counter.lua"
sed -i 's#^local ipairs, math, string.*#&\nlocal io = require("io")#' "$U/applets/Cassette/Beats.lua"
sed -i "s#^function again(player)#&\n\tlocal f = io.open(\"$H/corrected\", \"a\"); f:write(player:getId(), \"\\\\n\"); f:close()#" "$U/applets/Cassette/Beats.lua"
sed -i "s#^function show(n)#&\n\tlocal f = io.open(\"$H/shown\", \"a\"); f:write(n, \"\\\\n\"); f:close()#" "$U/applets/Cassette/Lights.lua"
cp "$BOX"/art/tape/*.png "$U/applets/Cassette/images/"
cp "$BOX"/art/clock/dotclock_*.png "$BOX"/art/radio/green_*.png "$U/applets/Cassette/images/"
cp "$BOX"/art/fonts/*.ttf "$U/applets/Cassette/fonts/"
ID=02:00:00:00:00:01
echo 'settings = {setupDone=true,}' > "$U/settings/SetupWelcome.lua"
echo 'settings = {skin="WQVGAsmallSkin",}' > "$U/settings/SelectSkin.lua"
echo 'settings = {locale="EN",}' > "$U/settings/SetupLanguage.lua"
UUID=$(curl -s http://127.0.0.1:9000/jsonrpc.js -d '{"id":1,"method":"slim.request","params":["",["serverstatus",0,1]]}' \
	| python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["uuid"])')
SERVER="squeezeNetwork=false,serverUuid=\"$UUID\",serverName=\"test\",serverInit={ip=\"10.9.9.1\",},playerInit={name=\"Test box\",model=\"squeezeplay\",},"
echo "settings = {mac=\"$ID\",uuid=\"0123456789abcdef0123456789abcdef\",}" > "$U/settings/DesktopJive.lua"
echo "settings = {playerId=\"$ID\",currentPlayer=\"$ID\",$SERVER}" > "$U/settings/SlimDiscovery.lua"
echo "settings = {enableAudio=1,powerState=\"on\",volume=0,captureVolume=0,$SERVER}" > "$U/settings/Playback.lua"
echo 'settings = {poll={["10.9.9.1"]="10.9.9.1",},}' > "$U/settings/ChooseMusicSource.lua"
echo 'settings = {font="caveat",albumStyle="cover",blankAfterStop=300000,}' > "$U/settings/Cassette.lua"
rm -f /tmp/cassette_errors.log
( cd /opt/squeezeplay/bin && exec env HOME="$H" XAUTHORITY="${XAUTHORITY:-$HOME/.Xauthority}" LD_LIBRARY_PATH=/opt/squeezeplay/lib \
	SQUEEZEPLAY_NOEFFECTS=1 ./jive ) > "$H/jive.log" 2>&1 &
JIVE=$!
trap 'kill $JIVE 2>/dev/null || true' EXIT
q() { curl -s -m 5 http://127.0.0.1:9000/jsonrpc.js -d "{\"id\":1,\"method\":\"slim.request\",\"params\":$1}" || true; echo; }   # refused: no reply
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: $2, expected $3"; fails=$((fails+1)); fi; }
field() { q '["",["cassette","players"]]' | python3 -c "import json,sys; p=(json.load(sys.stdin)['result'].get('players_loop') or [{}])[0]; print(p.get('$1',''))"; }
local_() { sed -n "s/.*$1=\"\{0,1\}\([a-z0-9]*\).*/\1/p" "$U/settings/Cassette.lua"; }

n=0; while [ -z "$(field blankAfterStop)" ] && [ $n -lt 30 ]; do sleep 0.5; n=$((n+1)); done
sleep 1
P=$(field id)
if [ -z "$P" ]; then echo "FAIL  the applet did not report"; q '["",["serverstatus",0,9]]'; tail -30 "$H/jive.log"; exit 1; fi
echo "player $P after about $((n/2)) s"
check "Lyrion got the applet's own font" "$(field font)" caveat
check "Lyrion got the applet's own time" "$(field blankAfterStop)" 5
t0=$(date +%s%N)
q "[\"\",[\"cassette\",\"set\",\"player:$P\",\"name:font\",\"value:kalam\"]]" > /dev/null
n=0; while [ "$(local_ font)" != kalam ] && [ $n -lt 80 ]; do sleep 0.05; n=$((n+1)); done
check "font set from the page reaches the applet" "$(local_ font)" kalam
echo "      after $(( ($(date +%s%N) - t0) / 1000000 )) ms"
q "[\"\",[\"cassette\",\"set\",\"player:$P\",\"name:font\",\"value:nonsense\"]]" > /dev/null
q "[\"$P\",[\"playerpref\",\"plugin.cassette:font\",\"nonsense\"]]" > /dev/null
check "nonsense refused, both ways" "$(field font)" kalam
q "[\"$P\",[\"playerpref\",\"plugin.cassette:albumStyle\",\"thumb\"]]" > /dev/null
check "playerpref, as the applet's menu sends it" "$(field albumStyle)" thumb
q "[\"\",[\"cassette\",\"set\",\"player:$P\",\"name:lightsBright\",\"value:15\"]]" > /dev/null
q "[\"\",[\"cassette\",\"set\",\"player:$P\",\"name:lightsRound\",\"value:flow/one,bar/warm\"]]" > /dev/null
n=0; while ! grep -q 'lightsRound="flow/one,bar/warm"' "$U/settings/Cassette.lua" && [ $n -lt 80 ]; do sleep 0.05; n=$((n+1)); done
check "light settings reach the applet" "$(grep -c 'lightsBright="15"' "$U/settings/Cassette.lua")$(grep -c 'lightsRound="flow/one,bar/warm"' "$U/settings/Cassette.lua")" 11
for bad in lightsBright:26 lightsMove:101 lightsSpeed:lively lightsRound:sparkle/album/near/note/7 lightsRound:flow lightsRound:flow/one, lightsRound:mirror lightsRound:bar/album/near lightsRound:flash lightsRound:album-glow lightsRound:pulse/album/step lightsRound:pulse,pulse,pulse,pulse,pulse,pulse,pulse; do
	q "[\"\",[\"cassette\",\"set\",\"player:$P\",\"name:${bad%%:*}\",\"value:${bad#*:}\"]]" > /dev/null
done
check "bad light values refused" "$(field lightsBright) $(field lightsRound)" "15 flow/one,bar/warm"
q "[\"$P\",[\"cassette\",\"state\",\"fx:2\"]]" > /dev/null
check "running effect shown to the page" "$(field fx)" 2
q "[\"$P\",[\"cassette\",\"state\",\"fx:2\",\"lit:0\"]]" > /dev/null
q "[\"$P\",[\"cassette\",\"state\",\"fx:2\",\"lit:7\"]]" > /dev/null
check "rings dark, shown to the page" "$(field fx) $(field lit)" "2 0"
q "[\"$P\",[\"cassette\",\"state\",\"fx:2\",\"lit:1\"]]" > /dev/null
q "[\"$P\",[\"cassette\",\"state\",\"fx:2\",\"lit:1\",\"cover:255,2,0,0,9,255\",\"count:12 moving\",\"tempo:118\"]]" > /dev/null
check "cover colours, counter and tempo, shown to the page" "$(field cover) $(field count) $(field tempo)" "255,2,0,0,9,255 12 moving 118"
for bad in cover:256,2,0,0,9,255 cover:1,2,3,4,5 cover:1,2,3,4,5,6, cover:1,2,3,4,5,6,7 "count:1000" "count:12 x" tempo:0 tempo:999 tempo:12x; do
	q "[\"$P\",[\"cassette\",\"state\",\"fx:3\",\"$bad\"]]" > /dev/null
done
check "bad ones refused" "$(field fx) $(field cover) $(field count) $(field tempo)" "2 255,2,0,0,9,255 12 moving 118"
q "[\"\",[\"cassette\",\"count\",\"player:$P\",\"value:1000\"]]" > /dev/null
check "bad counter number not ordered" "$(q "[\"$P\",[\"cassette\",\"settings\"]]" | grep -c '"setcount"')" 0
q "[\"\",[\"cassette\",\"count\",\"player:$P\",\"value:007\"]]" > /dev/null
check "counter number ordered" "$(q "[\"$P\",[\"cassette\",\"settings\"]]" | grep -cE '"setcount":"[0-9]{13} 7"')" 1
q "[\"\",[\"cassette\",\"show\",\"player:$P\",\"entry:7\"]]" > /dev/null
check "bad entry not ordered" "$(q "[\"$P\",[\"cassette\",\"settings\"]]" | grep -c '"show"')" 0
q "[\"\",[\"cassette\",\"show\",\"player:$P\",\"entry:2\"]]" > /dev/null
check "order to show an effect" "$(q "[\"$P\",[\"cassette\",\"settings\"]]" | grep -cE '"show":"[0-9]{13} 2"')" 1
q "[\"\",[\"cassette\",\"set\",\"player:$P\",\"name:lightsBright\",\"value:10\"]]" > /dev/null
sleep 1
check "the counter number reaches the applet, once" "$(cat "$H/counted" 2>/dev/null)" 7
check "the order reaches the applet, once" "$(cat "$H/shown" 2>/dev/null)" 2
q "[\"\",[\"cassette\",\"set\",\"player:$P\",\"name:lightsRound\",\"value:bar/album,sparkle/album/near,flow/one,bar/meter\"]]" > /dev/null
U1=file:///tmp/cassette-test-song.flac
q "[\"\",[\"cassette\",\"setfix\",\"url:$U1\",\"fix:half\"]]" > /dev/null
q "[\"\",[\"cassette\",\"setbeats\",\"url:$U1\",\"src:madmom\",\"beats:500 400 400 400 400\",\"bar:12341\"]]" > /dev/null
check "a song without beats: nothing corrected" "$(q "[\"$P\",[\"cassette\",\"settings\"]]" | grep -c '"beatfix"')" 0
q "[\"\",[\"cassette\",\"setfix\",\"url:$U1\",\"fix:none+1\"]]" > /dev/null
sleep 1
q "[\"$P\",[\"playerpref\",\"plugin.cassette:font\",\"marker\"]]" > /dev/null
sleep 1
check "a corrected song reaches the applet, once" "$(cat "$H/corrected" 2>/dev/null)" "$P"
check "entry among the player settings" \
	"$(curl -s "http://127.0.0.1:9000/settings/player/basic.html?playerid=$P" | grep -c '"PLUGIN_CASSETTE_NAME"')" 1
check "its link to the page" "$(curl -s "http://127.0.0.1:9000/plugins/Cassette/settings/player.html?playerid=$P" | grep -c 'plugins/Cassette/index.html?id=')" 1
n=0; while [ $n -lt "$KEEP" ] && [ ! -e "$H/enough" ]; do sleep 1; n=$((n+1)); done      # "enough": the page test is done
kill $JIVE; wait $JIVE 2>/dev/null || true
n=0; while [ "$(field connected)" != 0 ] && [ $n -lt 20 ]; do sleep 0.5; n=$((n+1)); done
check "switched off: still listed, as off" "$(field connected)" 0
q "[\"\",[\"cassette\",\"set\",\"player:$P\",\"name:blankAfterStop\",\"value:0\"]]" > /dev/null
check "a change while off is kept" "$(field blankAfterStop)" 0
check "no applet errors" "$(cat /tmp/cassette_errors.log 2>/dev/null)" ""
[ $fails = 0 ] && echo "all ok" || { echo "$fails FAILED"; exit 1; }

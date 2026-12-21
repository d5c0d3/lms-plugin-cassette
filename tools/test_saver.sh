#!/bin/sh
# What is on the screen after a stop: the tape, then the player's "When stopped" screensaver (here a clock) or black.
#   tools/test_server.sh tools/test_saver.sh [APPLET_REPO]
# SqueezePlay (in its own settings folder, work/squeezeplay) with the applet and a small logger. About a minute.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BOX=${1:-$ROOT/../BoomBox}
H="$ROOT/work/squeezeplay"
U="$H/.squeezeplay/userpath"
"$ROOT/tools/test_chain.sh" "$BOX" > /dev/null || true      # only for the settings folder it makes
ID=02:00:00:00:00:02                                        # a player of which Lyrion has no settings yet
sed -i "s/02:00:00:00:00:01/$ID/g" "$U/settings/DesktopJive.lua" "$U/settings/SlimDiscovery.lua"
CLOCK=Clock:openDetailedClock
echo "settings = {timeout=2000,whenPlaying=\"Cassette:openScreensaver\",whenStopped=\"$CLOCK\",whenOff=\"false:false\",}" > "$U/settings/ScreenSavers.lua"
echo 'settings = {font="caveat",albumStyle="cover",blankAfterStop=4000,}' > "$U/settings/Cassette.lua"    # 4 s
echo 'settings = {skin="JogglerSkin_Custom",}' > "$U/settings/SelectSkin.lua"
OUT="$ROOT/work/saver.log"; CMD="$ROOT/work/saver.cmd"; : > "$OUT"; : > "$CMD"
mkdir -p "$U/applets/SaverLog"
cat > "$U/applets/SaverLog/SaverLogMeta.lua" <<LUA
local oo, AppletMeta = require("loop.simple"), require("jive.AppletMeta")
local io, tostring, loadstring = require("io"), tostring, loadstring
local Timer, Framework, appletManager = require("jive.ui.Timer"), require("jive.ui.Framework"), appletManager
local Keys = require("applets.Cassette.Keys")
module(...)
oo.class(_M, AppletMeta)
function jiveVersion(self) return 1, 1 end
function registerApplet(self) end
function configureApplet(self)
	local last, done
	Timer(100, function()
		local ss, tape = appletManager:getAppletInstance("ScreenSavers"), appletManager:getAppletInstance("Cassette")
		local f = io.open("$CMD"); local cmd = f:read("*l"); f:close()
		if cmd and cmd ~= done then
			done = cmd
			if cmd:find("touch") then ss:deactivateScreensaver() end
			local own = cmd:match("own (%S+)")
			if cmd:find("knob") then Keys.offTape = function() return cmd:find("away") ~= nil end end
			if own then ss:getSettings().whenStopped = own end
		end
		local player = appletManager:callService("getCurrentPlayer")
		local now = #ss.active == 0 and "menu" or not (tape and ss.active[#ss.active] == tape.window) and "Clock" or tape.blank and "black" or "Cassette"
		now = now .. " " .. tostring(player and player:getPlayMode())
		if now ~= last then
			last = now
			local f = io.open("$OUT", "a"); f:write(now, " ", Framework:getTicks(), "\n"); f:close()
		end
	end):start()
end
LUA
rm -f /tmp/cassette_errors.log
( cd /opt/squeezeplay/bin && exec env HOME="$H" XAUTHORITY="${XAUTHORITY:-$HOME/.Xauthority}" LD_LIBRARY_PATH=/opt/squeezeplay/lib \
	JL_SCREEN_WIDTH=480 JL_SCREEN_HEIGHT=320 SQUEEZEPLAY_NOEFFECTS=1 ./jive ) > "$H/jive.log" 2>&1 &
JIVE=$!
trap 'kill $JIVE 2>/dev/null || true' EXIT
python3 - "$ROOT/work" "$ID" "$OUT" "$CMD" <<'PY'
import json, sys, time, urllib.request, wave
work, me, out, cmd = sys.argv[1:]
fails = 0
for name, seconds in (("long", 60), ("short", 6)):
    with wave.open(f"{work}/{name}.wav", "wb") as w:
        w.setnchannels(2); w.setsampwidth(2); w.setframerate(44100); w.writeframes(bytes(44100 * 4 * seconds))

def q(*c, player=me):
    data = json.dumps({"id": 1, "method": "slim.request", "params": [player, list(c)]}).encode()
    return json.load(urllib.request.urlopen("http://127.0.0.1:9000/jsonrpc.js", data, 5)).get("result")

def screen():
    lines = open(out).read().splitlines()
    return lines[-1].split()[0] if lines else "nothing"

def check(name, want, seconds, hold=0):
    """want is on the screen within so many seconds, and stays for hold seconds"""
    global fails
    t0 = time.time()
    while screen() != want and time.time() - t0 < seconds:
        time.sleep(0.05)
    took, ok = time.time() - t0, screen() == want
    end = time.time() + hold
    while ok and time.time() < end:
        ok = screen() == want
        time.sleep(0.05)
    print("ok   " if ok else "FAIL ", name, f"({took:.1f} s)" if ok else f": {screen()}, expected {want}", flush=True)
    fails += not ok

n = 0
def do(what):
    global n
    n += 1
    open(cmd, "w").write(f"{n} {what}\n")

def play(name):
    q("playlist", "play", f"file://{work}/{name}.wav")

check("after the start, stopped: the tape", "Cassette", 25)
check("... then the clock", "Clock", 7, 1)
play("long")
check("play: the tape", "Cassette", 5, 5)
q("pause", "1")
check("pause: the tape stays", "Cassette", 1, 7)
do("knob away")
check("the knob away from TAPE in that pause: the clock", "Clock", 8, 1)
do("knob tape")
check("back on TAPE: the tape, also in pause", "Cassette", 3, 6)
do("knob away"); q("pause", "0"); time.sleep(1); q("pause", "1"); time.sleep(0.5)
check("away from TAPE while playing: the tape first", "Cassette", 1, 2)
check("... then the clock", "Clock", 5, 1)
do("knob tape"); q("pause", "0")
check("back on TAPE, playing on: the tape", "Cassette", 3)
time.sleep(1.5); q("stop"); time.sleep(0.5)
check("stop: the tape first", "Cassette", 1, 2)
check("... then the clock", "Clock", 5, 1)
do("touch")
check("a touch: the menu", "menu", 1)
check("... then the clock again", "Clock", 5)
play("short")
check("a song that runs out: the tape", "Cassette", 5, 6)
check("... then the clock", "Clock", 12, 2)
play("long")
check("play again: the tape", "Cassette", 5, 1)
do("own Cassette:openScreensaver")
q("stop")
check("the Cassette itself chosen: black", "black", 8, 1)
do("own false:false"); play("long")
check("play again: the tape", "Cassette", 5, 1)
q("stop")
check("nothing chosen: the menu", "menu", 8, 3)
play("long")
check("play again from there: the tape", "Cassette", 5, 1)
do("own Clock:openDetailedClock"); q("stop")
check("the clock chosen again", "Clock", 8)
q("cassette", "set", f"player:{me}", "name:blankAfterStop", "value:1", player="")
check("time made longer: back to the tape", "Cassette", 4, 2)
print("all ok" if not fails else f"{fails} FAILED")
sys.exit(bool(fails))
PY
R=0
[ ! -s /tmp/cassette_errors.log ] || { echo "FAIL  applet errors:"; cat /tmp/cassette_errors.log; R=1; }
grep -iE "applets/(Cassette|SaverLog).*(error|attempt)" "$H/jive.log" && R=1
exit $R

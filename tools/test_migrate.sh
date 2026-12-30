#!/bin/sh
# Settings from before 1.0.0b25 and 1.0.0b28: effects that are gone or have another name in the EJECT round, once.   tools/test_migrate.sh
cd "$(dirname "$0")/.."
SEED=$(mktemp); export SEED INSTANCE=3
trap 'rm -f "$SEED"' EXIT
cat > "$SEED" <<Y
---
_client:02:00:00:00:00:09:
  _version: 0
  applet: '6'
  font: kalam
  lightsRound: beat-flow/album/near,bar/meter,beat-sparkle/warm/light,layer-flow/rainbow/near
_client:02:00:00:00:00:0a:
  _version: 1
  applet: '12'
  font: marker
  lightsRound: flash,album-glow,flash/plain,pulse/plain,layer-sparkle/album/near/plain,pulse
_client:02:00:00:00:00:0b:
  _version: 1
  applet: '12'
  font: caveat
  lightsRound: album-rise
_version: 0
Y
GOT=$(tools/test_server.sh sh -c 'curl -s -m 20 -d "{\"id\":1,\"method\":\"slim.request\",\"params\":[\"\",[\"cassette\",\"players\",0,9]]}" http://127.0.0.1:9000/jsonrpc.js')
WANT='"lightsRound":"layer-flow/album/near,bar/meter,sparkle/album/light,layer-flow/rainbow/near"'
case "$GOT" in *"$WANT"*'"font":"kalam"'*|*'"font":"kalam"'*"$WANT"*) echo "ok    the old beat effects are layer effects now, the rest stays";; *) echo "FAIL  $GOT"; exit 1;; esac
for WANT in "pulse/rainbow/flash/step,pulse/rainbow/flash/step/plain,pulse/rainbow/swell/slow/plain,sparkle/album/near,pulse" bar/album; do
	case "$GOT" in *"\"lightsRound\":\"$WANT\""*) echo "ok    $WANT";; *) echo "FAIL  not $WANT: $GOT"; exit 1;; esac
done

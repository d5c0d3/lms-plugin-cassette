#!/bin/sh
# Settings from before 1.0.0b25: beat-flow, beat-sparkle and sparkle in the EJECT round become the layer effects, once.   tools/test_migrate.sh
cd "$(dirname "$0")/.."
SEED=$(mktemp); export SEED INSTANCE=3
trap 'rm -f "$SEED"' EXIT
cat > "$SEED" <<Y
---
_client:02:00:00:00:00:09:
  _version: 0
  applet: '6'
  font: kalam
  lightsRound: beat-flow/album/near,bar/meter,beat-sparkle/warm/light,layer-flow/rainbow/near,sparkle/lyrion/light
_version: 0
Y
GOT=$(tools/test_server.sh sh -c 'curl -s -m 20 -d "{\"id\":1,\"method\":\"slim.request\",\"params\":[\"\",[\"cassette\",\"players\",0,9]]}" http://127.0.0.1:9000/jsonrpc.js')
WANT='"lightsRound":"layer-flow/album/near,bar/meter,layer-sparkle/warm/light,layer-flow/rainbow/near,layer-sparkle/lyrion/light"'
case "$GOT" in *"$WANT"*'"font":"kalam"'*|*'"font":"kalam"'*"$WANT"*) echo "ok    the old beat effects and sparkle are layer effects now, the rest stays";; *) echo "FAIL  $GOT"; exit 1;; esac

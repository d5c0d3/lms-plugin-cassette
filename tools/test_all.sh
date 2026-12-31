#!/bin/sh
# The chain test and the page test, the page's four parts side by side, each with its own server and player.
#   tools/test_all.sh OUT_DIR [APPLET_REPO]    logs and pictures in OUT_DIR; about a minute; four SqueezePlay windows open
set -eu
cd "$(dirname "$0")/.."
OUT=${1:?usage: tools/test_all.sh OUT_DIR [APPLET_REPO]}
BOX=${2:-../BoomBox}
part() {
	export INSTANCE=$1
	H=work/squeezeplay; [ "$1" = 0 ] || H=$H-$1
	mkdir -p "$OUT/$2"
	rm -f "$H/enough"
	tools/test_server.sh tools/test_chain.sh "$BOX" 120 > "$OUT/$2/chain.log" 2>&1 & C=$!
	n=0; until grep -q "^player" "$OUT/$2/chain.log" || [ $n -gt 80 ]; do sleep 0.5; n=$((n+1)); done
	r=0
	python3 tools/test_page.py "$OUT/$2" "$2" > "$OUT/$2/page.log" 2>&1 || r=1
	touch "$H/enough"
	wait $C || r=1
	echo "$2: $(grep -h -c '^ok' "$OUT/$2/page.log" "$OUT/$2/chain.log" | tr '\n' ' ')ok (page, chain)"
	grep -h -v '^ok' "$OUT/$2/page.log" "$OUT/$2/chain.log" || true
	return $r
}
part 0 rest & A=$!
part 1 beat & B=$!
part 2 lights & L=$!
part 3 presets & P=$!
r=0; wait $A || r=1; wait $B || r=1; wait $L || r=1; wait $P || r=1
exit $r

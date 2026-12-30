#!/bin/sh
# A throwaway Lyrion with only this plugin (and Material Skin, if installed), from the installed Lyrion package.
#
# Runs in its own network namespace with its own settings and cache (work/test-server),
# so it meets neither the real server on this PC, nor its library, nor any player.
# The page is then at http://localhost:9010/plugins/Cassette/index.html
#
#   tools/test_server.sh [command]    stops when the command ends (default: runs until Ctrl-C).
# The command runs inside, with Lyrion at http://127.0.0.1:9000
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
INSTANCE=${INSTANCE:-0}      # 1, 2: another one beside it, at port 9011, 9012
W="$ROOT/work/test-server"; [ "$INSTANCE" = 0 ] || W="$W-$INSTANCE"
export INSTANCE
mkdir -p "$W/prefs" "$W/log" "$W/cache/InstalledPlugins/Plugins"
rm -f "$W/prefs/plugin/cassette.prefs" "$W/prefs/plugin/cassettespots.prefs" "$W"/prefs/cassette-beats.db*   # every run starts without settings
[ -z "${SEED:-}" ] || { mkdir -p "$W/prefs/plugin"; cp "$SEED" "$W/prefs/plugin/cassette.prefs"; }      # or with these (test_migrate.sh)
ln -sfn "$ROOT/Cassette" "$W/cache/InstalledPlugins/Plugins/Cassette"
MATERIAL=/var/lib/squeezeboxserver/cache/InstalledPlugins/Plugins/MaterialSkin
[ ! -d $MATERIAL ] || ln -sfn $MATERIAL "$W/cache/InstalledPlugins/Plugins/MaterialSkin"   # the menu entry
export W
[ $# -gt 0 ] || set -- sleep infinity
python3 "$ROOT/tools/relay.py" tcp $((9010 + INSTANCE)) unix "$W/http.sock" & RELAY=$!
trap 'kill $RELAY 2>/dev/null || true' EXIT INT TERM
unshare -Urn --kill-child --pid --fork sh -c '
	ip link set lo up
	# a network card that leads nowhere, so that players find the server by broadcast
	ip link add d0 type dummy && ip addr add 10.9.9.1/24 brd + dev d0 && ip link set d0 up && ip route add default dev d0
	python3 "$0/tools/relay.py" unix "$W/http.sock" tcp 9000 &
	# a normal user again: Lyrion does not want to run as root
	unshare -U --map-user=1000 --map-group=1000 /usr/sbin/squeezeboxserver --prefsdir "$W/prefs" \
		--logdir "$W/log" --cachedir "$W/cache" --charset utf8 >"$W/log/stdout.log" 2>&1 &
	LMS=$!
	n=0
	until curl -s -m 2 -o /dev/null http://127.0.0.1:9000/html/errors/404.html; do
		n=$((n+1))
		if [ $n -ge 60 ] || ! kill -0 $LMS 2>/dev/null; then
			echo "Lyrion did not start:" >&2; tail -20 "$W/log/stdout.log" >&2; exit 1
		fi
		sleep 0.5
	done
	"$@"' "$ROOT" "$@"

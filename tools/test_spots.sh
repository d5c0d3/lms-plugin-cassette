#!/bin/sh
# Cover spots in the plugin: set, read, refuse bad values, remove, middle, count.
#   tools/test_server.sh tools/test_spots.sh
set -eu
q() { { curl -s http://127.0.0.1:9000/jsonrpc.js -d "{\"id\":1,\"method\":\"slim.request\",\"params\":[\"\",$1]}"; echo; } || echo "(refused)"; }
q '["cassette","setspot","cover:31a38e63","place:1.25 -47 50"]'
q '["cassette","spot","cover:31a38e63"]'
q '["cassette","spot","cover:0000aaaa"]'
q '["cassette","setspot","cover:31a38e63","place:9 0 0"]'
q '["cassette","setspot","cover:bad id","place:1 0 0"]'
q '["cassette","spot","cover:31a38e63"]'
q '["cassette","setspot","cover:-12345","place:1 0 -60"]'
q '["cassette","spot","cover:-12345"]'
q '["cassette","setspot","cover:31a38e63"]'
q '["cassette","spot","cover:31a38e63"]'
# checked, middle best: stored, but no spot for the applet; counted as checked
q '["cassette","setspot","cover:31a38e63","place:middle"]'
q '["cassette","spot","cover:31a38e63"]'
q '["cassette","setspot","cover:31a38e63","place:center"]'
q '["cassette","spotcount"]'

#!/bin/sh
# Take the last build of v1-buildout over to master: same zip, repo.xml points at master.
#   tools/release.sh        commits locally, pushes nothing
set -eu
cd "$(git rev-parse --show-toplevel)"
[ -z "$(git status --porcelain)" ] || { echo "uncommitted changes" >&2; exit 1; }
git checkout -q master
trap 'git checkout -q v1-buildout' EXIT
git merge -q --no-ff --no-commit -X theirs v1-buildout
sed -i 's#/lms-plugin-cassette/v1-buildout/dist/#/lms-plugin-cassette/master/dist/#' repo.xml
V=$(sed -n 's/.*<plugin name="Cassette" version="\([^"]*\)".*/\1/p' repo.xml)
ZIP="dist/Cassette_$(echo "$V" | tr . _).zip"
[ "$(sha1sum "$ZIP" | cut -d' ' -f1)" = "$(sed -n 's/.*<sha>\(.*\)<.*/\1/p' repo.xml)" ] || { echo "$ZIP does not match repo.xml" >&2; git merge --abort; exit 1; }
git add repo.xml
git commit -qm "Release Cassette $V

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
git log --oneline -1

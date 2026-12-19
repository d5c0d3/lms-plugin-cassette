#!/bin/sh
# Build dist/Cassette_VERSION.zip from the current commit and point repo.xml at it.
#   tools/package.sh 1.0.0b1
# aN = test build, bN = beta, plain = release. No hyphen: Lyrion takes 1.0.0-b1 for 1.0.0.
# Runs on a vN-buildout branch only. Commits and pushes nothing.
set -eu
cd "$(git rev-parse --show-toplevel)"
V=${1:?usage: tools/package.sh VERSION}
echo "$V" | grep -Eqx '[0-9]+\.[0-9]+\.[0-9]+([ab][0-9]+)?' || { echo "odd version: $V" >&2; exit 1; }
BRANCH=$(git branch --show-current)
case "$BRANCH" in v*-buildout) ;; *) echo "only on a vN-buildout branch, this is $BRANCH" >&2; exit 1 ;; esac
[ -z "$(git status --porcelain Cassette LICENSE)" ] || { echo "Cassette/ has uncommitted changes" >&2; exit 1; }
ZIP="Cassette_$(echo "$V" | tr . _).zip"
[ ! -e "dist/$ZIP" ] || { echo "dist/$ZIP exists: take the next number" >&2; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
git archive HEAD Cassette LICENSE | tar -x -C "$T"
mv "$T/LICENSE" "$T/Cassette/"
sed -i "s#<version>.*</version>#<version>$V</version>#" "$T/Cassette/install.xml"
mkdir -p dist
(cd "$T" && zip -qr "$ZIP" Cassette)
cp "$T/$ZIP" dist/
cat > repo.xml <<XML
<?xml version="1.0"?>
<extensions>
	<details>
		<title lang="EN">d5c0d3 plug-in repository</title>
	</details>
	<plugins>
		<plugin name="Cassette" version="$V" minTarget="8.4" maxTarget="*">
			<title lang="EN">Cassette</title>
			<desc lang="EN">Settings for the Cassette applet, the cassette on the screen of a Jivelite player.</desc>
			<creator>d5c0d3</creator>
			<category>tools</category>
			<url>https://raw.githubusercontent.com/d5c0d3/lms-plugin-cassette/$BRANCH/dist/$ZIP</url>
			<link>https://github.com/d5c0d3/lms-plugin-cassette</link>
			<sha>$(sha1sum "dist/$ZIP" | cut -d' ' -f1)</sha>
		</plugin>
	</plugins>
</extensions>
XML
unzip -l "dist/$ZIP"

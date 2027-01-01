# Cassette: settings page for the Cassette applet

A plugin for [Lyrion Music Server](https://lyrion.org). The Cassette applet shows a cassette on the screen of a Jivelite player while music plays; this plugin adds a page to choose how it looks, made for a phone.

- **Albums:** label in the cover's colours, the whole cassette as the cover, or the cover between the reels
- **Playlists and mixes:** one of three handwriting fonts
- **Screen:** how long the cassette stays after a stop; then the screensaver chosen on the player under "When stopped" comes (a clock, for example), or black

- **Lights** (only with LED rings and their microcontroller, as in the author's boombox): which effects the EJECT key steps through, each with its own colours; brightness, movement and speed
- **Presets** (only with the boombox's keys): what CrO2 and NORMAL play; save the song or the queue, or choose an album, a playlist, a song or a radio station in Material Skin's own browsing

A choice takes effect at once, there is no Save button. English, German and Dutch.

**Status: beta.** The applet itself is not published yet, so the plugin is of no use to others for now.

## Where the page is

`http://YOUR-SERVER:9000/plugins/Cassette/index.html`, and among the player's settings, where other plugins have theirs (in Material Skin: ☰ → Player → Extra settings, Cassette in the drop-down at the top). It is shown only for players with the applet. In the phone's browser it can be added to the home screen. It lists every player whose applet has reported to the server; a player that is switched off takes the changes over when it comes back.

## How it works

The settings are player preferences, `plugin.cassette:NAME`. The applet subscribes to `cassette settings` and gets every change pushed. The requests are described at the top of [Plugin.pm](Cassette/Plugin.pm).

## Development

| Script | What it does |
| --- | --- |
| `tools/test_server.sh` | A throwaway Lyrion with only this plugin, in its own network namespace (Linux, needs the installed Lyrion package) |
| `tools/test_chain.sh` | Inside that server: page request, plugin, applet in SqueezePlay. Needs the applet's folder |
| `tools/test_page.py` | Taps on the page in headless Chromium |
| `tools/test_material.py` | The same settings in Material Skin, under Extra settings |
| `tools/test_saver.sh` | In `test_server.sh`: what SqueezePlay shows after a stop (cassette, then clock or black) |
| `tools/package.sh VERSION` | Builds `dist/Cassette_VERSION.zip` and `repo.xml` from the current commit, on a build branch |
| `tools/release.sh` | Takes the last build over to `master` |
| `html/loops/` | The moving rings, 4 s of every light effect for each speed and movement, made by the boombox project from the effect code |
| `tools/make_font_samples.py` | Draws the font samples of the page |

`master` holds released versions, `v1-buildout` the test builds. Use only one of the two addresses on a server: Lyrion takes the higher version of both.

## Licence

GPL 2, see [LICENSE](LICENSE). The page uses Jost (SIL Open Font License 1.1, see `html/Jost-OFL.txt`). The font samples are drawn with Permanent Marker (Apache License 2.0), Kalam and Caveat (SIL Open Font License 1.1).

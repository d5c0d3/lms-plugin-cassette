#!/usr/bin/env python3
"""The way to the page through Material Skin: player settings, Extra settings, Cassette in the drop-down, a tap.

It takes the Material that this PC's Lyrion has.
Needs the test server with a player: tools/test_server.sh tools/test_chain.sh ../BoomBox 25
Usage: test_material.py OUT_DIR
"""
import json
import pathlib
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request

import browser as tp

PORT = 9334
STORE = 'document.querySelector("#app").__vue__.$store.state'


def main():
    end = time.time() + 30
    while time.time() < end:
        try:
            if tp.player().get("connected"):
                break
        except (OSError, ValueError, KeyError):
            pass
        time.sleep(0.3)
    me = tp.player()["id"]
    tp.lyrion("pref", "wizardDone", "1")

    home = tempfile.mkdtemp(dir=pathlib.Path.home(), prefix="cassette-page-test-")
    chromium = subprocess.Popen(["chromium", "--headless=new", f"--remote-debugging-port={PORT}", f"--user-data-dir={home}",
                                 "--no-first-run", "about:blank"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(60):
            try:
                tabs = json.load(urllib.request.urlopen(f"http://127.0.0.1:{PORT}/json", timeout=2))
                break
            except OSError:
                time.sleep(0.25)
        t = tp.Tab(next(x["webSocketDebuggerUrl"] for x in tabs if x["type"] == "page"))
        t.send("Runtime.enable")
        t.send("Page.enable")
        for name, w, h in (("phone", 412, 900), ("desktop", 1280, 800)):
            t.send("Emulation.setDeviceMetricsOverride", width=w, height=h, deviceScaleFactor=1, mobile=False)
            t.send("Page.navigate", url=tp.BASE + "/material/")
            t.until(f'!!document.querySelector("#app")?.__vue__ && !!{STORE}.player', True, 10)
            time.sleep(1)
            t.js(f'bus.$emit("dlg.open", "playersettings", {STORE}.player); 0')
            find = '[...document.querySelectorAll("#player-settings button")].find(b => b.textContent.trim().endsWith("Extra settings"))'
            t.until(f"!!{find}", True, 5)
            own = 'document.querySelector("#cassette-button button")'
            tp.check(f"{name}: a button of its own", t.until(f"!!{own}", True, 5), True)
            t.js(own + ".scrollIntoView({block: 'center'}); 0")
            time.sleep(0.5)
            t.picture(f"material-{name}-button.png")
            row = '[...document.querySelectorAll("#player-settings .other-setting button")].map(b => b.innerText.replace(/^.*\\n/, "").trim())'
            print("     ", t.js(row + ".join(' | ')"))
            d = '(() => { for (let e = document.getElementById("player-settings"); e; e = e.parentElement) for (let v = e.__vue__; v; v = v.$parent) if (v.playerLink !== undefined || v.fetchPlugins) return v })()'
            names = row + ".join(' | ')"
            t.js(f"{d}.playerLink = 'http://10.9.9.9/'; 0")
            tp.check(f"{name}: above Configuration", t.until(names, "Sleep | Extra settings | Cassette | Configuration", 3), "Sleep | Extra settings | Cassette | Configuration")
            t.js(f"window.wasId = {d}.playerId; {d}.playerId = '00:00:00:00:00:99'; 0")
            tp.check(f"{name}: not for a player without the applet", t.until(names, "Sleep | Extra settings | Configuration", 3), "Sleep | Extra settings | Configuration")
            t.js(f"{d}.playerId = wasId; 0")
            tp.check(f"{name}: back again, once", t.until(names, "Sleep | Extra settings | Cassette | Configuration", 3), "Sleep | Extra settings | Cassette | Configuration")
            t.js(own + ".click(); 0")
            direct = '[...document.querySelectorAll("iframe")].find(f => f.contentDocument?.getElementById("settings"))'
            tp.check(f"{name}: it opens the page for this player", t.until(f"{direct}?.contentDocument.getElementById('name').textContent", "Test box", 6), "Test box")
            time.sleep(0.7)
            t.picture(f"material-{name}-direct.png")
            t.send("Page.navigate", url=tp.BASE + "/material/")
            t.until(f'!!document.querySelector("#app")?.__vue__ && !!{STORE}.player', True, 10)
            time.sleep(1)
            t.js(f'bus.$emit("dlg.open", "playersettings", {STORE}.player); 0')
            t.until(f"!!{find}", True, 5)
            t.js(f"{find}.click(); 0")
            outer = '[...document.querySelectorAll("iframe")].find(f => f.src.includes("settings/player/basic"))'
            choice = f'[...({outer}?.contentDocument?.querySelectorAll("select") || [])].find(s => [...s.options].some(o => o.text == "Cassette"))'
            tp.check(f"{name}: Cassette in the drop-down", t.until(f"!!{choice}", True, 8), True)
            time.sleep(0.7)
            t.js(f'(s => {{ s.value = [...s.options].find(o => o.text == "Cassette").value; s.dispatchEvent(new Event("change", {{bubbles: true}})) }})({choice}); 0')
            outer = '[...document.querySelectorAll("iframe")].find(f => f.contentDocument?.getElementById("cassettePage"))'
            t.until(f"!!{outer}", True, 5)
            frame = f'{outer}.contentDocument.getElementById("cassettePage")'
            page = f"{frame}?.contentDocument"
            tp.check(f"{name}: shows the settings", t.until(f'{page}?.getElementById("settings")?.hidden', False, 5), False)
            time.sleep(0.5)
            tp.check(f"{name}: whole page in view of its frame", t.js(
                f"(d => d.scrollHeight <= d.clientHeight && d.scrollWidth <= d.clientWidth)({page}.documentElement)"), True)
            tp.check(f"{name}: no save button", t.js(
                f'(e => !!e && e.offsetParent !== null)({outer}.contentDocument.getElementById("saveSettings"))'), False)
            t.picture(f"material-{name}-top.png")
            value = "1" if name == "phone" else "30"
            at = json.loads(t.js(
                f'(f => {{ const o = {outer}.getBoundingClientRect(); const e = {page}.querySelector("[data-name=blankAfterStop] [data-value=\'{value}\']"); e.scrollIntoView({{block: "center"}});'
                f' const b = e.getBoundingClientRect(); f = {frame}.getBoundingClientRect();'
                ' return JSON.stringify([o.x + f.x + b.x + b.width / 2, o.y + f.y + b.y + b.height / 2]) })()'))
            press(t, *at)
            end = time.time() + 3
            while tp.player()["blankAfterStop"] != value and time.time() < end:
                time.sleep(0.1)
            tp.check(f"{name}: a tap there reaches Lyrion", tp.player()["blankAfterStop"], value)
            t.picture(f"material-{name}-page.png")
        tp.check("no script errors", t.errors, [])
    finally:
        chromium.terminate()
        chromium.wait()
        for _ in range(10):                       # its helpers may still be writing
            shutil.rmtree(home, ignore_errors=True)
            if not pathlib.Path(home).exists():
                break
            time.sleep(0.3)
    print("all ok" if not tp.fails else f"{tp.fails} FAILED")
    return 1 if tp.fails else 0


def press(t, x, y):
    for kind in ("mousePressed", "mouseReleased"):
        t.send("Input.dispatchMouseEvent", type=kind, x=x, y=y, button="left", clickCount=1)


if __name__ == "__main__":
    sys.exit(main())

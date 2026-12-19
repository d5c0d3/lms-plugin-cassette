#!/usr/bin/env python3
"""The way to the page through Material Skin: player settings, the row "Cassette", a tap on the page.

The row shows the page by a way that Material does not document (pageQuery in Plugin.pm),
so run this after every update of Material. It takes the Material that this PC's Lyrion has.
Needs the test server with a player: tools/test_server.sh tools/test_chain.sh ../BoomBox 25
Usage: test_material.py OUT_DIR
"""
import json
import pathlib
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
    rows = [i for i in tp.lyrion("menu", "items", "0", "500", "direct:1", player=me)["item_loop"] if i.get("node") == "settingsPlayer"]
    tp.check("one row, for this player", [(r["text"], r["actions"]["go"]["player"]) for r in rows], [("Cassette", [me])])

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
            find = '[...document.querySelectorAll("#player-settings button")].find(b => b.textContent.trim() == "Cassette")'
            tp.check(f"{name}: row in the player settings", t.until(f"!!{find}", True, 5), True)
            t.js(f"{find}.scrollIntoView(); 0")
            time.sleep(0.5)
            t.picture(f"material-{name}-row.png")
            x, y = json.loads(t.js(f"(b => JSON.stringify([b.x + b.width / 2, b.y + b.height / 2]))({find}.getBoundingClientRect())"))
            press(t, x, y)
            frame = 'document.querySelector("#player-settings-plugin-list iframe")'
            page = f"{frame}?.contentDocument"
            tp.check(f"{name}: opens the page, with the player", t.until(f'{page}?.getElementById("name")?.textContent', "Test box", 5), "Test box")
            # exactly the window below the title bar, and nothing to scroll sideways
            tp.check(f"{name}: fills the window", t.js(
                f'(f => {{ const b = document.getElementById("psp-toolbar").getBoundingClientRect(); const d = {page}.documentElement;'
                ' return JSON.stringify([f.x, Math.abs(f.y - b.bottom) <= 1, f.width, f.bottom, d.scrollWidth <= d.clientWidth]) })'
                f"({frame}.getBoundingClientRect())"), json.dumps([0, True, w, h, True], separators=(",", ":")))
            value = "1" if name == "phone" else "30"
            at = json.loads(t.js(
                f'(f => {{ const e = {page}.querySelector("[data-name=blankAfterStop] [data-value=\'{value}\']"); e.scrollIntoView({{block: "center"}});'
                ' const b = e.getBoundingClientRect(); return JSON.stringify([f.x + b.x + b.width / 2, f.y + b.y + b.height / 2]) })'
                f"({frame}.getBoundingClientRect())"))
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
        subprocess.run(["rm", "-rf", home])
    print("all ok" if not tp.fails else f"{tp.fails} FAILED")
    return 1 if tp.fails else 0


def press(t, x, y):
    for kind in ("mousePressed", "mouseReleased"):
        t.send("Input.dispatchMouseEvent", type=kind, x=x, y=y, button="left", clickCount=1)


if __name__ == "__main__":
    sys.exit(main())

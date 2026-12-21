#!/usr/bin/env python3
"""Look at the player settings of a real Lyrion with Material Skin (reads only): is the Cassette button there?
Usage: look_nas.py OUT_DIR http://SERVER:9000 PLAYER_NAME"""
import json, pathlib, subprocess, sys, tempfile, time, urllib.request, shutil
import browser as tp
BASE, NAME, PORT = sys.argv[2], sys.argv[3], 9335
STORE = 'document.querySelector("#app").__vue__.$store.state'
home = tempfile.mkdtemp(dir=pathlib.Path.home(), prefix="cassette-page-test-")
c = subprocess.Popen(["chromium", "--headless=new", f"--remote-debugging-port={PORT}", f"--user-data-dir={home}", "--no-first-run", "about:blank"], stdout=-3, stderr=-3)
try:
    for _ in range(60):
        try:
            tabs = json.load(urllib.request.urlopen(f"http://127.0.0.1:{PORT}/json", timeout=2)); break
        except OSError:
            time.sleep(.25)
    t = tp.Tab(next(x["webSocketDebuggerUrl"] for x in tabs if x["type"] == "page"))
    for m in ("Runtime.enable", "Page.enable"): t.send(m)
    t.send("Emulation.setDeviceMetricsOverride", width=1280, height=900, deviceScaleFactor=1, mobile=False)
    t.send("Page.navigate", url=BASE + "/material/")
    print("app:", t.until(f'!!document.querySelector("#app")?.__vue__ && {STORE}.players?.length > 0', True, 12))
    time.sleep(1)
    p = f'{STORE}.players.find(p => p.name === {json.dumps(NAME)})'
    print("player:", t.js(f"JSON.stringify([{p}?.id, {STORE}.unlockAll])"), "| skin:", t.js("document.querySelectorAll('script[src*=assette]').length"))
    print("answer:", t.js('lmsCommand("", ["cassette","players"]).then(r => JSON.stringify(r.data.result.players_loop.map(p => p.id)))'))
    for args in (f"{p}", f"{p}, void 0, true", "void 0, 'alarms'"):
        t.js("[...document.querySelectorAll('#cassette-button')].forEach(b => b.remove()); 0")
        t.js(f'bus.$emit("dlg.open", "playersettings", {args}); 0')
        time.sleep(3)
        print(args[-14:], "->", t.js('[...document.querySelectorAll("#player-settings .other-setting")].map(r => (r.querySelector(".v-icon, .btn-icon, img, svg")?.textContent || "?") + ":" + r.innerText.replace(/\\n/g, " / ").slice(0, 50)).join(" | ")'))
        print("   playerId:", t.js('(() => { for (let e = document.getElementById("player-settings"); e; e = e.parentElement) for (let v = e.__vue__; v; v = v.$parent) if (v.playerId !== undefined && v.playerName !== undefined) return JSON.stringify([v.playerId, v.playerName, v.unlockAll]) })()'))
        t.picture("nas.png")
        t.js('bus.$emit("closeDialog", "playersettings"); 0'); time.sleep(1)
    print("errors:", t.errors)
finally:
    c.terminate(); c.wait(10)
    time.sleep(.5); shutil.rmtree(home, ignore_errors=True)

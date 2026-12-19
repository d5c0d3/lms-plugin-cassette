#!/usr/bin/env python3
"""The page in headless Chromium: taps, what the server then has, pictures.

Needs the test server with a player: tools/test_server.sh tools/test_chain.sh ../BoomBox 25
Usage: test_page.py OUT_DIR   (Chromium's DevTools over its own small WebSocket client, no packages)
"""
import base64
import json
import os
import pathlib
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request

BASE = "http://localhost:9010"
OUT = pathlib.Path(sys.argv[1])
OUT.mkdir(parents=True, exist_ok=True)
fails = 0


def check(name, got, want):
    global fails
    print("ok   " if got == want else "FAIL ", name, "" if got == want else f": {got!r}, expected {want!r}")
    fails += got != want


def lyrion(*cmd, player=""):
    data = json.dumps({"id": 1, "method": "slim.request", "params": [player, list(cmd)]}).encode()
    return json.load(urllib.request.urlopen(BASE + "/jsonrpc.js", data, 5))["result"]


def player():
    return (lyrion("cassette", "players").get("players_loop") or [{}])[0]


class Tab:
    def __init__(self, url):
        host, path = url[5:].split("/", 1)
        h, p = host.split(":")
        self.s = socket.create_connection((h, int(p)), 10)
        self.s.sendall((f"GET /{path} HTTP/1.1\r\nHost: {host}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                        f"Sec-WebSocket-Key: {base64.b64encode(os.urandom(16)).decode()}\r\n"
                        "Sec-WebSocket-Version: 13\r\n\r\n").encode())
        self.f = self.s.makefile("rb")
        while self.f.readline().strip():
            pass
        self.n = 0
        self.errors = []

    def send(self, method, **params):
        self.n += 1
        b = json.dumps({"id": self.n, "method": method, "params": params}).encode()
        size = bytes([0x80 | len(b)]) if len(b) < 126 else bytes([0xFE]) + len(b).to_bytes(2, "big")
        self.s.sendall(b"\x81" + size + b"\0\0\0\0" + b)
        while True:
            m = json.loads(self.read())
            if m.get("method") == "Runtime.exceptionThrown":
                self.errors.append(m["params"]["exceptionDetails"]["text"])
            if m.get("id") == self.n:
                return m.get("result", m)

    def read(self):
        data = b""
        while True:
            a, b = self.f.read(2)
            size = b & 127
            if size > 125:
                size = int.from_bytes(self.f.read(2 if size == 126 else 8), "big")
            data += self.f.read(size)
            if a & 0x80:
                return data

    def js(self, code):
        return self.send("Runtime.evaluate", expression=code, awaitPromise=True, returnByValue=True)["result"].get("value")

    def until(self, code, want=True, seconds=6):
        end = time.time() + seconds
        while (got := self.js(code)) != want and time.time() < end:
            time.sleep(0.1)
        return got

    def picture(self, name):
        shot = self.send("Page.captureScreenshot", captureBeyondViewport=True)
        (OUT / name).write_bytes(base64.b64decode(shot["data"]))


end = time.time() + 20
while time.time() < end:
    try:
        if player().get("blankAfterStop"):
            break
    except OSError:
        pass
    time.sleep(0.3)
time.sleep(3)      # the chain test changes settings first

home = tempfile.mkdtemp(dir=pathlib.Path.home(), prefix="cassette-page-test-")   # the snap sees only $HOME
chrome = subprocess.Popen(["chromium", "--headless=new", "--remote-debugging-port=9333", f"--user-data-dir={home}",
                           "--no-first-run", "about:blank"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
try:
    for _ in range(60):
        try:
            tabs = json.load(urllib.request.urlopen("http://127.0.0.1:9333/json", timeout=2))
            break
        except OSError:
            time.sleep(0.25)
    t = Tab(next(x["webSocketDebuggerUrl"] for x in tabs if x["type"] == "page"))
    t.send("Runtime.enable")
    t.send("Page.enable")
    t.send("Emulation.setDeviceMetricsOverride", width=412, height=900, deviceScaleFactor=2, mobile=True)
    on = "document.querySelector('[data-name=%s] [aria-checked=true]')?.dataset.value"
    tap = "document.querySelector('[data-name=%s] [data-value=\"%s\"]').click()"

    for theme in ("dark", "light"):
        t.send("Emulation.setEmulatedMedia", features=[{"name": "prefers-color-scheme", "value": theme}])
        t.send("Page.navigate", url=BASE + "/plugins/Cassette/index.html")
        t.until("document.querySelector('#settings')?.hidden === false")
        t.js("Promise.all([...document.images].map(i => i.decode().catch(() => 0))).then(() => 1)")
        t.picture(f"page-{theme}.png")
    for lang, want in (("DE", "Zurück zum Standard"), ("NL", "Terug naar standaard"), ("EN", "Back to standard")):
        lyrion("pref", "language", lang)
        t.send("Page.navigate", url=BASE + "/plugins/Cassette/index.html")
        t.until("document.querySelector('#settings')?.hidden === false")
        check(f"text in {lang}", t.js("document.querySelector('.std').textContent"), want)
        check(f"nothing wider than the phone in {lang}", t.js("document.documentElement.scrollWidth"), 412)
        t.js("Promise.all([...document.images].map(i => i.decode().catch(() => 0))).then(() => 1)")
        t.picture(f"page-{lang}.png")
    check("name of the player", t.js("$('name').textContent"), "Test box")
    check("shows what the server has", t.js(on % "font"), player()["font"])
    check("nothing wider than the phone", t.js("document.documentElement.scrollWidth"), 412)
    t.js(tap % ("font", "marker"))
    check("tap shows at once", t.js(on % "font"), "marker")
    time.sleep(0.7)
    check("... and is on the server", player()["font"], "marker")
    t.js(tap % ("blankAfterStop", "30") + ";" + tap % ("blankAfterStop", "1") + ";" + tap % ("blankAfterStop", "5"))
    time.sleep(1)
    check("three quick taps: the last one counts", (t.js(on % "blankAfterStop"), str(player()["blankAfterStop"])), ("5", "5"))
    check("no note", t.js("$('note').hidden"), True)
    t.js("document.querySelector('[data-std=blankAfterStop]').click()")
    time.sleep(0.7)
    check("back to standard", str(player()["blankAfterStop"]), "10")
    check("... then its button is gone", t.js("document.querySelector('[data-std=blankAfterStop]').hidden"), True)
    lyrion("cassette", "set", "player:" + player()["id"], "name:font", "value:kalam")
    check("a change made elsewhere shows within 6 s", t.until(on % "font", "kalam", 7), "kalam")
    t.js("window.fetch = () => Promise.reject(new Error('gone'))")
    t.js(tap % ("font", "caveat"))
    t.until("!$('note').hidden")
    check("server gone: a note", t.js("!$('noserver').hidden || !$('notsaved').hidden"), True)
    t.send("Page.navigate", url=BASE + "/plugins/Cassette/settings/player.html?playerid=" + player()["id"])
    t.until("document.readyState", "complete")
    check("entry in the player settings", t.js("document.querySelector('a[href*=\"Cassette/index\"]')?.target"), "_blank")
    got = json.loads(lyrion("material-skin", "plugin-actions").get("actions", "{}"))
    check("entry in Material's menu", [a["iframe"] for a in got.get("settings", [])], ["/plugins/Cassette/index.html"])
    check("no script errors", t.errors, [])
finally:
    chrome.terminate()
    chrome.wait()
    subprocess.run(["rm", "-rf", home])
print("all ok" if not fails else f"{fails} FAILED")
sys.exit(bool(fails))

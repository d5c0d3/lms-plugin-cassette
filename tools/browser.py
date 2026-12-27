"""Shared by test_page.py and test_material.py: Lyrion requests, checks, and Chromium over its DevTools (own small WebSocket client, no packages)."""
import base64
import json
import os
import pathlib
import socket
import sys
import time
import urllib.request

INSTANCE = int(os.environ.get("INSTANCE") or 0)      # a second test server beside the first
BASE = f"http://localhost:{9010 + INSTANCE}"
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

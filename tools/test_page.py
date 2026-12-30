#!/usr/bin/env python3
"""The page in headless Chromium: taps, what the server then has, pictures.

Needs the test server with a player: tools/test_server.sh tools/test_chain.sh ../BoomBox 25
Usage: test_page.py OUT_DIR [lights | rest | beat]    only that part (default: all). Side by side: tools/test_all.sh
"""
import json
import pathlib
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request
import wave

import browser
from browser import BASE, INSTANCE, Tab, check, lyrion, player

PART = (sys.argv[2:] or ["all"])[0]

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
chrome = subprocess.Popen(["chromium", "--headless=new", f"--remote-debugging-port={9333 + INSTANCE}", f"--user-data-dir={home}",
                           "--no-first-run", "about:blank"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
try:
    for _ in range(200):               # 50 s: the first start after a while is slow, three at a time
        try:
            tabs = json.load(urllib.request.urlopen(f"http://127.0.0.1:{9333 + INSTANCE}/json", timeout=2))
            break
        except OSError:
            time.sleep(0.25)
    t = Tab(next(x["webSocketDebuggerUrl"] for x in tabs if x["type"] == "page"))
    t.send("Runtime.enable")
    t.send("Page.enable")
    t.send("Emulation.setDeviceMetricsOverride", width=412, height=900, deviceScaleFactor=2, mobile=True)
    on = "document.querySelector('[data-name=%s] [aria-checked=true]')?.dataset.value"
    tap = "document.querySelector('[data-name=%s] [data-value=\"%s\"]').click()"

    me = player()["id"]
    vis = "[...document.querySelectorAll('[role=tabpanel]')].filter(x => !x.hidden).map(x => x.id).join()"

    def finger(kind, x=None, y=None):
        t.send("Input.dispatchTouchEvent", type="touch" + kind, touchPoints=[] if x is None else [{"x": x, "y": y}])

    if PART in ("all", "lights"):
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
            cramped = "[...document.querySelectorAll('button')].filter(b => b.offsetParent && b.scrollWidth > b.clientWidth + 1).map(b => b.innerText).join()"
            for w in (360, 412):
                t.send("Emulation.setDeviceMetricsOverride", width=w, height=900, deviceScaleFactor=2, mobile=True)
                t.js("openTab('lights'); $('picker').hidden = false")
                check(f"no text cut off at {w} px, lights in {lang}", (t.js(cramped), t.js("document.documentElement.scrollWidth")), ("", w))
                t.js("openTab('beat'); for (const id of ['meter', 'h51', 'h52', 'h53', 'strong', 'strongSays', 'tap', 'unfix', 'beatMore']) $(id).hidden = false; $('beatFacts').querySelectorAll('dd').forEach(d => { d.textContent = BEAT.dropped })")
                check(f"no text cut off at {w} px, beat in {lang}", (t.js(cramped), t.js("document.documentElement.scrollWidth")), ("", w))
                t.js("openTab('cassette')")
                check(f"no text cut off at {w} px, cassette in {lang}", (t.js(cramped), t.js("document.documentElement.scrollWidth")), ("", w))
            t.js("$('picker').hidden = true")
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
        vis = "[...document.querySelectorAll('[role=tabpanel]')].filter(x => !x.hidden).map(x => x.id).join()"
        check("the cassette first", t.js(vis), "cassette")
        check("no switch for moving lights there", t.js("$('moving').offsetHeight"), 0)
        t.js("$('tab-lights').click()")
        check("tab: lights", t.js(vis), "lights")
        own = "[...document.querySelectorAll('[data-own]')].filter(x => !x.hidden).map(x => x.dataset.own).join()"
        row = "document.querySelectorAll('#effects li')[%d].querySelector('.%s')"
        here = "[...document.querySelectorAll('#effects .fx')].findIndex(b => b.getAttribute('aria-pressed') === 'true')"
        STD = "bar/album,sparkle/album/near,flow/one,bar/meter"

        def answers(n):                       # no Pico here: say for it which entry runs
            lyrion("cassette", "state", f"fx:{n}", player=player()["id"])

        check("the entries", t.js("[...document.querySelectorAll('#effects .fx span')].map(x => x.innerText.replace('\\n', ' ')).join()"),
              "Bar Cover,Sparkles Cover,Flow Beats 1 and 3,Bar Meter")
        for i, name, want in ((0, "Bar", "bar,fromCover"), (1, "Sparkles", "sparkle,fromCover,covers,length,glow"), (2, "Flow", "flow")):
            t.js(row % (i, "fx") + ".click()")
            time.sleep(0.6)
            check(f"{name} stays while the player has not answered", t.js(here), i)
            answers(i + 1)
            check(f"settings of {name}", (t.js("$('ownName').textContent"), t.js(own)), (name, want))
        t.js("$('add').click()")
        check("choice of effects", t.js("[...document.querySelectorAll('#picker button')].filter(b => b.offsetParent).length"), 5)
        check("every effect and entry has its ring", t.js("(paint(true), [...document.querySelectorAll('canvas')].filter(x => loops[x.dataset.ring]?.length === FRAMES * 75 && (!x.offsetParent || x.getContext('2d').getImageData(0, 0, x.width, x.height).data.some(v => v))).length)"), 2 + 4 + 5 + 6 + 3 + 2)     # the five of the combined effects: once one is selected
        check("its box is well apart from the added ones", t.js("$('picker').getBoundingClientRect().top - $('effects').getBoundingClientRect().bottom > 60"), True)
        check("each says what it does", t.js("[...document.querySelectorAll('#picker small')].filter(s => s.innerText.length > 20).length"), 5)
        check("so do the added ones, for a mouse", t.js("[...document.querySelectorAll('.fx')].every(b => b.title.length > 20)"), True)
        check("and the selected one, above its settings", t.js("$('about').innerText"), "Colours run round the ring at the tempo of the music.")
        t.picture("lights-add.png")
        t.js("document.querySelector('[data-add=bar]').click()")
        time.sleep(0.8)
        answers(5)
        check("added at the end, selected", (player()["lightsRound"], t.js(here)), (STD + ",bar/album", 4))
        t.js("document.querySelector('[data-opt=bar] [data-value=warm]').click()")
        time.sleep(0.6)
        check("its own colours, the other bars keep theirs", player()["lightsRound"], STD + ",bar/warm")
        t.picture("lights-bar.png")
        long = "document.querySelector('[data-opt=length] [aria-checked=true]').dataset.value"
        t.js("document.querySelectorAll('#effects .fx')[1].click()")
        time.sleep(0.6)
        check("sparkle: one length is the standard", t.js(long), "fixed")
        t.js("document.querySelector('[data-opt=length] [data-value=note]').click()")
        time.sleep(0.6)
        check("as long as the note", (player()["lightsRound"], t.js(long)), (STD.replace("sparkle/album/near", "sparkle/album/near/note") + ",bar/warm", "note"))
        check("sparkle's ring is still found", t.js("document.querySelector('.woofer canvas').dataset.ring in loops"), True)
        t.js("document.querySelector('[data-opt=length]').scrollIntoView()")
        t.picture("lights-length.png")
        pull = "(i => { i.value = %s; i.dispatchEvent(new Event('input', { bubbles: true })); })(document.querySelector('%s input'))"
        says = "[document.querySelector('[data-own=glow] output').innerText, $('glowSays').innerText, $('glowStd').hidden].join('|')"
        check("glow: normal is the standard", t.js(says), "Normal|Sparks glow while their note sounds, for 2.9 s at most.|true")
        t.js(pull % (75, "#glow"))
        time.sleep(0.6)
        check("glow pulled", (player()["lightsRound"], t.js(says)), (STD.replace("sparkle/album/near", "sparkle/album/near/note/75") + ",bar/warm", "Normal \u2013 Long|Sparks glow while their note sounds, for 3.6 s at most.|false"))
        t.picture("lights-glow.png")
        t.js("document.querySelector('[data-opt=length] [data-value=fixed]').click()")
        time.sleep(0.6)
        check("the glow stays with the other length", player()["lightsRound"], STD.replace("sparkle/album/near", "sparkle/album/near/fixed/75") + ",bar/warm")
        t.js("document.querySelector('#glow [data-value=\"0\"]').click()")
        time.sleep(0.6)
        check("a tap on a name", (player()["lightsRound"], t.js(says)), (STD.replace("sparkle/album/near", "sparkle/album/near/fixed/0") + ",bar/warm", "Short|A bright spark is dark after 0.3 s.|false"))
        t.js("$('glowStd').click()")
        time.sleep(0.6)
        check("back: not written", player()["lightsRound"], STD + ",bar/warm")
        t.js("$('add').click(); document.querySelector('[data-add=layer-flow]').click()")
        time.sleep(0.8)
        answers(6)
        check("six at most", t.js("!$('add') && $('picker').hidden"), True)
        check("settings of a layer effect", t.js(own), "combined,fromCover,covers,beat,arcs")
        check("its colours have their rings", t.js("[...document.querySelectorAll('[data-opt=combined] canvas')].map(c => c.dataset.ring in loops && c.dataset.ring).join()"),
              "layer-flow/album,layer-flow/album,layer-flow/rainbow,layer-flow/warm,layer-flow/evening")
        t.js("document.querySelector('[data-opt=combined] [data-value=lyrion]').click()")
        time.sleep(0.6)
        check("Lyrion green instead of the cover", (player()["lightsRound"], t.js(own)), (STD + ",bar/warm,layer-flow/lyrion/near", "combined,beat,arcs"))
        check("the front panel shows it", t.js("[$('plays').innerText.split('\\n').pop(), document.querySelector('.woofer canvas').dataset.ring in loops].join()"), "Lyrion,true")
        t.picture("lights-lyrion.png")
        t.js("document.querySelector('[data-opt=combined] [data-value=rainbow]').click()")
        check("not from the cover: nothing about covers", t.js(own), "combined,beat,arcs")
        strong = "document.querySelector('[data-opt=beat] [aria-checked=true]').dataset.value"
        check("the beat stands out: on is the standard, also when the entry does not say it", t.js(strong), "beat")
        t.js("document.querySelector('[data-opt=beat] [data-value=plain]').click()")
        time.sleep(0.6)
        check("off", (player()["lightsRound"], t.js(strong)), (STD + ",bar/warm,layer-flow/rainbow/near/plain", "plain"))
        check("its ring is still found", t.js("document.querySelector('.woofer canvas').dataset.ring in loops"), True)
        t.picture("lights-strong.png")
        arcs = "document.querySelector('[data-opt=arcs] [aria-checked=true]').dataset.value"
        check("one arc is the standard", t.js(arcs), "one")
        t.js("document.querySelector('[data-opt=arcs] [data-value=two]').click()")
        time.sleep(0.6)
        check("two arcs", (player()["lightsRound"], t.js(arcs), t.js(strong)), (STD + ",bar/warm,layer-flow/rainbow/near/plain/two", "two", "plain"))
        check("with their own ring", t.js("(r => r in loops && r)(document.querySelector('.woofer canvas').dataset.ring)"), "layer-flow/rainbow/two")
        t.js("document.querySelector('[data-opt=beat] [data-value=beat]').click()")
        time.sleep(0.6)
        check("two arcs, the beat stands out", player()["lightsRound"], STD + ",bar/warm,layer-flow/rainbow/near/beat/two")
        t.js("document.querySelector('[data-opt=arcs]').scrollIntoView()")
        t.picture("lights-arcs.png")
        t.js("document.querySelector('[data-opt=arcs] [data-value=one]').click()")
        time.sleep(0.6)
        check("both back: not written", (player()["lightsRound"], t.js(arcs)), (STD + ",bar/warm,layer-flow/rainbow/near", "one"))
        time.sleep(0.6)
        check("nothing wider than the phone: six entries", t.js("document.documentElement.scrollWidth"), 412)
        t.picture("lights-six.png")
        time.sleep(0.6)


        t.send("Emulation.setTouchEmulationEnabled", enabled=True)

        def drag(a, b, hold=0.5):             # a finger holds tile a and takes it to tile b
            t.js("scrollTo(0, 0)")
            (x0, y0), (x1, y1) = [json.loads(t.js("JSON.stringify((r => [r.x + r.width / 2, r.y + r.height / 2])(%s.getBoundingClientRect()))" % (row % (i, "fx")))) for i in (a, b)]
            finger("Start", x0, y0)
            time.sleep(hold)
            for k in range(1, 9):
                finger("Move", x0 + (x1 - x0) * k / 8, y0 + (y1 - y0) * k / 8)
                if k == 5 and b > a and hold:
                    t.picture("lights-drag.png")
            finger("End")
            time.sleep(0.8)

        was = player()["lightsRound"]
        drag(3, 0, 0)
        check("a quick swipe over the tiles scrolls, the order stays", (player()["lightsRound"], t.js("scrollY > 20")), (was, True))
        drag(0, 3)
        check("held and dragged to the next row", player()["lightsRound"], "sparkle/album/near,flow/one,bar/meter,bar/album,bar/warm,layer-flow/rainbow/near")
        check("the page did not scroll with it", t.js("scrollY"), 0)
        drag(5, 0)
        check("dragged to the front, still the running one", (player()["lightsRound"], t.js(here)),
              ("layer-flow/rainbow/near,sparkle/album/near,flow/one,bar/meter,bar/album,bar/warm", 0))
        answers(1)
        key = "document.activeElement.dispatchEvent(new KeyboardEvent('keydown', { key: '%s', bubbles: true }))"
        t.js(row % (0, "fx") + ".focus(); " + key % "ArrowRight")
        time.sleep(0.6)
        check("arrow key: one place on", (player()["lightsRound"][:35], t.js(here)), ("sparkle/album/near,layer-flow/rainb", 1))
        answers(2)
        t.js(key % "ArrowLeft")
        time.sleep(0.6)
        check("and back, the focus went along", (player()["lightsRound"][:35], t.js(here)), ("layer-flow/rainbow/near,sparkle/alb", 0))
        answers(1)
        t.js(row % (1, "fx") + ".click()")
        time.sleep(0.6)
        answers(2)
        t.js("$('out').click()")
        time.sleep(0.6)
        check("removed", (player()["lightsRound"], t.js(here)), ("layer-flow/rainbow/near,flow/one,bar/meter,bar/album,bar/warm", 1))
        t.js("$('add').click(); document.querySelector('[data-add=pulse]').click()")
        time.sleep(0.8)
        answers(6)
        chosen = "['hues', 'shape', 'change', 'beat'].map(o => document.querySelector(`[data-opt=${o}] [aria-checked=true]`).dataset.value).join()"
        found = "[...document.querySelectorAll('#effects canvas, [data-own]:not([hidden]) canvas')].every(c => c.dataset.ring in loops)"
        check("pulse: its settings, the standard", (t.until(own, "hues,shape,change,beat"), t.js(chosen), player()["lightsRound"][-6:]), ("hues,shape,change,beat", "rainbow,swell,slow,beat", ",pulse"))
        for opt, value, want in (("shape", "flash", "pulse/rainbow/flash"), ("change", "step", "pulse/rainbow/flash/step"), ("beat", "plain", "pulse/rainbow/flash/step/plain"),
                                 ("hues", "album", "pulse/album/flash/step/plain"), ("beat", "beat", "pulse/album/flash/step")):
            t.js(f"document.querySelector('[data-opt={opt}] [data-value={value}]').click()")
            time.sleep(0.6)
            check(f"pulse, {opt} {value}", (player()["lightsRound"].split(",")[-1], t.js(found)), (want, True))
        check("the cover's colours: a word about them, nothing about single-coloured ones", t.js(own), "hues,fromCover,shape,change,beat")
        check("its rings show each choice", t.js("[...document.querySelectorAll('[data-opt=shape] canvas, [data-opt=change] canvas')].map(c => c.dataset.ring).join()"),
              "pulse/album/swell/step,pulse/album/flash/step,pulse/album/flash/slow,pulse/album/flash/step")
        check("its tile", t.js("[...document.querySelectorAll('#effects .fx span')].pop().innerText"), "Pulse\nCover")
        t.js("document.querySelector('[data-opt=hues]').scrollIntoView()")
        t.picture("lights-pulse.png")
        for opt, value in (("change", "slow"), ("shape", "swell"), ("hues", "rainbow")):
            t.js(f"document.querySelector('[data-opt={opt}] [data-value={value}]').click()")
            time.sleep(0.6)
        check("all back: not written", player()["lightsRound"][-6:], ",pulse")
        t.js("$('out').click()")
        time.sleep(0.6)
        t.js(row % (1, "fx") + ".click()")
        time.sleep(0.6)
        answers(2)
        check("the woofers show the running effect", t.js("[...document.querySelectorAll('.woofer canvas')].map(c => c.dataset.ring).join()"), "flow/one,flow/one")
        t.js("window.f0 = document.querySelector('.woofer canvas').toDataURL()")
        time.sleep(0.4)
        check("the rings move", t.js("f0 !== document.querySelector('.woofer canvas').toDataURL()"), True)
        same = "(f0 = document.querySelector('%s').toDataURL(), new Promise(ok => setTimeout(() => ok(f0 === document.querySelector('%s').toDataURL()), 500)))"
        tile, front = same % ("#effects canvas", "#effects canvas"), same % (".woofer canvas", ".woofer canvas")
        t.js("$('moving').click()")
        check("switched off: the tiles stand still", (t.js(tile), t.js("$('moving').getAttribute('aria-checked')")), (True, "false"))
        check("... the front of the box goes on", t.js(front), False)
        t.picture("still.png")
        t.send("Page.navigate", url=BASE + "/plugins/Cassette/index.html")
        t.until("document.querySelector('#settings')?.hidden === false")
        t.until("Object.keys(loops).length > 0")
        time.sleep(0.2)
        check("still after opening the page again", (t.js(tile), t.js("$('moving').getAttribute('aria-checked')")), (True, "false"))
        lyrion("cassette", "state", "fx:2", "lit:0", player=player()["id"])
        check("rings dark on the box: the front too, within 3 s", t.until("$('box').classList.contains('off') && $('plays').innerText.includes('Off')", True, 3), True)
        check("... and stands still", t.js(front), True)
        t.picture("dark.png")
        lyrion("cassette", "state", "fx:4", "lit:1", player=player()["id"])
        check("lit again, with the effect EJECT chose", t.until("!$('box').classList.contains('off') && document.querySelector('.woofer canvas').dataset.ring", "bar/album", 3), "bar/album")
        answers(2)
        t.js("$('moving').click()")
        check("and on again", t.js(tile), False)
        t.send("Page.navigate", url=BASE + "/plugins/Cassette/index.html")
        t.until("document.querySelector('#settings')?.hidden === false")
        check("opens with the last tab", t.js(vis), "lights")
        t.js(tap % ("lightsBright", "20") + ";" + tap % ("lightsMove", "lively") + ";" + tap % ("lightsSpeed", "quick"))
        time.sleep(1)
        p = player()
        check("the rings are asked for by version, not from an older one in the browser", t.js("[...document.querySelectorAll('[id^=loops-]')].every(s => /[.]js[?]v=[0-9]+[.][0-9]+[.]./.test(s.src))"), True)
        check("the rings take the new speed and movement", t.until("loops === LOOPS['quick-lively'] && Object.keys(loops).length", 33), 33)
        check("settings for all effects", [str(p[k]) for k in ("lightsBright", "lightsMove", "lightsSpeed")], ["20", "lively", "quick"])
        t.js(";".join(pull % q for q in ((13, "[data-name=lightsBright]"), (30, "[data-name=lightsMove]"), (65, "[data-name=lightsSpeed]"))))
        time.sleep(1)
        p = player()
        check("in between", [str(p[k]) for k in ("lightsBright", "lightsMove", "lightsSpeed")], ["13", "30", "65"])
        check("... with its text, and the pictures of the nearest name", (t.js("[...document.querySelectorAll('.lights output')].slice(-3).map(o => o.innerText).join('|')"), t.js("useLoops.want")),
              ("13 %|Calm \u2013 Normal|Normal \u2013 Quick", "normal-normal"))
        t.js("document.querySelector('[data-name=lightsSpeed]').scrollIntoView()")
        t.picture("lights-sliders.png")
        t.js("document.querySelectorAll('.lights [data-std]:not([hidden])').forEach(b => b.click())")
        time.sleep(2)
        p = player()
        check("lights back to standard", [str(p[k]) for k in ("lightsRound", "lightsBright", "lightsMove", "lightsSpeed")], [STD, "10", "normal", "normal"])

    t.send("Emulation.setTouchEmulationEnabled", enabled=True)
    if PART in ("all", "rest"):
        t.send("Page.navigate", url=BASE + "/plugins/Cassette/index.html")
        t.until("document.querySelector('#settings')?.hidden === false")
        t.js("$('tab-lights').click()")
        t.until("Object.keys(loops).length > 0")
        # the cover's colours
        me = player()["id"]
        lit = "(() => { paint(true); const c = document.querySelector('%s'), d = c.getContext('2d').getImageData(0, 0, c.width, c.height).data, s = [0, 0, 0]; for (let i = 0; i < d.length; i += 4) if (d[i + 3] > 200) for (let k = 0; k < 3; k++) s[k] += d[i + k]; return s.indexOf(Math.max(...s)) })()"
        tile1 = "#effects li:first-child canvas"
        for cover, want in (("0,60,255,0,60,255", 2), ("0,200,0,0,200,0", 1), ("255,0,0,255,0,0", 0)):
            lyrion("cassette", "state", "fx:1", "lit:1", "cover:" + cover, player=me)
            check("the rings take the cover's colours, " + cover, (t.until("coloursOf", cover, 4), t.js(lit % tile1), t.js(lit % ".woofer canvas")), (cover, want, want))
        lyrion("cassette", "state", "fx:1", "lit:1", "cover:255,130,0,0,195,255", player=me)
        t.until("coloursOf", "255,130,0,0,195,255", 4)
        t.picture("cover-colours.png")
        near = [((255, 130, 0), (255, 162, 64)), ((0, 173, 255), (64, 194, 255)), ((255, 130, 0), (0, 195, 255)), ((88, 158, 129), (88, 158, 129))]
        sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2] / "BoomBox/tools/pico"))
        from lights_pc import load as pico
        check("the neighbouring colour as on the Pico", [t.js("neighbour(%s, %s)" % (list(a), list(b))) for a, b in near], [list(pico()["near_colour"](a, b)) for a, b in near])
        lyrion("cassette", "state", "fx:1", "lit:1", player=me)
        check("none known: the examples", t.until("coloursOf", "", 4), "")

        # the tempo
        rate = "(p0 => new Promise(ok => { paint(); const a = played, t = playedAt; setTimeout(() => { paint(); ok(Math.round((played - a) / (playedAt - t) * 120)); }, 600); }))()"
        got = t.js(rate)
        check(f"no tempo known: the loops as they are ({got})", abs(got - 120) <= 2, True)
        for n, want in ((90, 90), (150, 150)):
            lyrion("cassette", "state", "fx:1", "lit:1", f"tempo:{n}", player=me)
            t.until("tempo", want, 4)
            got = t.js(rate)
            check(f"the rings run at {n} beats a minute", abs(got - want) <= 2, True)
        lyrion("cassette", "state", "fx:1", "lit:1", player=me)
        time.sleep(2.5)
        check("not known any more: goes on as it was", t.js("tempo"), 150)

        # the counter
        says = "drums.map(d => d.getAttribute('aria-valuetext')).join('') + ' ' + $('countSays').textContent.slice(0, 12)"
        t.js("$('tab-counter').click()")
        check("tab: counter", t.js(vis), "counter")
        check("nothing heard from it yet", (t.js(says), t.js("$('countSet').disabled")), ("\u2013\u2013\u2013 The counter ", True))
        for state, want in (("7", "007 This is wher"), ("12 moving", "012 Turning to t"), ("12 part", "012 Stopped betw"), ("12 lost", "012 The box was ")):
            lyrion("cassette", "state", "fx:1", "lit:1", "count:" + state, player=me)
            check("counter " + state, t.until(says, want, 4), want)
        t.picture("counter-lost.png")
        lyrion("cassette", "state", "fx:1", "lit:1", "count:12", player=me)
        t.until(says, "012 This is wher", 4)
        where = "JSON.stringify((r => [r.x + r.width / 2, r.y + r.height / 2])(drums[%d].getBoundingClientRect()))"
        number = "drums.map(d => d.getAttribute('aria-valuenow')).join('')"

        def slide(i, digits):                 # a finger pulls drum i; up: higher digits
            x, y = json.loads(t.js(where % i))
            finger("Start", x, y)
            for k in range(1, 9):
                finger("Move", x, y - digits * 50.6 * k / 8)
            finger("End")

        before = lyrion("cassette", "settings", player=me).get("setcount")      # test_chain.sh ordered one
        check("nothing to set before a digit is turned", t.js("$('countSet').disabled && $('countNot').hidden"), True)
        slide(2, 3)
        check("finger pulls up 3 digits", (t.js(number), t.js(says)), ("015", "015 Not set yet."))
        slide(1, -2)
        check("pulls down 2: over the 0", t.js(number), "095")
        check("the page did not scroll with it", t.js("scrollY"), 0)
        time.sleep(2.5)
        check("stays while the page asks for the state", t.js(number), "095")
        t.picture("counter.png")
        t.js("$('countNot').click()")
        check("cancel: the box's number again", t.js(says), "012 This is wher")
        x, y = json.loads(t.js(where % 2))
        for dy in (100, 100, 100, 100, -100):
            t.send("Input.dispatchMouseEvent", type="mouseWheel", x=x, y=y, deltaX=0, deltaY=dy)
        check("mouse wheel: 4 on, 1 back", t.until(number, "015", 2), "015")
        t.js("drums[0].focus()")
        for key in ("3", "ArrowUp", "ArrowRight", "7"):
            t.send("Input.dispatchKeyEvent", type="keyDown", key=key, text=key if len(key) == 1 else "")
            t.send("Input.dispatchKeyEvent", type="keyUp", key=key)
        check("keys: typed, or up and down", (t.js(number), t.js("document.activeElement.id")), ("327", "countSet"))
        check("nothing sent so far", lyrion("cassette", "settings", player=me).get("setcount"), before)
        t.js("$('countNot').click(); turn(drums[2], 3); $('countSet').click()")
        check("set: shown at once", t.js(says)[:3], "015")
        time.sleep(0.6)
        check("... and ordered", lyrion("cassette", "settings", player=me).get("setcount", " ").split()[1:], ["15"])
        t.js("document.querySelector('[data-name=counterRadio] [data-value=minutes]').click()")
        time.sleep(0.6)
        check("minutes on a station", player()["counterRadio"], "minutes")
        check("nothing wider than the phone: counter", t.js("document.documentElement.scrollWidth"), 412)
        t.js("$('tab-counter').focus(); $('tab-counter').dispatchEvent(new KeyboardEvent('keydown', {key: 'ArrowRight', bubbles: true}))")
        check("arrow keys: on to the beat", t.js(vis), "beat")

    if PART in ("all", "beat"):
        lyrion("pref", "language", "EN")          # an earlier run may have left German
        # the beat of the playing song
        t.send("Page.navigate", url=BASE + "/plugins/Cassette/index.html")
        t.until("document.querySelector('#settings')?.hidden === false")
        lyrion("playlist", "clear", player=me)
        t.js("$('tab-beat').click()")
        corr = "[$('meter').querySelector('[aria-checked=true]').dataset.value, song.fix || 'none', !$('unfix').hidden].join()"
        def setfix(n, value):              # as if tapped
            lyrion("cassette", "setfix", "url:" + urls[n], "fix:" + value)
            t.until("song.fix || 'none'", value, 5)

        check("no song", t.until("$('beatSays').textContent", "No song is playing.", 4), "No song is playing.")
        fact = "document.querySelector('[data-fact=%s] dd').textContent"
        urls = []
        for name in ("One", "Two", "Three"):
            f = pathlib.Path(tempfile.gettempdir()) / f"cassette-page-{name}.wav"
            with wave.open(str(f), "wb") as w:
                w.setnchannels(1); w.setsampwidth(2); w.setframerate(8000); w.writeframes(bytes(16000 * 60))
            urls.append(f.as_uri())
        lyrion("cassette", "setbeats", "url:" + urls[0], "src:madmom", "beats:500" + " 400" * 40, "bar:" + "1234" * 10 + "1")
        lyrion("cassette", "setbeats", "url:" + urls[1], "src:librosa", "beats:500" + " 600" * 40)

        def play(url):
            lyrion("playlist", "play", url, player=me)
            t.until("song?.url", url, 6)

        play(urls[0])
        check("madmom's song: 4/4, no correction", t.js(corr), "4,none,false")
        check("its title", "One" in t.js("$('song').innerText"), True)
        check("no artist known: nothing said about one", t.js("$('song').lastChild.textContent"), "")
        check("its details", (t.js(fact % "tempo"), t.js(fact % "ones"), t.js(fact % "src"), t.js(fact % "stored").startswith("41 beats, ")), ("150 beats a minute", "from the scan", "madmom scan: beats and bars", True))
        for _ in range(20):                    # a pause before the player has begun is lost
            s = lyrion("status", "-", "1", player=me)
            if s.get("mode") == "play" and s.get("time", 0) > 0.3: break
            time.sleep(0.25)
        print("      before the pause:", s.get("mode"), s.get("time"))
        lyrion("pause", "1", player=me)
        time.sleep(0.5)
        print("      after it:", lyrion("status", "-", "1", player=me).get("mode"))
        check("paused", t.until(fact % "by", "no music is playing", 5), "no music is playing")
        lyrion("pause", "0", player=me)
        for by, want in (("wait", "waiting to line up with the stored beats"), ("dropped", "the box's own beat: it hears another tempo"), ("stored", "follow the stored beats")):
            lyrion("cassette", "state", "fx:2", "lit:1", "beats:" + by, player=me)
            check("lights now: " + by, t.until(fact % "by", want, 5), want)
        t.picture("beat.png")
        for value, want in (("half", "75 beats a minute (found: 150)"), ("2of3+1", "100 beats a minute (found: 150)"), ("3half", "75 beats a minute (found: 150)")):
            setfix(0, value)
            check("corrected, " + value, (t.js(corr), t.js(fact % "tempo"), t.js(fact % "ones")), ("%s,%s,true" % (value.startswith("3") and "3" or "4", value), want, "corrected by you"))
        t.picture("beat-3.png")
        t.js("$('unfix').click()")
        check("remove the correction", t.js(corr), "4,none,false")
        time.sleep(.6)
        check("... on the server too", lyrion("cassette", "beats", "url:" + urls[0]).get("fix"), None)
        check("... and no word of anything not saved", t.js("$('note').hidden"), True)
        # the strong lights on 2 and 4
        strong = "[$('strong').hidden, $('strongSays').hidden, $('strong').children[1].disabled, $('strong').querySelector('[aria-checked=true]')?.dataset.value, song.fix || 'none'].join()"
        pick = "$('strong').querySelector('[data-value=\"%d\"]').click()"
        check("strong lights: 1 and 3", t.js(strong), "false,true,false,1,none")
        t.js(pick % 2)
        check("2 and 4 chosen, 1 and 3 still from the scan", (t.js(strong), t.js(fact % "ones")), ("false,true,false,2,none~", "from the scan"))
        time.sleep(.6)
        check("... on the server too", lyrion("cassette", "beats", "url:" + urls[0]).get("fix"), "none~")
        t.picture("beat-strong.png")
        setfix(0, "half+1~")
        check("with a correction: tempo and place kept", (t.js(strong), t.js(fact % "tempo")), ("false,true,false,2,half+1~", "75 beats a minute (found: 150)"))
        t.js(pick % 1)
        check("back to 1 and 3", t.js(strong), "false,true,false,1,half+1")
        time.sleep(.6)
        setfix(0, "3")
        check("3/4: no such choice", t.js("$('strong').hidden && $('h53').hidden && $('strongSays').hidden"), True)
        t.js("document.querySelector('#meter [data-value=\"4\"]').click()")
        check("3/4 stored, 4/4 chosen: tap first", t.js(strong), "false,false,true,,3")
        t.js("$('unfix').click()")
        time.sleep(.6)
        # tapping along: taps made up from the stored beats (400 ms apart, the first 1 at 500 ms), with a finger's unevenness
        tap_at = """(() => { const js = %s; clock = [0, 0, 0]; stored = { url: song.url, at: Array.from({ length: 200 }, (_, i) => 500 + 400 * i), first: %d };
            const three = %s;
            return fitTaps(js.map((v, i) => 500 + 400 * v - TAP_LAG + [0, 25, -20, 10, -30, 15, -5, 20][i %% 8]), %s, three); })()"""
        for what, start, each, first, known, want in (
                ("on the stored beats", 8, 1, 0, 1, "none"), ("the first on a 2", 9, 1, 0, 1, "none+1"), ("between them", 8.5, 1, 0, 1, "none+2"), ("every second one", 8, 2, 0, 1, "half"), ("the ones between", 9, 2, 0, 1, "half+2"),
                ("twice as fast", 8, .5, 0, 1, "double"), ("2 for 3", 9, 1.5, 0, 1, "2of3"), ("2 for 3, half a beat on", 9.5, 1.5, 0, 1, "2of3+2"),
                ("Clean as measured: snare on the first 1", 11, 1.5, 2, 1, "2of3"), ("... kick on the first tap", 9.5, 1.5, 2, 1, "2of3+1"), ("only 1 and 3 of it", 9.5, 3, 2, 1, "2of3+1"),
                ("2 for 3, librosa", 9.5, 1.5, 0, 0, "2of3+2!"), ("on the beats, librosa", 8, 1, 0, 0, "none!"), ("every second one, librosa", 9, 2, 0, 0, "half+2!")):
            taps_ = [start + each * i for i in range(12)]
            check("taps: " + what, t.js(tap_at % (taps_, first, "false", "true" if known else "false")), {"fix": want})
        for what, start, each, known, want in (("as found", 9, 1, 1, "3"), ("one beat on", 10, 1, 1, "3+1"), ("two on", 11, 1, 1, "3+2"), ("half", 12, 2, 1, "3half"),
                                               ("half, one on", 14, 2, 1, "3half+1"), ("double", 9, .5, 1, "3double"), ("only the 1", 10, 3, 1, "3+1"), ("librosa", 10, 1, 0, "3+1!")):
            check("taps in 3/4: " + what, t.js(tap_at % ([start + each * i for i in range(12)], 0, "true", "true" if known else "false")), {"fix": want})
        check("taps: a missed one does no harm", t.js(tap_at % ([8, 10, 12, 16, 18, 20, 22, 24, 26, 28], 0, "false", "true")), {"fix": "half"})
        check("taps: no such tempo", t.js(tap_at % ([8 + 1.22 * i for i in range(12)], 0, "false", "true")), {"why": "nofit"})
        check("taps: uneven", t.js(tap_at % ([8, 9, 10.5, 11, 12.7, 13, 14.4, 15, 16.6], 0, "false", "true")), {"why": "uneven"})
        t.js("document.querySelector('#meter [data-value=\"3\"]').click()")
        time.sleep(2.5)
        check("3/4 chosen: stays, changes nothing yet", (t.js(corr), t.js("inThree(song)")), ("3,none,false", True))
        t.js("document.querySelector('#meter [data-value=\"4\"]').click()")
        t.js(pick % 2)
        time.sleep(.6)
        t.js("stored = null; taps = []; $('tap').scrollIntoView({ block: 'center' })")
        x, y = json.loads(t.js("JSON.stringify((r => [r.x + r.width / 2, r.y + r.height / 2])($('tap').getBoundingClientRect()))"))
        begin = time.time()
        for i in range(10):                   # real touches, every second stored beat
            time.sleep(max(0, begin + .8 * i - time.time()))
            finger("Start", x, y)
            finger("End")
        check("real taps: half, stored", t.until("fixOf(song).tempo", "half", 5), "half")
        time.sleep(.6)
        check("... on the server too", lyrion("cassette", "beats", "url:" + urls[0]).get("fix", "")[:4], "half")
        check("... 2 and 4 chosen before stays", t.js("fixOf(song).back"), True)
        check("... and said", t.js("$('tapSays').textContent.startsWith('You tapped 7')"), True)
        t.picture("beat-tapped.png")
        t.js("$('unfix').click()")
        time.sleep(.6)
        play(urls[1])
        check("librosa's song: 1 and 3 a guess", (t.js(corr), t.js(fact % "ones")), ("4,none,false", "guessed by the box"))
        check("... 2 and 4 only after tapping", t.js(strong), "false,false,true,,none")
        t.picture("beat-tap-first.png")
        setfix(1, "none+1!")
        check("tapped: 2 and 4 can be chosen", t.js(strong), "false,true,false,1,none+1!")
        check("tapped: 1 and 3 known", (t.js(corr), t.js(fact % "ones")), ("4,none+1!,true", "corrected by you"))
        t.picture("beat-librosa.png")
        play(urls[2])
        check("a song without beats: nothing to correct", t.js("$('tap').hidden && $('meter').hidden && $('unfix').hidden && $('beatSays').textContent.slice(0, 19)"), "No beats are stored")
        lyrion("cassette", "setbeats", "url:" + urls[2], "src:heard", "beats:500" + " 600" * 7, "bar:12341234")
        play(urls[1]); play(urls[2])
        check("heard song: 1 and 3 known, and how", (t.js(fact % "ones"), t.js(fact % "src")), ("worked out from bass and treble", "Heard while playing: rougher than a scan"))
        check("... 2 and 4 can be chosen", t.js(strong)[:17], "false,true,false,")
        lyrion("cassette", "setbeats", "url:" + urls[2])
        play(urls[1]); play(urls[2])
        check("... only what the lights do", t.js("[...$('beatFacts').children].filter(d => d.offsetParent).map(d => d.dataset.fact).join()"), "by")
        check("... by the box's own beat, whatever the song before had", t.js(fact % "by"), "the box's own beat")
        t.picture("beat-none.png")
        lyrion("cassette", "setfix", "url:" + urls[0], "fix:half")
        lyrion("cassette", "state", "fx:2", "lit:1", "beats:wait", player=me)
        lyrion("playlist", "play", urls[0], player=me)
        lyrion("pref", "language", "DE")
        t.send("Emulation.setDeviceMetricsOverride", width=360, height=900, deviceScaleFactor=2, mobile=True)
        t.send("Page.navigate", url=BASE + "/plugins/Cassette/index.html")
        t.until("document.querySelector('#settings')?.hidden === false")
        check("in German, on a narrow phone", (t.until("song?.url", urls[0], 6), t.js("document.documentElement.scrollWidth")), (urls[0], 360))
        t.until(fact % "by", "warten noch auf die gespeicherten Schläge", 5)
        t.picture("beat-DE.png")
        lyrion("pref", "language", "EN")
        lyrion("playlist", "clear", player=me)
        play_ = t.until("song?.url === undefined", True, 5)
        check("queue emptied", play_, True)
        for url in urls:
            pathlib.Path(urllib.request.url2pathname(url[7:])).unlink()
        t.js("$('tab-beat').focus(); $('tab-beat').dispatchEvent(new KeyboardEvent('keydown', {key: 'ArrowRight', bubbles: true}))")
        check("arrow keys go round the four tabs", t.js(vis), "cassette")
    if PART in ("all", "rest"):
        lyrion("cassette", "set", "player:" + me, "name:counterRadio", "value:zero")
        lyrion("cassette", "state", "fx:1", "lit:1", player=me)

        lyrion("cassette", "set", "player:" + player()["id"], "name:font", "value:kalam")
        check("a change made elsewhere shows within 6 s", t.until(on % "font", "kalam", 7), "kalam")
        t.js("window.fetch = () => Promise.reject(new Error('gone'))")
        t.js(tap % ("font", "caveat"))
        t.until("!$('note').hidden")
        check("server gone: a note", t.js("!$('noserver').hidden || !$('notsaved').hidden"), True)
        t.send("Page.navigate", url=BASE + "/plugins/Cassette/settings/player.html?playerid=" + player()["id"])
        t.until("document.readyState", "complete")
        check("entry in the player settings", t.until("document.getElementById('cassettePage')?.contentDocument?.getElementById('settings')?.hidden", False), False)
        inner = "document.getElementById('cassettePage').contentDocument.querySelector('%s')"
        check("the front of the box there too, without a second name", (t.js((inner % "#box") + ".offsetHeight > 80"), t.js((inner % "#top") + ".offsetHeight")), (True, 0))
        check("... in line with the settings below", t.js((inner % "#hero") + ".getBoundingClientRect().left === " + (inner % "#tabs") + ".getBoundingClientRect().left"), True)
        check("the frame is as high as its content", t.js("(f => f.offsetHeight >= f.contentDocument.documentElement.scrollHeight)(document.getElementById('cassettePage'))"), True)
        t.picture("in-settings.png")
        check("no script errors", t.errors, [])
finally:
    chrome.terminate()
    chrome.wait()
    for _ in range(10):                       # its helpers may still be writing
        shutil.rmtree(home, ignore_errors=True)
        if not pathlib.Path(home).exists():
            break
        time.sleep(0.3)
print("all ok" if not browser.fails else f"{browser.fails} FAILED")
sys.exit(bool(browser.fails))

#!/usr/bin/env python3
"""Pixel proof of the optional vertical offset and its limits.
Requires Chromium, Python playwright/Pillow and ffmpeg. Test media is generated locally.
"""
import io
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

from PIL import Image
from playwright.sync_api import sync_playwright

root = Path(__file__).resolve().parents[1]
src = (root / "App/Wily.swift").read_text()
script = re.search(r'private static let events = """\n(.*?)\n    """', src, re.S)[1]
origin = "https://wily-app.com"
player = """<!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
<style>
html,body{margin:0;background:#000;overflow:hidden}
video{position:absolute;inset:0;width:100%;height:100%;object-fit:contain}
button{position:absolute;z-index:5;left:8px;top:8px}
</style>
<video id="film" playsinline src="/source-CLIP.webm"></video>
<button>Play</button>
<script>document.querySelector("button").onclick = () => document.querySelector("video").play();</script>"""
physical = """<!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
<style>
html,body{margin:0;background:#000;overflow:hidden}
iframe{position:absolute;inset:0 0 17px;width:100%;height:calc(100% - 17px);border:0}
</style>
<iframe title="short WebView" src="/inside"></iframe>"""

def green(img, x, y):
    r,g,b = img.getpixel((x, y))[:3]
    return g > 170 and r < 130 and b < 130

with tempfile.TemporaryDirectory() as tmp:
    encoded = {}
    for name in ("baked","plain"):
        path = Path(tmp) / (name+".webm")
        colors = ["-vf","drawbox=x=0:y=161:w=iw:h=7:color=black:t=fill"] if name=="baked" else []
        subprocess.run(["ffmpeg","-v","error","-f","lavfi","-i","color=c=0x40ff22:s=320x168:r=2",
                        *colors,"-t","185","-c:v","libvpx","-g","12","-b:v","14k",str(path)],check=True)
        encoded[name] = path.read_bytes()
    chromium = os.environ.get("CHROMIUM") or shutil.which("chromium")
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=chromium,
            args=["--autoplay-policy=no-user-gesture-required"],headless=True)
        page = browser.new_page(viewport={"width":874,"height":402})
        def local(route):
            url = route.request.url
            if url == origin + "/physical":
                route.fulfill(status=200,content_type="text/html",body=physical)
            elif url in (origin+"/baked",origin+"/inside"):
                route.fulfill(status=200,content_type="text/html",
                              body=player.replace("CLIP","baked" if url.endswith("/baked") else "plain"))
            elif url in (origin+"/source-baked.webm",origin+"/source-plain.webm"):
                data = encoded["baked" if url.endswith("/source-baked.webm") else "plain"]
                interval = route.request.headers.get("range")
                if interval:
                    a, b = interval.split("=")[1].split("-")
                    start, end = int(a or 0), min(int(b or len(data)-1),len(data)-1)
                    route.fulfill(status=206,content_type="video/webm",body=data[start:end+1],
                                  headers={"Content-Range":f"bytes {start}-{end}/{len(data)}","Accept-Ranges":"bytes"})
                else:
                    route.fulfill(status=200,content_type="video/webm",body=data)
            else:
                route.abort()
        page.route("**/*",local)
        page.add_init_script("""window.modes=[];window.webkit={messageHandlers:{
            cinemaMode:{postMessage:value=>{}},cinemaSize:{postMessage:value=>{if(typeof value!=='string') modes.push(value);}}
        }};""")
        page.add_init_script(script)
        def play(target):
            target.get_by_role("button",name="Play").click()
            target.wait_for_function("document.getElementById('film').currentTime > 0.1 && modes.at(-1)?.mode==='fit'")
        def shift(target, step, expected):
            target.evaluate("step => window.sidexCinemaShift(step)",step)
            target.wait_for_function("offset => modes.at(-1)?.shift === offset",arg=expected)
        def screenshot():
            return Image.open(io.BytesIO(page.screenshot())).convert("RGB")
        page.goto(origin+"/baked")
        play(page)
        metrics = page.evaluate("window.sidexCinemaGeometry()")
        assert metrics["height"] == 402 and metrics["videoY"] == 0 and metrics["videoHeight"] == 402,metrics
        img = screenshot()
        assert green(img,437,0) and green(img,437,380) and not green(img,437,401),"black pixels are inside the decoded media, not a physical inset"
        for offset in range(4,25,4):
            shift(page,4,offset)
        img = screenshot()
        assert not green(img,437,0) and green(img,437,401),"shift traded the bottom bar for one at the top"
        assert not green(img,0,200) and not green(img,873,200),"source aspect ratio and side bars retained"
        assert page.evaluate("Math.round(window.sidexCinemaGeometry().videoY)") == 24
        shift(page,-4,20)
        shift(page,0,0)
        img = screenshot()
        assert green(img,437,0) and not green(img,437,401),"reset restores original placement exactly"

        page.goto(origin+"/physical")
        frame = page.frame(url=origin+"/inside")
        assert frame is not None
        play(frame)
        assert frame.evaluate("window.sidexCinemaGeometry().height") == 385
        img = screenshot()
        assert green(img,437,384) and not green(img,437,401)
        for offset in range(4,25,4):
            shift(frame,4,offset)
        img = screenshot()
        assert green(img,437,384) and not green(img,437,401),"DOM shifting cannot paint outside its viewport"
        browser.close()
print("PASS Chromium pixels: manual shift trades encoded bottom bar for top gap; reset restores it; shift cannot paint outside a 17 px shorter WebView")

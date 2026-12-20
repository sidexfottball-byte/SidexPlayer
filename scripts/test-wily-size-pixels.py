#!/usr/bin/env python3
"""Pixel-level test of the embedded Wily sizing script on a local fixture.
Use CHROMIUM=/path/to/chrome with Python playwright, Pillow, and ffmpeg.
All browser requests are served from local test files (no access to Wily).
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
url = origin + "/__sidex_local_fixture__"
html = """<!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
<style>
html,body{margin:0;background:#000;overflow:hidden}
#stage{position:absolute;inset:0 0 17px;overflow:hidden}
#film{position:absolute;inset:0;width:100%;height:100%;object-fit:contain}
#fixture-control{position:absolute;z-index:5;left:8px;top:8px}
</style>
<div id="stage"><video id="film" playsinline src="/film.webm"></video>
<button id="fixture-control">Play</button></div>
<script>
document.getElementById('fixture-control').onclick = () => {
    const v=document.getElementById('film');
    if(v.paused) { v.play(); } else { v.pause(); }
};
</script>"""

def green(img, x, y):
    r,g,b = img.getpixel((x, y))[:3]
    return g > 170 and r < 130 and b < 130

with tempfile.TemporaryDirectory() as tmp:
    media = Path(tmp) / "film.webm"
    subprocess.run(["ffmpeg","-v","error","-f","lavfi","-i","color=c=0x40ff22:s=320x168:r=2",
                    "-t","185","-c:v","libvpx","-g","12","-b:v","14k",str(media)],check=True)
    data = media.read_bytes()
    chromium = os.environ.get("CHROMIUM") or shutil.which("chromium")
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=chromium,
            args=["--autoplay-policy=no-user-gesture-required"],headless=True)
        page = browser.new_page(viewport={"width":874,"height":402})
        def local(route):
            req = route.request
            if req.url == url:
                route.fulfill(status=200,content_type="text/html",body=html)
            elif req.url == origin + "/film.webm":
                interval = req.headers.get("range")
                if interval:
                    a, b = interval.split("=")[1].split("-")
                    start, end = int(a or 0), min(int(b or len(data)-1),len(data)-1)
                    route.fulfill(status=206,content_type="video/webm",body=data[start:end+1],
                                  headers={"Content-Range":f"bytes {start}-{end}/{len(data)}","Accept-Ranges":"bytes"})
                else:
                    route.fulfill(status=200,content_type="video/webm",body=data,headers={"Accept-Ranges":"bytes"})
            else:
                route.abort()
        page.route("**/*",local)
        page.add_init_script("""window.modes=[];window.webkit={messageHandlers:{
            cinemaMode:{postMessage:value=>{}},cinemaSize:{postMessage:value=>{if(typeof value!=='string') modes.push(value);}}
        }};""")
        page.add_init_script(script)
        page.goto(url)
        page.get_by_role("button",name="Play").click()
        page.wait_for_function("document.getElementById('film').currentTime > 0.1")
        # Exercise the actual MutationObserver in the browser DOM. This checks
        # declaration handling, not iOS's platform-specific inset behavior.
        page.wait_for_function("window.sidexCinemaGeometry()?.viewportFit === 'cover'")
        page.evaluate("""() => {
            const meta = document.createElement('meta');
            meta.name = 'viewport';
            meta.content = 'width=device-width, initial-scale=1';
            document.head.querySelector('meta[name=viewport]').replaceWith(meta);
        }""")
        page.wait_for_function("window.sidexCinemaGeometry()?.viewportFit === 'cover' && window.sidexCinemaGeometry().viewportWrites === 2")
        def select(mode):
            page.evaluate("mode => window.sidexCinemaSize(mode)",mode)
            page.wait_for_function("(mode) => modes.at(-1)?.mode === mode && !modes.at(-1)?.unavailable",arg=mode)
            return Image.open(io.BytesIO(page.screenshot())).convert("RGB")
        image=select("original")
        assert green(image,437,383) and not green(image,437,401),"fixture must show old 17 px gap"
        for mode in ("fit","height"):
            image=select(mode)
            assert green(image,437,0) and green(image,437,401),mode
            assert not green(image,0,200) and not green(image,873,200),mode
        image=select("fill")
        assert all(green(image,x,y) for x,y in [(0,0),(873,0),(0,401),(873,401)]),"fill must paint all viewport corners"
        page.get_by_role("button",name="Play").click()
        assert page.evaluate("document.getElementById('film').paused"),"existing control must still work"
        page.set_viewport_size({"width":402,"height":874})
        page.wait_for_function("modes.at(-1)?.mode === ''")
        assert page.evaluate("document.getElementById('film').style.position === ''"),"portrait must restore original site style"
        browser.close()
print("PASS Chromium pixels: original 17 px gap, Fit/Height paint bottom with side bars, Fill paints all corners; existing control and portrait restored")

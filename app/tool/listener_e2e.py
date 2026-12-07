"""Student-phone check for the classroom listener page (driven by test/listener_browser_test.dart).
Usage: python listener_e2e.py <url> <screenshot.png>"""
import sys
from playwright.sync_api import sync_playwright

url, shot = sys.argv[1], sys.argv[2]
with sync_playwright() as p:
    b = p.chromium.launch()
    pg = b.new_page(viewport={"width": 390, "height": 760}, device_scale_factor=2, is_mobile=True)
    errors = []
    pg.on("pageerror", lambda e: errors.append(str(e)))
    pg.goto(url)
    pg.wait_for_selector(".seg", timeout=5000)           # history arrived
    print("READY", flush=True)                           # Dart side now broadcasts a live segment
    pg.wait_for_function("document.querySelectorAll('.seg').length >= 3", timeout=8000)
    segs = pg.eval_on_selector_all(".seg", "els => els.map(e => [e.querySelector('.src').textContent, e.querySelector('.tgt').textContent, e.classList.contains('live')])")
    connected = pg.eval_on_selector("#dot", "e => e.classList.contains('on')")
    pg.click("#plus"); pg.click("#plus")
    fs = pg.evaluate("getComputedStyle(document.documentElement).getPropertyValue('--fs')")
    pg.select_option("#mode", "tgt")
    src_hidden = pg.eval_on_selector(".seg .src", "e => getComputedStyle(e).display") == "none"
    pg.select_option("#mode", "both")
    pg.screenshot(path=shot)
    b.close()
print("SEGS", segs)
print("CONNECTED", connected, "| FONT", fs.strip(), "| TGT-ONLY hides src", src_hidden, "| JS errors", errors)
ok = connected and len(segs) >= 3 and segs[0][1] == "Hello everyone" and segs[-1][2] is False and fs.strip() == "24px" and src_hidden and not errors
print("RESULT", "PASS" if ok else "FAIL")
sys.exit(0 if ok else 1)

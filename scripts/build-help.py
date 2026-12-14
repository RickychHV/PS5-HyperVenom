#!/usr/bin/env python3
"""Makes the help as one web page that works without internet, from the same texts as
the Help screen of the menu (initramfs/lib/help):

    scripts/build-help.py OUTPUT.html [PICTURE_OF_THE_MENU PICTURE_OF_THE_SYSTEMS]
"""
import base64, html, io, re, sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

top = Path(__file__).resolve().parent.parent
out = Path(sys.argv[1])
shots = [Path(p) for p in sys.argv[2:4]]
NAMES = {"es": "Español", "en": "English", "fr": "Français", "de": "Deutsch"}
WORDS = {"es": ("Ayuda de HyperVenom", "Elige un sistema, úsalo y vuelve al menú. La PS5 no se modifica.", "El menú", "Los sistemas de un disco"),
         "en": ("HyperVenom help", "Choose a system, use it and come back to the menu. The PS5 is not modified.", "The menu", "The systems of a drive"),
         "fr": ("Aide de HyperVenom", "Choisis un système, utilise-le et reviens au menu. La PS5 n'est pas modifiée.", "Le menu", "Les systèmes d'un disque"),
         "de": ("HyperVenom-Hilfe", "Wähle ein System, nutze es und kehre zum Menü zurück. Die PS5 wird nicht verändert.", "Das Menü", "Die Systeme eines Laufwerks")}
LIGHTS = ["#a06bfe", "#3f86ff", "#ffffff", "#ff9d3c", "#ff9d3c", "#ff6fae"]

def picture(path, width, quality=82):
    image = Image.open(path).convert("RGB")
    image.thumbnail((width, width))
    data = io.BytesIO(); image.save(data, "JPEG", quality=quality)
    return "data:image/jpeg;base64," + base64.b64encode(data.getvalue()).decode()

def emblem():
    """The logo without its white paper, cut out by the same lines as in ui/make-assets.py."""
    code = (top / "ui/make-assets.py").read_text()
    part = re.search(r'^logo = .*?^emblem\.putalpha\(mask\)$', code, re.S | re.M)[0]
    names = {"Image": Image, "ImageDraw": ImageDraw, "ImageFilter": ImageFilter, "here": top / "ui"}
    exec(part, names)
    data = io.BytesIO(); names["emblem"].save(data, "WEBP", quality=88)
    return "data:image/webp;base64," + base64.b64encode(data.getvalue()).decode()

def body(text, lights):
    parts, items = [], []
    def close():
        if items:
            parts.append(f"<ul{' class=lights' if lights else ''}>" + "".join(items) + "</ul>"); items.clear()
    for line in text.split("\n"):
        line = line.strip()
        if line.startswith("• "):
            words = line[2:]
            head, colon, rest = words.partition(":")
            words = f"<b>{html.escape(head)}:</b>{html.escape(rest)}" if colon and len(head) < 48 else html.escape(words)
            dot = f'<i style="background:{LIGHTS[len(items)]}"></i>' if lights and len(items) < len(LIGHTS) else ""
            items.append(f"<li>{dot}<span>{words}</span></li>")
        elif line:
            close(); parts.append(f"<p>{html.escape(line)}</p>")
    close()
    return "".join(parts)

pages = []
for code, name in NAMES.items():
    title, lead, menu, systems = WORDS[code]
    topics = [t.split("\n", 1) for t in ("\n" + (top / f"initramfs/lib/help/{code}.txt").read_text()).split("\n# ")[1:]]
    links = "".join(f'<a href="#{code}{i}">{html.escape(t[0])}</a>' for i, t in enumerate(topics))
    sections = ""
    for i, (head, text) in enumerate(topics):
        shot = ""
        if i in (1, 3) and len(shots) == 2:
            label = menu if i == 1 else systems
            shot = f'<figure><img src="{picture(shots[i == 3], 1300)}" alt="{label}"><figcaption>{label}</figcaption></figure>'
        sections += f'<section id="{code}{i}"><h2>{html.escape(head)}</h2>{body(text, i == 5)}{shot}</section>'
    pages.append(f'<div class="page" id="{code}" lang="{code}"{"" if code == "es" else " hidden"}><header><div><h1>{title}</h1><p>{lead}</p></div></header>'
                 f'<div class="columns"><nav>{links}</nav><main>{sections}</main></div></div>')

out.write_text(f"""<!DOCTYPE html>
<html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Ayuda de HyperVenom</title>
<style>
:root{{color-scheme:dark;--bg:#060c15;--card:#12263a;--ink:#eaf3fa;--soft:#b4c6d6;--cyan:#35d0f0}}
*{{box-sizing:border-box;min-width:0}}
html{{scroll-behavior:smooth;scroll-padding-top:84px}}
body{{margin:0;background:var(--bg);color:var(--ink);font:17px/1.6 "DejaVu Sans",system-ui,sans-serif;overflow-x:clip}}
.top{{position:sticky;top:0;z-index:2;display:flex;flex-wrap:wrap;gap:6px;justify-content:flex-end;padding:10px max(5vw,16px);background:#0b1826;border-bottom:1px solid #1f4a63}}
.top button{{min-height:44px;padding:0 14px;border:0;border-radius:10px;background:none;color:var(--soft);font:inherit;font-size:15px;cursor:pointer}}
.top button[aria-pressed=true]{{background:#1a4660;color:#fff}}
header{{min-height:min(56vh,520px);display:flex;align-items:center;padding:40px max(5vw,16px);background:url({emblem()}) right 7vw center/auto 88% no-repeat,radial-gradient(circle at 76% 50%,#1b5673,#0b1c2c 38%,#060c15 68%)}}
header div{{max-width:min(520px,48%)}}
h1{{margin:0;font-size:clamp(34px,5.2vw,52px);line-height:1.05}}
header p{{margin:14px 0 0;font-size:19px;color:var(--soft)}}
.columns{{display:grid;grid-template-columns:280px minmax(0,1fr);gap:48px;max-width:1240px;margin:auto;padding:36px max(16px,2vw) 80px}}
nav{{position:sticky;top:84px;align-self:start;display:grid;gap:4px}}
nav a{{padding:10px 14px;border-radius:10px;color:var(--soft);text-decoration:none}}
nav a:hover{{background:var(--card);color:#fff}}
a:focus-visible,button:focus-visible{{outline:3px solid var(--cyan);outline-offset:2px}}
section{{padding:0 0 40px}}
h2{{margin:0 0 12px;font-size:29px;line-height:1.2;color:#fff}}
p{{margin:0 0 14px;max-width:68ch}}
ul{{margin:0 0 18px;padding-left:22px;max-width:68ch}}li{{margin:0 0 8px}}li::marker{{color:var(--cyan)}}
.lights{{list-style:none;padding:22px;border-radius:16px;background:var(--card)}}
.lights li{{display:flex;gap:14px;align-items:baseline}}.lights i{{flex:none;width:16px;height:16px;border-radius:50%;transform:translateY(2px)}}
figure{{margin:22px 0 0}}img{{display:block;max-width:100%;border-radius:14px}}figcaption{{margin-top:8px;font-size:15px;color:var(--soft)}}
footer{{padding:22px max(5vw,16px);background:#0b1826;color:var(--soft);font-size:15px}}
@media(max-width:820px){{.columns{{grid-template-columns:minmax(0,1fr);gap:24px}}nav{{position:static}}header{{align-items:flex-end;min-height:480px;background-size:auto 290px,auto;background-position:center 28px,0 0;background-image:url({emblem()}),radial-gradient(circle at 50% 35%,#1b5673,#0b1c2c 45%,#060c15 80%)}}header div{{max-width:none}}}}
@media(prefers-reduced-motion:reduce){{html{{scroll-behavior:auto}}}}
@media print{{.top,nav{{display:none}}}}
</style></head><body>
<div class="top">{"".join(f'<button id="b-{c}" data-l="{c}" aria-pressed="{"true" if c == "es" else "false"}">{n}</button>' for c, n in NAMES.items())}</div>
{"".join(pages)}
<footer>HyperVenom · by Riky.ch</footer>
<script>
const all = [...document.querySelectorAll('.top button')];
const show = l => {{
  for (const p of document.querySelectorAll('.page')) p.hidden = p.id !== l;
  for (const b of all) b.setAttribute('aria-pressed', b.dataset.l === l);
  document.documentElement.lang = l;
  document.title = document.querySelector('#' + l + ' h1').textContent;
}};
// The language chosen before, or the one of the browser, or Spanish.
let saved; try {{ saved = localStorage.getItem('hypervenom-help'); }} catch {{}}
const known = l => all.some(b => b.dataset.l === l);
show([location.hash.slice(1, 3), saved, ...(navigator.languages || []).map(l => l.slice(0, 2).toLowerCase())].find(known) || 'es');
for (const b of all) b.onclick = () => {{
  show(b.dataset.l); scrollTo(0, 0);
  try {{ localStorage.setItem('hypervenom-help', b.dataset.l); }} catch {{}}
}};
</script></body></html>
""")
print(out, out.stat().st_size // 1024, "KB")

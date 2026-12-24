#!/usr/bin/env python3
"""Fetch a source site's own logo into plugins/icons/<id>.png (96x96 PNG).

Usage: tools/fetch_source_icon.py <id> <site url> [icon url]

Picks the site's apple-touch-icon, else the largest <link rel=icon>, else /favicon.ico. Pass an icon URL to
override when the site's best icon is a poor fit (check the result by eye either way).
"""
import io
import re
import sys
import urllib.parse
import urllib.request

from PIL import Image

UA = "Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
HEADERS = {
    "User-Agent": UA,
    "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,*/*;q=0.8",
    "Upgrade-Insecure-Requests": "1",
    "Cache-Control": "max-age=0",
    "Accept-Language": "en-US,en;q=0.9",
}


def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers=HEADERS), timeout=30) as r:
        return r.geturl(), r.read()


def candidates(site):
    final, html = get(site)
    html = html.decode("utf-8", "replace")
    found = []
    for tag in re.findall(r"<link\b[^>]*>", html, re.I):
        rel = (re.search(r'rel=["\']?([^"\'>]+)', tag, re.I) or [None, ""])[1].lower()
        href = (re.search(r'href=["\']?([^"\'\s>]+)', tag, re.I) or [None, None])[1]
        if not href or "icon" not in rel:
            continue
        sizes = re.search(r'sizes=["\']?(\d+)', tag, re.I)
        score = int(sizes[1]) if sizes else 32
        if "apple-touch-icon" in rel:
            score = max(score, 180) + 1000
        if href.endswith(".svg"):
            score -= 2000  # PIL can't read SVG
        found.append((score, urllib.parse.urljoin(final, href)))
    found.sort(reverse=True)
    return [u for _, u in found] + [urllib.parse.urljoin(final, "/favicon.ico")]


def main():
    sid, site = sys.argv[1], sys.argv[2]
    urls = [sys.argv[3]] if len(sys.argv) > 3 else candidates(site)
    for u in urls:
        try:
            _, data = get(u)
            img = Image.open(io.BytesIO(data))
            if getattr(img, "n_frames", 1) > 1 or img.format == "ICO":
                img = max((img.copy() for _ in [0]), key=lambda i: i.size)  # ICO: PIL opens the largest size
            img = img.convert("RGBA")
        except Exception as e:  # noqa: BLE001 - try the next candidate
            print(f"skip {u}: {e}", file=sys.stderr)
            continue
        size = img.size
        img = img.resize((96, 96), Image.LANCZOS)
        img.save(f"plugins/icons/{sid}.png", optimize=True)
        print(f"{sid}: {u} ({size[0]}x{size[1]})")
        return
    sys.exit(f"{sid}: no usable icon")


if __name__ == "__main__":
    main()

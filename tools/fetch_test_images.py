"""Download real book covers (Open Library) and make hi-res illustrations for the image suite.

Usage: python3 -I tools/fetch_test_images.py [out_dir] [count]
Covers are fetched by cover id (not rate limited), politely, one at a time; existing files are kept.
"""
import json
import urllib.parse
import os
import sys
import time
import urllib.request

from PIL import Image

OUT = sys.argv[1] if len(sys.argv) > 1 else "build/test-images"
COUNT = int(sys.argv[2]) if len(sys.argv) > 2 else 200
UA = {"User-Agent": "booktale-test-images/0.1"}
os.makedirs(OUT, exist_ok=True)


def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60) as r:
        return r.read()


ids = []
for q in ["fantasy novel", "romance novel", "science fiction", "mystery novel", "adventure"]:
    url = "https://openlibrary.org/search.json?" + urllib.parse.urlencode({"q": q, "fields": "cover_i", "limit": 100})
    ids += [d["cover_i"] for d in json.loads(get(url))["docs"] if d.get("cover_i")]
    time.sleep(1)
ids = list(dict.fromkeys(ids))[:COUNT]

for i, cid in enumerate(ids):
    path = os.path.join(OUT, f"{cid}.jpg")
    if not os.path.exists(path):
        try:
            data = get(f"https://covers.openlibrary.org/b/id/{cid}-L.jpg?default=false")
            with open(path, "wb") as f:
                f.write(data)
        except Exception as e:  # missing cover: skip it
            print("skip", cid, e)
        time.sleep(0.2)
    print(f"\r{i + 1}/{len(ids)}", end="", flush=True)
print()

# Hi-res illustrations: 3000x4500 JPEGs (~a scanned light-novel plate), noise keeps them realistically large.
covers = sorted(f for f in os.listdir(OUT) if not f.startswith("hires_"))[:6]
for i, name in enumerate(covers):
    out = os.path.join(OUT, f"hires_{i}.jpg")
    if os.path.exists(out):
        continue
    img = Image.open(os.path.join(OUT, name)).convert("RGB").resize((3000, 4500), Image.LANCZOS)
    noise = Image.effect_noise((3000, 4500), 24).convert("RGB")
    Image.blend(img, noise, 0.08).save(out, quality=92)
print("done:", len(os.listdir(OUT)), "files in", OUT)

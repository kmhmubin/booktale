#!/usr/bin/env python3
"""Draw ui/assets/shelf: the light, weave and grain laid over a Bookshelf spine (ui/lib/features/library/bookshelf.dart).

Each spine texture is transparent: black darkens the cover's colour underneath, white lights it. One 50 x 170 spine
at 4x; the app stretches it to the book. Needs numpy and Pillow. Run after changing the look of the bindings."""
from pathlib import Path

import numpy as np
from PIL import Image

OUT = Path(__file__).resolve().parent.parent / "ui/assets/shelf"
S, W, H = 4, 50, 170


def fine(r, h, w, sx, sy):
    """Noise in cells of sx by sy pixels: threads, leather grain, wood."""
    im = Image.fromarray(r.random((h, w)).astype("float32"))
    small = im.resize((max(2, int(w / sx)), max(2, int(h / sy))), Image.BOX)
    k = np.asarray(small.resize((w, h), Image.BICUBIC))
    return (k - k.mean()) / k.std()


def light(height):
    """Diffuse and highlight for a height map lit from the upper left."""
    gy, gx = np.gradient(height)
    n = np.stack([-gx, -gy, np.ones_like(height)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    to = np.array([-0.42, -0.40, 0.82])
    to /= np.linalg.norm(to)
    half = to + np.array([0, 0, 1])
    half /= np.linalg.norm(half)
    return np.clip(n @ to, 0, 1), np.clip(n @ half, 0, 1)


def spine(binding):
    r = np.random.default_rng(7)
    h, w = H * S, W * S
    y, x = np.mgrid[0:h, 0:w] / S
    u = (x - W / 2) / (W / 2)
    # A rounded back, a groove each side where the boards hinge, then the board edges.
    z = W * 0.17 * np.sqrt(np.clip(1 - (u * 0.93) ** 2, 0, 1))
    e = np.minimum(x, W - x)
    z -= 1.5 * np.exp(-(((e - 4.2) / 1.25) ** 2)) + 1.1 * np.exp(-((e / 0.7) ** 2)) + 1.2 * np.exp(-(((H - y) / 0.8) ** 2))
    tint = np.ones_like(x)
    if binding == "leather":
        for band in (14, 34, H - 47, H - 14):
            z += 2.1 * np.exp(-(np.abs((y - band) / 2.5) ** 3))
        z += 0.085 * np.abs(fine(r, h, w, 5, 5)) + 0.03 * fine(r, h, w, 2.4, 2.4)
        tint += 0.035 * fine(r, h, w, 60, 60)
    elif binding == "cloth":
        weave = fine(r, h, w, 1.6, 14) + fine(r, h, w, 14, 1.6)
        z += 0.028 * weave
        tint += 0.022 * weave
    else:
        tint += 0.012 * fine(r, h, w, 3, 3)
    d, sp = light(z * S * 0.9)
    k = tint * (0.50 + 0.66 * d) * (1 - 0.16 * np.exp(-y / 7) - 0.24 * np.exp(-(H - y) / 6))
    white = sp ** (60 if binding == "jacket" else 26) * {"cloth": 0.05, "leather": 0.17, "jacket": 0.20}[binding]
    white += np.clip(k - 1, 0, 1) * 0.5
    # The head: a lit lip of cloth, and behind it the woven headband against the pages.
    cap = 0.9 + 2.3 * np.clip(1 - u**2, 0, 1) ** 0.6
    white += np.exp(-(((y - cap - 0.55) / 0.42) ** 2)) * 0.42
    alpha = np.clip(np.maximum(1 - k, white), 0, 1)
    rgb = np.repeat((white / np.maximum(alpha, 1e-3))[..., None], 3, -1) * 255
    stripe = np.floor(x / 1.15) % 2
    shade = (0.42 + 0.58 * np.clip(np.clip((cap - y) / 1.9, 0, 1) * 1.6, 0, 1)) * (1 - 0.35 * np.abs(u) ** 3)
    band = np.array([234, 219, 187]) * shade[..., None]
    on = np.clip((cap - y) * S + 0.5, 0, 1)
    rgb = rgb * (1 - on[..., None]) + band * on[..., None]
    alpha = alpha * (1 - on) + np.where(stripe > 0, 1, 0.55) * on
    out = np.dstack([np.clip(rgb, 0, 255), alpha * 255]).astype("uint8")
    Image.fromarray(out, "RGBA").save(OUT / f"{binding}.webp", quality=88, alpha_quality=90, method=6)


def grain():
    r = np.random.default_rng(3)
    g = fine(r, 84, 1560, 190, 3) * 0.6 + fine(r, 84, 1560, 60, 1.3) * 0.4
    a = np.clip(np.abs(g) * 26, 0, 70)
    rgb = [np.where(g > 0, 255, 40), np.where(g > 0, 240, 22), np.where(g > 0, 215, 6)]
    Image.fromarray(np.dstack([*rgb, a]).astype("uint8"), "RGBA").save(OUT / "grain.webp", quality=80, method=6)


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    for b in ("cloth", "leather", "jacket"):
        spine(b)
    grain()
    print(*(f"{p.name} {p.stat().st_size // 1024} KB" for p in sorted(OUT.glob("*.webp"))), sep="\n")

#!/usr/bin/env python3
"""App icon styles (Settings › Appearance › App Icon): one source for the in-app previews
(assets/app-icons/<id>.svg) and the Android launcher drawables (adaptive background + foreground).

Run from ui/: python3 tool/app_icons.py
"""
import math
import os

# Golpo, in the 108-unit adaptive icon square (same transform as drawable/ic_launcher_foreground.xml).
CAT = ("M 127 72 Q 125 58 137 63 L 166 89 Q 180 85 194 89 L 223 63 Q 235 58 233 72 C 233 110 240 162 210 182 "
       "C 230 206 252 236 256 262 Q 257 268 264 268 L 278 268 C 306 268 324 286 324 314 L 324 352 L 305 338 "
       "L 286 352 L 286 316 Q 286 306 276 306 L 126 306 C 104 306 92 294 96 272 C 101 240 130 206 150 182 "
       "C 120 162 127 110 127 72 Z")
SCALE, SHIFT = 0.17, 19.66


def circle(cx, cy, r):
    return f"M {cx - r:.2f} {cy:.2f} a {r:.2f} {r:.2f} 0 1 0 {2 * r:.2f} 0 a {r:.2f} {r:.2f} 0 1 0 {-2 * r:.2f} 0 Z"


def halftone(grow_down):
    """Dots on a 7-unit grid, bigger toward the bottom (or the top)."""
    out = []
    for row in range(16):
        y = 3.5 + row * 7
        t = min(1.0, max(0.0, y / 108 if grow_down else 1 - y / 108))
        r = 0.4 + 2.7 * t ** 1.6
        if r < 0.55:
            continue
        for col in range(16):
            x = 3.5 + col * 7 + (3.5 if row % 2 else 0)
            out.append(circle(x, y, r))
    return " ".join(out)


def stars():
    pts = [(22, 24, 1.1), (36, 14, 0.8), (82, 20, 1.0), (91, 38, 0.7), (16, 48, 0.8), (70, 12, 0.6),
           (28, 36, 0.5), (96, 56, 0.9), (12, 70, 0.6), (58, 18, 0.5)]
    return " ".join(circle(x, y, r) for x, y, r in pts)


def crescent(cx, cy, r):
    # Outer circle arc, then an inner arc offset to the right: a crescent opening right.
    a = math.radians(62)
    x1, y1 = cx + r * math.cos(a), cy - r * math.sin(a)
    x2, y2 = cx + r * math.cos(a), cy + r * math.sin(a)
    return (f"M {x1:.2f} {y1:.2f} A {r} {r} 0 1 0 {x2:.2f} {y2:.2f} "
            f"A {r * 0.78:.2f} {r * 0.78:.2f} 0 1 1 {x1:.2f} {y1:.2f} Z")


BOOK = "M 33 70 Q 43.5 66 54 70.5 Q 64.5 66 75 70 L 75 77 Q 64.5 73.5 54 77.5 Q 43.5 73.5 33 77 Z"

# id, label, background layers, foreground layers. A layer: (kind, path, paint)
#   paint: '#RRGGBB' | ('linear', x1, y1, x2, y2, c1, c2) | ('radial', cx, cy, r, c1, c2) ; kind 'fill' | ('stroke', w)
ICONS = [
    ("paper", "Paper",
     [("fill", "M0 0H108V108H0Z", "#9C4128")],
     [("fill", "CAT", "#FFF8EC")]),
    ("ember", "Ember",
     [("fill", "M0 0H108V108H0Z", ("linear", 0, 0, 108, 108, "#F29A52", "#A8402A")),
      ("fill", "M0 0H108V108H0Z", ("radial", 30, 22, 70, "#40FFE3B0", "#00FFE3B0"))],
     [("fill", "CAT+2", "#33571A0E"), ("fill", "CAT", "#FFF6E8")]),
    ("halftone", "Halftone",
     [("fill", "M0 0H108V108H0Z", "#F6F1E7"), ("fill", halftone(True), "#D9A48F")],
     [("fill", "CAT", "#9C4128")]),
    ("halftone-dark", "Halftone Dark",
     [("fill", "M0 0H108V108H0Z", "#121016"), ("fill", halftone(False), "#6E5226")],
     [("fill", "CAT", "#F5B54A")]),
    ("night", "Night",
     [("fill", "M0 0H108V108H0Z", ("linear", 54, 0, 54, 108, "#1A2238", "#3B4C7E")),
      ("fill", stars(), "#CCF3EEE8"), ("fill", crescent(72, 33, 7), "#F5D58A")],
     [("fill", "CAT", "#F3EEE8")]),
    ("ink", "Ink",
     [("fill", "M0 0H108V108H0Z", "#FBF7EF")],
     [("fill", BOOK, "#F0DDD2"), (("stroke", 1.6), BOOK, "#9C4128"), ("fill", "CAT-7", "#FBF7EF"),
      (("stroke", 13), "CAT-7", "#1E1A15")]),
]


def cat_layer(path):
    """CAT is drawn in the 108 square through the group transform; CAT+2 is its shadow, 2 units lower."""
    if path.startswith("CAT"):
        dy = float(path[3:] or 0)  # "CAT+2": 2 units lower, "CAT-3": 3 higher
        return CAT, f"translate({SHIFT} {SHIFT + dy}) scale({SCALE})", (SHIFT, SHIFT + dy)
    return path, None, None


def argb(c):
    """'#AARRGGBB' or '#RRGGBB' → SVG colour + opacity."""
    c = c.lstrip("#")
    if len(c) == 8:
        return "#" + c[2:], int(c[:2], 16) / 255
    return "#" + c, 1.0


def svg(icon_id, bg, fg):
    defs, body = [], []
    for i, (kind, path, paint) in enumerate(bg + fg):
        d, transform, _ = cat_layer(path)
        if isinstance(paint, tuple):
            gid = f"g{i}"
            if paint[0] == "linear":
                _, x1, y1, x2, y2, c1, c2 = paint
                (a, oa), (b, ob) = argb(c1), argb(c2)
                defs.append(f'<linearGradient id="{gid}" gradientUnits="userSpaceOnUse" x1="{x1}" y1="{y1}" x2="{x2}" '
                            f'y2="{y2}"><stop offset="0" stop-color="{a}" stop-opacity="{oa}"/>'
                            f'<stop offset="1" stop-color="{b}" stop-opacity="{ob}"/></linearGradient>')
            else:
                _, cx, cy, r, c1, c2 = paint
                (a, oa), (b, ob) = argb(c1), argb(c2)
                defs.append(f'<radialGradient id="{gid}" gradientUnits="userSpaceOnUse" cx="{cx}" cy="{cy}" r="{r}">'
                            f'<stop offset="0" stop-color="{a}" stop-opacity="{oa}"/>'
                            f'<stop offset="1" stop-color="{b}" stop-opacity="{ob}"/></radialGradient>')
            colour, opacity = f"url(#{gid})", 1.0
        else:
            colour, opacity = argb(paint)
        t = f' transform="{transform}"' if transform else ""
        if kind == "fill":
            body.append(f'<path{t} d="{d}" fill="{colour}" fill-opacity="{opacity:.3f}"/>')
        else:
            w = kind[1]
            body.append(f'<path{t} d="{d}" fill="none" stroke="{colour}" stroke-opacity="{opacity:.3f}" '
                        f'stroke-width="{w}" stroke-linejoin="round"/>')
    # The preview shows what a launcher shows: the middle 72 of the 108 square.
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="72" height="72" viewBox="18 18 72 72">'
            f'<defs>{"".join(defs)}</defs>{"".join(body)}</svg>\n')


def vector(layers):
    paths = []
    for kind, path, paint in layers:
        d, transform, origin = cat_layer(path)
        attrs = f'android:pathData="{d}"'
        if kind == "fill":
            if isinstance(paint, tuple):
                if paint[0] == "linear":
                    _, x1, y1, x2, y2, c1, c2 = paint
                    g = (f'<gradient android:type="linear" android:startX="{x1}" android:startY="{y1}" '
                         f'android:endX="{x2}" android:endY="{y2}" android:startColor="{c1}" android:endColor="{c2}"/>')
                else:
                    _, cx, cy, r, c1, c2 = paint
                    g = (f'<gradient android:type="radial" android:centerX="{cx}" android:centerY="{cy}" '
                         f'android:gradientRadius="{r}" android:startColor="{c1}" android:endColor="{c2}"/>')
                p = (f'<path {attrs}><aapt:attr name="android:fillColor">{g}</aapt:attr></path>')
            else:
                p = f'<path {attrs} android:fillColor="{paint}"/>'
        else:
            p = (f'<path {attrs} android:strokeColor="{paint}" android:strokeWidth="{kind[1]}" '
                 f'android:strokeLineJoin="round"/>')
        if transform:
            p = (f'<group android:scaleX="{SCALE}" android:scaleY="{SCALE}" android:translateX="{origin[0]}" '
                 f'android:translateY="{origin[1]}">{p}</group>')
        paths.append("    " + p)
    return ('<?xml version="1.0" encoding="utf-8"?>\n<!-- Generated by tool/app_icons.py. -->\n'
            '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
            '    xmlns:aapt="http://schemas.android.com/aapt"\n'
            '    android:width="108dp" android:height="108dp"\n'
            '    android:viewportWidth="108" android:viewportHeight="108">\n' + "\n".join(paths) + "\n</vector>\n")


def main():
    res = "android/app/src/main/res"
    os.makedirs("assets/app-icons", exist_ok=True)
    os.makedirs(f"{res}/mipmap", exist_ok=True)
    for icon_id, _, bg, fg in ICONS:
        open(f"assets/app-icons/{icon_id}.svg", "w").write(svg(icon_id, bg, fg))
        if icon_id == "paper":
            continue  # the launcher's own ic_launcher
        n = icon_id.replace("-", "_")
        open(f"{res}/drawable/ic_icon_{n}_bg.xml", "w").write(vector(bg))
        open(f"{res}/drawable/ic_icon_{n}_fg.xml", "w").write(vector(fg))
        open(f"{res}/mipmap-anydpi-v26/ic_launcher_{n}.xml", "w").write(
            '<?xml version="1.0" encoding="utf-8"?>\n<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
            f'    <background android:drawable="@drawable/ic_icon_{n}_bg" />\n'
            f'    <foreground android:drawable="@drawable/ic_icon_{n}_fg" />\n'
            '    <monochrome android:drawable="@drawable/ic_launcher_foreground" />\n</adaptive-icon>\n')
        # Android 7: no adaptive icons, the two layers in a rounded square.
        open(f"{res}/mipmap/ic_launcher_{n}.xml", "w").write(
            '<?xml version="1.0" encoding="utf-8"?>\n<layer-list xmlns:android="http://schemas.android.com/apk/res/android">\n'
            f'    <item android:drawable="@drawable/ic_icon_{n}_bg" />\n'
            f'    <item android:drawable="@drawable/ic_icon_{n}_fg" />\n</layer-list>\n')
    print("\n".join(f"{i}: {label}" for i, label, _, _ in ICONS))


if __name__ == "__main__":
    main()

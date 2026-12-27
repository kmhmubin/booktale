#!/usr/bin/env python3
"""Write ui/assets/licenses.txt: NOTICE, Booktale's licence, the fonts' and every Rust crate's in the Android app.
More > About > Licenses shows it with Flutter's own list. Run after changing Rust dependencies, NOTICE or fonts.

Format, as Flutter's NOTICES: names one per line, a blank line, the text; entries separated by 80 hyphens."""
import json
import re
import subprocess
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
meta = json.loads(subprocess.check_output(
    ["cargo", "metadata", "--format-version=1", "--locked", "--filter-platform=aarch64-linux-android"], cwd=ROOT))
packages = {p["id"]: p for p in meta["packages"]}
nodes = {n["id"]: n for n in meta["resolve"]["nodes"]}

# Everything bt_ffi links: normal dependencies only, no build scripts or tests.
todo, seen = [i for i, p in packages.items() if p["name"] == "bt_ffi"], set()
while todo:
    i = todo.pop()
    if i not in seen:
        seen.add(i)
        todo += [d["pkg"] for d in nodes[i]["deps"] if any(k["kind"] is None for k in d["dep_kinds"])]

names, missing = defaultdict(set), []
for p in (packages[i] for i in seen):
    if p["source"] is None:
        continue  # ours
    folder = Path(p["manifest_path"]).parent
    found = sorted(f for f in folder.iterdir()
                   if f.is_file() and re.match(r"(licen[cs]e|copying|notice|unlicense)", f.name, re.I))
    if not found:
        missing.append(f'{p["name"]} {p["version"]}')
        by = ", ".join(p["authors"]) or f'the {p["name"]} authors'
        names[f'{p["name"]} by {by}\nLicence: {p["license"]}\n{p["repository"] or ""}'.strip()].add(p["name"])
    for f in found:
        names[f.read_text(errors="replace").strip()].add(p["name"])

entries = [(["Booktale"], (ROOT / "NOTICE").read_text()), (["Booktale", "Mihon", "sherpa-onnx"], (ROOT / "LICENSE").read_text())]
entries += [(["Supertonic voices"], (ROOT / "licenses/supertonic-openrail-m.txt").read_text())]
entries += [([f], (ROOT / f"ui/assets/fonts/OFL-{f}.txt").read_text()) for f in ("Inter", "Newsreader", "Noto Serif")]
entries += sorted(((sorted(v), k) for k, v in names.items()), key=lambda e: e[0])
out = ROOT / "ui/assets/licenses.txt"
out.write_text(("\n" + "-" * 80 + "\n").join("\n".join(n) + "\n\n" + t.strip() for n, t in entries) + "\n")
print(f"{len(entries)} entries, {len(seen)} crates, {out.stat().st_size // 1024} KB; no licence file (named instead): {', '.join(sorted(missing)) or 'none'}")

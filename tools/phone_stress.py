#!/usr/bin/env python3
"""Stress-test data for Booktale on a USB-connected Android phone (profile or debug build: needs `run-as`).

  phone_stress.py backup                  save the phone's real library (refuses to overwrite a saved one)
  phone_stress.py seed [options]          the saved library plus test data, installed on the phone
      --books N        N extra library novels with covers and shelves (e.g. 3200)
      --chapters N     one Chinese novel with N chapters (e.g. 12345), read to the middle
      --history        a year of reading over 24 novels with genres, for Statistics and Badges
      --words N        one local book whose chapters each hold N words (e.g. 15000): many paragraphs,
                       one giant paragraph, and Chinese text of the same length
  phone_stress.py restore                 put the real library back and delete the test files
  phone_stress.py fling LABEL [N] [up|down|left|right] [MS]   N swipes, then frame stats (60 Hz: >25 ms =
                   dropped); left/right turn pages in Pages mode

Measuring: use coordinate taps (`adb shell input tap X Y`). `uiautomator dump` switches on the app's
accessibility tree and makes every frame slower until the app restarts. Long gaps between frames on a still
screen are idle time, not jank. Needs Python packages zstandard and Pillow.
"""

import argparse
import colorsys
import hashlib
import json
import random
import shutil
import sqlite3
import subprocess
import sys
import tarfile
import tempfile
import time
from pathlib import Path

PKG = "app.booktale"
HOME = Path.home() / ".cache" / "booktale-stress"
BACKUP = HOME / "backup"
DB_FILES = ["booktale.sqlite", "booktale.sqlite-wal"]
# Test rows live far above real ids, so restore can find their files.
LIB_BASE, HISTORY, BIG_NOVEL, BIG_BOOK = 900_000, 980_000, 990_000, 990_001
TMP = "/data/local/tmp"


def adb(*args: str, out: bool = False) -> bytes:
    r = subprocess.run(["adb", *args], check=True, capture_output=True)
    return r.stdout if out else b""


def run_as(cmd: str) -> bytes:
    return adb("shell", f"run-as {PKG} sh -c '{cmd}'", out=True)


def backup(_: argparse.Namespace) -> None:
    if (BACKUP / DB_FILES[0]).exists():
        sys.exit(f"A backup is already saved in {BACKUP}. Restore it (or move it away) first.")
    BACKUP.mkdir(parents=True, exist_ok=True)
    adb("shell", "am", "force-stop", PKG)
    on_phone = run_as("ls files/db").decode().split()
    for f in DB_FILES:
        if f in on_phone:  # no -wal when SQLite has just checkpointed
            (BACKUP / f).write_bytes(adb("exec-out", f"run-as {PKG} cat files/db/{f}", out=True))
    print(f"Saved the real library to {BACKUP}")


def install(db: Path, files: Path | None) -> None:
    adb("shell", "am", "force-stop", PKG)
    adb("push", str(db), f"{TMP}/stress.sqlite")
    cmd = "rm -f files/db/booktale.sqlite-wal files/db/booktale.sqlite-shm"
    cmd += f" && cp {TMP}/stress.sqlite files/db/booktale.sqlite"
    if files:
        adb("push", str(files), f"{TMP}/stress.tar")
        cmd += f" && cd files && tar xf {TMP}/stress.tar"
    run_as(cmd)
    adb("shell", "rm", "-f", f"{TMP}/stress.sqlite", f"{TMP}/stress.tar")


def chapter_file(root: Path, rel: str, title: str, paragraphs: list[str]) -> tuple[str, int]:
    """A downloaded chapter as the app stores it: zstd JSON blocks. Returns (sha256, size)."""
    import zstandard

    blocks: list[dict] = [{"t": "Heading", "text": title}]
    pos = len(title) + 2
    for p in paragraphs:
        blocks.append({"t": "Paragraph", "text": p, "original_start": pos, "original_end": pos + len(p)})
        pos += len(p) + 2
    data = zstandard.ZstdCompressor(level=3).compress(json.dumps({"v": 1, "blocks": blocks}, ensure_ascii=False).encode())
    (root / rel).parent.mkdir(parents=True, exist_ok=True)
    (root / rel).write_bytes(data)
    return hashlib.sha256(data).hexdigest(), len(data)


def seed(a: argparse.Namespace) -> None:
    if not (BACKUP / DB_FILES[0]).exists():
        sys.exit("Run `backup` first: seeding starts from the saved real library.")
    random.seed(1)
    work = Path(tempfile.mkdtemp(dir=HOME))
    files = work / "files"
    db = work / "booktale.sqlite"
    for f in DB_FILES:
        if (BACKUP / f).exists():
            shutil.copy(BACKUP / f, work / f)
    c = sqlite3.connect(db)
    now = int(time.time())
    next_chapter = (c.execute("SELECT max(id) FROM chapters").fetchone()[0] or 0) + 1

    def add_book(book_id, key, title, source, n_chapters, last_read=None, cover=None):
        c.execute(
            "INSERT INTO books(id, book_key, source_id, remote_id, title, author, cover_rel_path, in_library,"
            " total_chapters, added_at, updated_at, last_read_at) VALUES (?,?,?,?,?,?,?,1,?,?,?,?)",
            (book_id, key, source, f"https://example.invalid/{key}" if source else None, title,
             "Stress Test", cover, n_chapters, now, now, last_read),
        )

    if a.books:
        from PIL import Image, ImageDraw

        words = "shadow star sword lord ghost dragon empire return saint villain academy hunter tower abyss".split()
        rows = []
        for i in range(a.books):
            b = LIB_BASE + i
            title = " ".join(random.choice(words).title() for _ in range(random.randint(2, 5))) + f" {i}"
            n = random.choice([3, 20, 80, 150, 300, 600, 1200])
            cover = f"seedcovers/{b}.jpg"
            im = Image.new("RGB", (240, 360), tuple(int(x * 255) for x in colorsys.hsv_to_rgb(random.random(), 0.5, 0.7)))
            ImageDraw.Draw(im).rectangle((20, 40, 220, 120), fill=(240, 240, 230))
            (files / "seedcovers").mkdir(parents=True, exist_ok=True)
            im.save(files / cover, quality=75)
            read = random.random() < 0.4
            add_book(b, f"stress:{b}", title, random.choice(["site-one", "site-two", None]), n,
                     now - random.randint(0, 10**7) if read else None, cover)
            upto = random.randint(0, n) if read else -1
            for k in range(n):
                rows.append((next_chapter, b, k, f"Chapter {k + 1}", 1 if k < upto else 0, f"stress/{k}", now))
                next_chapter += 1
        c.executemany(
            "INSERT INTO chapters(id, book_id, chapter_index, title, is_read, content_rel_path, fetched_at)"
            " VALUES (?,?,?,?,?,?,?)", rows)
        for j, name in enumerate(["Favourites", "Cultivation", "Litrpg", "On Hold", "Done"]):
            c.execute("INSERT INTO shelves(id, name, sort_order, created_at, updated_at) VALUES (?,?,?,?,?)",
                      (LIB_BASE + j, f"{name} (test)", 100 + j, now, now))
        c.executemany("INSERT INTO book_shelves(book_id, shelf_id, added_at) VALUES (?,?,?)",
                      [(LIB_BASE + i, LIB_BASE + i % 5, now) for i in range(0, a.books, 2)])
        print(f"{a.books} library novels")

    zh = "修炼 剑气 天地 灵根 宗门 长老 弟子 丹药 境界 突破 秘境 妖兽 雷劫 神识 法宝".split()
    if a.chapters:
        n, b, mid = a.chapters, BIG_NOVEL, a.chapters // 2
        add_book(b, "stress:novel", f"万古神帝 ({n} chapters)", "site-one", n, now)
        downloaded = set(range(300)) | set(range(mid - 100, mid + 100)) | set(range(n - 50, n))
        rows, first = [], next_chapter
        for k in range(n):
            title = f"第{k + 1}章 " + "".join(random.choice(zh) for _ in range(random.randint(2, 5)))
            rel = sha = size = None
            if k in downloaded:
                rel = f"content/{b}/{k + 1}.zst"
                paras = ["".join(random.choice(zh) for _ in range(60)) + "。" for _ in range(40)]
                sha, size = chapter_file(files, rel, title, paras)
            rows.append((next_chapter, b, k, title, 1 if k < mid else 0, rel, sha, size, now))
            next_chapter += 1
        c.executemany(
            "INSERT INTO chapters(id, book_id, chapter_index, title, is_read, content_rel_path, content_sha256,"
            " byte_size, fetched_at) VALUES (?,?,?,?,?,?,?,?,?)", rows)
        c.execute("INSERT INTO reading_progress(book_id, chapter_id, furthest_chapter_index, paragraph_index,"
                  " char_offset, fraction, updated_at) VALUES (?,?,?,0,0,0,?)", (b, first + mid, mid, now))
        print(f"a {n}-chapter novel, read to chapter {mid + 1}")

    if a.words:
        en = ("the sword saint walked through the ruined city while ancient bells rang over the frozen river and "
              "nobody in the sect remembered his name").split()
        w, b = a.words, BIG_BOOK

        def english(count):
            return " ".join(random.choice(en) for _ in range(count))

        chapters = [
            (f"{w} words in paragraphs", [english(120) + "." for _ in range(w // 120)]),
            (f"{w} words in one paragraph", [english(w) + "."]),
            (f"{w} Chinese words", ["".join(random.choice(zh) for _ in range(90)) + "。" for _ in range(w // 90)]),
            (f"{w} words, one-line paragraphs", [english(8) + "." for _ in range(w // 8)]),
        ]
        add_book(b, "stress:big", f"Huge Chapters ({w} words)", None, len(chapters), now + 1)
        for k, (title, paras) in enumerate(chapters):
            rel = f"content/{b}/{k + 1}.zst"
            sha, size = chapter_file(files, rel, title, paras)
            c.execute("INSERT INTO chapters(id, book_id, chapter_index, title, word_count, content_rel_path,"
                      " content_sha256, byte_size, fetched_at) VALUES (?,?,?,?,?,?,?,?,?)",
                      (next_chapter, b, k, title, w, rel, sha, size, now))
            next_chapter += 1
        print(f"a book of {len(chapters)} chapters with {w} words each")

    if a.history:
        genres = [["Fantasy", "Adventure"], ["Cultivation", "Action"], ["Mystery", "Fantasy"], ["Slice of Life", "Romance"],
                  ["Romance"], ["Sci-Fi", "Action"], []]
        names = ("Tower of Small Hours|Ninth Gate Sect|The Paper Dragon|Salt and Iron|Winter Court|Old Star Inn|Moon Over Vale|"
                 "The Lantern Keeper|A Quiet Regression|Clockwork Orchard|River Sutra|Glass Empire").split("|")
        novels = []
        for i in range(24):
            b, n = HISTORY + i, random.choice([40, 90, 200, 600])
            add_book(b, f"stress:history{i}", names[i % 12] + (" II" if i > 11 else ""), None, n, now - i * 86400)
            c.execute("INSERT INTO novel_meta(book_id, genres, fetched_at) VALUES (?,?,?)", (b, json.dumps(genres[random.randrange(7)]), now))
            c.executemany(
                "INSERT INTO chapters(id, book_id, chapter_index, title, word_count, fetched_at) VALUES (?,?,?,?,?,?)",
                [(next_chapter + k, b, k, f"Chapter {k + 1}", 1800, now) for k in range(n)])
            novels.append([b, next_chapter, n, 0])
            next_chapter += n
        for back in range(364, -1, -1):
            day = time.strftime("%Y-%m-%d", time.localtime(now - back * 86400))
            if back > 24 and random.random() < 0.3:
                continue
            # One novel at a time, three in turn; the first ones get the most.
            for novel in random.sample(novels[(364 - back) // 46 * 3:][:3], random.randint(1, 2)):
                b, first, n, read = novel
                hour = random.choice([7, 8, 13, 19, 20, 21, 21, 22, 22, 23, 0])
                secs = random.randint(600, 3000) if back else 1320
                c.execute("INSERT OR REPLACE INTO reading_time(day, hour, book_id, seconds, listened) VALUES (?,?,?,?,?)",
                          (day, hour, b, secs, secs if random.random() < 0.1 else 0))
                upto = min(n, read + secs // 400)
                c.executemany("INSERT INTO chapter_reads(chapter_id, book_id, day) VALUES (?,?,?)",
                              [(first + k, b, day) for k in range(read, upto)])
                c.execute("UPDATE chapters SET is_read = 1 WHERE book_id = ? AND chapter_index < ?", (b, upto))
                novel[3] = upto
        print("a year of reading")

    c.commit()
    c.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    c.close()
    tar = None
    if files.exists():
        tar = work / "files.tar"
        with tarfile.open(tar, "w") as t:
            for p in files.iterdir():
                t.add(p, arcname=p.name)
    install(db, tar)
    shutil.rmtree(work)
    print("Installed. Open the app; the first start also builds any new database indexes.")


def restore(_: argparse.Namespace) -> None:
    if not (BACKUP / DB_FILES[0]).exists():
        sys.exit(f"No saved library in {BACKUP}.")
    adb("shell", "am", "force-stop", PKG)
    saved = [f for f in DB_FILES if (BACKUP / f).exists()]
    for f in saved:
        adb("push", str(BACKUP / f), f"{TMP}/{f}")
    run_as(f"rm -rf files/seedcovers files/content/{BIG_NOVEL} files/content/{BIG_BOOK}"
           " && rm -f files/db/booktale.sqlite-shm files/db/booktale.sqlite-wal"
           f" && cp {' '.join(f'{TMP}/{f}' for f in saved)} files/db/")
    adb("shell", "rm", "-f", *[f"{TMP}/{f}" for f in DB_FILES])
    stamp = time.strftime("%Y%m%d-%H%M%S")
    BACKUP.rename(HOME / f"restored-{stamp}")  # kept, so a mistake can still be undone
    print(f"Restored the real library (the saved copy moved to {HOME}/restored-{stamp}).")


def layer() -> str:
    out = adb("shell", "dumpsys", "SurfaceFlinger", "--list", out=True).decode()
    return next(l.strip() for l in out.splitlines() if f"SurfaceView[{PKG}/{PKG}." in l and "(BLAST)" in l)


def fling(a: argparse.Namespace) -> None:
    lay = layer()
    d: list[float] = []
    for _ in range(a.n):  # SurfaceFlinger keeps 128 frames: read after every swipe
        adb("shell", "dumpsys", "SurfaceFlinger", "--latency-clear", f"'{lay}'")
        x0, y0, x1, y1 = {"up": (360, 1100, 360, 420), "down": (360, 420, 360, 1100),  # clear of header and banner
                          "left": (650, 800, 80, 800), "right": (80, 800, 650, 800)}[a.dir]
        adb("shell", "input", "swipe", str(x0), str(y0), str(x1), str(y1), str(a.ms))
        time.sleep(0.8)
        lines = adb("shell", "dumpsys", "SurfaceFlinger", "--latency", f"'{lay}'", out=True).decode().splitlines()
        t = sorted(int(l.split()[1]) for l in lines[1:] if len(l.split()) == 3 and 0 < int(l.split()[1]) < 2**62)
        d += [(b - x) / 1e6 for x, b in zip(t, t[1:]) if (b - x) / 1e6 < 250]
    if not d:
        sys.exit("no frames")
    d.sort()
    bad = sorted((round(x) for x in d if x > 25), reverse=True)
    print(f"{a.label}: frames={len(d) + 1} median={d[len(d) // 2]:.1f}ms max={d[-1]:.1f}ms "
          f"dropped={len(bad)} ({100 * len(bad) / len(d):.0f}%) worst={bad[:8]}")


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("backup").set_defaults(f=backup)
    s = sub.add_parser("seed")
    s.add_argument("--books", type=int, default=0)
    s.add_argument("--chapters", type=int, default=0)
    s.add_argument("--words", type=int, default=0)
    s.add_argument("--history", action="store_true")
    s.set_defaults(f=seed)
    sub.add_parser("restore").set_defaults(f=restore)
    f = sub.add_parser("fling")
    f.add_argument("label")
    f.add_argument("n", type=int, nargs="?", default=10)
    f.add_argument("dir", choices=["up", "down", "left", "right"], nargs="?", default="up")  # left: next page
    f.add_argument("ms", type=int, nargs="?", default=50)
    f.set_defaults(f=fling)
    a = p.parse_args()
    HOME.mkdir(parents=True, exist_ok=True)
    a.f(a)


if __name__ == "__main__":
    main()

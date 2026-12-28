"""Synthetic books for ui/integration_test/formats_test.dart: every format but PDF, with sizes up to 400 MB and 5,000
chapters.

    python3 tools/make_test_books.py <out dir> <part>     part: small big400 many5000 mobi fb2 txt djvu

Parts don't depend on each other, so run them side by side. Needs pycairo, Pillow and ffmpeg; djvu also uses cargo.
"""
import base64, io, json, os, random, struct, subprocess, sys, zipfile
from PIL import Image, ImageDraw
D = sys.argv[1].rstrip('/') + '/'
os.makedirs(D, exist_ok=True)
W = 'the river house morning walked quietly under old stone bridge while nobody came because rain had fallen over fields and people waited beside water for news from town where children played until evening light turned gold then everyone went home carrying bread lamps letters stories about winter'.split()

def paras(seed, n):
    r = random.Random(seed)
    return [' '.join(r.choice(W) for _ in range(r.randint(25, 60))).capitalize() + '.' for _ in range(n)]

def photo(seed, w=1200, h=1700, fmt='JPEG', **kw):
    r = random.Random(seed)
    im = Image.effect_noise((w // 2, h // 2), 60).resize((w, h)).convert('RGB')
    d = ImageDraw.Draw(im)
    for _ in range(25):
        x, y = r.randrange(w), r.randrange(h)
        d.ellipse((x, y, x + r.randrange(20, w // 2), y + r.randrange(20, h // 3)), fill=tuple(r.randrange(256) for _ in range(3)))
    d.text((w // 20, h // 20), f'PICTURE {seed}', fill='black', font_size=w // 10)
    b = io.BytesIO()
    if fmt.startswith('yuv'):  # AVIF: not in every Pillow
        im.save(b, 'PNG')
        return subprocess.run('ffmpeg -loglevel error -y -i - -frames:v 1 -c:v libaom-av1 -still-picture 1 -pix_fmt ' + fmt + ' /tmp/bt.avif && cat /tmp/bt.avif && rm /tmp/bt.avif', shell=True, check=True, input=b.getvalue(), capture_output=True).stdout
    im.save(b, fmt, **kw)
    return b.getvalue()

def page(body, title='x', head=''):
    return f'<?xml version="1.0" encoding="utf-8"?><!DOCTYPE html><html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>{title}</title>{head}</head><body>{body}</body></html>'

def epub(path, title, chapters, pictures=(), version='3.0', meta='', extra=(), ncx=False, spine_attr=''):
    """chapters: (title, body); pictures: (name, type, bytes maker, properties)."""
    z = zipfile.ZipFile(D + path, 'w', zipfile.ZIP_DEFLATED)
    z.writestr('mimetype', 'application/epub+zip', zipfile.ZIP_STORED)
    z.writestr('META-INF/container.xml', '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
    items = [f'<item id="c{i}" href="c{i}.xhtml" media-type="application/xhtml+xml"/>' for i in range(len(chapters))]
    items += [f'<item id="p{i}" href="{n}" media-type="{t}"{f" properties={chr(34)}{p}{chr(34)}" if p else ""}/>' for i, (n, t, _, p) in enumerate(pictures)]
    if ncx:
        items.append('<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>'); spine_attr += ' toc="ncx"'
        points = ''.join(f'<navPoint id="n{i}" playOrder="{i+1}"><navLabel><text>{t}</text></navLabel><content src="c{i}.xhtml"/></navPoint>' for i, (t, _) in enumerate(chapters))
        z.writestr('OEBPS/toc.ncx', f'<?xml version="1.0"?><ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><navMap>{points}</navMap></ncx>')
    else:
        items.append('<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>')
        z.writestr('OEBPS/nav.xhtml', page('<nav epub:type="toc"><ol>' + ''.join(f'<li><a href="c{i}.xhtml">{t}</a></li>' for i, (t, _) in enumerate(chapters)) + '</ol></nav>'))
    refs = ''.join(f'<itemref idref="c{i}"/>' for i in range(len(chapters)))
    z.writestr('OEBPS/content.opf', f'<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="{version}" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf"><dc:identifier id="id">{path}</dc:identifier><dc:title>{title}</dc:title><dc:language>en</dc:language>{meta}</metadata><manifest>{"".join(items)}</manifest><spine{spine_attr}>{refs}</spine></package>')
    for i, (_, body) in enumerate(chapters):
        z.writestr(f'OEBPS/c{i}.xhtml', body if body.startswith('<?xml') else page(body))
    for n, _, make, _ in pictures:
        z.writestr('OEBPS/' + n, make(), zipfile.ZIP_STORED)
    z.close()

def text_chapters(n, k=20):
    return [(f'Chapter {i+1}: {W[i % len(W)].title()}', f'<h2>Chapter {i+1}: {W[i % len(W)].title()}</h2>' + ''.join(f'<p>{p}</p>' for p in paras(i, k))) for i in range(n)]

def small():
    cover = ('cover.jpg', 'image/jpeg', lambda: photo(1, 600, 900), '')
    epub('epub2.epub', 'Second Edition', text_chapters(8), [cover], '2.0', '<dc:creator opf:role="aut">Ann Author</dc:creator><meta name="cover" content="p0"/>', ncx=True)
    svg = '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 600 900"><image width="600" height="900" xlink:href="%s"/></svg>'
    modern = [
        ('Pictures', '<h1>Pictures</h1><p>WebP next.</p><p><img src="a.webp" alt=""/></p><p>AVIF next.</p><p><picture><source srcset="b.avif"/><img src="b.avif" alt=""/></picture></p><p><img src="e.avif" alt=""/></p><p>PNG in a drawing next.</p>' + svg % 'c.png' + '<p>A drawing next.</p><p><img src="d.svg" alt=""/></p>'),
        ('Formulas', '<h1>Formulas</h1><p>Mass and energy: <math xmlns="http://www.w3.org/1998/Math/MathML" alttext="E = mc²"><mi>E</mi></math>.</p><p>Without words: <math xmlns="http://www.w3.org/1998/Math/MathML"><mi>a</mi><mo>+</mo><mi>b</mi></math>.</p>'),
        ('Notes', '<h1>Notes</h1><p>A word<a epub:type="noteref" href="#n1">1</a> with a note.</p><aside epub:type="footnote" id="n1"><p>The note itself.</p></aside><details><summary>More</summary><p>Hidden words.</p></details><p><ruby>漢<rt>かん</rt></ruby>字 and <bdo dir="rtl">right to left</bdo>.</p>'),
    ]
    epub('epub33.epub', 'Third Edition', modern, [('a.webp', 'image/webp', lambda: photo(2, 600, 400, 'WEBP'), ''), ('b.avif', 'image/avif', lambda: photo(3, 600, 400, 'yuv420p'), ''), ('e.avif', 'image/avif', lambda: photo(5, 600, 400, 'yuv444p'), ''), ('c.png', 'image/png', lambda: photo(4, 300, 450, 'PNG'), ''), ('d.svg', 'image/svg+xml', lambda: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 300 120"><rect width="300" height="120" rx="12" fill="#2b6f77"/><circle cx="150" cy="60" r="40" fill="#f5b72e"/></svg>', ''), ('cover.jpg', 'image/jpeg', lambda: photo(1, 600, 900), 'cover-image')],
         '3.0', '<dc:creator id="a">Bea Writer</dc:creator><meta refines="#a" property="role" scheme="marc:relators">aut</meta><meta property="dcterms:modified">2026-01-01T00:00:00Z</meta><meta property="schema:accessMode">textual</meta>')
    epub('comic.epub', 'Picture Pages', [(f'Page {i+1}', f'<div>{svg % f"p{i}.jpg"}</div>' if i % 2 else f'<div><img src="p{i}.jpg" alt=""/></div>') for i in range(40)],
         [(f'p{i}.jpg', 'image/jpeg', lambda i=i: photo(i, 800, 1200), 'cover-image' if i == 0 else '') for i in range(40)], '3.0', '<meta property="rendition:layout">pre-paginated</meta>')
    fb2('small.fb2', 6, 3)
    with zipfile.ZipFile(D + 'zipped.fb2.zip', 'w', zipfile.ZIP_DEFLATED) as z:
        z.write(D + 'small.fb2', 'small.fb2')
    mobi('small.mobi', 8, 3)
    open(D + 'words.docx', 'wb').write(b'PK\x03\x04nope')
    open(D + 'broken.mobi', 'wb').write(open(D + 'small.mobi', 'rb').read()[:9000])
    open(D + 'broken.epub', 'wb').write(open(D + 'epub2.epub', 'rb').read()[:9000])

def jpegs(n, k=12):
    """n different pictures, from k drawn ones."""
    js = [photo(i + 1) for i in range(k)]
    return lambda i: js[i % k] + b'\0%d' % i

def big400():
    j = jpegs(1000); n = 1000
    ch = [(f'Chapter {c+1}', f'<h2>Chapter {c+1}</h2>' + ''.join(f'<p>{p}</p><img src="p{c*10+i}.jpg" alt=""/>' for i, p in enumerate(paras(c, 10)))) for c in range(100)]
    epub('big400.epub', 'Four Hundred', ch, [(f'p{i}.jpg', 'image/jpeg', lambda i=i: j(i), '') for i in range(n)])

def many5000():
    epub('many5000.epub', 'Five Thousand', text_chapters(5000, 25))

def fb2(name, chapters, pictures, big=False):
    j = jpegs(pictures) if big else lambda i: photo(i + 1, 400, 600)
    with open(D + name, 'w') as f:
        f.write('<?xml version="1.0" encoding="utf-8"?><FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0" xmlns:l="http://www.w3.org/1999/xlink"><description><title-info><author><first-name>Fedor</first-name><last-name>Fiction</last-name></author><book-title>Fiction Book</book-title><coverpage><image l:href="#p0.jpg"/></coverpage><lang>en</lang></title-info></description><body>')
        for c in range(chapters):
            f.write(f'<section><title><p>Chapter {c+1}</p></title>' + ''.join(f'<p>{p}</p>' for p in paras(c, 20)) + (f'<image l:href="#p{c}.jpg"/>' if c < pictures else '') + '</section>')
        f.write('</body>')
        for i in range(pictures):
            f.write(f'<binary id="p{i}.jpg" content-type="image/jpeg">{base64.b64encode(j(i)).decode()}</binary>')
        f.write('</FictionBook>')

def mobi(name, chapters, pictures, big=False):
    j = jpegs(pictures) if big else lambda i: photo(i + 1, 400, 600)
    html = '<html><head><guide></guide></head><body>' + ''.join(
        f'<mbp:pagebreak/><h2>Chapter {c+1}</h2>' + ''.join(f'<p>{p}</p>' for p in paras(c, 20)) + (f'<p><img recindex="{c+1:05}"/></p>' if c < pictures else '') for c in range(chapters)) + '</body></html>'
    raw = html.encode()
    texts = [raw[i:i + 4096] for i in range(0, len(raw), 4096)]
    r0 = bytearray(16 + 264)
    struct.pack_into('>HHIHHHH', r0, 0, 1, 0, len(raw), len(texts), 4096, 0, 0)
    r0[16:20] = b'MOBI'
    first = len(texts) + 1
    title = b'Kindle Book'
    exth = b''.join(struct.pack('>II', k, len(v) + 8) + v for k, v in [(100, b'Kim Kindle'), (503, title), (201, struct.pack('>I', 0))])
    exth = b'EXTH' + struct.pack('>II', len(exth) + 12, 3) + exth
    for at, v in {20: 264, 24: 2, 28: 65001, 36: 6, 80: first, 84: 16 + 264 + len(exth), 88: len(title), 108: first, 128: 0x40, 192: 0xffffffff, 240: 0, 244: 0xffffffff, 248: 0xffffffff, 252: 0xffffffff}.items():
        struct.pack_into('>I', r0, at, v)
    recs = [bytes(r0) + exth + title + b'\0\0'] + texts + [j(i) for i in range(pictures)]
    out = bytearray(b'Kindle_Book'.ljust(60, b'\0') + b'BOOKMOBI' + bytes(8) + struct.pack('>H', len(recs)))
    at = 78 + len(recs) * 8
    for r in recs:
        out += struct.pack('>II', at, 0); at += len(r)
    with open(D + name, 'wb') as f:
        f.write(out)
        for r in recs: f.write(r)

def txt():
    with open(D + 'big.txt', 'w') as f:
        for c in range(3000):
            f.write(f'Chapter {c+1}\n\n' + '\n\n'.join(paras(c, 40)) + '\n\n')

def djvu():
    import cairo
    P = D + 'djvu-pages/'
    os.makedirs(P, exist_ok=True)
    w, h = 1700, 2600  # 300 dpi
    for n in range(10):
        s = cairo.ImageSurface(cairo.FORMAT_RGB24, w, h); c = cairo.Context(s)
        color = n in (4, 7)
        c.set_source_rgb(*((.97, .94, .86) if color else (1, 1, 1))); c.paint(); c.set_source_rgb(0, 0, 0)
        c.select_font_face('Serif'); lines = []; y = 260
        if n == 0:
            im = Image.open(io.BytesIO(photo(9, w, h))).convert('RGB')
        else:
            if color: c.set_source_rgb(.6, .1, .1)
            size = 70
            for i, p in enumerate([f'Page {n} of the scanned book'] + paras(n, 9)):
                c.set_font_size(size); x = 170; line = []
                for word in p.split():
                    a = c.text_extents(word).x_advance
                    if x + a > w - 170:
                        lines.append(line); line = []; x = 170; y += int(size * 1.35)
                    if y > h - 200: break
                    c.move_to(x, y); c.show_text(word)
                    line.append([word, int(x), int(y - size * .75), int(a), int(size)]); x += a + size * .28
                lines.append(line); y += int(size * 1.9); size = 42; c.set_source_rgb(0, 0, 0)
                if y > h - 200: break
            im = Image.frombuffer('RGB', (w, h), bytes(s.get_data()), 'raw', 'BGRX', s.get_stride(), 1)
            if not color: im = im.convert('L').point(lambda v: 255 if v > 127 else 0).convert('RGB')
        im.save(P + f'{n:02}.ppm'); json.dump([l for l in lines if l], open(P + f'{n:02}.json', 'w'))
    for name, times in [('scan', 1), ('scan3000', 300)]:
        subprocess.run(['cargo', 'test', '-q', '-p', 'bt_ffi', 'make_djvu', '--', '--ignored'], check=True, env={**os.environ, 'PAGES': P, 'OUT': f'{D}{name}.djvu', 'TIMES': str(times)}, stdout=subprocess.DEVNULL)

{'small': small, 'big400': big400, 'many5000': many5000, 'mobi': lambda: mobi('big.mobi', 3000, 400, True), 'fb2': lambda: fb2('big.fb2', 2000, 200, True), 'txt': txt, 'djvu': djvu}[sys.argv[2]]()

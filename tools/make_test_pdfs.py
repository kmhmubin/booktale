"""Synthetic PDFs for ui/integration_test/pdf_test.dart: many kinds, and sizes up to 417 MB and 5,000 pages.

    python3 tools/make_test_pdfs.py <out dir> <part>     part: kinds pdf20 big60 big300 p2000 p5000 poster

Parts don't depend on each other, so run them side by side. Needs pycairo, Pango (gi), Pillow and Ghostscript.
"""
import cairo, random, sys, os, subprocess, io, math
from PIL import Image, ImageDraw, ImageFilter
D=sys.argv[1].rstrip('/')+'/'; os.makedirs(D,exist_ok=True)
W='the river house morning walked quietly under old stone bridge while nobody came because rain had fallen over fields and people waited beside water for news from town where children played until evening light turned gold then everyone went home carrying bread lamps letters stories about winter'.split()
def para(r,n=70):
    out=[]
    while n>0:
        k=r.randint(7,16); s=[r.choice(W) for _ in range(k)]; s[0]=s[0].capitalize(); out.append(' '.join(s)+'.'); n-=k
    return ' '.join(out)
def wrap(c,t,w,first=0):
    lines=[];cur='';room=w-first
    for word in t.split():
        x=(cur+' '+word).strip()
        if c.text_extents(x).x_advance>room and cur: lines.append(cur);cur=word;room=w
        else: cur=x
    return lines+[cur]
def novel(path,chapters,pages_per,outline=True,size=(420,595),headings=True,cols=1,font='Serif',header=True,version=None):
    s=cairo.PDFSurface(D+path,*size)
    if version: s.restrict_to_version(version)
    c=cairo.Context(s); r=random.Random(1); n=0; W0,H=size; m=48
    for ch in range(1,chapters+1):
        for pg in range(pages_per):
            n+=1; y=70
            c.select_font_face(font); 
            if header: c.set_font_size(8); c.move_to(W0/2-40,34); c.show_text('THE LONG ROAD HOME')
            if pg==0:
                if outline: s.add_outline(cairo.PDF_OUTLINE_ROOT,f'Chapter {ch}: {W[ch%len(W)].title()}',f'page={n} pos=[0 60]',0)
                if headings: c.set_font_size(18); c.move_to(m,y+20); c.show_text(f'Chapter {ch}: {W[ch%len(W)].title()}'); y+=60
            c.set_font_size(11); cw=(W0-2*m-(cols-1)*20)/cols
            for col in range(cols):
                x=m+col*(cw+20); yy=y
                while yy<H-70:
                    for i,l in enumerate(wrap(c,para(r,40),cw,16)):
                        if yy>=H-60: break
                        c.move_to(x+(16 if i==0 else 0),yy); c.show_text(l); yy+=15
            c.set_font_size(9); c.move_to(W0/2-5,H-28); c.show_text(str(n)); c.show_page()
    s.finish()
def photo(seed,w,h):
    r=random.Random(seed); im=Image.effect_noise((w//2,h//2),60).resize((w,h)).convert('RGB'); d=ImageDraw.Draw(im)
    for _ in range(25):
        x,y=r.randrange(w),r.randrange(h); d.ellipse((x,y,x+r.randrange(50,w//2),y+r.randrange(50,h//3)),fill=tuple(r.randrange(256) for _ in range(3)))
    d.text((60,60),f'SCAN {seed}',fill='black',font_size=120); return im
def scans(path,n,w,h,q=85,uniq=12):
    js=[]
    for i in range(uniq): b=io.BytesIO(); photo(i+1,w,h).save(b,'JPEG',quality=q); js.append(b.getvalue())
    f=open(D+path,'wb'); off=[]; f.write(b'%PDF-1.4\n')
    def obj(b): off.append(f.tell()); f.write(b'%d 0 obj\n'%len(off)+b+b'\nendobj\n')
    obj(b'<</Type/Catalog/Pages 2 0 R>>'); obj(b'<</Type/Pages/Count %d/Kids[%s]>>'%(n,b' '.join(b'%d 0 R'%(3+3*i) for i in range(n))))
    for i in range(n):
        k=3+3*i; j=js[i%uniq]+(b'\0%d'%i) # each page its own image, as real scans
        obj(b'<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Contents %d 0 R/Resources<</XObject<</I %d 0 R>>>>>>'%(k+1,k+2))
        obj(b'<</Length 27>>stream\nq 612 0 0 792 0 0 cm /I Do Q\nendstream')
        obj(b'<</Type/XObject/Subtype/Image/Width %d/Height %d/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/DCTDecode/Length %d>>stream\n'%(w,h,len(j))+j+b'\nendstream')
    x=f.tell(); f.write(b'xref\n0 %d\n0000000000 65535 f \n'%(len(off)+1)+b''.join(b'%010d 00000 n \n'%o for o in off)+b'trailer<</Size %d/Root 1 0 R>>\nstartxref\n%d\n%%%%EOF'%(len(off)+1,x)); f.close()
def script(path,font,text,rtl=False,size=(420,595)):
    import gi; gi.require_version('PangoCairo','1.0'); from gi.repository import Pango,PangoCairo
    s=cairo.PDFSurface(D+path,*size); c=cairo.Context(s)
    for pg in range(6):
        c.move_to(48,60); l=PangoCairo.create_layout(c); l.set_width(int((size[0]-96)*Pango.SCALE)); l.set_wrap(Pango.WrapMode.WORD_CHAR); l.set_font_description(Pango.FontDescription(font+' 12')); l.set_text(text(pg),-1); PangoCairo.show_layout(c,l); c.show_page()
    s.finish()
def gs(*a): subprocess.run(['gs','-q','-dNOPAUSE','-dBATCH','-sDEVICE=pdfwrite',*a],check=True)
def kinds():
    novel('outline.pdf',12,5); novel('headings.pdf',12,5,outline=False); novel('plain.pdf',1,45,outline=False,headings=False)
    novel('columns.pdf',4,5,cols=2,size=(595,842)); novel('v14.pdf',2,3,version=cairo.PDF_VERSION_1_4)
    novel('onepage.pdf',1,1,outline=False)
    s=cairo.PDFSurface(D+'mixed.pdf',420,595); c=cairo.Context(s)
    for i,(w,h) in enumerate([(420,595),(842,595),(200,200),(2384,3370),(300,1400),(420,595)]):
        s.set_size(w,h); c.set_source_rgb(.9,.9,1); c.rectangle(10,10,w-20,h-20); c.fill(); c.set_source_rgb(0,0,0); c.set_font_size(min(w,h)/10); c.move_to(w*.1,h/2); c.show_text(f'Page {i+1} {w}x{h}'); c.show_page()
    s.finish()
    scans('scan.pdf',8,1240,1754); b=lambda pg:'\n'.join(['সেদিন সকালে গ্রামের সবাই নদীর ধারে জড়ো হয়েছিল এবং কেউ কোনো কথা বলছিল না। '*6]*4)
    try:
        script('bengali.pdf','Noto Serif Bengali',b); script('arabic.pdf','Noto Naskh Arabic',lambda p:'\n'.join(['كان الصباح هادئا في القرية ولم يأت أحد إلى المتجر قبل الظهر. '*6]*4)); script('chinese.pdf','Noto Serif CJK SC',lambda p:'\n'.join(['那天早上村里的人都聚集在河边没有人说话只有风吹过树林的声音。'*8]*4))
    except Exception as e: print('pango',e)
    gs('-sOwnerPassword=own','-sUserPassword=open123','-dEncryptionR=3','-dKeyLength=128','-dPermissions=-4','-o',D+'locked.pdf',D+'outline.pdf')
    gs('-sOwnerPassword=own','-dEncryptionR=3','-dKeyLength=128','-dPermissions=-64','-o',D+'owner_only.pdf',D+'outline.pdf')
    gs('-dCompatibilityLevel=1.7','-dWriteXRefStm=true','-dWriteObjStms=true','-o',D+'objstm17.pdf',D+'headings.pdf')
    b=open(D+'outline.pdf','rb').read(); open(D+'truncated.pdf','wb').write(b[:len(b)*6//10]); open(D+'badxref.pdf','wb').write(b.replace(b'startxref',b'startxxxx'))
    pdf20(); open(D+'empty.pdf','wb'); open(D+'fake.pdf','wb').write(b'This is a text file, not a PDF.\n'*20); open(D+'junkhead.pdf','wb').write(b'\r\n\r\njunk\n'+b)
def pdf20():
    """PDF 2.0 as new programs write it: objects in compressed streams, an xref stream, AES-256 (R6) with a password."""
    import hashlib, zlib
    def aes(bits,key,iv,data,pad=False): return subprocess.run(['openssl','enc',f'-aes-{bits}-cbc','-K',key.hex(),'-iv',iv.hex(),*([] if pad else ['-nopad'])],input=data,capture_output=True,check=True).stdout
    def h(pw,salt,u=b''): # ISO 32000-2, algorithm 2.B
        k=hashlib.sha256(pw+salt+u).digest(); i=0
        while True:
            e=aes(128,k[:16],k[16:32],(pw+k+u)*64); k=[hashlib.sha256,hashlib.sha384,hashlib.sha512][sum(e[:16])%3](e).digest(); i+=1
            if i>=64 and e[-1]<=i-32: return k[:32]
    key=os.urandom(32); s=[os.urandom(8) for _ in range(4)]; z=bytes(16)
    U=h(b'open123',s[0])+s[0]+s[1]; UE=aes(256,h(b'open123',s[1]),z,key)
    O=h(b'own',s[2],U)+s[2]+s[3]; OE=aes(256,h(b'own',s[3],U),z,key)
    perms=aes(256,key,z,b'\xfc\xff\xff\xff\xff\xff\xff\xffTadb'+os.urandom(4)) # one block, so CBC with a zero IV is ECB
    n=12; inner={1:b'<</Type/Catalog/Pages 2 0 R/Outlines 4 0 R/Version/2.0>>',2:b'<</Type/Pages/Count %d/Kids[%s]>>'%(n,b' '.join(b'%d 0 R'%(10+2*i) for i in range(n))),
        3:b'<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>',4:b'<</Type/Outlines/First 5 0 R/Last 6 0 R/Count 2>>',
        5:b'<</Title(The First Part)/Parent 4 0 R/Next 6 0 R/Dest[10 0 R/Fit]>>',6:b'<</Title(The Second Part)/Parent 4 0 R/Prev 5 0 R/Dest[22 0 R/Fit]>>'}
    outer={}
    for i in range(n):
        inner[10+2*i]=b'<</Type/Page/Parent 2 0 R/MediaBox[0 0 420 595]/Contents %d 0 R/Resources<</Font<</F 3 0 R>>>>>>'%(11+2*i)
        outer[11+2*i]=b'BT /F 12 Tf 48 540 Td 18 TL '+b''.join(b'(Page %d, line %d: the river kept its own quiet counsel.) Tj T* '%(i+1,l+1) for l in range(24))+b'ET'
    f=open(D+'pdf20locked.pdf','wb'); f.write(b'%PDF-2.0\n%\xe2\xe3\xcf\xd3\n'); at={}
    def stream(no,extra,data,lock=True):
        data=zlib.compress(data)
        if lock: iv=os.urandom(16); data=iv+aes(256,key,iv,data,True)
        at[no]=f.tell(); f.write(b'%d 0 obj\n<</Length %d/Filter/FlateDecode%s>>stream\n'%(no,len(data),extra)+data+b'\nendstream\nendobj\n')
    for no,d in outer.items(): stream(no,b'',d)
    head,body,order=b'',b'',list(inner)
    for no in order: head+=b'%d %d '%(no,len(body)); body+=inner[no]+b' '
    stream(50,b'/Type/ObjStm/N %d/First %d'%(len(order),len(head)),head+body)
    x=lambda b:b'<'+b.hex().encode()+b'>'
    at[51]=f.tell(); f.write(b'51 0 obj\n<</Filter/Standard/V 5/R 6/Length 256/P -4/CF<</StdCF<</CFM/AESV3/AuthEvent/DocOpen/Length 32>>>>/StmF/StdCF/StrF/StdCF/U %s/UE %s/O %s/OE %s/Perms %s>>\nendobj\n'%tuple(map(x,(U,UE,O,OE,perms))))
    at[52]=f.tell(); rows=b''.join(b'\2'+(50).to_bytes(4,'big')+bytes([order.index(i)]) if i in inner else b'\1'+at[i].to_bytes(4,'big')+b'\0' if i in at else bytes(6) for i in range(53))
    stream(52,b'/Type/XRef/W[1 4 1]/Size 53/Root 1 0 R/Encrypt 51 0 R/ID[<%s><%s>]'%((b'ab'*16,)*2),rows,False); f.write(b'startxref\n%d\n%%%%EOF\n'%at[52]); f.close()
P=sys.argv[2]
{'kinds':kinds,'pdf20':pdf20,'big60':lambda:scans('big60.pdf',90,1654,2339),'big300':lambda:scans('big300.pdf',400,1654,2339,88),'p2000':lambda:novel('p2000.pdf',80,25),'p5000':lambda:novel('p5000.pdf',250,20,outline=False),
 'poster':lambda:scans('hires.pdf',6,5000,7000,92,3)}[P]()
if P=='big60': # 80 different pictures: Ghostscript stores equal ones once
    scans('unique.pdf',80,1654,2339,85,80); gs('-sOwnerPassword=own','-sUserPassword=open123','-dEncryptionR=3','-dKeyLength=128','-dPassThroughJPEGImages=true','-dAutoRotatePages=/None','-o',D+'biglocked.pdf',D+'unique.pdf'); os.remove(D+'unique.pdf')

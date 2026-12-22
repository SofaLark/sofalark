import sys; sys.path.insert(0,'/home/claude/logo')
import mid as m
from playwright.sync_api import sync_playwright
from PIL import Image
K=m.K
L,R=-1500,2900   # drawn width, the middle is x=700
def wide_sofa():
    s=f'<rect x="{L}" y="320" width="{R-L}" height="720" fill="url(#sofa)"/>'
    x=L+40
    # backs, two around the lark like in the logo, the rest repeats
    edges=[700+520*k for k in range(-5,6)]
    for a,b in zip(edges,edges[1:]):
        s+=f'<rect x="{a+10}" y="376" width="{b-a-20}" height="330" rx="46" fill="url(#sofaD)" stroke="{K}" stroke-width="12"/>'
        for tx,ty in ((.28,.42),(.72,.42),(.5,.72)): s+=f'<circle cx="{a+(b-a)*tx}" cy="{376+330*ty}" r="11" fill="{K}"/>'
        s+=f'<rect x="{a+4}" y="700" width="{b-a-8}" height="160" rx="40" fill="url(#seat)" stroke="{K}" stroke-width="14"/><path d="M{a+50} 726 L{b-50} 726" stroke="#8CFFDD" stroke-width="12" stroke-linecap="round" opacity=".7"/>'
    s+=f'<path d="M{L} 342 L{R} 342" stroke="#8CFFDD" stroke-width="12" opacity=".75"/><path d="M{L} 320 L{R} 320" stroke="{K}" stroke-width="16"/>'
    s+=f'<rect x="{L}" y="860" width="{R-L}" height="120" fill="#0A4A42" stroke="{K}" stroke-width="14"/>'
    return s
def lamp(x):
    return f'''<circle cx="{x}" cy="60" r="620" fill="url(#lampglow)"/><path d="M{x} 40 L{x} 330" stroke="{K}" stroke-width="40"/><path d="M{x} 40 L{x} 330" stroke="#FFC21F" stroke-width="16"/>
<path d="M{x-92} -150 L{x+92} -150 L{x+160} 70 L{x-160} 70 Z" fill="url(#shade)" stroke="{K}" stroke-width="16" stroke-linejoin="round"/>'''
def window(x,y):
    st=''.join(f'<circle cx="{x+a}" cy="{y+b}" r="{r}" fill="#FFF6D0"/>' for a,b,r in ((60,70,6),(150,140,8),(110,300,6),(400,280,8),(300,350,6),(425,50,5)))
    return f'''<rect x="{x}" y="{y}" width="460" height="420" rx="26" fill="#06302F" stroke="{K}" stroke-width="16"/>{st}<g transform="translate({x+345} {y+105}) rotate(-20)"><path d="M12 -58 A60 60 0 1 0 12 58 A46 46 0 1 1 12 -58 Z" fill="#FFE27A"/></g>
<path d="M{x+230} {y} v420 M{x} {y+210} h460" stroke="{K}" stroke-width="30"/><path d="M{x+230} {y} v420 M{x} {y+210} h460" stroke="#17806B" stroke-width="13"/><rect x="{x}" y="{y}" width="460" height="420" rx="26" fill="none" stroke="#17806B" stroke-width="13"/>'''
def lark():
    WT=m.WT; hd='translate(310 -100) scale(.82)'
    sil=f'<path transform="{WT}" d="{m.WL}"/>'+m.mirror(f'<path transform="{WT}" d="{m.WL}"/>')+f'<g transform="{hd}"><path d="{m.HEAD}"/><path d="M690 448 C780 418 890 468 984 578 L920 578 C876 640 790 662 728 636 Z"/></g>'
    return f'''<g fill="none" stroke="url(#rim2)" stroke-width="50" stroke-linejoin="round">{sil}</g><g stroke="{K}" stroke-width="30" fill="{K}" stroke-linejoin="round">{sil}</g>
<g transform="{WT}">{m.wing()}</g>{m.mirror(f'<g transform="{WT}">{m.wing()}</g>')}<g transform="{hd}"><g stroke="{K}" stroke-width="26" fill="{K}" stroke-linejoin="round"><path d="{m.HEAD}"/></g>{m.head()}</g>'''
D=m.D2.replace('</defs>',f'''<linearGradient id="wall" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#072019"/><stop offset="1" stop-color="#0F5F50"/></linearGradient>
<linearGradient id="seat" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#1FA585"/><stop offset="1" stop-color="#0C5C4F"/></linearGradient>
<radialGradient id="glow"><stop offset="0" stop-color="#FFD86A" stop-opacity=".62"/><stop offset=".45" stop-color="#FFC21F" stop-opacity=".22"/><stop offset="1" stop-color="#FFC21F" stop-opacity="0"/></radialGradient>
<radialGradient id="lampglow"><stop offset="0" stop-color="#FFD86A" stop-opacity=".45"/><stop offset="1" stop-color="#FFC21F" stop-opacity="0"/></radialGradient>
<linearGradient id="shade" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFC21F"/><stop offset="1" stop-color="#FFF0A8"/></linearGradient><linearGradient id="rim3" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#FFD43A"/><stop offset=".45" stop-color="#FFB01F"/><stop offset="1" stop-color="#2BE0B0"/></linearGradient></defs>''')
import base64
FILM=base64.b64encode(open('/home/claude/store/wide.png','rb').read()).decode()
def phone(x,y,w):
    h=w*1206/2622; b=22
    return f'''<g fill="none"><rect x="{x-b}" y="{y-b}" width="{w+2*b}" height="{h+2*b}" rx="96" stroke="url(#rim3)" stroke-width="30"/></g><rect x="{x-b}" y="{y-b}" width="{w+2*b}" height="{h+2*b}" rx="96" fill="#000" stroke="{K}" stroke-width="14"/>
<clipPath id="ph"><rect x="{x}" y="{y}" width="{w}" height="{h}" rx="76"/></clipPath><image clip-path="url(#ph)" x="{x}" y="{y}" width="{w}" height="{h}" href="data:image/png;base64,{FILM}"/>'''
def make(W,H,s,y0,text=None,lx=-560,wx=1560,wy=-330,tv=1.3,bird=0,ph=None):
    vw,vh=W/s,H/s; x0=700-vw/2
    t=''
    if text:
        size=text[1]; p,x=m.word(text[0],0,0,size); tx=(W-x)/2
        t=f'<path transform="translate({tx} {text[2]})" d="{p}" fill="#fff"/>'
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">{D}<g transform="scale({s}) translate({-x0} {-y0})">
<rect x="{x0}" y="{y0}" width="{vw}" height="{990-y0}" fill="url(#wall)"/><circle cx="{ph[0]+ph[2]/2 if ph else 700}" cy="230" r="1050" fill="url(#glow)"/>{window(wx,wy)}{lamp(lx)}{f'<g transform="translate(700 700) scale({tv}) translate(-700 -700)">{m.tv()}</g>' if tv else ""}{wide_sofa()}
<rect x="{x0}" y="980" width="{vw}" height="{y0+vh-980}" fill="#06201C"/><path d="M{x0} 982 h{vw}" stroke="{K}" stroke-width="16"/><ellipse cx="700" cy="{980+(y0+vh-980)*.62}" rx="{vw*.36}" ry="{(y0+vh-980)*.3}" fill="#0F5F50" opacity=".55"/><g transform="translate({bird} 0)">{lark()}</g>{phone(*ph) if ph else ""}</g>{t}</svg>'''
jobs={'Sofalark-header':(make(3840,1646,.94,-585),3840,1646,(1097,493,1646,661)),
'Sofalark-search':(make(3840,2560,1.0,-1105,('Your channels. Your couch.',160,915),lx=-840,wx=1900,wy=-420,tv=0,bird=-545,ph=(650,150,1105)),3840,2560,(836,765,2168,1030))}
with sync_playwright() as p:
    b=p.chromium.launch()
    for n,(svg,W,H,safe) in jobs.items():
        g=b.new_page(viewport={'width':W,'height':H}); g.set_content(f'<style>*{{margin:0}}svg{{display:block}}</style>{svg}'); f=f'/home/claude/store/{n}.png'; g.screenshot(path=f); g.close()
        i=Image.open(f).convert('RGB'); i.save(f); print(n,i.size,i.mode)
        from PIL import ImageDraw
        j=i.copy(); d=ImageDraw.Draw(j); x,y,w,h=safe; d.rectangle((x,y,x+w,y+h),outline='red',width=8); j.resize((W//3,H//3),1).save(f'/home/claude/store/hero/{n}-safe.png')
    b.close()

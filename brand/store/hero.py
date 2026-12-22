import sys; sys.path.insert(0,'/home/claude/logo')
import mid as m
from playwright.sync_api import sync_playwright
from PIL import Image
K=m.K
L,R=-1500,2900   # drawn width, the middle is x=700
def couch(x0,w,n):
    """A couch like in the logo, w wide, n seats."""
    x1=x0+w; inn0,inn1=x0+190,x1-190; sw=(inn1-inn0)/n
    s=''.join(f'<path d="M{x} 900 L{x+16} 990 L{x+58} 990 L{x+74} 900 Z" fill="#B4520C" stroke="{K}" stroke-width="14" stroke-linejoin="round"/>' for x in (x0+70,x1-144))
    s+=f'<path d="M{x0+120} 920 L{x0+120} 440 C{x0+120} 366 {x0+190} 320 {x0+270} 320 L{x1-270} 320 C{x1-190} 320 {x1-120} 366 {x1-120} 440 L{x1-120} 920 Z" fill="url(#sofa)" stroke="{K}" stroke-width="20"/>'
    for i in range(n):
        l=inn0+i*sw; r=l+sw; rl=90 if i==0 else 36; rr=90 if i==n-1 else 36
        s+=f'<path d="M{l+6} 720 L{l+6} {376+rl} Q{l+6} 376 {l+6+rl} 376 L{r-6-rr} 376 Q{r-6} 376 {r-6} {376+rr} L{r-6} 720 Z" fill="url(#sofaD)" stroke="{K}" stroke-width="12"/>'
        for tx,ty in ((.25,.40),(.75,.40),(.5,.68)): s+=f'<circle cx="{l+sw*tx}" cy="{376+330*ty}" r="11" fill="{K}"/>'
        s+=f'<rect x="{l+2}" y="700" width="{sw-4}" height="150" rx="38" fill="url(#seat)" stroke="{K}" stroke-width="14"/><path d="M{l+48} 726 L{r-48} 726" stroke="#8CFFDD" stroke-width="12" stroke-linecap="round" opacity=".75"/>'
    s+=f'<path d="M{x0+300} 343 L{x1-300} 343" stroke="#8CFFDD" stroke-width="12" stroke-linecap="round" opacity=".8"/><rect x="{x0+60}" y="850" width="{w-120}" height="72" fill="#0C5C4F" stroke="{K}" stroke-width="14"/>'
    arm=m.arm().replace(m.ARM,'M30 922 L30 640 C2 600 6 500 100 492 C196 484 226 580 196 640 L196 922 Z').replace('L64 800','L64 880')
    return s+f'<g transform="translate({x0} 0)">{arm}</g><g transform="translate({x1} 0) scale(-1 1)">{arm}</g>'
def lamp(x):
    return f'''<circle cx="{x}" cy="0" r="640" fill="url(#lampglow)"/><path d="M{x} -20 L{x} 985" stroke="{K}" stroke-width="42"/><path d="M{x} -20 L{x} 985" stroke="#FFC21F" stroke-width="16"/><rect x="{x-105}" y="968" width="210" height="34" rx="17" fill="#FFC21F" stroke="{K}" stroke-width="14"/>
<path d="M{x-92} -210 L{x+92} -210 L{x+165} 20 L{x-165} 20 Z" fill="url(#shade)" stroke="{K}" stroke-width="16" stroke-linejoin="round"/>'''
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
def make(W,H,s,y0,text=None,lx=-560,wx=1560,wy=-330,tv=1.3,bird=0,ph=None,sofa=(-200,1800,3)):
    vw,vh=W/s,H/s; x0=700-vw/2
    t=''
    if text:
        size=text[1]; p,x=m.word(text[0],0,0,size); tx=(W-x)/2
        t=f'<path transform="translate({tx} {text[2]})" d="{p}" fill="#fff"/>'
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">{D}<g transform="scale({s}) translate({-x0} {-y0})">
<rect x="{x0}" y="{y0}" width="{vw}" height="{990-y0}" fill="url(#wall)"/><circle cx="{ph[0]+ph[2]/2 if ph else 700}" cy="230" r="1050" fill="url(#glow)"/>{window(wx,wy)}<rect x="{x0}" y="980" width="{vw}" height="{y0+vh-980}" fill="#06201C"/><path d="M{x0} 982 h{vw}" stroke="{K}" stroke-width="16"/><ellipse cx="700" cy="{1000+min(90,(y0+vh-980)*.3)}" rx="{sofa[1]*.62}" ry="{min(120,(y0+vh-980)*.45)}" fill="#0F5F50" opacity=".55"/>{lamp(lx)}{f'<g transform="translate(700 700) scale({tv}) translate(-700 -700)">{m.tv()}</g>' if tv else ""}{couch(*sofa)}
<g transform="translate({bird} 0)">{lark()}</g>{phone(*ph) if ph else ""}</g>{t}</svg>'''
jobs={'Sofalark-header':(make(3840,1646,.94,-585,lx=-560,wx=1790),3840,1646,(1097,493,1646,661)),
'Sofalark-search':(make(3840,2560,1.0,-1105,('Your channels. Your couch.',160,915),lx=-880,wx=1990,wy=-430,tv=0,bird=-545,ph=(650,150,1105),sofa=(-640,2680,3)),3840,2560,(836,765,2168,1030))}
with sync_playwright() as p:
    b=p.chromium.launch()
    for n,(svg,W,H,safe) in jobs.items():
        g=b.new_page(viewport={'width':W,'height':H}); g.set_content(f'<style>*{{margin:0}}svg{{display:block}}</style>{svg}'); f=f'/home/claude/store/{n}.png'; g.screenshot(path=f); g.close()
        i=Image.open(f).convert('RGB'); i.save(f); print(n,i.size,i.mode)
        from PIL import ImageDraw
        j=i.copy(); d=ImageDraw.Draw(j); x,y,w,h=safe; d.rectangle((x,y,x+w,y+h),outline='red',width=8); j.resize((W//3,H//3),1).save(f'/home/claude/store/hero/{n}-safe.png')
    b.close()

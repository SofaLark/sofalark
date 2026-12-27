import base64,sys
from playwright.sync_api import sync_playwright
b64=lambda p: base64.b64encode(open(p,'rb').read()).decode()
W,H=1080,1920
F=f"""<style>@font-face{{font-family:Kanit;src:url(data:font/woff2;base64,{b64('/home/claude/logo/kanit.woff2')});font-style:italic;font-weight:800}}
@font-face{{font-family:Body;src:url(data:font/woff2;base64,{b64('/home/claude/website/instrument-sans.woff2')});font-weight:400 700}}
*{{margin:0;box-sizing:border-box}}body{{width:{W}px;height:{H}px;overflow:hidden;position:relative;font-family:Body}}
h1{{font:italic 800 104px/1.0 Kanit;padding:92px 72px 0;letter-spacing:-1px}}p{{font:500 41px/1.32 Body;padding:26px 74px 0}}
.ph{{position:absolute;background:#000;border:9px solid #0a0a0a;border-radius:76px;overflow:hidden;box-shadow:0 0 0 4px #3b5d56}}.ph img{{display:block;width:100%}}
.w{{border-radius:58px}}.tv{{position:absolute;border:16px solid #101514;border-radius:20px;overflow:hidden;box-shadow:0 0 0 3px #45645d,0 0 160px rgba(255,216,106,.4)}}.tv img{{display:block;width:100%}}</style>"""
R='raw/'; img=lambda n: f'<img src="data:image/png;base64,{b64(n)}">'
ph=lambda n,x,y,w: f'<div class="ph" style="left:{x}px;top:{y}px;width:{w}px">{img(R+n+".png")}</div>'
V,N,Y='#0F5F50','#071A18','#FFC21F'
S=[('1',V,'#fff','Your channels.<br>Your couch.','An IPTV player for the playlists and services you already have.',lambda: ph('welcome',190,560,700)),
('2',N,'#fff','What’s on now<br>and next','Every channel with its programme. Your favourites in one place.',lambda: ph('live',150,560,780)),
('3',V,'#fff','Everything on<br>tidy shelves','Movies and series with posters, and one search for everything.',lambda: ph('movies',150,560,780)),
('4',Y,'#071A18','Turn it sideways<br>and settle in','Plays .mkv and .mp4, and remembers where you stopped.',lambda: f'<div class="ph w" style="left:40px;top:560px;width:1000px">{img(R+"player.png")}</div>'+ph('film',220,1080,640)),
('5',N,'#fff','Your phone.<br>Your big screen.','Send films and live channels to a TV on your Wi&#8209;Fi, and keep browsing.',lambda: f'<div class="tv" style="left:80px;top:570px;width:920px">{img("media/wide.png")}</div><div style="position:absolute;left:250px;top:1106px;width:14px;height:62px;background:#101514;transform:rotate(18deg)"></div><div style="position:absolute;left:816px;top:1106px;width:14px;height:62px;background:#101514;transform:rotate(-18deg)"></div>'+ph('home',220,1220,640)),
('6',V,'#fff','Add a login,<br>a link or a file','Your password is saved only on your phone. No account needed.',lambda: ph('add',150,560,780))]
only=sys.argv[1:]
with sync_playwright() as p:
    b=p.chromium.launch(); g=b.new_page(viewport={'width':W,'height':H})
    for n,bg,fg,h,t,art in S:
        if only and n not in only: continue
        g.set_content(F+f'<body style="background:{bg};color:{fg}"><h1>{h}</h1><p style="opacity:.86">{t}</p>{art()}</body>'); g.evaluate('document.fonts.ready'); g.screenshot(path=f'out/Sofalark-phone-{n}.png')
    b.close()

"""Writes the subtitles for the made-up film: a line every 2 s that says its own time. python3 subs.py <folder>"""
import sys
def c(t, sep, n): v = round(t * 10 ** n); s, f = divmod(v, 10 ** n); return "%d:%02d:%02d%s%0*d" % (s // 3600, s // 60 % 60, s % 60, sep, n, f)
at = [i * 2 + 0.5 for i in range(29)]
for name, word in (("en", "English"), ("fr", "Fran\u00e7ais")):
    with open(f"{sys.argv[1]}/{name}.srt", "w", encoding="utf8") as f:
        for i, t in enumerate(at): f.write("%d\n0%s --> 0%s\n%s %.1f\n<i>second & line</i>\n\n" % (i + 1, c(t, ",", 3), c(t + 1.5, ",", 3), word, t))
with open(f"{sys.argv[1]}/ja.ass", "w", encoding="utf8") as f:
    f.write("[Script Info]\nScriptType: v4.00+\nPlayResX: 1280\nPlayResY: 720\n\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\n")
    f.write("Style: Default,Arial,48,&H00FFFFFF,&H0,&H0,&H0,0,0,0,0,100,100,0,0,1,2,0,2,10,10,10,1\nStyle: Sign,Arial,48,&H00FFFFFF,&H0,&H0,&H0,0,0,0,0,100,100,0,0,1,2,0,8,10,10,10,1\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n")
    for t in at:
        for style, word in (("Default", "\u65e5\u672c\u8a9e"), ("Sign", "{\\\\fs60}SIGN")): f.write("Dialogue: 0,%s,%s,%s,,0,0,0,,%s %.1f\n" % (c(t, ".", 2), c(t + 1.5, ".", 2), style, word.replace("\\\\", "\\"), t))

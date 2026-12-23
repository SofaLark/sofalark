"""Which platform films and series were made for, from Wikidata (CC0: free for any use). Prints how much there is.
Run by .github/workflows/platforms.yml; python3 Tools/platforms.py <output folder>"""
import collections, json, sys, time, urllib.parse, urllib.request
OUT = sys.argv[1]
# Found by name, so that a wrong number can't slip in: the item's English label has to be one of these.
WANT = {"Netflix": ["Netflix"], "Disney+": ["Disney+"], "Prime Video": ["Amazon Prime Video", "Prime Video"], "Apple TV+": ["Apple TV+", "Apple TV"],
        "HBO Max": ["HBO", "HBO Max", "Max"], "Paramount+": ["Paramount+", "CBS All Access"], "Hulu": ["Hulu"], "Peacock": ["Peacock"], "Crave": ["Crave"],
        "Discovery+": ["Discovery+", "discovery+"], "Crunchyroll": ["Crunchyroll"], "Starz": ["Starz"], "Showtime": ["Showtime"], "AMC+": ["AMC+"], "Shudder": ["Shudder"], "BritBox": ["BritBox"]}
def ask(q):
    for n in range(5):
        try:
            r = urllib.request.Request("https://query.wikidata.org/sparql", data=urllib.parse.urlencode({"query": q, "format": "json"}).encode(),
                                       headers={"User-Agent": "SofalarkLists/1.0 (support@sofalark.com)", "Accept": "application/sparql-results+json"})
            with urllib.request.urlopen(r, timeout=90) as a: return json.load(a)["results"]["bindings"]
        except Exception as e:
            print("again:", type(e).__name__, str(e)[:120], flush=True); time.sleep(10 * (n + 1))
    raise SystemExit("Wikidata did not answer")
v = lambda b, k: b[k]["value"] if k in b else ""
labels = " ".join(f'"{l}"@{t}' for ls in WANT.values() for l in ls for t in ("en", "mul", "en-us", "en-gb", "en-ca"))
used = ask(f"""SELECT ?p (STR(?l0) AS ?l) (COUNT(DISTINCT ?i) AS ?n) WHERE {{ VALUES ?l0 {{ {labels} }} ?p rdfs:label ?l0 .
  ?i (wdt:P449|wdt:P750) ?p }} GROUP BY ?p ?l0 ORDER BY DESC(?n)""")
of = {l: name for name, ls in WANT.items() for l in ls}
ids = collections.defaultdict(list)
for b in used:
    print("item", v(b, "p").rsplit("/", 1)[1], v(b, "l"), v(b, "n"))
    q = v(b, "p").rsplit("/", 1)[1]
    if int(v(b, "n")) >= 10 and q not in ids[of[v(b, "l")]]: ids[of[v(b, "l")]].append(q)
out = {}
for name, items in ids.items():
    rows = {}
    for prop, how in (("P449", "made"), ("P750", "distributed")):
        for q in items:
            for b in ask(f"""SELECT ?i ?movie ?tv ?imdb (SAMPLE(?lab) AS ?label) (MIN(YEAR(?d)) AS ?y) (COUNT(DISTINCT ?other) AS ?others) WHERE {{ ?i wdt:{prop} wd:{q} .
              OPTIONAL {{ ?i wdt:P4947 ?movie }} OPTIONAL {{ ?i wdt:P4983 ?tv }} OPTIONAL {{ ?i wdt:P345 ?imdb }}
              OPTIONAL {{ ?i rdfs:label ?lab FILTER(LANG(?lab) IN ("en", "mul")) }} OPTIONAL {{ ?i wdt:P750 ?other }} OPTIONAL {{ ?i wdt:P577|wdt:P580 ?d }}
              }} GROUP BY ?i ?movie ?tv ?imdb"""):
                r = rows.setdefault(v(b, "i"), {"how": how, "movie": v(b, "movie"), "tv": v(b, "tv"), "imdb": v(b, "imdb"), "label": v(b, "label"), "year": v(b, "y"), "others": int(v(b, "others") or 0)})
            time.sleep(1)
    out[name] = list(rows.values())
    m = [r for r in rows.values() if r["movie"]]; t = [r for r in rows.values() if r["tv"]]
    print(f"COUNT {name}: {len(rows)} titles, {len(m)} films with an ID, {len(t)} series with an ID, {sum(1 for r in rows.values() if not r['movie'] and not r['tv'] and r['label'] and r['year'])} only name and year; made for {sum(r['how'] == 'made' for r in rows.values())}", flush=True)
json.dump(out, open(OUT + "/platforms-raw.json", "w"), ensure_ascii=False)
KNOWN = {"Netflix": ["Stranger Things", "Bridgerton", "Squid Game", "Wednesday", "The Irishman", "Bird Box", "Extraction", "The Crown", "Ozark", "Glass Onion: A Knives Out Mystery", "Red Notice", "Our Planet"],
         "Disney+": ["The Mandalorian", "Loki", "WandaVision", "Andor", "Ahsoka", "Soul", "Luca", "Hocus Pocus 2"], "Prime Video": ["The Boys", "Reacher", "Fallout", "Jack Ryan", "The Summer I Turned Pretty", "Air", "Road House"],
         "Apple TV+": ["Ted Lasso", "Severance", "The Morning Show", "Slow Horses", "CODA", "Silo"], "HBO Max": ["Game of Thrones", "The Last of Us", "Succession", "The White Lotus", "Euphoria", "The Sopranos"],
         "Hulu": ["The Handmaid's Tale", "Only Murders in the Building", "Prey", "The Bear"], "Paramount+": ["Star Trek: Discovery", "1883", "Tulsa King", "Halo"], "Peacock": ["Poker Face", "Bel-Air", "Twisted Metal"]}
for n, ts in KNOWN.items():
    have = {r["label"].casefold() for r in out.get(n, [])}
    print("KNOWN", n, f"{sum(t.casefold() in have for t in ts)}/{len(ts)}, missing:", [t for t in ts if t.casefold() not in have])

# Do films land there that were made for someone else?
NOT = {"Titanic", "The Matrix", "Frozen", "Inception", "Pulp Fiction", "Shrek", "Jaws", "The Godfather", "Forrest Gump", "Gladiator", "Mean Girls", "The Notebook", "Twilight", "Avatar", "The Dark Knight", "Toy Story", "Die Hard", "Back to the Future",
       "Friends", "Breaking Bad", "The Office", "Seinfeld", "Grey's Anatomy", "Suits", "The Walking Dead", "Peaky Blinders"}
for n, rows in out.items():
    print("WRONG", n, sorted({(r["label"], r["how"], r["others"]) for r in rows if r["label"] in NOT}))
import random
random.seed(1)
nf = out.get("Netflix", [])
for how, few in (("made", None), ("distributed", 1), ("distributed", 2)):
    some = [r for r in nf if r["how"] == how and r["label"] and (few is None or (r["others"] == 1 if few == 1 else r["others"] > 1))]
    print("SAMPLE", how, few, len(some), [f'{r["label"]} ({r["year"]})' for r in random.sample(some, min(25, len(some)))])
print("YEARS", collections.Counter((int(r["year"]) // 5 * 5) for r in nf if r["how"] == "distributed" and r["others"] == 1 and r["year"]).most_common(14))

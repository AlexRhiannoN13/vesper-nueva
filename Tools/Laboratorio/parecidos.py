"""Lee las baterías de Tools/MemoriaCheck/main.swift, pide los vectores al servidor y escribe un renglón por pregunta: parecido por mil con cada ficha."""
import json, math, re, sys, time, urllib.request

source, name, ask, keep = sys.argv[1:]
text = open(source, encoding="utf8").read()
string = r'"((?:[^"\\]|\\.)*)"'

def block(kind, n):
    found = re.search(rf"^let {kind}{n}(?:: [^=]+)? = \[(.*?)\]$", text, re.S | re.M)
    return found.group(1)

def vectors(texts):
    out = []
    for t in texts:
        call = urllib.request.Request("http://127.0.0.1:8098/v1/embeddings", json.dumps({"input": t}).encode(), {"Content-Type": "application/json"})
        v = json.load(urllib.request.urlopen(call))["data"][0]["embedding"]
        size = math.sqrt(sum(x * x for x in v))
        out.append([x / size for x in v])
    return out

for n in ["", "2", "3", "4", "5"]:
    cards = re.findall(rf"\({string}, {string}\)", block("fichas", n))
    asked = [(q, int(i)) for q, i in re.findall(rf"\({string}, (\d+)\)", block("preguntas", n))]
    other = re.findall(string, block("ajenas", n))
    start = time.time()
    cv = vectors([keep + f"{g}: {t}" for g, t in cards])
    each = (time.time() - start) * 1000 / len(cards)
    print(f"BATERIA {name} {n or 1}: {len(cards)} fichas, {len(asked)} preguntas, {len(other)} ajenas, {each:.0f} ms por ficha", flush=True)
    for q, i in asked + [(q, -1) for q in other]:
        v = vectors([ask + q])[0]
        print("P|" + "|".join([name, n or "1", str(i), ",".join(str(round(1000 * sum(a * b for a, b in zip(v, c)))) for c in cv)]))

# Charlas anteriores en vez de fichas: 30 intercambios, una pregunta que vuelve sobre cada uno y 30 ajenas.
# La batería 10 es la misma con 250 intercambios más de otros temas, como después de meses de uso.
talks = json.load(open(source.replace("main.swift", "charlas.json"), encoding="utf8"))
cv = vectors([keep + t.replace("\n", " ") for t in talks["charlas"] + talks["relleno"]])
for i, q in list(enumerate(talks["preguntas"])) + [(-1, q) for q in talks["ajenas"]]:
    v = vectors([ask + q])[0]
    near = [str(round(1000 * sum(a * b for a, b in zip(v, c)))) for c in cv]
    print("P|" + "|".join([name, "9", str(i), ",".join(near[:len(talks["charlas"])])]))
    print("P|" + "|".join([name, "10", str(i), ",".join(near)]))

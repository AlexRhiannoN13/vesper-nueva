"""De la salida de parecidos.sh a Tests/…/Datos/parecidos-granite.json, para probar la búsqueda sin modelo. Uso: armar-parecidos.py <registro> <main.swift> <salida>"""
import json, re, sys

log, source, out = sys.argv[1:]
text = open(source, encoding="utf8").read()
string = r'"((?:[^"\\]|\\.)*)"'
block = lambda kind, n: re.search(rf"^let {kind}{n}(?:: [^=]+)? = \[(.*?)\]$", text, re.S | re.M).group(1)
rows = {}
for line in open(log, encoding="utf8"):
    found = re.search(r"P\|(memoria-granite\S*?)\|(\d)\|(-?\d+)\|([\d,-]+)", line)
    if found and found.group(2) not in ("9", "10"): rows.setdefault(found.group(2), []).append((int(found.group(3)), [int(x) for x in found.group(4).split(",")]))
sets = []
for n in sorted(rows):
    k = "" if n == "1" else n
    questions = [q for q, _ in re.findall(rf"\({string}, (\d+)\)", block("preguntas", k))] + re.findall(string, block("ajenas", k))
    assert len(questions) == len(rows[n])
    sets.append({"cards": [{"group": g, "text": t} for g, t in re.findall(rf"\({string}, {string}\)", block("fichas", k))],
                 "asks": [{"question": q, "answer": i, "cosines": c} for q, (i, c) in zip(questions, rows[n])]})
json.dump(sets, open(out, "w", encoding="utf8"), ensure_ascii=False, separators=(",", ":"))
print(len(sets), "baterías,", sum(len(s["asks"]) for s in sets), "preguntas")

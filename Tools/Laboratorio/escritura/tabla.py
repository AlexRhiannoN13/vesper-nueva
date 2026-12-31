import json, sys
d = json.load(open(sys.argv[1]))
print("| modo | temp | pedido | tok | tok/s | acertó/propuso | tok por vuelta | igual | revisión: distintos (peor diferencia) |\n|---|---|---|---|---|---|---|---|---|")
total = {}
for m in d["medidas"]:
    print(f"| {m['modo']} | {m['temperatura']} | {m['pedido']} | {m['tokens']} | {m['tokPorSegundo']:.2f} | {m['acertados']}/{m['propuestos']} | {m['tokensPorVuelta']:.2f} | {m.get('igual','')} | {m.get('distintos','')} ({m.get('peorDiferencia',0) or 0:.3f}) |")
    t = total.setdefault((m["modo"], m["temperatura"]), [0, 0, 0, 0, 0]); t[0] += m["tokens"]; t[1] += m["segundos"]; t[2] += m["acertados"]; t[3] += m["propuestos"]; t[4] += m["vueltas"]
print("\n| modo | temp | tok/s total | acierto | tok por vuelta |\n|---|---|---|---|---|")
for (modo, temp), (tok, seg, ok, prop, v) in total.items(): print(f"| {modo} | {temp} | {tok/seg if seg else 0:.2f} | {100*ok/prop if prop else 0:.0f}% | {tok/max(1,v):.2f} |")
for k, v in sorted(d["notas"].items()): print(f"- {k}: {v}")
for m in d["medidas"]:
    if m["modo"] in ("sin",) or m.get("igual") is False: print(f"\n[{m['modo']} {m['temperatura']} {m['pedido']}] {m['texto'][:300]!r}")

import json, pathlib, sys
out = pathlib.Path(sys.argv[1])
print("# Motor: antes y después\n\nRunner de GitHub (macOS virtual, CPU salvo donde dice gpu). No son números de iPhone.\n")
for path in sorted(out.glob("*.json")):
    d = json.loads(path.read_text())
    f = d["filas"]
    print(f"## {path.stem}\n\nHuella final {d['huellaMB']:.0f} MB\n")
    print("| turno | ficha | prompt | reutilizados | evaluados | prefill ms | 1.er token ms | tok/s | en reposo (tok / ms) |")
    print("|---|---|---|---|---|---|---|---|---|")
    for r in f:
        print(f"| {r['turno']} | {'sí' if r['nota'] else ''} | {r['prompt']} | {r['reutilizados']} | {r['evaluados']} | {r['prefillMs']:.0f} | {r['primerTokenMs']:.0f} | {r['tokPorSegundo']:.1f} | {r['enReposoTokens']} / {r['enReposoMs']:.0f} |")
    t = f[1:]
    print(f"\nTurnos 2 en adelante: evaluados {sum(r['evaluados'] for r in t)}, primer token promedio {sum(r['primerTokenMs'] for r in t)/len(t):.0f} ms\n")
    for r in f: print(f"- {'✓' if r.get('bien') else '✗'} T{r['turno']}: {r['respuesta'][:140]!r}")
    print()
    for k, v in sorted(d["extra"].items()): print(f"- **{k}:** {v}")
    print()

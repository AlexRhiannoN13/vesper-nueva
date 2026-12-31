"""Resume un `sample`: el camino del hilo principal que más pesa, y en qué funciones termina. Uso: pila.py <archivo>"""
import re, sys
lines = open(sys.argv[1], errors="replace").read().split("Call graph:")[-1].splitlines()
total, path, inside = 0, [], False
for line in lines:
    m = re.match(r"^[\s+!:|]*(\d+)\s+(.+?)\s{2}\(in ([^)]+)\)", line) or re.match(r"^[\s+!:|]*(\d+)\s+(Thread_\S+.*)()$", line)
    if line.startswith("Total number") or line.startswith("Sort by"): break
    if not m: continue
    n, name, where = int(m[1]), m[2].strip(), m[3]
    if name.startswith("Thread_"):
        if inside: break
        inside, total = "main-thread" in name, n
        if inside: print(name)
        continue
    if inside and n >= total * 0.12: path.append((n, name, where))
last = None
for n, name, where in path[-70:]:
    if name != last: print(f"  {n:4} {name[:110]} [{where}]")
    last = name
tops = "\n".join(lines).split("Sort by top of stack")[-1].split("Binary Images")[0].splitlines()[1:14]
print("  Donde termina:"); print("\n".join("  " + t.strip()[:140] for t in tops if t.strip()))

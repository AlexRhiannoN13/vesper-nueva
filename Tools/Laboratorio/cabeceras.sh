#!/usr/bin/env bash
# ¿Qué GGUF traen capas de predicción (MTP) adentro? Lee solo el comienzo de cada archivo.
set -euo pipefail
for f in bartowski/Qwen_Qwen3.5-9B-GGUF/resolve/main/Qwen_Qwen3.5-9B-Q4_K_M.gguf empero-ai/Qwen3.8-9B-Distill-GGUF/resolve/main/Qwen3.8-9B-Q4_K_M.gguf unsloth/Qwen3.5-0.8B-GGUF/resolve/main/Qwen3.5-0.8B-Q4_K_M.gguf unsloth/Qwen3.5-9B-MTP-GGUF/resolve/main/Qwen3.5-9B-Q4_K_M.gguf; do
  curl -sL -r 0-41943039 -o "$1/c.bin" "https://huggingface.co/$f"
  python3 -I - "$1/c.bin" "$f" <<'P'
import re, sys
d = open(sys.argv[1], "rb").read()
names = sorted({m.group(0).decode() for m in re.finditer(rb"blk\.\d+\.nextn\.[a-z_]+\.weight", d)})
i = d.find(b"nextn_predict_layers"); v = int.from_bytes(d[i+24:i+28], "little") if i >= 0 else None
blocks = {int(m.group(1)) for m in re.finditer(rb"blk\.(\d+)\.", d)}
print("RESULTADO", sys.argv[2].split("/")[-1], "| nextn_predict_layers:", v, "| tensores nextn:", len(names), names[:3], "| bloques:", max(blocks)+1 if blocks else None)
P
done

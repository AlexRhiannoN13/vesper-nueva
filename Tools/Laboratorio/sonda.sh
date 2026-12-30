#!/usr/bin/env bash
# Qué versiones de llama.cpp publican el XCFramework, y qué archivos GGUF existen, con tamaño y SHA-256.
set -uo pipefail
for t in v1.2.0 latest; do
  u="https://api.github.com/repos/ggml-org/llama.cpp/releases/tags/$t"; [[ $t == latest ]] && u="https://api.github.com/repos/ggml-org/llama.cpp/releases/latest"
  echo "== $t"; curl -sL "$u" | python3 -c '
import json,sys
d=json.load(sys.stdin); print(d.get("tag_name"), d.get("published_at"), d.get("target_commitish"), d.get("message",""))
for a in d.get("assets",[]):
    if "xcframework" in a["name"] or "ubuntu-x64" in a["name"] or "macos-arm64" in a["name"]: print(a["name"], a["size"], a.get("digest"))'
done
curl -sL "https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=40" | python3 -c '
import json,sys
for d in json.load(sys.stdin):
    x=[a["name"] for a in d["assets"] if "xcframework" in a["name"]]; print(d["tag_name"], d["published_at"], x)'
for r in unsloth/gemma-4-E2B-it-qat-GGUF unsloth/gemma-4-E4B-it-qat-GGUF unsloth/gemma-4-12B-it-qat-GGUF unsloth/gemma-4-E2B-it-GGUF unsloth/gemma-4-E4B-it-GGUF unsloth/gemma-4-12B-it-GGUF bartowski/gemma-4-12B-it-GGUF bartowski/Qwen_Qwen3.5-9B-GGUF unsloth/Qwen3.5-9B-MTP-GGUF unsloth/Qwen3.5-4B-MTP-GGUF empero-ai/Qwen3.8-9B-Distill-GGUF LiquidAI/LFM2.5-8B-A1B-GGUF prism-ml/Ternary-Bonsai-2-9B-gguf sonalect/harrier-oss-v1-270m-GGUF ggml-org/embeddinggemma-300M-GGUF; do
  echo "== $r"; curl -s "https://huggingface.co/api/models/$r/tree/main?recursive=true" | python3 -c '
import json,sys
d=json.load(sys.stdin)
if isinstance(d,dict): print(d); sys.exit()
for f in d:
    if f["path"].endswith(".gguf") and f["size"]<8.2e9: print(f["path"], round(f["size"]/1e9,3), (f.get("lfs") or {}).get("oid"))'
done

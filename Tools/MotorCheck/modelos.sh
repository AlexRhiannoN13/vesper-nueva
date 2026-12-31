#!/usr/bin/env bash
# Baja los modelos de prueba, fijados por SHA-256. Uso: modelos.sh <carpeta> [solo los que empiezan así]
set -euo pipefail
dir="$1"; only="${2:-}"; mkdir -p "$dir"
bajar() { # nombre url sha256
  if [[ -n "$only" && "$1" != "$only"* ]]; then return; fi
  curl --fail --location --silent --show-error --retry 6 --retry-all-errors --output "$dir/$1" "$2"
  local got; got="$(shasum -a 256 "$dir/$1" | cut -d' ' -f1)"
  if [[ "$got" != "$3" ]]; then echo "ERROR: $1 no coincide. Esperado $3, bajado $got"; exit 1; fi
  echo "Verificado: $1"
}
# Apache-2.0
bajar qwen3.5-0.8b.gguf "https://huggingface.co/unsloth/Qwen3.5-0.8B-GGUF/resolve/main/Qwen3.5-0.8B-Q4_K_M.gguf" bd258782e35f7f458f8aced1adc053e6e92e89bc735ba3be89d38a06121dc517
# Apache-2.0
bajar gemma-4-E2B-it.gguf "https://huggingface.co/unsloth/gemma-4-E2B-it-GGUF/resolve/main/gemma-4-E2B-it-Q4_K_M.gguf" 740185b21d22ceb83a11c3aa62ad5842ef32c70f6096d756bbee85a1e4ec34b8
# MIT. Embeddings multilingües para la memoria.
bajar memoria-multilingual-e5-small-q8_0.gguf "https://huggingface.co/TwinSunsLLC/multilingual-e5-small-gguf/resolve/main/multilingual-e5-small-q8_0.gguf" e011debc1208e31bf7b6aebee2d9fc8bd2ca11694a77ed66ac9d0c9d0a877c93
# Apache-2.0
bajar memoria-granite-embedding-278m-multilingual-q8_0.gguf "https://huggingface.co/bartowski/granite-embedding-278m-multilingual-GGUF/resolve/main/granite-embedding-278m-multilingual-Q8_0.gguf" b8b3ebc5f98d179493adf28e6e9e16508766ed85b72cedfbd9bc1540c4905a23
# MIT (Microsoft). Candidato para la memoria.
bajar memoria-harrier-oss-v1-270m-q8_0.gguf "https://huggingface.co/sonalect/harrier-oss-v1-270m-GGUF/resolve/main/harrier-oss-v1-270m-q8_0.gguf" 8f568596ed2ca5a089fad916fc6c331c81df6b1a685319d2fb46dd693249fb8a
# Licencia Gemma. Candidato para la memoria.
bajar memoria-embeddinggemma-300m-q8_0.gguf "https://huggingface.co/ggml-org/embeddinggemma-300M-GGUF/resolve/main/embeddinggemma-300M-Q8_0.gguf" b5ce9d77a3fc4b3b39ccb5643c36777911cc4eb46a66962eadfa3f5f60490d63
# Probado y descartado para la memoria: Qwen3-Embedding-0.6B q8_0 (1,2 s por pregunta en CI y 10 de 10 falsas).
# Los tamaños que se usan en el iPhone. Se bajan solo si se piden por nombre.
grandes() {
# Apache-2.0
bajar grande-qwen3.5-9b-q4_k_m.gguf "https://huggingface.co/bartowski/Qwen_Qwen3.5-9B-GGUF/resolve/main/Qwen_Qwen3.5-9B-Q4_K_M.gguf" d784ce9eda1a5a7b51e8f705a9e6310844bf4f173654d115823c775fdea56d43
# Apache-2.0. Es una destilación de la comunidad sobre Qwen3.5-9B; no hay un 9B oficial de Qwen 3.8.
bajar grande-qwen3.8-9b-q4_k_m.gguf "https://huggingface.co/empero-ai/Qwen3.8-9B-Distill-GGUF/resolve/main/Qwen3.8-9B-Q4_K_M.gguf" df13d66021cef676f82be74053220fd75af6bf2a6a7fb77f5222ab9e50744a7a
# Apache-2.0
bajar grande-gemma-4-12B-it-iq3_xxs.gguf "https://huggingface.co/bartowski/gemma-4-12B-it-GGUF/resolve/main/gemma-4-12B-it-IQ3_XXS.gguf" 3a85fa01d72d3f5c30c4ae723f6a42e8ad0f6d4df366776b9628e1135e06f4c3
# Apache-2.0. Versión QAT de Google (entrenada para la cuantización), en el formato de unsloth.
u=https://huggingface.co/unsloth
bajar grande-gemma-4-E4B-it-qat.gguf "$u/gemma-4-E4B-it-qat-GGUF/resolve/main/gemma-4-E4B-it-qat-UD-Q4_K_XL.gguf" df0fd4ee07072c607c29a0a1cb4f98918426cca12f45a2776bdd6ee6d09a4de3
bajar grande-gemma-4-E2B-it-qat.gguf "$u/gemma-4-E2B-it-qat-GGUF/resolve/main/gemma-4-E2B-it-qat-UD-Q4_K_XL.gguf" e531007218dfab990486a5de7676a6932d6ea8dea233d1f698d7c21cf8a16889
}
if [[ "$only" == grande* ]]; then grandes; fi
# Apache-2.0. Aceleradores oficiales de Gemma 4 (cabezas MTP): solo sirven con el modelo del mismo tamaño.
aceleradores() {
u=https://huggingface.co/unsloth
bajar acelerador-gemma-4-E2B-it-qat.gguf "$u/gemma-4-E2B-it-qat-GGUF/resolve/main/MTP/mtp-gemma-4-E2B-it-Q4_0.gguf" 586f2460b909008640981ec34060aa864e03c144fbabfb3173c4335087e4aae0
bajar acelerador-gemma-4-E4B-it-qat.gguf "$u/gemma-4-E4B-it-qat-GGUF/resolve/main/MTP/mtp-gemma-4-E4B-it-Q4_0.gguf" 423074e537504b4f9ec5eafed5c639fac82c96631626efccacdd3c4039b20605
bajar acelerador-gemma-4-E2B-it.gguf "$u/gemma-4-E2B-it-GGUF/resolve/main/MTP/mtp-gemma-4-E2B-it-Q8_0.gguf" 9eba819938efccfd6044f8af84e3bbfddc639a2bcf32ebc36420e6a649191919
bajar acelerador-gemma-4-12B-it.gguf "https://huggingface.co/bartowski/gemma-4-12B-it-GGUF/resolve/main/mtp-gemma-4-12B-it-Q4_0.gguf" 2fd5d63c1d303215deb0d045c6fcd34960217d3076ba1743ddcf3cf816b95590
}
if [[ "$only" == acelerador* ]]; then aceleradores; fi

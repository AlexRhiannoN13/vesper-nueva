# Licencias de terceros

- **llama.cpp** (ggml-org) — MIT. Se descarga en CI el XCFramework de la release b13368 (v1.2.0), verificado por SHA-256.
- **swift-llama-cpp** (pgorzelany) — wrapper Swift, fijado al commit `d2750c52f5310596fede783ad1122c66cbd30855`; ver su licencia en el repositorio original.
- Los modelos GGUF (por ejemplo Gemma 4) **no** se incluyen: cada persona los importa y quedan sujetos a su propia licencia (Gemma Terms of Use).
- **Solo para medir en CI, no se incluyen en la app:** Qwen3.5-0.8B y Gemma 4 E2B en GGUF de unsloth (Apache-2.0), Gemma 4 12B y Qwen3.5-9B en GGUF de bartowski (Apache-2.0), Qwen3.8-9B-Distill en GGUF de empero-ai (Apache-2.0), granite-embedding-278m-multilingual en GGUF de bartowski (Apache-2.0) y multilingual-e5-small en GGUF de TwinSunsLLC (MIT). Se bajan verificados por SHA-256.
- Del sistema de Apple, sin código agregado: SQLite, NaturalLanguage, Vision, CryptoKit, CommonCrypto y Foundation Models.

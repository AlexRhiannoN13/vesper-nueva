# Licencias de terceros

- **llama.cpp** (ggml-org) — MIT. Se descarga en CI el XCFramework de la release b13368 (v1.2.0), verificado por SHA-256.
- **swift-llama-cpp** (pgorzelany) — wrapper Swift, fijado al commit `d2750c52f5310596fede783ad1122c66cbd30855`; ver su licencia en el repositorio original.
- Los modelos GGUF (por ejemplo Gemma 4) **no** se incluyen: cada persona los importa, o los baja desde la app con el SHA-256 comprobado, y quedan sujetos a su propia licencia. Los de la lista de la app (Gemma 4 E2B, E4B y 12B con sus aceleradores, en GGUF de unsloth y bartowski, y granite-embedding-278m-multilingual de IBM) figuran como Apache-2.0 en su página.
- **Solo para medir en CI, no se incluyen en la app:** Qwen3.5-0.8B y Gemma 4 E2B en GGUF de unsloth (Apache-2.0), Gemma 4 12B y Qwen3.5-9B en GGUF de bartowski (Apache-2.0), Qwen3.8-9B-Distill en GGUF de empero-ai (Apache-2.0), granite-embedding-278m-multilingual en GGUF de bartowski (Apache-2.0) , multilingual-e5-small en GGUF de TwinSunsLLC (MIT), harrier-oss-v1-270m en GGUF de sonalect (MIT) y embeddinggemma-300M en GGUF de ggml-org (licencia Gemma). Se bajan verificados por SHA-256.
- Del sistema de Apple, sin código agregado: SQLite, NaturalLanguage, Vision, CryptoKit, CommonCrypto y Foundation Models.

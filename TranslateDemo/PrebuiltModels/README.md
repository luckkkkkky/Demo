Place the official Qwen GGUF model file here when you want to ship it inside the app bundle:

- `qwen2.5-0.5b-instruct-q4_k_m.gguf`
- `Qwen2.5-0.5B-Instruct-Q4_K_M.gguf`

At runtime, the app will first look for the model in `PrebuiltModels/`, copy it into the app sandbox on first launch, and then run fully offline.

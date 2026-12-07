# Third-party components

| Component | Use | License |
|---|---|---|
| [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) (k2-fsa / Xiaomi) | Streaming speech recognition; this app started from its Flutter `streaming_asr` example | Apache-2.0 |
| [sherpa-onnx-streaming-zipformer-bilingual-zh-en-2023-02-20](https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-bilingual-zh-en-2023-02-20) | Chinese/English ASR model; `app/test/fixtures/*.wav` are its sample recordings | Apache-2.0 |
| [Helsinki-NLP opus-mt-zh-en / opus-mt-en-zh](https://huggingface.co/Helsinki-NLP) via [Xenova ONNX exports](https://huggingface.co/Xenova/opus-mt-zh-en) | Offline translation models | CC-BY-4.0 (Jörg Tiedemann, Santhosh Thottingal, *OPUS-MT — Building open translation services for the World*, EAMT 2020) |
| [ONNX Runtime](https://github.com/microsoft/onnxruntime) via [flutter_onnxruntime](https://pub.dev/packages/flutter_onnxruntime) | Runs the translation models | MIT |

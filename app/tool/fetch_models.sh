#!/usr/bin/env bash
# Downloads the offline models straight into assets/models (used by CI / macOS / Linux).
set -euo pipefail
cd "$(dirname "$0")/../assets" && mkdir -p models && cd models
HF=https://huggingface.co
ASR=csukuangfj/sherpa-onnx-streaming-zipformer-bilingual-zh-en-2023-02-20
get() { mkdir -p "$(dirname "$2")"; [ -s "$2" ] || curl -fL --retry 4 -o "$2" "$HF/$1/resolve/main/$3"; }
for f in encoder-epoch-99-avg-1.int8.onnx decoder-epoch-99-avg-1.int8.onnx joiner-epoch-99-avg-1.int8.onnx tokens.txt; do
  get "$ASR" "asr-zh-en/$f" "$f"
done
SV=csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17
for f in model.int8.onnx tokens.txt; do get "$SV" "sensevoice/$f" "$f"; done
for d in zh-en en-zh; do
  get "Xenova/opus-mt-$d" "mt-$d/encoder_model_quantized.onnx" onnx/encoder_model_quantized.onnx
  get "Xenova/opus-mt-$d" "mt-$d/decoder_model_merged_quantized.onnx" onnx/decoder_model_merged_quantized.onnx
  get "Xenova/opus-mt-$d" "mt-$d/tokenizer.json" tokenizer.json
done
du -sh .

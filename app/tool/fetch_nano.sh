#!/usr/bin/env bash
# Downloads the high-accuracy Fun-ASR-Nano model (~1 GB) for the desktop builds.
# It is copied next to the app (not into Flutter assets) so phone builds stay small.
set -euo pipefail
cd "$(dirname "$0")/.." && mkdir -p nano-model && cd nano-model
R=https://huggingface.co/csukuangfj/sherpa-onnx-funasr-nano-int8-2025-12-30/resolve/main
for f in embedding.int8.onnx encoder_adaptor.int8.onnx llm.int8.onnx \
         Qwen3-0.6B/merges.txt Qwen3-0.6B/tokenizer.json Qwen3-0.6B/vocab.json; do
  mkdir -p "$(dirname "$f")"
  [ -s "$f" ] || curl -fL --retry 4 -o "$f" "$R/$f"
done
du -sh .

# Links (or copies) the offline models from ..\..\models into assets\models.
# Run once after cloning, and in CI after downloading the models.
param([string]$Src = (Join-Path $PSScriptRoot "..\..\models"))
$ErrorActionPreference = 'Stop'
$dst = Join-Path $PSScriptRoot "..\assets\models"
$files = @(
  'asr-zh-en\encoder-epoch-99-avg-1.int8.onnx', 'asr-zh-en\decoder-epoch-99-avg-1.int8.onnx',
  'asr-zh-en\joiner-epoch-99-avg-1.int8.onnx', 'asr-zh-en\tokens.txt',
  'sensevoice\model.int8.onnx', 'sensevoice\tokens.txt',
  'mt-zh-en\encoder_model_quantized.onnx', 'mt-zh-en\decoder_model_merged_quantized.onnx', 'mt-zh-en\tokenizer.json',
  'mt-en-zh\encoder_model_quantized.onnx', 'mt-en-zh\decoder_model_merged_quantized.onnx', 'mt-en-zh\tokenizer.json')
foreach ($f in $files) {
  $s = Join-Path $Src $f; $d = Join-Path $dst $f
  if (-not (Test-Path $s)) { throw "missing model file: $s" }
  New-Item -ItemType Directory -Force (Split-Path $d) | Out-Null
  if (Test-Path $d) { continue }
  try { New-Item -ItemType HardLink -Path $d -Target $s | Out-Null } catch { Copy-Item $s $d }
}
Write-Host "models ready in $dst"

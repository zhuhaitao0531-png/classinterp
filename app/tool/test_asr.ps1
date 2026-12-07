# Runs the real-audio recognizer test on Windows (puts the sherpa-onnx DLLs on PATH).
$pc = Join-Path $env:LOCALAPPDATA 'Pub\Cache\hosted\pub.dev'
$dll = Get-ChildItem $pc -Directory -Filter 'sherpa_onnx_windows-*' | Sort-Object Name | Select-Object -Last 1
$env:PATH = (Join-Path $dll.FullName 'windows\x64') + ';' + $env:PATH
$env:SHERPA_TEST = '1'
$env:SHERPA_LIB_DIR = Join-Path $dll.FullName 'windows\x64'
Set-Location (Join-Path $PSScriptRoot '..')
if (-not $args) { $args = @("test/asr_worker_test.dart") }
flutter test --no-pub @args

"""Compare ASR models on eval/*.wav against eval/ref.tsv (English WER, Chinese CER).

usage: python eval_asr.py <kind> <model_dir> [method]
  kind: zipformer | paraformer | sensevoice
"""
import re
import sys
import time
from pathlib import Path

import numpy as np
import sherpa_onnx
import soundfile as sf

import os
HERE = Path(os.environ.get('EVAL_DIR', Path(__file__).parent))
kind, mdir = sys.argv[1], Path(sys.argv[2])
method = sys.argv[3] if len(sys.argv) > 3 else 'greedy_search'


def first(pat):
    return str(sorted(mdir.glob(pat))[0])


def edit(a, b):
    d = list(range(len(b) + 1))
    for i in range(1, len(a) + 1):
        p, d[0] = d[0], i
        for j in range(1, len(b) + 1):
            p, d[j] = d[j], min(d[j] + 1, d[j - 1] + 1, p + (a[i - 1] != b[j - 1]))
    return d[len(b)]


num = {'thirty five': '35', 'ten': '10', 'four': '4'}


def norm_en(s):
    s = s.lower()
    s = re.sub(r"[^a-z0-9' ]", ' ', s)
    for k, v in num.items():
        s = s.replace(k, v)
    return s.split()


def norm_zh(s):
    s = s.replace('三十五', '35')
    return [c for c in re.sub(r'[^\w]', '', s.lower())]


if kind == 'funasrnano':
    rec = sherpa_onnx.OfflineRecognizer.from_funasr_nano(
        encoder_adaptor=str(mdir / 'encoder_adaptor.int8.onnx'), llm=str(mdir / 'llm.int8.onnx'),
        embedding=str(mdir / 'embedding.int8.onnx'), tokenizer=str(mdir / 'Qwen3-0.6B'),
        num_threads=4, itn=True)
elif kind == 'sensevoice':
    rec = sherpa_onnx.OfflineRecognizer.from_sense_voice(
        model=first('model*.onnx'), tokens=str(mdir / 'tokens.txt'),
        num_threads=2, use_itn=True, language='auto')
elif kind == 'zipformer':
    rec = sherpa_onnx.OnlineRecognizer.from_transducer(
        tokens=str(mdir / 'tokens.txt'), encoder=first('encoder*.onnx'),
        decoder=first('decoder*.onnx'), joiner=first('joiner*.onnx'),
        num_threads=2, decoding_method=method, max_active_paths=4)
else:
    rec = sherpa_onnx.OnlineRecognizer.from_paraformer(
        tokens=str(mdir / 'tokens.txt'), encoder=first('encoder*.onnx'),
        decoder=first('decoder*.onnx'), num_threads=2)

tot = {'en': [0, 0], 'zh': [0, 0]}
t_audio = t_cpu = 0
for line in (HERE / 'ref.tsv').read_text(encoding='utf-8-sig').splitlines():
    name, ref = line.split('\t')
    audio, sr = sf.read(HERE / f'{name}.wav', dtype='float32')
    t0 = time.time()
    if kind in ('sensevoice', 'funasrnano'):
        st = rec.create_stream()
        st.accept_waveform(sr, audio)
        rec.decode_stream(st)
        hyp = st.result.text
    else:
        st = rec.create_stream()
        st.accept_waveform(sr, audio)
        st.accept_waveform(sr, np.zeros(int(sr * 0.8), dtype=np.float32))
        st.input_finished()
        while rec.is_ready(st):
            rec.decode_stream(st)
        hyp = rec.get_result(st)
    t_cpu += time.time() - t0
    t_audio += len(audio) / sr
    lang = 'en' if 'en' in name.split('_')[-1][:2] or name.startswith('en') else 'zh'
    f = norm_en if lang == 'en' else norm_zh
    r, h = f(ref), f(hyp)
    e = edit(r, h)
    tot[lang][0] += e
    tot[lang][1] += len(r)
    print(f'{name} err={e}/{len(r)}  {hyp}')

for k, (e, n) in tot.items():
    if n:
        print(f'{k}: {"WER" if k == "en" else "CER"} = {100 * e / n:.1f}%')
print(f'RTF = {t_cpu / t_audio:.3f}')

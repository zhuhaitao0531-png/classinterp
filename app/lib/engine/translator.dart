// Translation service: picks direction per sentence, offline Marian by
// default, optional cloud LLM (any OpenAI-compatible chat endpoint).
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'marian.dart';

enum Lang { zh, en }

Lang detectLang(String s) {
  var cjk = 0, latin = 0;
  for (final r in s.runes) {
    if (r >= 0x4E00 && r <= 0x9FFF) {
      cjk++;
    } else if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A)) {
      latin++;
    }
  }
  // Latin letters come ~4-5 per word, Han chars ~1.5 per word.
  return cjk * 3 >= latin ? Lang.zh : Lang.en;
}

abstract class Translator {
  Future<String> translate(String text, Lang from);
  Future<void> close() async {}
}

class OfflineTranslator implements Translator {
  final String modelsDir;
  final int threads;
  MarianTranslator? _zhEn, _enZh;
  OfflineTranslator(this.modelsDir, {this.threads = 2});

  Future<void> warmUp() async {
    _zhEn ??= await MarianTranslator.load(p.join(modelsDir, 'mt-zh-en'),
        threads: threads);
    _enZh ??= await MarianTranslator.load(p.join(modelsDir, 'mt-en-zh'),
        threads: threads);
  }

  @override
  Future<String> translate(String text, Lang from) async {
    await warmUp();
    return (from == Lang.zh ? _zhEn! : _enZh!).translate(text);
  }

  @override
  Future<void> close() async {
    await _zhEn?.close();
    await _enZh?.close();
  }
}

class CloudConfig {
  String baseUrl; // e.g. https://ark.cn-beijing.volces.com/api/v3
  String apiKey;
  String model;
  CloudConfig({this.baseUrl = '', this.apiKey = '', this.model = ''});
  bool get isValid => baseUrl.isNotEmpty && apiKey.isNotEmpty && model.isNotEmpty;
  Map<String, String> toJson() =>
      {'baseUrl': baseUrl, 'apiKey': apiKey, 'model': model};
  factory CloudConfig.fromJson(Map<String, dynamic> j) => CloudConfig(
      baseUrl: j['baseUrl'] ?? '', apiKey: j['apiKey'] ?? '', model: j['model'] ?? '');
}

class CloudTranslator implements Translator {
  final CloudConfig cfg;
  final _client = http.Client();
  final List<String> _context = []; // recent source sentences for coherence
  CloudTranslator(this.cfg);

  @override
  Future<String> translate(String text, Lang from) async {
    final target = from == Lang.zh ? 'English' : 'Simplified Chinese';
    final ctx = _context.isEmpty
        ? ''
        : '\nPrevious sentences (context only, do not translate):\n${_context.join('\n')}';
    final url = Uri.parse(
        '${cfg.baseUrl.replaceAll(RegExp(r'/+$'), '')}/chat/completions');
    final r = await _client
        .post(url,
            headers: {
              'Authorization': 'Bearer ${cfg.apiKey}',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'model': cfg.model,
              'temperature': 0.2,
              'messages': [
                {
                  'role': 'system',
                  'content':
                      'You are a simultaneous interpreter in a university classroom. '
                          'Translate the user text into $target. Output only the translation, '
                          'concise and natural; keep numbers, formulas and terms accurate.$ctx'
                },
                {'role': 'user', 'content': text},
              ],
            }))
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) {
      throw Exception('cloud MT HTTP ${r.statusCode}');
    }
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    final out = (j['choices'][0]['message']['content'] as String).trim();
    _context.add(text);
    if (_context.length > 3) _context.removeAt(0);
    return out;
  }

  @override
  Future<void> close() async => _client.close();
}

/// Uses cloud when configured, falling back to offline on any error.
class HybridTranslator implements Translator {
  final OfflineTranslator offline;
  CloudTranslator? cloud;
  HybridTranslator(this.offline, {this.cloud});

  @override
  Future<String> translate(String text, Lang from) async {
    if (cloud != null) {
      try {
        return await cloud!.translate(text, from);
      } catch (_) {/* fall back */}
    }
    return offline.translate(text, from);
  }

  @override
  Future<void> close() async {
    await offline.close();
    await cloud?.close();
  }
}

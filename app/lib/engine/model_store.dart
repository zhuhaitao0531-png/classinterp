// Unpacks bundled models from Flutter assets to the app-support directory on
// first launch (native engines need real file paths).
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class ModelStore {
  static const version = 2;
  static const files = <String>[
    'asr-zh-en/encoder-epoch-99-avg-1.int8.onnx',
    'asr-zh-en/decoder-epoch-99-avg-1.int8.onnx',
    'asr-zh-en/joiner-epoch-99-avg-1.int8.onnx',
    'asr-zh-en/tokens.txt',
    'sensevoice/model.int8.onnx',
    'sensevoice/tokens.txt',
    'mt-zh-en/encoder_model_quantized.onnx',
    'mt-zh-en/decoder_model_merged_quantized.onnx',
    'mt-zh-en/tokenizer.json',
    'mt-en-zh/encoder_model_quantized.onnx',
    'mt-en-zh/decoder_model_merged_quantized.onnx',
    'mt-en-zh/tokenizer.json',
  ];

  /// Returns the models root directory, unpacking as needed.
  /// [onProgress] gets (done, total).
  static Future<String> ensure({void Function(int, int)? onProgress}) async {
    final root =
        p.join((await getApplicationSupportDirectory()).path, 'models');
    final marker = File(p.join(root, '.v$version'));
    if (await marker.exists()) return root;
    var done = 0;
    for (final f in files) {
      final dst = File(p.join(root, f));
      await dst.parent.create(recursive: true);
      final data = await rootBundle.load('assets/models/$f');
      if (!await dst.exists() || await dst.length() != data.lengthInBytes) {
        await dst.writeAsBytes(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            flush: true);
      }
      onProgress?.call(++done, files.length);
    }
    await marker.writeAsString('ok');
    return root;
  }
}

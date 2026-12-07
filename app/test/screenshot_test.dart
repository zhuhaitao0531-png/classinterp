// Renders the real HomePage with sample captions to PNG (for docs/review).
// Run: flutter test test/screenshot_test.dart   (Windows: uses Microsoft YaHei)
import 'dart:io';
import 'dart:ui' as ui;

import 'package:classinterp/app_settings.dart';
import 'package:classinterp/engine/pipeline.dart';
import 'package:classinterp/engine/translator.dart';
import 'package:classinterp/ui/home_page.dart';
import 'package:classinterp/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const cjkFont = r'C:\Windows\Fonts\msyh.ttc';
final iconFont =
    '${Platform.environment['FLUTTER_ROOT'] ?? r'C:\Users\Administrator\Apps\flutter'}'
    r'\bin\cache\artifacts\material_fonts\materialicons-regular.otf';

Future<void> loadFonts() async {
  final cjk = File(cjkFont).readAsBytesSync();
  for (final fam in ['Roboto', 'Segoe UI', '.AppleSystemUIFont']) {
    await (FontLoader(fam)..addFont(Future.value(ByteData.sublistView(cjk)))).load();
  }
  await (FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.sublistView(File(iconFont).readAsBytesSync()))))
      .load();
}

List<Segment> sample() {
  Segment s(int id, String src, String tgt, Lang l, {bool live = false}) =>
      Segment(id, src, l)
        ..tgt = tgt
        ..isFinal = !live
        ..tgtFinal = !live;
  return [
    s(1, '同学们好，今天我们来讲一下机器学习的基本概念。',
        'Hello, everyone. Today we are going to talk about the basic concepts of machine learning.', Lang.zh),
    s(2, 'Any questions before we move on?', '在我们继续之前，有什么问题吗？', Lang.en),
    s(3, '这个公式在考试中非常重要，大家一定要记住。',
        'This formula is very important in the exam, and you must remember it.', Lang.zh),
    s(4, '请大家打开课本第三十五页，我们看一下梯度下降', 'Please open page 35 of the book, let\'s look at gradient', Lang.zh,
        live: true),
  ];
}

Future<void> shoot(WidgetTester t, String name, Size size, double dpr, Mode mode,
    {TargetPlatform platform = TargetPlatform.android}) async {
  debugDefaultTargetPlatformOverride = platform;
  t.view.physicalSize = size * dpr;
  t.view.devicePixelRatio = dpr;
  final key = GlobalKey();
  final s = AppSettings()..fontSize = 20;
  await t.pumpWidget(RepaintBoundary(
    key: key,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: ThemeMode.dark,
      home: HomePage(settings: s, onThemeChanged: () {}, previewSegments: sample(), previewMode: mode),
    ),
  ));
  await t.pump(const Duration(milliseconds: 600)); // let entry animations finish
  await t.runAsync(() async {
    final ro = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final img = await ro.toImage(pixelRatio: dpr);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    final out = File('../docs/$name.png')..createSync(recursive: true);
    out.writeAsBytesSync(png!.buffer.asUint8List());
  });
  debugDefaultTargetPlatformOverride = null;
  t.view.reset();
}

void main() {
  final can = File(cjkFont).existsSync() && File(iconFont).existsSync();
  testWidgets('phone - solo', (t) async {
    await loadFonts();
    await shoot(t, 'app-phone', const Size(400, 860), 2, Mode.solo);
  }, skip: !can);
  testWidgets('desktop - classroom host', (t) async {
    await loadFonts();
    await shoot(t, 'app-desktop-host', const Size(1280, 800), 1.5, Mode.host,
        platform: TargetPlatform.macOS);
  }, skip: !can);
}

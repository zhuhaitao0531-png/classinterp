import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'engine/pipeline.dart';
import 'engine/translator.dart';

enum ShowMode { both, tgt, src }

class AppSettings {
  Direction direction = Direction.auto;
  ShowMode show = ShowMode.both;
  double fontSize = 22;
  bool speak = false;
  bool farField = true;
  double maxGainDb = 30;
  double pauseSec = 0.8;
  bool useCloud = false;
  CloudConfig cloud = CloudConfig();
  bool dark = true;
  bool hiAccuracy = true; // computers with the Fun-ASR-Nano model
  String terms = ''; // course terms for the high-accuracy model

  static Future<AppSettings> load() async {
    final sp = await SharedPreferences.getInstance();
    final s = AppSettings();
    final raw = sp.getString('settings');
    if (raw == null) return s;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      s.direction = Direction.values.byName(j['direction'] ?? 'auto');
      s.show = ShowMode.values.byName(j['show'] ?? 'both');
      s.fontSize = (j['fontSize'] as num?)?.toDouble() ?? 22;
      s.speak = j['speak'] == true;
      s.farField = j['farField'] != false;
      s.maxGainDb = (j['maxGainDb'] as num?)?.toDouble() ?? 30;
      s.pauseSec = (j['pauseSec'] as num?)?.toDouble() ?? 0.8;
      s.useCloud = j['useCloud'] == true;
      s.cloud = CloudConfig.fromJson(Map<String, dynamic>.from(j['cloud'] ?? {}));
      s.dark = j['dark'] != false;
      s.hiAccuracy = j['hiAccuracy'] != false;
      s.terms = j['terms'] as String? ?? '';
    } catch (_) {}
    return s;
  }

  Future<void> save() async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(
        'settings',
        jsonEncode({
          'direction': direction.name,
          'show': show.name,
          'fontSize': fontSize,
          'speak': speak,
          'farField': farField,
          'maxGainDb': maxGainDb,
          'pauseSec': pauseSec,
          'useCloud': useCloud,
          'cloud': cloud.toJson(),
          'dark': dark,
          'hiAccuracy': hiAccuracy,
          'terms': terms,
        }));
  }
}

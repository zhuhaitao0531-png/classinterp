import 'package:material_ui/material_ui.dart';

import '../app_settings.dart';
import '../engine/model_store.dart';
import '../engine/pipeline.dart';
import '../engine/reviser.dart';

class SettingsPage extends StatefulWidget {
  final AppSettings settings;
  const SettingsPage({super.key, required this.settings});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  AppSettings get s => widget.settings;
  late final _url = TextEditingController(text: s.cloud.baseUrl);
  late final _key = TextEditingController(text: s.cloud.apiKey);
  late final _model = TextEditingController(text: s.cloud.model);
  late final _terms = TextEditingController(text: s.terms);
  final _hasNano = Reviser.available(ModelStore.nanoDir());

  void _set(VoidCallback f) {
    setState(f);
    s.save();
  }

  @override
  void dispose() {
    s.cloud
      ..baseUrl = _url.text.trim()
      ..apiKey = _key.text.trim()
      ..model = _model.text.trim();
    s.terms = _terms.text.trim();
    s.save();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = Theme.of(context).textTheme.titleSmall;
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text('翻译方向', style: h),
        const SizedBox(height: 8),
        SegmentedButton<Direction>(
          segments: const [
            ButtonSegment(value: Direction.auto, label: Text('自动')),
            ButtonSegment(value: Direction.zh2en, label: Text('中→英')),
            ButtonSegment(value: Direction.en2zh, label: Text('英→中')),
          ],
          selected: {s.direction},
          onSelectionChanged: (v) => _set(() => s.direction = v.first),
        ),
        const SizedBox(height: 20),
        Text('字幕显示', style: h),
        const SizedBox(height: 8),
        SegmentedButton<ShowMode>(
          segments: const [
            ButtonSegment(value: ShowMode.both, label: Text('双语')),
            ButtonSegment(value: ShowMode.tgt, label: Text('只看译文')),
            ButtonSegment(value: ShowMode.src, label: Text('只看原文')),
          ],
          selected: {s.show},
          onSelectionChanged: (v) => _set(() => s.show = v.first),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('深色模式'),
          value: s.dark,
          onChanged: (v) => _set(() => s.dark = v),
        ),
        const Divider(height: 32),
        Text('收音（大教室）', style: h),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('远场增强'),
          subtitle: const Text('滤除低频噪声、自动放大远处讲者的声音。坐后排时建议开启'),
          value: s.farField,
          onChanged: (v) => _set(() => s.farField = v),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('最大放大倍数：${s.maxGainDb.round()} dB'),
          subtitle: Slider(
            min: 6, max: 40, divisions: 17,
            value: s.maxGainDb,
            onChanged: s.farField ? (v) => _set(() => s.maxGainDb = v) : null,
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('断句停顿：${s.pauseSec.toStringAsFixed(1)} 秒'),
          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Slider(
              min: 0.4, max: 2.0, divisions: 16,
              value: s.pauseSec,
              onChanged: (v) => _set(() => s.pauseSec = v),
            ),
            const Text('越短越"同声"，越长句子越完整'),
          ]),
        ),
        if (_hasNano) ...[
          const Divider(height: 32),
          Text('识别精度', style: h),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('高精度识别'),
            subtitle: const Text('每句话说完后，用大模型再听一遍并自动修正（约晚 1~3 秒）。对各地口音、嘈杂教室和专业术语明显更准'),
            value: s.hiAccuracy,
            onChanged: (v) => _set(() => s.hiAccuracy = v),
          ),
          if (s.hiAccuracy)
            TextField(
              controller: _terms,
              onChanged: (v) => s.terms = v.trim(),
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: '课程术语（可选）',
                hintText: '本课的专有名词、人名、英文术语，用逗号或换行分隔。'
                    '例如：梯度下降, backpropagation, 孙膑',
                hintMaxLines: 3,
                border: OutlineInputBorder(),
              ),
            ),
        ],
        const Divider(height: 32),
        Text('翻译引擎', style: h),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('使用云端大模型翻译'),
          subtitle: const Text('默认离线翻译。开启后使用你自己的 API（兼容 OpenAI 格式：豆包/火山方舟、DeepSeek、通义千问等），失败时自动回到离线'),
          value: s.useCloud,
          onChanged: (v) => _set(() => s.useCloud = v),
        ),
        if (s.useCloud) ...[
          TextField(
            controller: _url,
            decoration: const InputDecoration(
              labelText: 'API 地址',
              hintText: 'https://ark.cn-beijing.volces.com/api/v3',
            ),
          ),
          TextField(
            controller: _key,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'API Key（只保存在本机）'),
          ),
          TextField(
            controller: _model,
            decoration: const InputDecoration(
              labelText: '模型名',
              hintText: '如 doubao-seed-1-6-flash / deepseek-chat / qwen-turbo',
            ),
          ),
        ],
        const SizedBox(height: 24),
        Text(
          '识别：sherpa-onnx 中英双语流式模型（离线）\n翻译：opus-mt 中↔英（离线）\n朗读：系统语音',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ]),
    );
  }
}

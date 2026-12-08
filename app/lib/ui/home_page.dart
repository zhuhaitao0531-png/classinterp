import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../app_settings.dart';
import '../engine/asr_worker.dart';
import '../engine/model_store.dart';
import '../engine/pipeline.dart';
import '../engine/reviser.dart';
import '../engine/translator.dart';
import '../room/discovery.dart';
import '../room/room_client.dart';
import '../room/room_server.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'widgets.dart';

enum Mode { solo, host, join }

class HomePage extends StatefulWidget {
  final AppSettings settings;
  final VoidCallback onThemeChanged;

  /// Screenshots/tests only: show these captions and skip loading the engine.
  final List<Segment>? previewSegments;
  final Mode previewMode;
  const HomePage({
    super.key,
    required this.settings,
    required this.onThemeChanged,
    this.previewSegments,
    this.previewMode = Mode.solo,
  });
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  AppSettings get s => widget.settings;
  Mode _mode = Mode.solo;

  // engine
  String? _modelsDir;
  double _unpack = 0;
  String? _loadError;
  InterpPipeline? _pipe;
  Future<InterpPipeline>? _pipeLoading;
  OfflineTranslator? _offline;
  StreamSubscription<Segment>? _segSub;
  StreamSubscription<double>? _lvlSub;
  final _level = ValueNotifier<double>(0);
  bool _running = false;
  bool _starting = false;

  // captions
  final List<Segment> _segs = [];
  final Map<int, Segment> _byId = {};
  final _scroll = ScrollController();
  bool _follow = true;
  final _changes = StreamController<void>.broadcast();

  // room
  RoomServer? _server;
  String? _roomUrl;
  final _listeners = ValueNotifier<int>(0);
  RoomClient? _client;
  final _clientOn = ValueNotifier<bool>(false);
  final _addr = TextEditingController();
  List<String> _recent = [];
  RoomScanner? _scanner;
  List<FoundRoom> _found = [];
  bool _manual = false;

  // tts
  final _tts = FlutterTts();
  final Set<int> _spoken = {};

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (!_scroll.hasClients) return;
      _follow = _scroll.position.pixels >= _scroll.position.maxScrollExtent - 120;
    });
    final preview = widget.previewSegments;
    if (preview != null) {
      _modelsDir = 'preview';
      _mode = widget.previewMode;
      _segs.addAll(preview);
      for (final p in preview) {
        _byId[p.id] = p;
      }
      if (_mode == Mode.host) _roomUrl = 'http://192.168.1.20:8765/';
      return;
    }
    _tts.awaitSpeakCompletion(true).catchError((_) => null);
    SharedPreferences.getInstance().then((sp) {
      if (!mounted) return;
      setState(() => _recent = sp.getStringList('recentRooms') ?? []);
      // Open straight into the mode used last time (student -> join, teacher -> host).
      final last = Mode.values.where((m) => m.name == sp.getString('lastMode')).firstOrNull;
      if (last != null && last != Mode.solo) _setMode(last);
    });
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      final dir = await ModelStore.ensure(
          onProgress: (d, t) => setState(() => _unpack = d / t));
      setState(() => _modelsDir = dir);
      // Load the recognizer in the background right away so the first tap is instant.
      unawaited(_ensurePipeline());
    } catch (e) {
      setState(() => _loadError = '$e');
    }
  }

  Translator _buildTranslator() {
    _offline ??= OfflineTranslator('$_modelsDir');
    final cloud = s.useCloud && s.cloud.isValid ? CloudTranslator(s.cloud) : null;
    return HybridTranslator(_offline!, cloud: cloud);
  }

  Future<InterpPipeline> _ensurePipeline() {
    if (_pipe != null) return Future.value(_pipe);
    return _pipeLoading ??= () async {
      Reviser? reviser;
      final nano = ModelStore.nanoDir();
      if (s.hiAccuracy && Reviser.available(nano)) {
        try {
          reviser = await Reviser.spawn(
              ReviserConfig(modelDir: nano!, hotwords: Reviser.normalizeTerms(s.terms)));
        } catch (_) {
          reviser = null; // fall back to the standard path
        }
      }
      final pipe = await InterpPipeline.create(
        asr: AsrWorkerConfig(
          modelDir: '$_modelsDir/asr-zh-en',
          refineDir: '$_modelsDir/sensevoice',
          pauseSec: s.pauseSec,
          farField: s.farField,
          maxGainDb: s.maxGainDb,
          sendAudio: reviser != null,
        ),
        translator: _buildTranslator(),
        direction: s.direction,
        reviser: reviser,
      );
      _segSub = pipe.updates.listen(_onSegment);
      _lvlSub = pipe.level.listen((v) => _level.value = v);
      unawaited(_offline!.warmUp());
      _pipe = pipe;
      _pipeLoading = null;
      return pipe;
    }();
  }

  Future<void> _resetPipeline() async {
    if (_pipe == null) return;
    await _segSub?.cancel();
    await _lvlSub?.cancel();
    await _pipe!.dispose();
    _pipe = null;
    _offline = null;
    unawaited(_ensurePipeline());
  }

  void _onSegment(Segment seg) {
    final isNew = !_byId.containsKey(seg.id);
    setState(() {
      if (isNew) {
        _byId[seg.id] = seg;
        _segs.add(seg);
        if (_segs.length > 500) _byId.remove(_segs.removeAt(0).id);
      } else {
        _byId[seg.id]!
          ..src = seg.src
          ..tgt = seg.tgt
          ..lang = seg.lang
          ..isFinal = seg.isFinal
          ..tgtFinal = seg.tgtFinal;
      }
    });
    _changes.add(null);
    _server?.broadcast(seg);
    if (s.speak && seg.tgtFinal && seg.tgt.isNotEmpty && _spoken.add(seg.id)) {
      _say(seg);
    }
    if (_follow) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scroll.hasClients) return;
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
      });
    }
  }

  Future<void> _say(Segment seg) async {
    await _tts.setLanguage(seg.lang == Lang.zh ? 'en-US' : 'zh-CN');
    await _tts.setSpeechRate(0.5);
    await _tts.speak(seg.tgt);
  }

  Future<void> _toggleMic() async {
    if (_modelsDir == null || _starting) return;
    if (_running) {
      await _pipe!.stop();
      await WakelockPlus.disable();
      _level.value = 0;
      setState(() => _running = false);
      return;
    }
    setState(() => _starting = true);
    try {
      final pipe = await _ensurePipeline();
      pipe.direction = s.direction;
      if (!await pipe.start()) {
        _toast('没有麦克风权限，请在系统设置中允许“课堂同传”使用麦克风');
        return;
      }
      await WakelockPlus.enable();
      setState(() => _running = true);
    } catch (e) {
      _toast('启动失败：$e');
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _setMode(Mode m) async {
    if (m == _mode) return;
    if (_running) await _toggleMic();
    if (_mode == Mode.host) {
      await _server?.stop();
      _server = null;
      _roomUrl = null;
    }
    if (_mode == Mode.join) {
      await _client?.close();
      _client = null;
      _clientOn.value = false;
      _scanner?.stop();
      _scanner = null;
      _found = [];
    }
    if (widget.previewSegments == null) {
      SharedPreferences.getInstance().then((sp) => sp.setString('lastMode', m.name));
    }
    setState(() {
      _mode = m;
      _segs.clear();
      _byId.clear();
      _pipe?.clear();
    });
    if (m == Mode.host) {
      final srv = RoomServer(history: () => _pipe?.history ?? []);
      try {
        final url = await srv.start();
        srv.listenerCount.listen((n) => _listeners.value = n);
        setState(() {
          _server = srv;
          _roomUrl = url;
        });
      } catch (e) {
        _toast('无法开启课堂广播：$e');
      }
    }
    if (m == Mode.join) await _startScan();
  }

  Future<void> _startScan() async {
    final sc = RoomScanner();
    try {
      await sc.start();
    } catch (_) {
      setState(() => _manual = true); // port busy / no network: fall back to typing
      return;
    }
    _scanner = sc;
    sc.rooms.listen((rooms) {
      if (!mounted) return;
      setState(() => _found = rooms);
      // Exactly one classroom nearby and not connected yet: just join it.
      if (_client == null && rooms.length == 1) _join(rooms.first.address);
    });
  }

  Future<void> _join([String? addr]) async {
    final text = (addr ?? _addr.text).trim();
    if (text.isEmpty) return;
    _addr.text = text;
    await _client?.close();
    final c = RoomClient(RoomClient.parse(text));
    c.segments.listen(_onSegment);
    c.connected.listen((v) => _clientOn.value = v);
    c.connect();
    setState(() {
      _client = c;
      _segs.clear();
      _byId.clear();
      _recent = [text, ..._recent.where((e) => e != text)].take(4).toList();
    });
    (await SharedPreferences.getInstance()).setStringList('recentRooms', _recent);
  }

  void _toast(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  @override
  void dispose() {
    _segSub?.cancel();
    _lvlSub?.cancel();
    _pipe?.dispose();
    _server?.stop();
    _client?.close();
    _scanner?.stop();
    _tts.stop();
    _changes.close();
    super.dispose();
  }

  // ================================================================ UI
  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final wide = w >= 900;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.alphaBlend(cs.primary.withValues(alpha: .07), cs.surface),
              cs.surface,
            ],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Column(children: [
            _topBar(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<Mode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: Mode.solo, icon: Icon(Icons.graphic_eq_rounded), label: Text('本机同传')),
                    ButtonSegment(value: Mode.host, icon: Icon(Icons.podcasts_rounded), label: Text('课堂主讲')),
                    ButtonSegment(value: Mode.join, icon: Icon(Icons.headphones_rounded), label: Text('加入课堂')),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (v) => _setMode(v.first),
                ),
              ),
            ),
            if (_modelsDir == null) _unpackBanner(),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: KeyedSubtree(
                  key: ValueKey(_mode),
                  child: wide && _mode == Mode.host
                      ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Expanded(child: _captions()),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(0, 0, 16, 16),
                            child: SizedBox(width: 320, child: _roomCard(compact: false)),
                          ),
                        ])
                      : Column(children: [
                          if (_mode == Mode.host) _roomCard(compact: true),
                          if (_mode == Mode.join) _joinCard(),
                          Expanded(child: _captions()),
                        ]),
                ),
              ),
            ),
            if (_mode != Mode.join) _bottomBar(),
          ]),
        ),
      ),
    );
  }

  Widget _topBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
      child: Row(children: [
        const AppLogo(size: 34),
        const SizedBox(width: 10),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('课堂同传', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          Text('中英实时互译 · 离线可用',
              style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ]),
        const Spacer(),
        // Phones: only the read-aloud toggle stays visible; the rest goes
        // into an overflow menu so the bar never overflows.
        if (MediaQuery.sizeOf(context).width >= 560) ...[
          _iconBtn(Icons.text_decrease_rounded, '字号 -', () => _font(-2)),
          _iconBtn(Icons.text_increase_rounded, '字号 +', () => _font(2)),
        ],
        _iconBtn(s.speak ? Icons.volume_up_rounded : Icons.volume_off_rounded,
            s.speak ? '关闭朗读' : '朗读译文', () {
          setState(() => s.speak = !s.speak);
          if (!s.speak) _tts.stop();
          s.save();
        }, active: s.speak),
        if (MediaQuery.sizeOf(context).width >= 560) ...[
          if (_mode != Mode.join && _segs.isNotEmpty)
            _iconBtn(Icons.fit_screen_rounded, '投屏大字幕', _openProjector),
          _iconBtn(Icons.tune_rounded, '设置', _openSettings),
        ] else
          _moreMenu(),
      ]),
    );
  }

  Widget _moreMenu() => PopupMenuButton<String>(
        tooltip: '更多',
        icon: const Icon(Icons.more_vert_rounded),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        onSelected: (v) => switch (v) {
          'bigger' => _font(2),
          'smaller' => _font(-2),
          'projector' => _openProjector(),
          _ => _openSettings(),
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'bigger', child: ListTile(leading: Icon(Icons.text_increase_rounded), title: Text('字号放大'), dense: true)),
          const PopupMenuItem(value: 'smaller', child: ListTile(leading: Icon(Icons.text_decrease_rounded), title: Text('字号缩小'), dense: true)),
          if (_mode != Mode.join && _segs.isNotEmpty)
            const PopupMenuItem(value: 'projector', child: ListTile(leading: Icon(Icons.fit_screen_rounded), title: Text('投屏大字幕'), dense: true)),
          const PopupMenuItem(value: 'settings', child: ListTile(leading: Icon(Icons.tune_rounded), title: Text('设置'), dense: true)),
        ],
      );

  Widget _iconBtn(IconData i, String tip, VoidCallback f, {bool active = false}) =>
      IconButton(
        tooltip: tip,
        onPressed: f,
        icon: Icon(i, color: active ? Theme.of(context).colorScheme.primary : null),
      );

  void _font(double d) => setState(() {
        s.fontSize = (s.fontSize + d).clamp(14, 48).toDouble();
        s.save();
      });

  void _openProjector() => Navigator.of(context).push(MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ProjectorPage(changes: _changes.stream, segments: () => _segs, s: s),
      ));

  Future<void> _openSettings() async {
    String key() => '${s.pauseSec}|${s.farField}|${s.maxGainDb}|${s.useCloud}|${s.cloud.toJson()}'
        '|${s.hiAccuracy}|${s.terms}';
    final before = key();
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => SettingsPage(settings: s)));
    widget.onThemeChanged();
    final after = key();
    if (before != after && !_running) await _resetPipeline();
    setState(() {});
  }

  Widget _unpackBanner() {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: _loadError != null
              ? Text('模型加载失败：$_loadError', style: TextStyle(color: cs.error))
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('首次启动，正在准备离线模型…', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(value: _unpack == 0 ? null : _unpack, minHeight: 6),
                  ),
                  const SizedBox(height: 6),
                  Text('只需一次，之后秒开', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                ]),
        ),
      ),
    );
  }

  Widget _captions() {
    if (_segs.isEmpty) return _emptyState();
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: ListView.builder(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          itemCount: _segs.length,
          itemBuilder: (_, i) {
            final seg = _segs[i];
            final tile = CaptionTile(seg: seg, s: s, isLatest: i == _segs.length - 1);
            // Animate only freshly added captions.
            return KeyedSubtree(
              key: ValueKey(seg.id),
              child: i >= _segs.length - 2 ? AppearOnce(child: tile) : tile,
            );
          },
        ),
      ),
    );
  }

  Widget _emptyState() {
    final cs = Theme.of(context).colorScheme;
    final (icon, title, sub) = switch (_mode) {
      Mode.solo => (Icons.graphic_eq_rounded, '点击下方按钮开始同传', '中英文可以混着说，自动识别翻译方向\n坐在后排时，在设置里打开“远场增强”'),
      Mode.host => (Icons.podcasts_rounded, '讲台模式', '把设备放在讲台或用领夹麦近距离收音\n学生打开 App 选“加入课堂”自动连上；没装 App 的扫码看'),
      Mode.join => (Icons.headphones_rounded, '加入课堂', '和讲台连同一个 Wi-Fi，打开即自动连上\n不用扫码，也不用输地址'),
    };
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: cs.primary.withValues(alpha: .1),
            ),
            child: Icon(icon, size: 40, color: cs.primary),
          ),
          const SizedBox(height: 18),
          Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(sub,
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant, height: 1.6)),
        ]),
      ),
    );
  }

  Widget _bottomBar() {
    final cs = Theme.of(context).colorScheme;
    final dir = switch (s.direction) {
      Direction.auto => '自动互译',
      Direction.zh2en => '中 → 英',
      Direction.en2zh => '英 → 中',
    };
    final status = _modelsDir == null
        ? '准备中…'
        : _starting
            ? '正在启动…'
            : _running
                ? '正在聆听'
                : '轻点开始';
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .12), blurRadius: 20)],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(status, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  _chip(Icons.translate_rounded, dir),
                  if (s.farField) _chip(Icons.surround_sound_rounded, '远场增强'),
                  _chip(s.useCloud && s.cloud.isValid ? Icons.cloud_rounded : Icons.offline_bolt_rounded,
                      s.useCloud && s.cloud.isValid ? '云端翻译' : '离线翻译'),
                ]),
              ]),
            ),
            PulseMicButton(
              running: _running,
              enabled: _modelsDir != null && !_starting,
              level: _level,
              onTap: _toggleMic,
            ),
          ]),
        ),
      ),
    );
  }

  Widget _chip(IconData i, String t) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(i, size: 13, color: cs.primary),
        const SizedBox(width: 4),
        Text(t, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
      ]),
    );
  }

  Widget _roomCard({required bool compact}) {
    final cs = Theme.of(context).colorScheme;
    if (_roomUrl == null) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: LinearProgressIndicator(),
      );
    }
    final qr = Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
      child: QrImageView(
        data: _roomUrl!,
        size: compact ? 104 : 236,
        eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.circle, color: Color(0xFF1B2A4A)),
        dataModuleStyle: const QrDataModuleStyle(
            dataModuleShape: QrDataModuleShape.circle, color: Color(0xFF1B2A4A)),
      ),
    );
    final info = Column(
      crossAxisAlignment: compact ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('房间 ${_server?.code ?? '4321'}',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 1)),
        const SizedBox(height: 2),
        Text('学生打开 App 自动连上；没装 App 的扫码用浏览器看', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
        const SizedBox(height: 8),
        ValueListenableBuilder<int>(
          valueListenable: _listeners,
          builder: (_, n, _) => _chip(Icons.people_alt_rounded, '在线 $n 人'),
        ),
        const SizedBox(height: 4),
        TextButton.icon(
          style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: _roomUrl!));
            _toast('已复制：$_roomUrl');
          },
          icon: const Icon(Icons.link_rounded, size: 16),
          label: Text(_roomUrl!, style: const TextStyle(fontSize: 12)),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: compact
              ? Row(children: [qr, const SizedBox(width: 14), Expanded(child: info)])
              : Column(children: [qr, const SizedBox(height: 14), info]),
        ),
      ),
    );
  }

  Widget _nearby() {
    final joined = _client?.base;
    if (_found.isEmpty) {
      return Row(children: [
        const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        const SizedBox(width: 10),
        const Expanded(child: Text('正在寻找附近的课堂…', style: TextStyle(fontSize: 14))),
        TextButton(
          onPressed: () => setState(() => _manual = !_manual),
          child: Text(_manual ? '收起' : '手动输入'),
        ),
      ]);
    }
    return Column(children: [
      for (final r in _found)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: CircleAvatar(
            backgroundColor: AppColors.accent.withValues(alpha: .15),
            child: const Icon(Icons.podcasts_rounded, color: AppColors.accent),
          ),
          title: Text('课堂 ${r.code}', style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(r.name.isEmpty ? r.ip : '${r.name} · ${r.ip}'),
          trailing: joined != null && joined.host == r.ip && joined.port == r.port
              ? const Chip(label: Text('已加入'), visualDensity: VisualDensity.compact)
              : FilledButton.tonal(onPressed: () => _join(r.address), child: const Text('加入')),
        ),
    ]);
  }

  Widget _joinCard() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _nearby(),
            if (_manual || _found.isEmpty && _client == null && _recent.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _addr,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.go,
                  onSubmitted: (_) => _join(),
                  decoration: const InputDecoration(
                    hintText: '讲台地址，如 192.168.1.20',
                    prefixIcon: Icon(Icons.wifi_tethering_rounded),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(
                onPressed: _join,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(72, 50),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: Text(_client == null ? '加入' : '重连'),
              ),
            ]),
            ],
            if (_client != null || _recent.isNotEmpty) const SizedBox(height: 10),
            Row(children: [
              if (_client != null)
                ValueListenableBuilder<bool>(
                  valueListenable: _clientOn,
                  builder: (_, on, _) => Row(children: [
                    Icon(Icons.circle, size: 10, color: on ? Colors.green : AppColors.live),
                    const SizedBox(width: 6),
                    Text(on ? '已连接' : '连接中…', style: const TextStyle(fontSize: 12.5)),
                    const SizedBox(width: 12),
                  ]),
                ),
              Expanded(
                child: Wrap(spacing: 6, children: [
                  for (final r in _recent)
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(Icons.history_rounded, size: 16),
                      label: Text(r, style: const TextStyle(fontSize: 12)),
                      onPressed: () => _join(r),
                    ),
                ]),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

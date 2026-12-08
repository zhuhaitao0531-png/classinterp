import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:material_ui/material_ui.dart';

import '../app_settings.dart';
import '../engine/pipeline.dart';
import 'theme.dart';

/// App mark: gradient rounded square with "译".
class AppLogo extends StatelessWidget {
  final double size;
  const AppLogo({super.key, this.size = 32});
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: AppColors.gradient,
          borderRadius: BorderRadius.circular(size * 0.28),
        ),
        alignment: Alignment.center,
        child: Text('译',
            style: TextStyle(
                color: Colors.white,
                fontSize: size * 0.56,
                fontWeight: FontWeight.w800,
                height: 1)),
      );
}

/// Fades + slides a child in the first time it is built.
class AppearOnce extends StatelessWidget {
  final Widget child;
  const AppearOnce({super.key, required this.child});
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        builder: (_, t, c) => Opacity(
          opacity: t,
          child: Transform.translate(offset: Offset(0, (1 - t) * 14), child: c),
        ),
        child: child,
      );
}

/// One bilingual caption. The sentence still being spoken gets an accent
/// border, a blinking caret and a softer provisional translation.
class CaptionTile extends StatelessWidget {
  final Segment seg;
  final AppSettings s;
  final bool isLatest;
  const CaptionTile(
      {super.key, required this.seg, required this.s, required this.isLatest});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final live = !seg.isFinal || !seg.tgtFinal;
    final showSrc = s.show != ShowMode.tgt;
    final showTgt = s.show != ShowMode.src;
    final fs = s.fontSize;
    final srcStyle = TextStyle(
      fontSize: showTgt ? fs * 0.74 : fs,
      height: 1.45,
      color: showTgt ? cs.onSurfaceVariant : cs.onSurface,
      fontWeight: showTgt ? FontWeight.w400 : FontWeight.w600,
    );
    final tgtStyle = TextStyle(
      fontSize: fs,
      height: 1.4,
      fontWeight: FontWeight.w700,
      color: seg.tgtFinal ? cs.onSurface : cs.onSurface.withValues(alpha: 0.62),
    );
    final langTag = seg.lang.name == 'zh' ? '中 → EN' : 'EN → 中';

    final body = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(langTag,
              style: TextStyle(
                  fontSize: 11,
                  letterSpacing: .5,
                  fontWeight: FontWeight.w600,
                  color: cs.primary)),
          if (seg.revised) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: '已由高精度模型校对',
              child: Icon(Icons.verified_rounded, size: 13, color: cs.primary.withValues(alpha: .7)),
            ),
          ],
          const Spacer(),
          if (live) const _LiveDot(),
        ]),
        const SizedBox(height: 6),
        if (showSrc)
          AnimatedSize(
            duration: const Duration(milliseconds: 160),
            alignment: Alignment.topLeft,
            child: Text.rich(TextSpan(children: [
              TextSpan(text: seg.src),
              if (!seg.isFinal)
                WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: _Caret(height: srcStyle.fontSize! * 1.1)),
            ]), style: srcStyle),
          ),
        if (showSrc && showTgt) const SizedBox(height: 6),
        if (showTgt)
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            layoutBuilder: (cur, prev) => Stack(
                alignment: Alignment.topLeft, children: [...prev, ?cur]),
            child: SelectableText(
              seg.tgt.isEmpty ? '…' : seg.tgt,
              key: ValueKey('${seg.id}-${seg.tgt}'),
              style: tgtStyle,
            ),
          ),
      ]),
    );

    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: live && isLatest
              ? cs.primary.withValues(alpha: 0.55)
              : cs.outlineVariant.withValues(alpha: 0.25),
          width: live && isLatest ? 1.4 : 1,
        ),
        boxShadow: live && isLatest
            ? [BoxShadow(color: cs.primary.withValues(alpha: 0.12), blurRadius: 18)]
            : const [],
      ),
      child: body,
    );
  }
}

class _LiveDot extends StatefulWidget {
  const _LiveDot();
  @override
  State<_LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<_LiveDot> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900))
    ..repeat(reverse: true);
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween(begin: .35, end: 1.0).animate(_c),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
              width: 7,
              height: 7,
              decoration: const BoxDecoration(
                  color: AppColors.live, shape: BoxShape.circle)),
          const SizedBox(width: 5),
          const Text('实时',
              style: TextStyle(
                  fontSize: 11, color: AppColors.live, fontWeight: FontWeight.w600)),
        ]),
      );
}

class _Caret extends StatefulWidget {
  final double height;
  const _Caret({required this.height});
  @override
  State<_Caret> createState() => _CaretState();
}

class _CaretState extends State<_Caret> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1000))
    ..repeat();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _c.drive(TweenSequence([
          TweenSequenceItem(tween: ConstantTween(1.0), weight: 1),
          TweenSequenceItem(tween: ConstantTween(0.0), weight: 1),
        ])),
        child: Container(
          margin: const EdgeInsets.only(left: 3),
          width: 2.5,
          height: widget.height,
          color: Theme.of(context).colorScheme.primary,
        ),
      );
}

/// Big round mic button with ripples driven by the input level.
class PulseMicButton extends StatefulWidget {
  final bool running;
  final bool enabled;
  final ValueListenable<double> level;
  final VoidCallback onTap;
  const PulseMicButton({
    super.key,
    required this.running,
    required this.enabled,
    required this.level,
    required this.onTap,
  });
  @override
  State<PulseMicButton> createState() => _PulseMicButtonState();
}

class _PulseMicButtonState extends State<PulseMicButton>
    with SingleTickerProviderStateMixin {
  late final _spin = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1600));

  @override
  void didUpdateWidget(covariant PulseMicButton old) {
    super.didUpdateWidget(old);
    widget.running ? _spin.repeat() : _spin.stop();
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const size = 76.0;
    return SizedBox(
      width: size * 1.9,
      height: size * 1.9,
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: Listenable.merge([_spin, widget.level]),
          builder: (_, _) => CustomPaint(
            painter: _RipplePainter(
              t: _spin.value,
              level: widget.running ? widget.level.value : 0,
              color: widget.running ? AppColors.live : AppColors.accent,
            ),
            child: Center(
              child: AnimatedScale(
                scale: widget.running ? 1 + widget.level.value * 0.08 : 1,
                duration: const Duration(milliseconds: 90),
                child: Material(
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  elevation: 6,
                  shadowColor: (widget.running ? AppColors.live : AppColors.accent)
                      .withValues(alpha: .5),
                  child: Ink(
                    width: size,
                    height: size,
                    decoration: BoxDecoration(
                      gradient: widget.running
                          ? const LinearGradient(
                              colors: [Color(0xFFFF6B7D), Color(0xFFE5395B)])
                          : AppColors.gradient,
                    ),
                    child: InkWell(
                      onTap: widget.enabled ? widget.onTap : null,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        transitionBuilder: (c, a) =>
                            ScaleTransition(scale: a, child: c),
                        child: Icon(
                          widget.running ? Icons.stop_rounded : Icons.mic_rounded,
                          key: ValueKey(widget.running),
                          color: Colors.white.withValues(alpha: widget.enabled ? 1 : .5),
                          size: 38,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RipplePainter extends CustomPainter {
  final double t, level;
  final Color color;
  _RipplePainter({required this.t, required this.level, required this.color});
  @override
  void paint(Canvas canvas, Size size) {
    if (level <= 0.01 && t == 0) return;
    final c = size.center(Offset.zero);
    final base = size.width / 1.9 / 2;
    for (var i = 0; i < 3; i++) {
      final p = (t + i / 3) % 1.0;
      final r = base + p * base * (0.35 + level * 0.9);
      final a = (1 - p) * (0.18 + level * 0.35);
      canvas.drawCircle(
          c, r, Paint()..color = color.withValues(alpha: a.clamp(0, 1)));
    }
  }

  @override
  bool shouldRepaint(_RipplePainter o) =>
      o.t != t || o.level != level || o.color != color;
}

/// Full-screen projector view: the last two sentences in huge type.
class ProjectorPage extends StatelessWidget {
  final Stream<void> changes;
  final List<Segment> Function() segments;
  final AppSettings s;
  const ProjectorPage(
      {super.key, required this.changes, required this.segments, required this.s});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: () => Navigator.of(context).pop(),
        child: SafeArea(
          child: StreamBuilder<void>(
            stream: changes,
            builder: (context, _) {
              final all = segments();
              final last = all.length <= 2 ? all : all.sublist(all.length - 2);
              return LayoutBuilder(builder: (context, box) {
                final big = math.max(28.0, box.maxWidth / 22);
                return Padding(
                  padding: EdgeInsets.symmetric(
                      horizontal: box.maxWidth * .06, vertical: 32),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final seg in last) ...[
                        if (s.show != ShowMode.tgt)
                          Text(seg.src,
                              style: TextStyle(
                                  color: Colors.white60,
                                  fontSize: big * .62,
                                  height: 1.35)),
                        if (s.show != ShowMode.src)
                          Text(seg.tgt.isEmpty ? '…' : seg.tgt,
                              style: TextStyle(
                                  color: seg.tgtFinal ? Colors.white : Colors.white70,
                                  fontSize: big,
                                  fontWeight: FontWeight.w700,
                                  height: 1.3)),
                        const SizedBox(height: 28),
                      ],
                      const Text('点击任意处退出投屏',
                          style: TextStyle(color: Colors.white24, fontSize: 13)),
                    ],
                  ),
                );
              });
            },
          ),
        ),
      ),
    );
  }
}

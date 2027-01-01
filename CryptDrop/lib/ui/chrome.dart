import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'cd_icons.dart';

/// 应用内统一的等宽字体栈。
const String cdMonoFamily = 'Consolas';
const List<String> cdMonoFallback = <String>[
  'Cascadia Mono',
  'DejaVu Sans Mono',
  'Liberation Mono',
  'Menlo',
  'Courier New',
  'Microsoft YaHei',
  'PingFang SC',
  'monospace',
];

TextStyle cdMonoStyle({
  double fontSize = 12,
  Color? color,
  FontWeight weight = FontWeight.w500,
  double letterSpacing = 0,
  double height = 1.3,
  List<Shadow>? shadows,
}) {
  return TextStyle(
    fontFamily: cdMonoFamily,
    fontFamilyFallback: cdMonoFallback,
    fontSize: fontSize,
    color: color,
    fontWeight: weight,
    letterSpacing: letterSpacing,
    height: height,
    shadows: shadows,
  );
}

// ---------------------------------------------------------------------------
// 主题化背景：每套主题有自己的一套图案语言，而不是同一张底图换颜色
// ---------------------------------------------------------------------------

class CdBackdrop extends StatelessWidget {
  const CdBackdrop({super.key, required this.theme, this.child});

  final CdIntroTheme theme;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        painter: _CdBackdropPainter(theme),
        child: SizedBox.expand(child: child),
      ),
    );
  }
}

class _CdBackdropPainter extends CustomPainter {
  _CdBackdropPainter(this.t);

  final CdIntroTheme t;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;
    final rect = Offset.zero & size;

    // 底色
    canvas.drawRect(rect, Paint()..color = t.bg);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color.lerp(t.bg, t.primary, 0.07)!,
            t.bg,
            Color.lerp(t.bg, t.primary, 0.035)!,
          ],
          stops: const <double>[0.0, 0.52, 1.0],
        ).createShader(rect),
    );

    // 顶部主光晕
    final topCenter = Offset(w * 0.5, -h * 0.16);
    final topR = math.max(w, h) * 0.82;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            t.primary.withValues(alpha: 0.24),
            t.primary.withValues(alpha: 0.06),
            t.primary.withValues(alpha: 0.0),
          ],
          stops: const <double>[0.0, 0.42, 1.0],
        ).createShader(Rect.fromCircle(center: topCenter, radius: topR)),
    );

    // 右下强调色光晕
    final accentCenter = Offset(w * 0.94, h * 1.06);
    final accentR = math.max(w, h) * 0.62;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            t.accent.withValues(alpha: 0.13),
            t.accent.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: accentCenter, radius: accentR)),
    );

    _paintPattern(canvas, size);

    // 扫描线（不同主题密度/强度不同）
    switch (t.id) {
      case 'amber':
        _scanlines(canvas, size, 2.5, Colors.black, 0.16);
        _scanlines(canvas, size, 2.5, t.primary, 0.020);
      case 'matrix':
        _scanlines(canvas, size, 3, Colors.black, 0.10);
      case 'mono':
        _scanlines(canvas, size, 4, Colors.black, 0.07);
      default:
        _scanlines(canvas, size, 3, Colors.black, 0.075);
    }

    // 暗角
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            Colors.transparent,
            Colors.black.withValues(alpha: 0.30),
            Colors.black.withValues(alpha: 0.62),
          ],
          stops: const <double>[0.55, 0.86, 1.0],
        ).createShader(rect),
    );
  }

  void _scanlines(Canvas canvas, Size size, double step, Color color, double alpha) {
    final p = Paint()..color = color.withValues(alpha: alpha);
    for (var y = 0.0; y < size.height; y += step) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 1), p);
    }
  }

  void _paintPattern(Canvas canvas, Size size) {
    switch (t.id) {
      case 'matrix':
        _patternMatrix(canvas, size);
      case 'amber':
        _patternAmber(canvas, size);
      case 'cyber':
        _patternCyber(canvas, size);
      case 'ice':
        _patternIce(canvas, size);
      case 'crimson':
        _patternCrimson(canvas, size);
      case 'vapor':
        _patternVapor(canvas, size);
      default:
        _patternMono(canvas, size);
    }
  }

  /// 矩阵：竖向代码雨列（静态确定性伪随机）。
  void _patternMatrix(Canvas canvas, Size s) {
    final rnd = math.Random(7);
    const colW = 38.0;
    final cols = (s.width / colW).ceil();
    for (var i = 0; i < cols; i++) {
      final x = i * colW + 16;
      final hot = rnd.nextDouble();
      var y = rnd.nextDouble() * 110 - 60;
      while (y < s.height) {
        final len = 6 + rnd.nextDouble() * 18;
        final a = 0.030 + rnd.nextDouble() * 0.070 + (hot > 0.82 ? 0.045 : 0);
        canvas.drawRect(
          Rect.fromLTWH(x, y, 2.0, len),
          Paint()..color = (rnd.nextDouble() > 0.86 ? t.accent : t.primary).withValues(alpha: a),
        );
        y += len + 8 + rnd.nextDouble() * 26;
      }
    }
    // 顶部隐约的下行亮带
    canvas.drawRect(
      Rect.fromLTWH(0, 0, s.width, s.height * 0.18),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[t.primary.withValues(alpha: 0.07), t.primary.withValues(alpha: 0.0)],
        ).createShader(Rect.fromLTWH(0, 0, s.width, s.height * 0.18)),
    );
  }

  /// 琥珀 CRT：圆角屏幕边框 + 中心暖晕 + 顶部荧光带。
  void _patternAmber(Canvas canvas, Size s) {
    final inset = (math.min(s.width, s.height) * 0.035).clamp(10.0, 26.0);
    final outer = RRect.fromRectAndRadius(
      Rect.fromLTWH(inset, inset, s.width - inset * 2, s.height - inset * 2),
      Radius.circular(inset * 1.5),
    );
    canvas.drawRRect(outer, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = t.primary.withValues(alpha: 0.13));
    canvas.drawRRect(outer.deflate(7), Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = t.primary.withValues(alpha: 0.06));
    // 中心暖晕
    final cx = s.width * 0.5;
    final cy = s.height * 0.42;
    canvas.drawRect(
      Offset.zero & s,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[t.primary.withValues(alpha: 0.10), t.primary.withValues(alpha: 0.0)],
          stops: const <double>[0.0, 1.0],
        ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: math.min(s.width, s.height) * 0.55)),
    );
    // 顶部水平亮带（模拟回扫）
    final band = Rect.fromLTWH(0, s.height * 0.12, s.width, s.height * 0.10);
    canvas.drawRect(
      band,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[t.primary.withValues(alpha: 0.0), t.primary.withValues(alpha: 0.055), t.primary.withValues(alpha: 0.0)],
        ).createShader(band),
    );
  }

  /// 赛博霓虹：地平线 + 透视网格 + 条纹落日。
  void _patternCyber(Canvas canvas, Size s) {
    final horizon = s.height * 0.58;
    final r = math.min(s.width, s.height) * 0.24;
    final sunC = Offset(s.width * 0.5, horizon - r * 0.42);

    // 条纹落日
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: sunC, radius: r)));
    canvas.drawRect(
      Rect.fromCircle(center: sunC, radius: r),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[t.accent.withValues(alpha: 0.12), t.primary.withValues(alpha: 0.02)],
        ).createShader(Rect.fromCircle(center: sunC, radius: r)),
    );
    final cut = Paint()..color = t.bg.withValues(alpha: 0.92);
    for (var i = 0; i < 6; i++) {
      final y = sunC.dy + r * 0.12 + i * (r * 0.16);
      final th = 1.6 + i * 1.5;
      canvas.drawRect(Rect.fromLTWH(sunC.dx - r, y, r * 2, th), cut);
    }
    canvas.restore();

    // 地平线
    final hl = Paint()
      ..shader = LinearGradient(
        colors: <Color>[t.accent.withValues(alpha: 0.0), t.accent.withValues(alpha: 0.32), t.accent.withValues(alpha: 0.0)],
        stops: const <double>[0.0, 0.5, 1.0],
      ).createShader(Rect.fromLTWH(0, horizon - 1, s.width, 2));
    canvas.drawRect(Rect.fromLTWH(0, horizon - 1, s.width, 2), hl);

    // 透视地板
    final floor = Paint()
      ..strokeWidth = 1
      ..color = t.primary.withValues(alpha: 0.085);
    final vp = Offset(s.width * 0.5, horizon);
    for (var i = -12; i <= 12; i++) {
      final bx = s.width * 0.5 + i * s.width * 0.13;
      canvas.drawLine(vp, Offset(bx, s.height), floor);
    }
    final depth = s.height - horizon;
    for (var k = 1; k <= 9; k++) {
      final f = math.pow(k / 9, 1.9).toDouble();
      final y = horizon + depth * f;
      canvas.drawLine(Offset(0, y), Offset(s.width, y), floor..color = t.primary.withValues(alpha: 0.03 + 0.07 * f));
    }
  }

  /// 极地寒冰：折面冰晶 + 裂纹线 + 冰尘。
  void _patternIce(Canvas canvas, Size s) {
    final shard = Paint()..color = t.primary.withValues(alpha: 0.05);
    final shard2 = Paint()..color = t.accent.withValues(alpha: 0.035);
    // 左上、右下大折面
    canvas.drawPath(
      Path()
        ..moveTo(0, 0)
        ..lineTo(s.width * 0.46, 0)
        ..lineTo(0, s.height * 0.58)
        ..close(),
      shard,
    );
    canvas.drawPath(
      Path()
        ..moveTo(s.width, s.height)
        ..lineTo(s.width * 0.58, s.height)
        ..lineTo(s.width, s.height * 0.36)
        ..close(),
      shard2,
    );
    // 冰裂纹
    final crack = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = t.primary.withValues(alpha: 0.075);
    for (final seg in <List<Offset>>[
      <Offset>[Offset(s.width * 0.12, 0), Offset(s.width * 0.26, s.height * 0.34), Offset(s.width * 0.18, s.height * 0.62), Offset(s.width * 0.33, s.height)],
      <Offset>[Offset(s.width * 0.88, 0), Offset(s.width * 0.74, s.height * 0.30), Offset(s.width * 0.84, s.height * 0.58), Offset(s.width * 0.70, s.height)],
      <Offset>[Offset(0, s.height * 0.36), Offset(s.width * 0.26, s.height * 0.34)],
      <Offset>[Offset(s.width, s.height * 0.56), Offset(s.width * 0.84, s.height * 0.58)],
    ]) {
      final p = Path()..moveTo(seg.first.dx, seg.first.dy);
      for (var i = 1; i < seg.length; i++) {
        p.lineTo(seg[i].dx, seg[i].dy);
      }
      canvas.drawPath(p, crack);
    }
    // 冰尘
    final rnd = math.Random(21);
    for (var i = 0; i < 70; i++) {
      final c = Offset(rnd.nextDouble() * s.width, rnd.nextDouble() * s.height);
      final r = 0.6 + rnd.nextDouble() * 1.4;
      canvas.drawCircle(c, r, Paint()..color = t.accent.withValues(alpha: 0.05 + rnd.nextDouble() * 0.10));
    }
    // 斜向高光带
    final sheen = Path()
      ..moveTo(s.width * 0.62, 0)
      ..lineTo(s.width * 0.82, 0)
      ..lineTo(s.width * 0.44, s.height)
      ..lineTo(s.width * 0.24, s.height)
      ..close();
    canvas.drawPath(
      sheen,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[t.accent.withValues(alpha: 0.045), t.accent.withValues(alpha: 0.0)],
        ).createShader(Offset.zero & s),
    );
  }

  /// 赤红警戒：警示斜纹带 + 四角瞄准括线 + 警报环。
  void _patternCrimson(Canvas canvas, Size s) {
    // 顶/底警示斜纹
    for (final y0 in <double>[0, s.height - 12]) {
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(0, y0, s.width, 12));
      final stripe = Paint()..color = t.primary.withValues(alpha: 0.075);
      for (var x = -20.0; x < s.width + 20; x += 26) {
        canvas.drawPath(
          Path()
            ..moveTo(x, y0 + 12)
            ..lineTo(x + 10, y0 + 12)
            ..lineTo(x + 22, y0)
            ..lineTo(x + 12, y0)
            ..close(),
          stripe,
        );
      }
      canvas.restore();
    }
    // 四角瞄准括线
    const inset = 22.0;
    const len = 30.0;
    final p1 = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..color = t.primary.withValues(alpha: 0.30);
    final p2 = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = t.accent.withValues(alpha: 0.18);
    void corner(Offset o, double sx, double sy, Paint p, double l) {
      canvas.drawPath(
        Path()
          ..moveTo(o.dx + sx * l, o.dy)
          ..lineTo(o.dx, o.dy)
          ..lineTo(o.dx, o.dy + sy * l),
        p,
      );
    }

    final w = s.width;
    final h = s.height;
    corner(const Offset(inset, inset), 1, 1, p1, len);
    corner(Offset(w - inset, inset), -1, 1, p1, len);
    corner(Offset(inset, h - inset), 1, -1, p1, len);
    corner(Offset(w - inset, h - inset), -1, -1, p1, len);
    corner(const Offset(inset + 8, inset + 8), 1, 1, p2, len * 0.5);
    corner(Offset(w - inset - 8, inset + 8), -1, 1, p2, len * 0.5);
    corner(Offset(inset + 8, h - inset - 8), 1, -1, p2, len * 0.5);
    corner(Offset(w - inset - 8, h - inset - 8), -1, -1, p2, len * 0.5);

    // 警报同心环
    final c = Offset(w * 0.5, h * 0.42);
    final ring = math.min(w, h) * 0.46;
    for (final k in <double>[1.0, 1.34]) {
      canvas.drawCircle(
        c,
        ring * k,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = t.primary.withValues(alpha: 0.055),
      );
    }
  }

  /// 蒸汽波：条纹落日 + 地平线 + 粉青透视网格 + 星点。
  void _patternVapor(Canvas canvas, Size s) {
    final cx = s.width * 0.5;
    final cy = s.height * 0.34;
    final r = math.min(s.width, s.height) * 0.235;
    final sun = Rect.fromCircle(center: Offset(cx, cy), radius: r);

    canvas.save();
    canvas.clipPath(Path()..addOval(sun));
    canvas.drawRect(
      sun,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[const Color(0xFFFFD166).withValues(alpha: 0.16), t.primary.withValues(alpha: 0.09)],
        ).createShader(sun),
    );
    // 落日条纹镂空（越往下越宽）
    final cut = Paint()..color = t.bg.withValues(alpha: 0.94);
    for (var i = 0; i < 7; i++) {
      final f = i / 7;
      final y = cy - r * 0.05 + f * r * 1.05;
      final th = 1.5 + i * 1.6;
      canvas.drawRect(Rect.fromLTWH(cx - r, y, r * 2, th), cut);
    }
    canvas.restore();

    // 地平线
    final horizon = cy + r + 8;
    canvas.drawRect(
      Rect.fromLTWH(0, horizon - 1, s.width, 2),
      Paint()
        ..shader = LinearGradient(
          colors: <Color>[t.accent.withValues(alpha: 0.0), t.accent.withValues(alpha: 0.28), t.primary.withValues(alpha: 0.28), t.primary.withValues(alpha: 0.0)],
          stops: const <double>[0.0, 0.35, 0.65, 1.0],
        ).createShader(Rect.fromLTWH(0, horizon - 1, s.width, 2)),
    );

    // 透视网格
    final vp = Offset(cx, horizon);
    final grid = Paint()
      ..strokeWidth = 1
      ..color = t.primary.withValues(alpha: 0.07);
    for (var i = -14; i <= 14; i++) {
      canvas.drawLine(vp, Offset(cx + i * s.width * 0.11, s.height), grid);
    }
    final depth = s.height - horizon;
    if (depth > 0) {
      for (var k = 1; k <= 9; k++) {
        final f = math.pow(k / 9, 1.8).toDouble();
        final y = horizon + depth * f;
        canvas.drawLine(
          Offset(0, y),
          Offset(s.width, y),
          Paint()
            ..strokeWidth = 1
            ..color = (k.isEven ? t.accent : t.primary).withValues(alpha: 0.02 + 0.06 * f),
        );
      }
    }

    // 星点
    final rnd = math.Random(11);
    for (var i = 0; i < 46; i++) {
      final x = rnd.nextDouble() * s.width;
      final y = rnd.nextDouble() * s.height * 0.5;
      final r = 0.5 + rnd.nextDouble() * 0.9;
      canvas.drawCircle(Offset(x, y), r, Paint()..color = t.accent.withValues(alpha: 0.10 + rnd.nextDouble() * 0.18));
    }
  }

  /// 极简白噪：点阵 + 双细框 + 右上角斜线阴影。
  void _patternMono(Canvas canvas, Size s) {
    final dot = Paint()..color = t.primary.withValues(alpha: 0.075);
    const step = 30.0;
    for (var y = step / 2; y < s.height; y += step) {
      for (var x = step / 2; x < s.width; x += step) {
        canvas.drawCircle(Offset(x, y), 1.0, dot);
      }
    }
    final frame = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = t.primary.withValues(alpha: 0.13);
    canvas.drawRect(Rect.fromLTWH(16, 16, s.width - 32, s.height - 32), frame);
    canvas.drawRect(
      Rect.fromLTWH(24, 24, s.width - 48, s.height - 48),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = t.primary.withValues(alpha: 0.055),
    );
    // 右上角斜线
    final hatch = Paint()
      ..strokeWidth = 1
      ..color = t.primary.withValues(alpha: 0.06);
    for (var i = 0; i < 12; i++) {
      final off = i * 9.0;
      canvas.drawLine(
        Offset(s.width - 150 + off, 0),
        Offset(s.width, 150 - off),
        hatch,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CdBackdropPainter oldDelegate) => oldDelegate.t.id != t.id;
}

// ---------------------------------------------------------------------------
// 玻璃卡片：圆角、边框、阴影、角标装饰都随主题变化
// ---------------------------------------------------------------------------

class CdGlass extends StatelessWidget {
  const CdGlass({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.margin,
    this.radius,
    this.highlight = false,
    this.tint,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final double? radius;
  final bool highlight;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = cdThemeOf(context);
    final r = radius ?? t.cardRadius;
    final base = tint ?? cs.surface;
    final mono = t.id == 'mono';
    final vapor = t.id == 'vapor';

    final List<Color> colors;
    if (mono) {
      colors = <Color>[Color.lerp(t.bg, Colors.white, 0.045)!, Color.lerp(t.bg, Colors.white, 0.025)!];
    } else if (vapor) {
      colors = <Color>[
        Color.lerp(base, cs.primary, highlight ? 0.16 : 0.10)!.withValues(alpha: 0.93),
        Color.lerp(base, cs.secondary, highlight ? 0.14 : 0.06)!.withValues(alpha: 0.90),
      ];
    } else if (t.id == 'amber') {
      colors = <Color>[
        Color.lerp(base, cs.primary, highlight ? 0.18 : 0.10)!.withValues(alpha: 0.93),
        Color.lerp(base, Colors.black, 0.18)!.withValues(alpha: 0.92),
      ];
    } else {
      colors = <Color>[
        Color.lerp(base, cs.primary, highlight ? 0.16 : 0.075)!.withValues(alpha: 0.94),
        Color.lerp(base, cs.primary, 0.02)!.withValues(alpha: 0.90),
      ];
    }

    final List<BoxShadow> shadows;
    if (mono) {
      shadows = const <BoxShadow>[];
    } else if (vapor) {
      shadows = <BoxShadow>[
        BoxShadow(color: cs.secondary.withValues(alpha: 0.14), blurRadius: 34, offset: const Offset(-10, 14)),
        BoxShadow(color: cs.primary.withValues(alpha: highlight ? 0.22 : 0.14), blurRadius: 36, offset: const Offset(10, 12)),
      ];
    } else if (t.id == 'amber') {
      shadows = <BoxShadow>[
        BoxShadow(color: Colors.black.withValues(alpha: 0.40), blurRadius: 36, offset: const Offset(0, 16)),
        BoxShadow(color: cs.primary.withValues(alpha: highlight ? 0.16 : 0.08), blurRadius: 46, spreadRadius: -8),
      ];
    } else {
      shadows = <BoxShadow>[
        BoxShadow(color: Colors.black.withValues(alpha: 0.34), blurRadius: 34, offset: const Offset(0, 16)),
        if (highlight) BoxShadow(color: cs.primary.withValues(alpha: 0.10), blurRadius: 44, spreadRadius: -8),
      ];
    }

    final deco = BoxDecoration(
      gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
      borderRadius: BorderRadius.circular(r),
      border: Border.all(
        color: cs.primary.withValues(alpha: highlight ? 0.48 : (mono ? 0.26 : 0.22)),
        width: 1,
      ),
      boxShadow: shadows,
    );

    return Container(
      margin: margin,
      child: CustomPaint(
        foregroundPainter: _CdGlassDecorPainter(theme: t, radius: r, highlight: highlight),
        child: Container(padding: padding, decoration: deco, child: child),
      ),
    );
  }
}

/// 卡片四角/边缘的主题化装饰：像素块、CRT 内描边、霓虹括角、冰霜高光、警戒刻度、渐变描边。
class _CdGlassDecorPainter extends CustomPainter {
  _CdGlassDecorPainter({required this.theme, required this.radius, required this.highlight});

  final CdIntroTheme theme;
  final double radius;
  final bool highlight;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w < 40 || h < 30) return;
    final t = theme;
    final rr = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    switch (t.id) {
      case 'matrix':
        {
          // 像素角块 + 顶边左端短亮线
          final px = Paint()..color = t.primary.withValues(alpha: highlight ? 0.85 : 0.55);
          canvas.drawRect(Rect.fromLTWH(6, 6, 3.2, 3.2), px);
          canvas.drawRect(Rect.fromLTWH(w - 9.2, h - 9.2, 3.2, 3.2), px);
          canvas.drawRect(
            Rect.fromLTWH(6, 6, 26, 1.2),
            Paint()..color = t.primary.withValues(alpha: 0.30),
          );
        }
      case 'amber':
        canvas.drawRRect(
          rr.deflate(4),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = t.primary.withValues(alpha: highlight ? 0.26 : 0.14),
        );
      case 'cyber':
        {
          final tick = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8
            ..strokeCap = StrokeCap.square
            ..color = Color.lerp(t.primary, t.accent, 0.75)!.withValues(alpha: 0.9);
          const l = 15.0;
          const off = 2.0;
          canvas.drawPath(
            Path()
              ..moveTo(off, off + l + 5)
              ..lineTo(off, off + 5)
              ..lineTo(off + 5, off)
              ..lineTo(off + l + 5, off),
            tick,
          );
          canvas.drawPath(
            Path()
              ..moveTo(w - off, h - off - l - 5)
              ..lineTo(w - off, h - off - 5)
              ..lineTo(w - off - 5, h - off)
              ..lineTo(w - off - l - 5, h - off),
            tick,
          );
          // 右上短霓虹条
          canvas.drawRect(
            Rect.fromLTWH(w - 46, 8, 30, 2),
            Paint()..color = t.accent.withValues(alpha: 0.7),
          );
        }
      case 'ice':
        {
          // 顶部霜光
          final sheen = Rect.fromLTWH(radius, 0.8, w * 0.42, 2);
          canvas.drawRect(
            sheen,
            Paint()
              ..shader = LinearGradient(
                colors: <Color>[t.accent.withValues(alpha: 0.55), t.accent.withValues(alpha: 0.0)],
              ).createShader(sheen),
          );
          final d = Path()
            ..moveTo(w - 14, 5.4)
            ..lineTo(w - 10.4, 9)
            ..lineTo(w - 14, 12.6)
            ..lineTo(w - 17.6, 9)
            ..close();
          canvas.drawPath(d, Paint()..color = Color.lerp(t.accent, Colors.white, 0.4)!.withValues(alpha: 0.75));
        }
      case 'crimson':
        {
          const inset = 4.5;
          const l = 11.0;
          final tick = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..strokeCap = StrokeCap.square
            ..color = t.primary.withValues(alpha: 0.72);
          void corner(Offset o, double sx, double sy) {
            canvas.drawPath(
              Path()
                ..moveTo(o.dx + sx * l, o.dy)
                ..lineTo(o.dx, o.dy)
                ..lineTo(o.dx, o.dy + sy * l),
              tick,
            );
          }

          corner(const Offset(inset, inset), 1, 1);
          corner(Offset(w - inset, inset), -1, 1);
          corner(Offset(inset, h - inset), 1, -1);
          corner(Offset(w - inset, h - inset), -1, -1);
        }
      case 'vapor':
        {
          final shader = LinearGradient(
            colors: <Color>[
              t.primary.withValues(alpha: highlight ? 0.95 : 0.75),
              t.accent.withValues(alpha: highlight ? 0.95 : 0.70),
              t.primary.withValues(alpha: highlight ? 0.95 : 0.75),
            ],
          ).createShader(Offset.zero & size);
          canvas.drawRRect(
            rr.deflate(0.6),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.4
              ..shader = shader,
          );
        }
      default:
        // mono：无额外装饰
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _CdGlassDecorPainter oldDelegate) {
    return oldDelegate.theme.id != theme.id || oldDelegate.radius != radius || oldDelegate.highlight != highlight;
  }
}

/// 大标题：`E2EE · P2P` 眉题 + 渐变发光“CRYPTDROP”字标。
class CdLogoTitle extends StatelessWidget {
  const CdLogoTitle({super.key, this.fontSize = 64, this.eyebrow = 'E2EE · P2P'});

  final double fontSize;
  final String eyebrow;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final spacing = fontSize * 0.13;
    final titleStyle = TextStyle(
      fontFamily: 'Segoe UI',
      fontFamilyFallback: cdFontFallback,
      fontSize: fontSize,
      fontWeight: FontWeight.w900,
      letterSpacing: spacing,
      height: 1.04,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _glowLine(cs, 26),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                eyebrow,
                style: cdMonoStyle(fontSize: fontSize < 48 ? 10 : 11.5, color: cs.primary.withValues(alpha: 0.85), weight: FontWeight.w700, letterSpacing: 4.2),
              ),
            ),
            _glowLine(cs, 26),
          ],
        ),
        SizedBox(height: fontSize * 0.16),
        Stack(
          alignment: Alignment.center,
          children: <Widget>[
            // 底层柔和霓虹光晕
            Text(
              'CRYPTDROP',
              style: titleStyle.copyWith(
                color: cs.primary,
                shadows: <Shadow>[
                  Shadow(color: cs.primary.withValues(alpha: 0.62), blurRadius: fontSize * 0.45),
                  Shadow(color: cs.secondary.withValues(alpha: 0.34), blurRadius: fontSize * 0.95),
                ],
              ),
            ),
            // 上层金属/霓虹渐变字面
            Padding(
              // 补偿字距在右侧多出的空白，让视觉居中
              padding: EdgeInsets.only(left: spacing),
              child: ShaderMask(
                blendMode: BlendMode.srcIn,
                shaderCallback: (Rect bounds) {
                  return LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: <Color>[
                      Color.lerp(cs.secondary, Colors.white, 0.35)!,
                      cs.primary,
                      Color.lerp(cs.primary, Colors.white, 0.42)!,
                    ],
                    stops: const <double>[0.0, 0.5, 1.0],
                  ).createShader(bounds);
                },
                child: Text('CRYPTDROP', style: titleStyle.copyWith(color: Colors.white)),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _glowLine(ColorScheme cs, double width) {
    return Container(
      width: width,
      height: 1,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: <Color>[cs.primary.withValues(alpha: 0.0), cs.primary.withValues(alpha: 0.65)],
        ),
      ),
    );
  }
}

/// 动作按钮样式：主行动（霓虹渐变）/ 次行动（描边）/ 幽灵（低调）/ 危险（取消类）。
enum CdActionKind { primary, outline, ghost, danger }

/// 带悬浮位移、光晕增强和按压水波纹的通用按钮；圆角与装饰随主题变化。
class CdActionButton extends StatefulWidget {
  const CdActionButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.kind = CdActionKind.primary,
    this.height = 54,
    this.width,
    this.fontSize = 15.5,
    this.trailing = false,
    this.tooltip,
  });

  final String label;
  final CdGlyph icon;
  final VoidCallback? onPressed;
  final CdActionKind kind;
  final double height;
  final double? width;
  final double fontSize;
  final bool trailing;
  final String? tooltip;

  @override
  State<CdActionButton> createState() => _CdActionButtonState();
}

class _CdActionButtonState extends State<CdActionButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = cdThemeOf(context);
    final enabled = widget.onPressed != null;
    final radius = BorderRadius.circular(t.controlRadius);
    final hovered = _hover && enabled;

    late final Color fg;
    late final Color iconColor;
    late final List<Color> bg;
    late final BoxBorder border;
    late final List<BoxShadow> shadow;
    late final Color splash;

    switch (widget.kind) {
      case CdActionKind.primary:
        fg = cs.onPrimary;
        iconColor = cs.onPrimary;
        if (t.id == 'mono') {
          bg = <Color>[cs.primary, cs.primary];
        } else if (t.id == 'crimson') {
          bg = <Color>[
            Color.lerp(cs.primary, Colors.white, hovered ? 0.18 : 0.06)!,
            Color.lerp(cs.primary, cs.secondary, 0.30)!,
          ];
        } else if (t.id == 'vapor') {
          bg = <Color>[
            Color.lerp(cs.primary, Colors.white, hovered ? 0.18 : 0.06)!,
            Color.lerp(cs.primary, cs.secondary, 0.85)!,
          ];
        } else {
          bg = <Color>[
            Color.lerp(cs.primary, Colors.white, hovered ? 0.16 : 0.05)!,
            Color.lerp(cs.primary, cs.secondary, 0.52)!,
          ];
        }
        border = Border.all(color: Colors.white.withValues(alpha: 0.20));
        shadow = t.id == 'mono'
            ? const <BoxShadow>[]
            : <BoxShadow>[
                BoxShadow(
                  color: cs.primary.withValues(alpha: hovered ? 0.55 : 0.36),
                  blurRadius: hovered ? 36 : 24,
                  spreadRadius: -4,
                  offset: Offset(0, hovered ? 10 : 8),
                ),
              ];
        splash = cs.onPrimary.withValues(alpha: 0.18);
      case CdActionKind.outline:
        fg = cs.onSurface;
        iconColor = cs.primary;
        bg = <Color>[
          Color.lerp(cs.surface, cs.primary, hovered ? 0.18 : 0.08)!.withValues(alpha: 0.92),
          Color.lerp(cs.surface, cs.primary, hovered ? 0.10 : 0.03)!.withValues(alpha: 0.88),
        ];
        border = Border.all(color: cs.primary.withValues(alpha: hovered ? 0.85 : 0.40), width: 1.2);
        shadow = hovered && t.id != 'mono'
            ? <BoxShadow>[BoxShadow(color: cs.primary.withValues(alpha: 0.22), blurRadius: 26, spreadRadius: -6, offset: const Offset(0, 8))]
            : const <BoxShadow>[];
        splash = cs.primary.withValues(alpha: 0.16);
      case CdActionKind.ghost:
        fg = cs.onSurface.withValues(alpha: hovered ? 0.98 : 0.80);
        iconColor = cs.primary.withValues(alpha: 0.9);
        bg = <Color>[
          Color.lerp(cs.surface, cs.primary, hovered ? 0.11 : 0.03)!.withValues(alpha: 0.72),
          Color.lerp(cs.surface, cs.primary, hovered ? 0.05 : 0.01)!.withValues(alpha: 0.55),
        ];
        border = Border.all(color: cs.primary.withValues(alpha: hovered ? 0.34 : 0.12));
        shadow = const <BoxShadow>[];
        splash = cs.primary.withValues(alpha: 0.12);
      case CdActionKind.danger:
        fg = cs.error;
        iconColor = cs.error;
        bg = <Color>[
          Color.lerp(cs.surface, cs.error, hovered ? 0.18 : 0.09)!.withValues(alpha: 0.92),
          Color.lerp(cs.surface, cs.error, hovered ? 0.10 : 0.04)!.withValues(alpha: 0.88),
        ];
        border = Border.all(color: cs.error.withValues(alpha: hovered ? 0.85 : 0.42), width: 1.2);
        shadow = const <BoxShadow>[];
        splash = cs.error.withValues(alpha: 0.16);
    }

    Widget content = Row(
      mainAxisSize: widget.width == null ? MainAxisSize.min : MainAxisSize.max,
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        CdIcon(widget.icon, size: widget.fontSize + 3.5, color: iconColor, theme: t),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Segoe UI',
              fontFamilyFallback: cdFontFallback,
              fontSize: widget.fontSize,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: fg,
            ),
          ),
        ),
        if (widget.trailing) ...<Widget>[
          const SizedBox(width: 8),
          AnimatedSlide(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            offset: Offset(hovered ? 0.22 : 0, 0),
            child: CdIcon(CdGlyph.forward, size: widget.fontSize, color: fg, theme: t),
          ),
        ],
      ],
    );

    Widget button = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 160),
        opacity: enabled ? 1 : 0.42,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          width: widget.width,
          height: widget.height,
          transform: Matrix4.translationValues(0, hovered ? -1.5 : 0, 0),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: bg,
            ),
            borderRadius: radius,
            border: border,
            boxShadow: enabled ? shadow : const <BoxShadow>[],
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: radius,
              splashColor: splash,
              highlightColor: splash.withValues(alpha: 0.06),
              onTap: widget.onPressed,
              child: CustomPaint(
                foregroundPainter: _CdControlDecorPainter(
                  theme: t,
                  radius: t.controlRadius,
                  fg: widget.kind == CdActionKind.primary ? fg : cs.primary,
                  primary: widget.kind == CdActionKind.primary,
                ),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: content,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.tooltip != null) {
      button = Tooltip(message: widget.tooltip!, child: button);
    }
    return button;
  }
}

/// 按钮内部的细节点缀（随主题不同）。
class _CdControlDecorPainter extends CustomPainter {
  _CdControlDecorPainter({required this.theme, required this.radius, required this.fg, required this.primary});

  final CdIntroTheme theme;
  final double radius;
  final Color fg;
  final bool primary;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w < 60 || h < 24) return;
    final t = theme;
    final rr = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    canvas.save();
    canvas.clipRRect(rr);
    switch (t.id) {
      case 'matrix':
        if (primary) {
          final p = Paint()..color = fg.withValues(alpha: 0.32);
          canvas.drawRect(Rect.fromLTWH(w - 18, 9, 3, 3), p);
          canvas.drawRect(Rect.fromLTWH(w - 11, h - 12, 2.2, 2.2), p);
        }
      case 'amber':
        if (primary) {
          canvas.drawRRect(
            rr.deflate(3.5),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1
              ..color = fg.withValues(alpha: 0.16),
          );
        }
      case 'cyber':
        final tick = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.square
          ..color = (primary ? fg : Color.lerp(t.primary, t.accent, 0.7)!).withValues(alpha: primary ? 0.55 : 0.8);
        const l = 11.0;
        canvas.drawPath(
          Path()
            ..moveTo(1, l + 1)
            ..lineTo(1, 1)
            ..lineTo(l + 1, 1),
          tick,
        );
        canvas.drawPath(
          Path()
            ..moveTo(w - 1, h - l - 1)
            ..lineTo(w - 1, h - 1)
            ..lineTo(w - l - 1, h - 1),
          tick,
        );
      case 'ice':
        final sheen = Rect.fromLTWH(0, 0, w * 0.5, 2);
        canvas.drawRect(
          sheen,
          Paint()
            ..shader = LinearGradient(
              colors: <Color>[Colors.white.withValues(alpha: primary ? 0.42 : 0.22), Colors.white.withValues(alpha: 0.0)],
            ).createShader(sheen),
        );
      case 'crimson':
        final hatch = Paint()
          ..strokeWidth = 1.2
          ..color = fg.withValues(alpha: primary ? 0.30 : 0.25);
        for (var i = 0; i < 3; i++) {
          final x = w - 26 + i * 8.0;
          canvas.drawLine(Offset(x, h - 4), Offset(x + 10, 4), hatch);
        }
      case 'vapor':
        final g = Rect.fromLTWH(0, h * 0.55, w, h * 0.45);
        canvas.drawRect(
          g,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[t.accent.withValues(alpha: 0.0), t.accent.withValues(alpha: primary ? 0.20 : 0.10)],
            ).createShader(g),
        );
      default:
        break;
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CdControlDecorPainter oldDelegate) {
    return oldDelegate.theme.id != theme.id || oldDelegate.radius != radius || oldDelegate.fg != fg || oldDelegate.primary != primary;
  }
}

/// 面板顶部返回/图标圆钮（带悬浮高亮）；硬朗主题用圆角方钮。
class CdRoundButton extends StatefulWidget {
  const CdRoundButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 42,
    this.accent = false,
  });

  final CdGlyph icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final bool accent;

  @override
  State<CdRoundButton> createState() => _CdRoundButtonState();
}

class _CdRoundButtonState extends State<CdRoundButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = cdThemeOf(context);
    final enabled = widget.onPressed != null;
    final hovered = _hover && enabled;
    final sharp = cdSharpFrame(t);
    final br = BorderRadius.circular(sharp ? t.controlRadius + 4 : widget.size);
    Widget w = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          color: widget.accent ? cs.primary.withValues(alpha: hovered ? 0.30 : 0.20) : cs.surfaceContainerHighest.withValues(alpha: hovered ? 0.95 : 0.80),
          shape: sharp ? BoxShape.rectangle : BoxShape.circle,
          borderRadius: sharp ? br : null,
          border: Border.all(color: cs.primary.withValues(alpha: hovered ? 0.85 : 0.30), width: 1),
          boxShadow: hovered && t.id != 'mono'
              ? <BoxShadow>[BoxShadow(color: cs.primary.withValues(alpha: 0.28), blurRadius: 18, spreadRadius: -4)]
              : const <BoxShadow>[],
        ),
        child: Material(
          color: Colors.transparent,
          shape: sharp ? RoundedRectangleBorder(borderRadius: br) : const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onPressed,
            child: Center(
              child: CdIcon(
                widget.icon,
                size: widget.size * 0.48,
                color: widget.accent ? cs.onPrimary : cs.primary,
                theme: t,
              ),
            ),
          ),
        ),
      ),
    );
    if (widget.tooltip != null) {
      w = Tooltip(message: widget.tooltip!, child: w);
    }
    return Opacity(opacity: enabled ? 1 : 0.4, child: w);
  }
}

/// 设置/面板内的小节标题。
class CdSectionTitle extends StatelessWidget {
  const CdSectionTitle(this.text, {super.key, this.icon, this.trailing});

  final String text;
  final CdGlyph? icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: <Widget>[
        if (icon != null) ...<Widget>[
          CdIcon(icon!, size: 17, color: cs.primary),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: cs.onSurface.withValues(alpha: 0.92),
            ),
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

/// 圆角小标签（状态/链路类型）。
class CdPill extends StatelessWidget {
  const CdPill({super.key, required this.label, this.color, this.icon, this.filled = false});

  final String label;
  final Color? color;
  final CdGlyph? icon;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = color ?? cs.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: filled ? c.withValues(alpha: 0.92) : c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.withValues(alpha: filled ? 0.6 : 0.34)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            CdIcon(icon!, size: 13, color: filled ? cs.onPrimary : c),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
              color: filled ? cs.onPrimary : c,
            ),
          ),
        ],
      ),
    );
  }
}

/// 简洁的细进度条（主题色渐变 + 光晕）。
class CdProgressBar extends StatelessWidget {
  const CdProgressBar({super.key, required this.value, this.height = 9, this.color});

  final double value;
  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = color ?? cs.primary;
    final v = value.clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: Container(
        height: height,
        width: double.infinity,
        decoration: BoxDecoration(
          color: c.withValues(alpha: 0.13),
          borderRadius: BorderRadius.circular(height),
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: v <= 0 ? 0.0001 : v,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(height),
                gradient: LinearGradient(
                  colors: <Color>[Color.lerp(c, Colors.white, 0.25)!, c, Color.lerp(c, cs.secondary, 0.6)!],
                ),
                boxShadow: <BoxShadow>[BoxShadow(color: c.withValues(alpha: 0.55), blurRadius: 10, spreadRadius: -1)],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

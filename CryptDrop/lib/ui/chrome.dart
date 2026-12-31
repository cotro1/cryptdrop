import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_theme.dart';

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

/// 静态主题化背景：底色渐变 + 双色光晕 + 网格 + 扫描线 + 暗角。
/// 全部用 Canvas 一次画完（不跑无限动画），切换主题或窗口变化时才重绘。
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

    // 细网格
    final grid = Paint()
      ..color = t.primary.withValues(alpha: 0.055)
      ..strokeWidth = 1;
    const step = 56.0;
    for (var x = (w % step) / 2; x < w; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, h), grid);
    }
    for (var y = (h % step) / 2; y < h; y += step) {
      canvas.drawLine(Offset(0, y), Offset(w, y), grid);
    }

    // 中央同心环（欢迎页徽标气质）
    final center = Offset(w * 0.5, h * 0.40);
    final ring = math.min(w, h) * 0.46;
    canvas.drawCircle(
      center,
      ring,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = t.primary.withValues(alpha: 0.10),
    );
    canvas.drawCircle(
      center,
      ring * 0.74,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = t.primary.withValues(alpha: 0.06),
    );
    canvas.drawCircle(
      center,
      ring * 1.32,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = t.primary.withValues(alpha: 0.04),
    );

    // 扫描线
    final scan = Paint()..color = Colors.black.withValues(alpha: 0.07);
    for (var y = 0.0; y < h; y += 3) {
      canvas.drawRect(Rect.fromLTWH(0, y, w, 1), scan);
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

  @override
  bool shouldRepaint(covariant _CdBackdropPainter oldDelegate) => oldDelegate.t.id != t.id;
}

/// 玻璃拟态卡片容器。
class CdGlass extends StatelessWidget {
  const CdGlass({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.margin,
    this.radius = 22,
    this.highlight = false,
    this.tint,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final double radius;
  final bool highlight;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final base = tint ?? cs.surface;
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color.lerp(base, cs.primary, highlight ? 0.16 : 0.075)!.withValues(alpha: 0.94),
            Color.lerp(base, cs.primary, 0.02)!.withValues(alpha: 0.90),
          ],
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: cs.primary.withValues(alpha: highlight ? 0.42 : 0.18), width: 1),
        boxShadow: <BoxShadow>[
          BoxShadow(color: Colors.black.withValues(alpha: 0.34), blurRadius: 34, offset: const Offset(0, 16)),
          if (highlight) BoxShadow(color: cs.primary.withValues(alpha: 0.10), blurRadius: 44, spreadRadius: -8),
        ],
      ),
      child: child,
    );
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

/// 带悬浮位移、光晕增强和按压水波纹的通用按钮。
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
  final IconData icon;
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
    final enabled = widget.onPressed != null;
    final radius = BorderRadius.circular(18);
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
        bg = <Color>[
          Color.lerp(cs.primary, Colors.white, hovered ? 0.16 : 0.05)!,
          Color.lerp(cs.primary, cs.secondary, 0.52)!,
        ];
        border = Border.all(color: Colors.white.withValues(alpha: 0.20));
        shadow = <BoxShadow>[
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
        shadow = hovered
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
        Icon(widget.icon, size: widget.fontSize + 4, color: iconColor),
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
            child: Icon(Icons.arrow_forward_rounded, size: widget.fontSize + 2, color: fg),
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
    );

    if (widget.tooltip != null) {
      button = Tooltip(message: widget.tooltip!, child: button);
    }
    return button;
  }
}

/// 面板顶部返回/图标圆钮（带悬浮高亮）。
class CdRoundButton extends StatefulWidget {
  const CdRoundButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 42,
    this.accent = false,
  });

  final IconData icon;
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
    final enabled = widget.onPressed != null;
    final hovered = _hover && enabled;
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
          shape: BoxShape.circle,
          border: Border.all(color: cs.primary.withValues(alpha: hovered ? 0.85 : 0.30), width: 1),
          boxShadow: hovered ? <BoxShadow>[BoxShadow(color: cs.primary.withValues(alpha: 0.28), blurRadius: 18, spreadRadius: -4)] : const <BoxShadow>[],
        ),
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onPressed,
            child: Icon(
              widget.icon,
              size: widget.size * 0.48,
              color: widget.accent ? cs.onPrimary : cs.primary,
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
  final IconData? icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: <Widget>[
        if (icon != null) ...<Widget>[
          Icon(icon, size: 17, color: cs.primary),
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
  final IconData? icon;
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
            Icon(icon, size: 13, color: filled ? cs.onPrimary : c),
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

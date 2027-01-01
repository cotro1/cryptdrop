import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_theme.dart';

export 'app_theme.dart' show CdIntroTheme;

/// 是否默认在桌面端展示开机终端动画（Android/iOS 不展示；测试环境与显式关闭时跳过）。
bool defaultShowDesktopIntro() {
  if (Platform.isAndroid || Platform.isIOS) return false;
  if (Platform.environment.containsKey('FLUTTER_TEST')) return false;
  if (const bool.fromEnvironment('FLUTTER_TEST')) return false;
  if (Platform.environment['CRYPTDROP_SKIP_INTRO'] == '1') return false;
  return Platform.isWindows || Platform.isLinux || Platform.isMacOS;
}

const String _monoFamily = 'Consolas';
const List<String> _monoFallback = <String>[
  'Cascadia Mono',
  'DejaVu Sans Mono',
  'Liberation Mono',
  'Menlo',
  'Courier New',
  'Microsoft YaHei',
  'PingFang SC',
  'monospace',
];

// ---------------------------------------------------------------------------
// ASCII Logo 字形（ANSI Shadow 风格，按行拼成两行 CRYPT / DROP）
// ---------------------------------------------------------------------------

const Map<String, List<String>> _glyphs = <String, List<String>>{
  'C': [
    ' ██████╗',
    '██╔════╝',
    '██║     ',
    '██║     ',
    '╚██████╗',
    ' ╚═════╝',
  ],
  'R': [
    '██████╗ ',
    '██╔══██╗',
    '██████╔╝',
    '██╔══██╗',
    '██║  ██║',
    '╚═╝  ╚═╝',
  ],
  'Y': [
    '██╗   ██╗',
    '╚██╗ ██╔╝',
    ' ╚████╔╝ ',
    '  ╚██╔╝  ',
    '   ██║   ',
    '   ╚═╝   ',
  ],
  'P': [
    '██████╗ ',
    '██╔══██╗',
    '██████╔╝',
    '██╔═══╝ ',
    '██║     ',
    '╚═╝     ',
  ],
  'T': [
    '████████╗',
    '╚══██╔══╝',
    '   ██║   ',
    '   ██║   ',
    '   ██║   ',
    '   ╚═╝   ',
  ],
  'D': [
    '██████╗ ',
    '██╔══██╗',
    '██║  ██║',
    '██║  ██║',
    '██████╔╝',
    '╚═════╝ ',
  ],
  'O': [
    ' ██████╗ ',
    '██╔═══██╗',
    '██║   ██║',
    '██║   ██║',
    '╚██████╔╝',
    ' ╚═════╝ ',
  ],
};

List<String> _composeWordRows(String word) {
  final out = List<String>.filled(6, '');
  for (final rune in word.runes) {
    final ch = String.fromCharCode(rune);
    final glyph = _glyphs[ch];
    if (glyph == null) continue;
    final width = glyph.fold<int>(0, (m, r) => math.max(m, r.length));
    for (var i = 0; i < 6; i++) {
      final row = glyph[i].padRight(width);
      out[i] = out[i] + row;
    }
  }
  return out;
}

final List<String> _cryptRows = _composeWordRows('CRYPT');
final List<String> _dropRows = _composeWordRows('DROP');
final List<String> _bannerRows = <String>[..._cryptRows, ..._dropRows];
const String _scrambleChars = '01<>[]{}#%&@\$*+=/\\ABCDEF0123456789';

// ---------------------------------------------------------------------------
// 入口包装：桌面端先播放终端开机动画，结束/跳过后显示主界面
// ---------------------------------------------------------------------------

class CdIntroGate extends StatefulWidget {
  const CdIntroGate({
    super.key,
    required this.child,
    this.enabled,
    this.totalDuration = const Duration(milliseconds: 4200),
    this.persistTheme = true,
  });

  final Widget child;

  /// null = 自动按平台判断；false 直接跳过（测试/移动端）；true 强制播放
  final bool? enabled;
  final Duration totalDuration;
  final bool persistTheme;

  @override
  State<CdIntroGate> createState() => _CdIntroGateState();
}

class _CdIntroGateState extends State<CdIntroGate> with SingleTickerProviderStateMixin {
  late bool _showIntro;
  bool _revealed = false;
  late final AnimationController _leave;

  @override
  void initState() {
    super.initState();
    _showIntro = widget.enabled ?? defaultShowDesktopIntro();
    _revealed = !_showIntro;
    _leave = AnimationController(vsync: this, duration: const Duration(milliseconds: 780));
  }

  @override
  void didUpdateWidget(covariant CdIntroGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled != null && widget.enabled != oldWidget.enabled) {
      _showIntro = widget.enabled!;
      _revealed = !_showIntro;
      _leave.value = 0;
    }
  }

  @override
  void dispose() {
    _leave.dispose();
    super.dispose();
  }

  /// 开机动画结束/跳过：主界面在底层淡入并从 96% 轻微放大，同时动画层淡出上浮，再移除动画层。
  void _beginReveal() {
    if (_revealed) return;
    setState(() => _revealed = true);
    _leave.forward(from: 0).whenComplete(() {
      if (!mounted) return;
      setState(() => _showIntro = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_revealed && !_showIntro) return widget.child;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        if (_revealed)
          KeyedSubtree(
            key: const ValueKey<String>('cd_gate_child'),
            child: AnimatedBuilder(
              animation: _leave,
              child: widget.child,
              builder: (context, child) {
                final t = Curves.easeOutCubic.transform(_leave.value.clamp(0.0, 1.0));
                return Opacity(
                  opacity: t,
                  child: Transform.scale(scale: 0.965 + 0.035 * t, child: child),
                );
              },
            ),
          ),
        if (_showIntro)
          KeyedSubtree(
            key: const ValueKey<String>('cd_gate_intro'),
            child: AnimatedBuilder(
              animation: _leave,
              builder: (context, _) {
                final raw = _leave.value.clamp(0.0, 1.0);
                // 前 60% 时间完成淡出 + 失焦 + 轻推，后段留给欢迎页独立展示，避免"双重曝光"拖尾
                final t = _revealed ? const Interval(0.0, 0.60, curve: Curves.easeOutCubic).transform(raw) : 0.0;
                Widget intro = Transform.scale(
                  scale: 1 + 0.055 * t,
                  child: CdTerminalIntro(
                    totalDuration: widget.totalDuration,
                    persistTheme: widget.persistTheme,
                    onTheme: CdThemeStore.instance.syncFromIntro,
                    onDone: _beginReveal,
                  ),
                );
                if (t > 0.001) {
                  intro = ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(sigmaX: 7 * t, sigmaY: 7 * t, tileMode: TileMode.decal),
                    child: intro,
                  );
                }
                return IgnorePointer(
                  ignoring: t >= 1,
                  child: Opacity(opacity: 1 - t, child: intro),
                );
              },
            ),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 终端开机动画本体
// ---------------------------------------------------------------------------

class CdTerminalIntro extends StatefulWidget {
  const CdTerminalIntro({
    super.key,
    required this.onDone,
    this.totalDuration = const Duration(milliseconds: 4200),
    this.persistTheme = true,
    this.initialThemeIndex,
    this.onTheme,
  });

  final VoidCallback onDone;
  final Duration totalDuration;
  final bool persistTheme;
  final int? initialThemeIndex;

  /// 当前主题变化时回调（供主界面/全局主题存储同步，保证动画与程序主题一致）。
  final ValueChanged<CdIntroTheme>? onTheme;

  @override
  State<CdTerminalIntro> createState() => _CdTerminalIntroState();
}

class _CdTerminalIntroState extends State<CdTerminalIntro> with TickerProviderStateMixin {
  late final AnimationController _main;
  late final AnimationController _pulse;
  late final AnimationController _skip;
  final FocusNode _focusNode = FocusNode(debugLabel: 'cd_intro');

  late int _themeIndex;
  bool _done = false;

  _IntroAssets? _assets;
  int? _assetsTheme;
  String? _assetsKey;

  CdIntroTheme get _theme => CdIntroTheme.all[_themeIndex];

  @override
  void initState() {
    super.initState();
    final rnd = math.Random();
    _themeIndex = widget.initialThemeIndex?.clamp(0, CdIntroTheme.all.length - 1) ?? rnd.nextInt(CdIntroTheme.all.length);
    _main = AnimationController(vsync: this, duration: widget.totalDuration)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) _finish();
      });
    _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));
    _skip = AnimationController(vsync: this, duration: const Duration(milliseconds: 260))
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) _finish();
      });

    if (widget.persistTheme) {
      SharedPreferences.getInstance().then((prefs) {
        final saved = prefs.getString('introTheme');
        if (!mounted || saved == null || _done) return;
        final idx = CdIntroTheme.all.indexWhere((t) => t.id == saved);
        if (idx >= 0 && idx != _themeIndex) {
          setState(() {
            _themeIndex = idx;
            _assets = null;
          });
          widget.onTheme?.call(CdIntroTheme.all[idx]);
        }
      }).catchError((_) {});
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusNode.requestFocus();
      widget.onTheme?.call(_theme);
    });
    _main.forward();
  }

  @override
  void dispose() {
    _main.dispose();
    _pulse.dispose();
    _skip.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _finish() {
    if (_done) return;
    _done = true;
    if (!mounted) return;
    widget.onDone();
  }

  void _skipNow() {
    if (_done || _skip.isAnimating) return;
    _main.stop();
    _skip.forward(from: 0);
  }

  void _applyTheme(int index) {
    if (_done) return;
    final len = CdIntroTheme.all.length;
    var next = index % len;
    if (next < 0) next += len;
    if (next == _themeIndex) {
      // 同主题也闪一下，反馈按键
      _pulse.forward(from: 0);
      return;
    }
    setState(() {
      _themeIndex = next;
      _assets = null;
    });
    widget.onTheme?.call(CdIntroTheme.all[next]);
    _pulse.forward(from: 0);
    if (widget.persistTheme) {
      SharedPreferences.getInstance().then((prefs) {
        prefs.setString('introTheme', CdIntroTheme.all[next].id);
      }).catchError((_) {});
    }
  }

  void _randomTheme() {
    if (CdIntroTheme.all.length <= 1) return;
    var next = _themeIndex;
    final rnd = math.Random();
    while (next == _themeIndex) {
      next = rnd.nextInt(CdIntroTheme.all.length);
    }
    _applyTheme(next);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.escape) {
      _skipNow();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyT || key == LogicalKeyboardKey.arrowRight) {
      _applyTheme(_themeIndex + 1);
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.tab && !shift) || key == LogicalKeyboardKey.arrowDown) {
      _applyTheme(_themeIndex + 1);
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.tab && shift) || key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowUp) {
      _applyTheme(_themeIndex - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyR) {
      _randomTheme();
      return KeyEventResult.handled;
    }
    const digitKeys = <LogicalKeyboardKey>[
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit6,
      LogicalKeyboardKey.digit7,
    ];
    const numpadKeys = <LogicalKeyboardKey>[
      LogicalKeyboardKey.numpad1,
      LogicalKeyboardKey.numpad2,
      LogicalKeyboardKey.numpad3,
      LogicalKeyboardKey.numpad4,
      LogicalKeyboardKey.numpad5,
      LogicalKeyboardKey.numpad6,
      LogicalKeyboardKey.numpad7,
    ];
    final d = digitKeys.indexOf(key);
    if (d >= 0 && d < CdIntroTheme.all.length) {
      _applyTheme(d);
      return KeyEventResult.handled;
    }
    final n = numpadKeys.indexOf(key);
    if (n >= 0 && n < CdIntroTheme.all.length) {
      _applyTheme(n);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  double _scaleFor(Size size) => math.min(size.width / 1280, size.height / 720).clamp(0.35, 2.6).toDouble();

  _IntroAssets _ensureAssets(Size size, double u) {
    final key = '${size.width.round()}x${size.height.round()}@${u.toStringAsFixed(3)}';
    if (_assets != null && _assetsTheme == _themeIndex && _assetsKey == key) return _assets!;
    final theme = _theme;
    final assets = _IntroAssets.build(theme: theme, size: size, u: u);
    _assets = assets;
    _assetsTheme = _themeIndex;
    _assetsKey = key;
    return assets;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _onKey,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _skipNow,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = Size(constraints.maxWidth, constraints.maxHeight);
            if (size.isEmpty) return const SizedBox.shrink();
            final u = _scaleFor(size);
            final assets = _ensureAssets(size, u);
            return AnimatedBuilder(
              animation: Listenable.merge([_main, _pulse, _skip]),
              builder: (context, _) {
                final totalMs = math.max(1, widget.totalDuration.inMilliseconds);
                final tMs = (totalMs * _main.value).round();
                final themeFlash = _pulse.isAnimating ? (1 - Curves.easeOut.transform(_pulse.value)) : 0.0;
                final fade = 1 - Curves.easeOut.transform(_skip.value);
                return CustomPaint(
                  size: size,
                  painter: _IntroPainter(
                    theme: _theme,
                    themeIndex: _themeIndex,
                    tMs: tMs,
                    totalMs: totalMs,
                    themeFlash: themeFlash,
                    fade: fade,
                    u: u,
                    assets: assets,
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 预构建资源：ASCII 横幅（亮/暗两套 TextPainter）与背景代码雨
// ---------------------------------------------------------------------------

class _BannerRowArt {
  final TextPainter bright;
  final TextPainter dim;
  final double width;
  final int cols;
  const _BannerRowArt(this.bright, this.dim, this.width, this.cols);
}

class _BannerArt {
  final double fontSize;
  final double lineH;
  final List<_BannerRowArt> rows;
  const _BannerArt(this.fontSize, this.lineH, this.rows);
}

class _RainColumn {
  final TextPainter body;
  final TextPainter head;
  final double x;
  final double speed;
  final double phase;
  final double height;
  final double headHeight;
  const _RainColumn(this.body, this.head, this.x, this.speed, this.phase, this.height, this.headHeight);
}

class _RainLayer {
  final List<_RainColumn> columns;
  const _RainLayer(this.columns);
}

const List<String> _hudMeterLabels = <String>['ENTROPY', 'KEY EXCH', 'CIPHER', 'PACKETS', 'UPLINK', 'INTEGRITY'];
const List<double> _hudMeterBase = <double>[0.94, 0.88, 0.97, 0.76, 0.70, 0.99];

class _HudInfoRow {
  final String key;
  final String value;
  final bool accent;
  const _HudInfoRow(this.key, this.value, {this.accent = false});
}

const List<_HudInfoRow> _hudInfoRows = <_HudInfoRow>[
  _HudInfoRow('KEX', 'X25519'),
  _HudInfoRow('CIPHER', 'AES-256-GCM'),
  _HudInfoRow('WINDOW', '64 PKT · SACK'),
  _HudInfoRow('TRANSPORT', 'UDP / TCP'),
  _HudInfoRow('WORKERS', 'AUTO POOL'),
  _HudInfoRow('PEER', '2 · P2P'),
  _HudInfoRow('STATE', 'SECURE', accent: true),
];

class _IntroAssets {
  final _BannerArt banner;
  final _RainLayer? rain;
  final TextPainter frameLeft;
  final TextPainter frameRight;
  final TextPainter hint;
  final TextPainter themeLabel;
  final TextPainter tagline;
  final TextPainter bootPrefix;
  final TextStyle bootBodyStyle;
  final List<String> bootLines;
  final List<TextPainter> bootBody;
  final TextPainter barOpen;
  final TextPainter barClose;
  final TextPainter barCell;
  final TextPainter hudHeaderLeft;
  final TextPainter hudHeaderRight;
  final List<TextPainter> hudLabels;
  final List<TextPainter> hudKeys;
  final List<TextPainter> hudValues;
  final TextPainter hudStateValue;
  final TextPainter hudHexLabel;
  final List<TextPainter> hudFillBars;
  final List<TextPainter> hudEmptyBars;
  final TextPainter hudCellAccent;
  final double hudCellW;
  final double hudBarCellW;

  const _IntroAssets({
    required this.banner,
    required this.rain,
    required this.frameLeft,
    required this.frameRight,
    required this.hint,
    required this.themeLabel,
    required this.tagline,
    required this.bootPrefix,
    required this.bootBodyStyle,
    required this.bootLines,
    required this.bootBody,
    required this.barOpen,
    required this.barClose,
    required this.barCell,
    required this.hudHeaderLeft,
    required this.hudHeaderRight,
    required this.hudLabels,
    required this.hudKeys,
    required this.hudValues,
    required this.hudStateValue,
    required this.hudHexLabel,
    required this.hudFillBars,
    required this.hudEmptyBars,
    required this.hudCellAccent,
    required this.hudCellW,
    required this.hudBarCellW,
  });

  static TextStyle monoStyle({
    required double fontSize,
    required Color color,
    FontWeight weight = FontWeight.w400,
    double letterSpacing = 0,
    double height = 1.02,
    List<Shadow>? shadows,
  }) {
    return TextStyle(
      fontFamily: _monoFamily,
      fontFamilyFallback: _monoFallback,
      fontSize: fontSize,
      color: color,
      fontWeight: weight,
      letterSpacing: letterSpacing,
      height: height,
      shadows: shadows,
    );
  }

  static TextPainter _layout(String text, TextStyle style) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    );
    tp.layout();
    return tp;
  }

  static _IntroAssets build({required CdIntroTheme theme, required Size size, required double u}) {
    // Banner：字号随窗口缩放，固定基线设计 1280x720；光晕收敛一点保证字缘锐利
    final fontSize = 29.0 * u;
    final lineH = fontSize * 1.03;
    final rows = <_BannerRowArt>[];
    for (var i = 0; i < _bannerRows.length; i++) {
      final text = _bannerRows[i];
      final brightColor = i < 6
          ? theme.primary
          : Color.lerp(theme.primary, theme.accent, 0.42) ?? theme.accent;
      final shadowColor = i < 6 ? theme.primary : theme.accent;
      final brightStyle = monoStyle(
        fontSize: fontSize,
        color: brightColor,
        weight: FontWeight.w700,
        height: 1.0,
        shadows: <Shadow>[
          Shadow(color: shadowColor.withValues(alpha: 0.40), blurRadius: fontSize * 0.26),
          Shadow(color: shadowColor.withValues(alpha: 0.14), blurRadius: fontSize * 0.78),
        ],
      );
      final dimStyle = monoStyle(
        fontSize: fontSize,
        color: theme.primary.withValues(alpha: 0.10),
        height: 1.0,
      );
      final bright = _layout(text, brightStyle);
      final dim = _layout(text, dimStyle);
      rows.add(_BannerRowArt(bright, dim, bright.width, text.length));
    }
    final banner = _BannerArt(fontSize, lineH, rows);

    // 背景代码雨：预排好整列字符串（暗色主体 + 亮色头部），绘制时只做垂直滚动
    _RainLayer? rain;
    try {
      final cols = ((size.width / (13.0 * u * 8.2)).ceil()).clamp(8, 46);
      final fontSizeRain = 13.0 * u;
      final lineH = fontSizeRain * 1.18;
      final lines = 40;
      final columns = <_RainColumn>[];
      final width = size.width;
      for (var c = 0; c < cols; c++) {
        final rnd = math.Random(1000 + c * 7919);
        final sb = StringBuffer();
        for (var l = 0; l < lines; l++) {
          for (var k = 0; k < 8; k++) {
            sb.write(_scrambleChars[rnd.nextInt(_scrambleChars.length)]);
          }
          if (l != lines - 1) sb.write('\n');
        }
        final text = sb.toString();
        final alpha = 0.16 + rnd.nextDouble() * 0.14;
        final style = monoStyle(
          fontSize: fontSizeRain,
          color: theme.primary.withValues(alpha: alpha),
          height: 1.12,
        );
        final headAlpha = 0.50 + rnd.nextDouble() * 0.32;
        final headStyle = monoStyle(
          fontSize: fontSizeRain,
          color: Color.lerp(theme.primary, theme.accent, 0.65)!.withValues(alpha: headAlpha),
          weight: FontWeight.w700,
          height: 1.12,
          shadows: <Shadow>[Shadow(color: theme.primary.withValues(alpha: 0.55), blurRadius: 6 * u)],
        );
        final tp = _layout(text, style);
        final head = _layout(text, headStyle);
        final colH = math.max(tp.height, lineH * lines);
        final x = ((c + 0.35) / cols) * width;
        final speed = 22 + rnd.nextDouble() * 48;
        final phase = rnd.nextDouble() * colH;
        columns.add(_RainColumn(tp, head, x, speed, phase, colH, lineH * 3.4));
      }
      rain = _RainLayer(columns);
    } catch (_) {
      rain = null;
    }

    // 静态文案预排版
    final frameLeft = _layout(
      'CRYPTDROP // SECURE TERMINAL',
      monoStyle(fontSize: 12.5 * u, color: theme.primary.withValues(alpha: 0.82), weight: FontWeight.w600, letterSpacing: 1.0 * u),
    );
    final frameRight = _layout(
      'v$kCdVersion · DESKTOP · E2EE',
      monoStyle(fontSize: 12.5 * u, color: theme.dim.withValues(alpha: 0.95), letterSpacing: 0.8 * u),
    );
    final hint = _layout(
      '[T / ← →] 主题   [1-7] 直选   [R] 随机   [ENTER] 跳过',
      monoStyle(fontSize: 12.0 * u, color: theme.primary.withValues(alpha: 0.62)),
    );
    final current = theme;
    final themeLabel = _layout(
      'THEME ${(CdIntroTheme.all.indexOf(current) + 1).toString().padLeft(2, '0')}/${CdIntroTheme.all.length} · ${current.nameEn} · ${current.nameZh}',
      monoStyle(
        fontSize: 12.5 * u,
        color: current.primary.withValues(alpha: 0.92),
        weight: FontWeight.w700,
        letterSpacing: 0.8 * u,
        shadows: <Shadow>[Shadow(color: current.primary.withValues(alpha: 0.45), blurRadius: 6 * u)],
      ),
    );
    final tagline = _layout(
      '端到端加密  ·  点对点极速传输   //   E2E ENCRYPTED P2P FILE TRANSFER',
      monoStyle(
        fontSize: 15.5 * u,
        color: theme.primary.withValues(alpha: 0.92),
        weight: FontWeight.w500,
        letterSpacing: 1.2 * u,
        shadows: <Shadow>[Shadow(color: theme.primary.withValues(alpha: 0.28), blurRadius: 8 * u)],
      ),
    );

    final bootLines = <String>[
      '[  OK  ] X25519 密钥交换 · AES-256-GCM 引擎就绪',
      '[  OK  ] 视觉主题 · ${theme.nameEn} · ${theme.nameZh} 已同步',
      '[  OK  ] 多线程加解密工作池 · 并行加速已加载',
      '[  OK  ] 64 包大窗口滑动 ARQ · 防超时重传守护',
      '[  OK  ] 局域网直连 / 公网中继 · 双通道在线',
      '[  OK  ] 端到端会话隔离 · 安全码校验通过',
    ];
    final bootPrefix = _layout(
      '[  OK  ]',
      monoStyle(
        fontSize: 14.0 * u,
        color: theme.accent,
        weight: FontWeight.w700,
        shadows: <Shadow>[Shadow(color: theme.accent.withValues(alpha: 0.45), blurRadius: 6 * u)],
      ),
    );
    final bootBodyStyle = monoStyle(fontSize: 14.0 * u, color: theme.primary.withValues(alpha: 0.84));
    final bootBody = <TextPainter>[
      for (final line in bootLines) _layout(line.substring(8), bootBodyStyle),
    ];

    final barBaseStyle = monoStyle(fontSize: 16.5 * u, color: theme.primary.withValues(alpha: 0.72), weight: FontWeight.w600);
    final barOpen = _layout('[', barBaseStyle);
    final barClose = _layout(']', barBaseStyle);
    final barFillStyle = monoStyle(
      fontSize: 16.5 * u,
      color: theme.accent,
      weight: FontWeight.w700,
      shadows: <Shadow>[Shadow(color: theme.accent.withValues(alpha: 0.55), blurRadius: 7 * u)],
    );
    final barCell = _layout('█', barFillStyle);

    // 两侧 HUD 预排版
    final hudHeaderLeft = _layout(
      'SYS // DIAGNOSTICS',
      monoStyle(fontSize: 11.5 * u, color: theme.primary.withValues(alpha: 0.80), weight: FontWeight.w700, letterSpacing: 1.3 * u),
    );
    final hudHeaderRight = _layout(
      'SESSION // INFO',
      monoStyle(fontSize: 11.5 * u, color: theme.primary.withValues(alpha: 0.80), weight: FontWeight.w700, letterSpacing: 1.3 * u),
    );
    final hudLabelStyle = monoStyle(fontSize: 10.5 * u, color: theme.primary.withValues(alpha: 0.62), letterSpacing: 0.6 * u);
    final hudLabels = <TextPainter>[
      for (final label in _hudMeterLabels) _layout(label, hudLabelStyle),
    ];
    final hudKeyStyle = monoStyle(fontSize: 11.0 * u, color: theme.primary.withValues(alpha: 0.52), letterSpacing: 0.8 * u);
    final hudValueStyle = monoStyle(fontSize: 11.5 * u, color: theme.primary.withValues(alpha: 0.92), weight: FontWeight.w600, letterSpacing: 0.4 * u);
    final hudKeys = <TextPainter>[
      for (final row in _hudInfoRows) _layout(row.key, hudKeyStyle),
    ];
    final hudValues = <TextPainter>[
      for (final row in _hudInfoRows) _layout(row.value, row.accent ? hudValueStyle.copyWith(color: theme.accent, shadows: <Shadow>[Shadow(color: theme.accent.withValues(alpha: 0.6), blurRadius: 6 * u)]) : hudValueStyle),
    ];
    final hudStateValue = _layout(
      'SECURE',
      monoStyle(
        fontSize: 11.5 * u,
        color: theme.accent,
        weight: FontWeight.w800,
        letterSpacing: 1.0 * u,
        shadows: <Shadow>[Shadow(color: theme.accent.withValues(alpha: 0.65), blurRadius: 6 * u)],
      ),
    );
    final hudHexLabel = _layout(
      'ENTROPY POOL',
      monoStyle(fontSize: 10.5 * u, color: theme.primary.withValues(alpha: 0.62), letterSpacing: 0.8 * u),
    );
    final hudCellStyle = monoStyle(fontSize: 11.0 * u, color: theme.primary.withValues(alpha: 0.86), weight: FontWeight.w700, height: 1.0);
    final hudEmptyStyle = monoStyle(fontSize: 11.0 * u, color: theme.primary.withValues(alpha: 0.22), height: 1.0);
    const hudCells = 12;
    final hudFillBars = <TextPainter>[
      for (var n = 0; n <= hudCells; n++) _layout('█' * n, hudCellStyle),
    ];
    final hudEmptyBars = <TextPainter>[
      for (var n = 0; n <= hudCells; n++) _layout('░' * n, hudEmptyStyle),
    ];
    final hudCellAccent = _layout('█', monoStyle(fontSize: 11.0 * u, color: theme.accent, weight: FontWeight.w700, height: 1.0, shadows: <Shadow>[Shadow(color: theme.accent.withValues(alpha: 0.7), blurRadius: 5 * u)]));
    final hudCellW = hudCellAccent.width;
    final hudBarCellW = hudCellW;

    return _IntroAssets(
      banner: banner,
      rain: rain,
      frameLeft: frameLeft,
      frameRight: frameRight,
      hint: hint,
      themeLabel: themeLabel,
      tagline: tagline,
      bootPrefix: bootPrefix,
      bootBodyStyle: bootBodyStyle,
      bootLines: bootLines,
      bootBody: bootBody,
      barOpen: barOpen,
      barClose: barClose,
      barCell: barCell,
      hudHeaderLeft: hudHeaderLeft,
      hudHeaderRight: hudHeaderRight,
      hudLabels: hudLabels,
      hudKeys: hudKeys,
      hudValues: hudValues,
      hudStateValue: hudStateValue,
      hudHexLabel: hudHexLabel,
      hudFillBars: hudFillBars,
      hudEmptyBars: hudEmptyBars,
      hudCellAccent: hudCellAccent,
      hudCellW: hudCellW,
      hudBarCellW: hudBarCellW,
    );
  }
}

// ---------------------------------------------------------------------------
// 绘制器
// ---------------------------------------------------------------------------

class _IntroPainter extends CustomPainter {
  final CdIntroTheme theme;
  final int themeIndex;
  final int tMs;
  final int totalMs;
  final double themeFlash;
  final double fade;
  final double u;
  final _IntroAssets assets;

  _IntroPainter({
    required this.theme,
    required this.themeIndex,
    required this.tMs,
    required this.totalMs,
    required this.themeFlash,
    required this.fade,
    required this.u,
    required this.assets,
  });

  double get _t => tMs.toDouble();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0 || fade <= 0.001) return;
    final bounds = Offset.zero & size;

    final layerPaint = Paint()..color = Color.fromRGBO(255, 255, 255, fade.clamp(0.0, 1.0));
    final useLayer = fade < 0.999;
    if (useLayer) canvas.saveLayer(bounds, layerPaint);

    // 背景
    canvas.drawRect(bounds, Paint()..color = theme.bg);

    final ox = (w - 1280 * u) / 2;
    final oy = (h - 720 * u) / 2;
    double X(double x) => ox + x * u;
    double Y(double y) => oy + y * u;

    final tNorm = (_t / totalMs).clamp(0.0, 1.0);

    // CRT 开机：从中间一条亮线展开
    final power = (tNorm / 0.105).clamp(0.0, 1.0);
    final powerEased = Curves.easeOutCubic.transform(power);
    final scaleY = 0.015 + 0.985 * powerEased;

    // 镜头：全程缓慢推近，收尾再推一把（直接交给衔接淡出）
    final push = Curves.easeOutCubic.transform(tNorm) * 0.012;
    final fin = ((tNorm - 0.93) / 0.07).clamp(0.0, 1.0);
    final finishBoost = Curves.easeInCubic.transform(fin);
    final worldScale = 1.0 + push + 0.022 * finishBoost;

    final showHud = w >= 1040;

    canvas.save();
    canvas.translate(0, h / 2);
    canvas.scale(1, scaleY);
    canvas.translate(0, -h / 2);
    canvas.translate(w / 2, h * 0.5);
    canvas.scale(worldScale);
    canvas.translate(-w / 2, -h * 0.5);

    _paintRain(canvas, size);
    _paintSpotlight(canvas, size);
    _paintCenterGlow(canvas, size);
    if (showHud) {
      _paintHudLeft(canvas, X, Y, tNorm);
      _paintHudRight(canvas, X, Y, tNorm);
    }
    _paintFrame(canvas, bounds, X, Y);
    _paintBanner(canvas, bounds, X, Y, tNorm);
    _paintTagline(canvas, X, Y, tNorm);
    _paintDivider(canvas, X, Y, tNorm);
    _paintBootLog(canvas, X, Y, tNorm);
    _paintProgress(canvas, X, Y, tNorm);
    _paintStatus(canvas, bounds, X, Y, tNorm);
    _paintBottomBar(canvas, X, Y);

    canvas.restore();

    _paintCrtOverlays(canvas, size, power);

    if (finishBoost > 0.01) {
      canvas.drawRect(bounds, Paint()..color = theme.accent.withValues(alpha: 0.075 * finishBoost));
    }

    if (themeFlash > 0.01) {
      canvas.drawRect(bounds, Paint()..color = theme.primary.withValues(alpha: 0.10 * themeFlash));
      // 切换瞬间的横向撕裂条 + 垂直回扫线
      final rnd = math.Random((themeFlash * 1000).round());
      for (var i = 0; i < 4; i++) {
        final y = rnd.nextDouble() * h;
        final hh = (1.5 + rnd.nextDouble() * 9) * u;
        canvas.drawRect(
          Rect.fromLTWH(0, y, w, hh),
          Paint()..color = theme.accent.withValues(alpha: 0.10 * themeFlash),
        );
      }
      final sweepY = (1 - themeFlash) * h;
      canvas.drawRect(
        Rect.fromLTWH(0, sweepY - 2 * u, w, 4 * u),
        Paint()
          ..shader = LinearGradient(
            colors: <Color>[
              theme.accent.withValues(alpha: 0.0),
              theme.accent.withValues(alpha: 0.55 * themeFlash),
              theme.accent.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromLTWH(0, sweepY - 2 * u, w, 4 * u)),
      );
    }

    if (useLayer) canvas.restore();
  }

  // ---- helpers ----

  TextPainter _layout(String text, TextStyle style, {double maxWidth = double.infinity}) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    );
    tp.layout(maxWidth: maxWidth);
    return tp;
  }

  TextStyle _style({
    required double fontSize,
    required Color color,
    FontWeight weight = FontWeight.w400,
    double letterSpacing = 0,
    double height = 1.02,
    List<Shadow>? shadows,
  }) {
    return _IntroAssets.monoStyle(
      fontSize: fontSize,
      color: color,
      weight: weight,
      letterSpacing: letterSpacing,
      height: height,
      shadows: shadows,
    );
  }

  void _draw(Canvas canvas, String text, double x, double y, TextStyle style) {
    final tp = _layout(text, style);
    tp.paint(canvas, Offset(x, y));
    tp.dispose();
  }

  /// 把已排版的文字以纯色剪影叠画（用于故障色散 / 高光 / 闪光），不重新排版。
  void _paintTinted(Canvas canvas, TextPainter tp, Offset offset, Color color, Rect bounds) {
    canvas.saveLayer(bounds, Paint()..colorFilter = ColorFilter.mode(color, BlendMode.srcIn));
    tp.paint(canvas, offset);
    canvas.restore();
  }

  double _glitchAmount() {
    // 在关键节点短暂触发横向撕裂
    final marks = <double>[0.14, 0.36, 0.62, 0.80];
    final t = _t / totalMs;
    for (final m in marks) {
      final d = (t - m).abs();
      if (d < 0.018) return 1 - d / 0.018;
    }
    return 0;
  }

  // ---- background ----

  void _paintRain(Canvas canvas, Size size) {
    final rain = assets.rain;
    if (rain == null) return;
    final t = _t / 1000.0;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (final col in rain.columns) {
      final scroll = (t * col.speed + col.phase) % col.height;
      final y = scroll - col.height;
      col.body.paint(canvas, Offset(col.x, y));
      col.body.paint(canvas, Offset(col.x, y + col.height));
      // 列头亮段：裁出块尾一小段用亮色重绘，形成下坠的“亮头”
      final headTop = y + col.height - col.headHeight;
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(col.x - 4 * u, headTop, col.head.width + 8 * u, col.headHeight));
      col.head.paint(canvas, Offset(col.x, y));
      col.head.paint(canvas, Offset(col.x, y + col.height));
      canvas.restore();
    }
    canvas.restore();
  }

  void _paintSpotlight(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.40);
    final radius = math.max(size.width, size.height) * 0.56;
    final paint = Paint()
      ..blendMode = BlendMode.plus
      ..shader = RadialGradient(
        colors: <Color>[
          theme.primary.withValues(alpha: 0.10),
          theme.primary.withValues(alpha: 0.035),
          theme.primary.withValues(alpha: 0.0),
        ],
        stops: const <double>[0.0, 0.42, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawRect(Offset.zero & size, paint);
  }

  void _paintCenterGlow(Canvas canvas, Size size) {
    final rect = Rect.fromCenter(center: Offset(size.width / 2, size.height * 0.42), width: size.width * 0.95, height: size.height * 1.05);
    final paint = Paint()
      ..shader = RadialGradient(
        colors: <Color>[
          theme.bg.withValues(alpha: 0.0),
          theme.bg.withValues(alpha: 0.48),
          theme.bg.withValues(alpha: 0.82),
        ],
        stops: const <double>[0.0, 0.62, 1.0],
      ).createShader(rect);
    canvas.drawRect(Offset.zero & size, paint);
  }

  // ---- side HUD panels ----

  void _paintHudLeft(Canvas canvas, double Function(double) X, double Function(double) Y, double tNorm) {
    final reveal = Curves.easeOutCubic.transform(((tNorm - 0.08) / 0.20).clamp(0.0, 1.0));
    if (reveal <= 0) return;
    const x0 = 48.0;
    const panelW = 220.0;
    final t = _t / 1000.0;
    const panelTop = 144.0;
    // 按行离散揭示（标题 / 6 条仪表 / 熵池标题 / 3 行十六进制），避免裁切线切过字形
    const rowBottoms = <double>[18, 44, 67, 90, 113, 136, 159, 187, 207, 223, 239];
    final shown = (reveal * rowBottoms.length).ceil().clamp(0, rowBottoms.length);
    if (shown <= 0) return;
    final clipH = rowBottoms[shown - 1] * u;
    final done = shown >= rowBottoms.length;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(X(x0 - 10), Y(panelTop), (panelW + 20) * u, clipH));
    assets.hudHeaderLeft.paint(canvas, Offset(X(x0), Y(panelTop)));
    canvas.drawRect(
      Rect.fromLTWH(X(x0), Y(panelTop + 18), panelW * u, 1.0 * u),
      Paint()..color = theme.primary.withValues(alpha: 0.35),
    );
    final cells = assets.hudFillBars.length - 1;
    final cellW = assets.hudBarCellW;
    final barX = X(x0 + panelW) - cells * cellW;
    for (var i = 0; i < _hudMeterLabels.length; i++) {
      final y = Y(panelTop + 30 + i * 23.0);
      assets.hudLabels[i].paint(canvas, Offset(X(x0), y));
      final wobble = 0.5 + 0.5 * math.sin(t * (1.1 + i * 0.37) + i * 1.91);
      final pulse = 0.5 + 0.5 * math.sin(t * 3.3 + i * 2.3 + (t * 17).floor() * 0.13);
      final level = ((_hudMeterBase[i] * 0.74 + wobble * 0.17 + pulse * 0.09) * (0.32 + 0.68 * tNorm)).clamp(0.0, 1.0);
      final filled = (level * cells).round().clamp(0, cells);
      final barY = y + 1.5 * u;
      if (filled > 0) {
        assets.hudFillBars[filled].paint(canvas, Offset(barX, barY));
        assets.hudCellAccent.paint(canvas, Offset(barX + (filled - 1) * cellW, barY));
      }
      if (filled < cells) {
        assets.hudEmptyBars[cells - filled].paint(canvas, Offset(barX + filled * cellW, barY));
      }
    }
    // 熵池十六进制噪声
    assets.hudHexLabel.paint(canvas, Offset(X(x0), Y(panelTop + 176)));
    final bucket = (_t / 130).floor();
    final hexStyle = _style(fontSize: 10.5 * u, color: theme.primary.withValues(alpha: 0.42), letterSpacing: 0.4 * u);
    for (var row = 0; row < 3; row++) {
      final sb = StringBuffer();
      for (var c = 0; c < 8; c++) {
        final hsh = ((bucket * 131 + row * 977 + c * 31 + themeIndex * 53) * 2654435761) & 0xFFFF;
        sb.write(hsh.toRadixString(16).padLeft(4, '0').toUpperCase());
        if (c != 7) sb.write(' ');
      }
      _draw(canvas, sb.toString(), X(x0), Y(panelTop + 193 + row * 16.0), hexStyle);
    }
    canvas.restore();
    // 揭示前沿的扫描亮线
    if (!done) {
      final lineY = Y(panelTop) + clipH;
      canvas.drawRect(Rect.fromLTWH(X(x0 - 10), lineY - 1 * u, (panelW + 20) * u, 1.6 * u), Paint()..color = theme.accent.withValues(alpha: 0.75));
    }
  }

  void _paintHudRight(Canvas canvas, double Function(double) X, double Function(double) Y, double tNorm) {
    final reveal = Curves.easeOutCubic.transform(((tNorm - 0.15) / 0.24).clamp(0.0, 1.0));
    if (reveal <= 0) return;
    const panelW = 220.0;
    const x0 = 1280.0 - 48.0 - panelW;
    const panelTop = 144.0;
    // 标题 + 7 条会话信息按行弹出，扫描线落在行间
    const rowBottoms = <double>[18, 44, 68, 92, 116, 140, 164, 188];
    final shown = (reveal * rowBottoms.length).ceil().clamp(0, rowBottoms.length);
    if (shown <= 0) return;
    final clipH = rowBottoms[shown - 1] * u;
    final done = shown >= rowBottoms.length;
    final t = _t / 1000.0;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(X(x0 - 10), Y(panelTop), (panelW + 20) * u, clipH));
    assets.hudHeaderRight.paint(canvas, Offset(X(x0), Y(panelTop)));
    canvas.drawRect(
      Rect.fromLTWH(X(x0), Y(panelTop + 18), panelW * u, 1.0 * u),
      Paint()..color = theme.primary.withValues(alpha: 0.35),
    );
    for (var i = 0; i < _hudInfoRows.length; i++) {
      final row = _hudInfoRows[i];
      final y = Y(panelTop + 30 + i * 24.0);
      assets.hudKeys[i].paint(canvas, Offset(X(x0), y));
      final valueX = X(x0 + 94);
      if (row.accent) {
        final blink = (t * 2.4).floor() % 2 == 0;
        canvas.drawCircle(Offset(valueX - 10 * u, y + 7.5 * u), 3.0 * u, Paint()..color = theme.accent.withValues(alpha: blink ? 0.95 : 0.25));
        assets.hudStateValue.paint(canvas, Offset(valueX, y));
      } else {
        assets.hudValues[i].paint(canvas, Offset(valueX, y));
      }
    }
    canvas.restore();
    if (!done) {
      final lineY = Y(panelTop) + clipH;
      canvas.drawRect(Rect.fromLTWH(X(x0 - 10), lineY - 1 * u, (panelW + 20) * u, 1.6 * u), Paint()..color = theme.accent.withValues(alpha: 0.75));
    }
  }

  // ---- top & bottom chrome ----

  void _paintFrame(Canvas canvas, Rect bounds, double Function(double) X, double Function(double) Y) {
    assets.frameLeft.paint(canvas, Offset(X(48), Y(16)));
    assets.frameRight.paint(canvas, Offset(X(1232) - assets.frameRight.width, Y(16)));

    // 顶部细线
    final linePaint = Paint()
      ..shader = LinearGradient(
        colors: <Color>[
          theme.primary.withValues(alpha: 0.0),
          theme.primary.withValues(alpha: 0.45),
          theme.accent.withValues(alpha: 0.60),
          theme.primary.withValues(alpha: 0.0),
        ],
        stops: const <double>[0.0, 0.25, 0.75, 1.0],
      ).createShader(Rect.fromLTWH(X(48), Y(38), 1184 * u, 1.2 * u));
    canvas.drawRect(Rect.fromLTWH(X(48), Y(38), 1184 * u, 1.2 * u), linePaint);

    // 底部细线
    canvas.drawRect(Rect.fromLTWH(X(48), Y(674), 1184 * u, 1.0 * u), Paint()..color = theme.primary.withValues(alpha: 0.28));

    // 四角 HUD 角标
    final bracket = Paint()
      ..color = theme.primary.withValues(alpha: 0.48)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6 * u
      ..strokeCap = StrokeCap.square;
    const m = 26.0;
    const len = 16.0;
    final path = Path();
    // 左上
    path.moveTo(X(m), Y(m + len));
    path.lineTo(X(m), Y(m));
    path.lineTo(X(m + len), Y(m));
    // 右上
    path.moveTo(X(1280 - m - len), Y(m));
    path.lineTo(X(1280 - m), Y(m));
    path.lineTo(X(1280 - m), Y(m + len));
    // 左下
    path.moveTo(X(m), Y(720 - m - len));
    path.lineTo(X(m), Y(720 - m));
    path.lineTo(X(m + len), Y(720 - m));
    // 右下
    path.moveTo(X(1280 - m - len), Y(720 - m));
    path.lineTo(X(1280 - m), Y(720 - m));
    path.lineTo(X(1280 - m), Y(720 - m - len));
    canvas.drawPath(path, bracket);
  }

  // ---- ASCII banner ----

  void _paintBanner(Canvas canvas, Rect bounds, double Function(double) X, double Function(double) Y, double tNorm) {
    final art = assets.banner;
    final sweep = ((tNorm - 0.09) / 0.27).clamp(0.0, 1.0);
    final sweeping = sweep > 0 && sweep < 1;
    final glitch = _glitchAmount();
    final centerX = X(640);
    final top = Y(52);
    final bucket = (_t / 45).floor();
    final scrambleStyle = _style(
      fontSize: art.fontSize * 0.92,
      color: theme.accent,
      weight: FontWeight.w700,
      height: 1.0,
      shadows: <Shadow>[Shadow(color: theme.accent.withValues(alpha: 0.6), blurRadius: art.fontSize * 0.35)],
    );

    // 解码完成后的高光扫过
    double? glint;
    if (!sweeping && sweep >= 1) {
      final g = (tNorm - 0.40) / 0.11;
      if (g > 0 && g < 1) glint = g;
    }

    for (var i = 0; i < art.rows.length; i++) {
      final row = art.rows[i];
      final rowTop = top + i * art.lineH;
      var dx = 0.0;
      if (glitch > 0.05) {
        final h = (i * 31 + bucket * 17) & 7;
        if (h < 2) {
          dx = ((i * 13 + bucket * 7) % 11 - 5) * glitch * 2.2 * u;
        }
      }
      final left = centerX - row.width / 2 + dx;
      final clipTop = rowTop - art.fontSize * 0.25;
      final clipH = art.lineH + art.fontSize * 0.5;

      // 故障色散：红/青双影错位
      if (glitch > 0.04) {
        final off = (2.0 + 2.8 * glitch) * u * glitch;
        _paintTinted(canvas, row.bright, Offset(left - off, rowTop), theme.accent.withValues(alpha: 0.55 * glitch), bounds);
        _paintTinted(canvas, row.bright, Offset(left + off, rowTop), theme.primary.withValues(alpha: 0.45 * glitch), bounds);
      }

      // 暗色底稿（未解密时也保留字符画轮廓）
      row.dim.paint(canvas, Offset(left, rowTop));

      if (sweep <= 0) continue;
      if (!sweeping) {
        row.bright.paint(canvas, Offset(left, rowTop));
        if (glint != null) {
          final bandCenter = centerX + (-1.15 + 2.3 * glint) * 380 * u;
          final bandW = 104 * u;
          final k = math.sin(math.pi * glint);
          canvas.save();
          canvas.clipRect(Rect.fromLTWH(bandCenter - bandW / 2, clipTop, bandW, clipH));
          _paintTinted(canvas, row.bright, Offset(left, rowTop), Colors.white.withValues(alpha: 0.60 * k), bounds);
          canvas.restore();
        }
        continue;
      }

      final cutCols = sweep * (row.cols + 16) - i * 0.55;
      if (cutCols <= 0) continue;
      final charW = row.width / row.cols;
      final cutFraction = (cutCols / row.cols).clamp(0.0, 1.0);
      final revealWidth = row.width * cutFraction;
      if (revealWidth > 0) {
        canvas.save();
        canvas.clipRect(Rect.fromLTWH(left, clipTop, revealWidth, clipH));
        row.bright.paint(canvas, Offset(left, rowTop));
        canvas.restore();
      }
      if (cutFraction < 1) {
        // 解密扫描带：按字符格对齐的随机噪声 + 亮色游标，向右推进
        final startCol = cutCols.floor().clamp(0, row.cols);
        final endCol = math.min(row.cols, startCol + 7);
        if (endCol > startCol) {
          final bandX = left + startCol * charW;
          final bandW = (endCol - startCol) * charW;
          final buf = StringBuffer();
          for (var c = startCol; c < endCol; c++) {
            final hash = (i * 73856093) ^ (c * 19349663) ^ (bucket * 83492791);
            buf.write(_scrambleChars[hash.abs() % _scrambleChars.length]);
          }
          canvas.save();
          canvas.clipRect(Rect.fromLTWH(bandX, clipTop, bandW + 2 * u, clipH));
          _draw(canvas, buf.toString(), bandX, rowTop, scrambleStyle);
          canvas.restore();
          canvas.drawRect(
            Rect.fromLTWH(bandX - 1.2 * u, clipTop, 1.6 * u, clipH),
            Paint()..color = theme.accent.withValues(alpha: 0.85),
          );
        }
      }
    }
  }

  // ---- tagline ----

  void _paintTagline(Canvas canvas, double Function(double) X, double Function(double) Y, double tNorm) {
    const text = '端到端加密  ·  点对点极速传输   //   E2E ENCRYPTED P2P FILE TRANSFER';
    final start = totalMs * 0.235;
    final dur = totalMs * 0.16;
    if (_t < start) return;
    final p = ((_t - start) / dur).clamp(0.0, 1.0);
    final centerX = X(640);
    if (p >= 1) {
      assets.tagline.paint(canvas, Offset(centerX - assets.tagline.width / 2, Y(424)));
      return;
    }
    final n = (text.length * p).floor().clamp(0, text.length);
    final shown = text.substring(0, n);
    final style = _style(
      fontSize: 15.5 * u,
      color: theme.primary.withValues(alpha: 0.92),
      weight: FontWeight.w500,
      letterSpacing: 1.2 * u,
      shadows: <Shadow>[Shadow(color: theme.primary.withValues(alpha: 0.28), blurRadius: 8 * u)],
    );
    final tp = _layout(shown, style);
    tp.paint(canvas, Offset(centerX - tp.width / 2, Y(424)));
    final endX = centerX + tp.width / 2;
    tp.dispose();
    if ((_t / 400).floor().isEven) {
      _draw(canvas, '▌', endX + 3 * u, Y(424), style.copyWith(color: theme.accent));
    }
  }

  void _paintDivider(Canvas canvas, double Function(double) X, double Function(double) Y, double tNorm) {
    final start = totalMs * 0.27;
    final p = ((_t - start) / (totalMs * 0.12)).clamp(0.0, 1.0);
    if (p <= 0) return;
    final w = 720 * u * Curves.easeOutCubic.transform(p);
    final left = X(640) - w / 2;
    final rect = Rect.fromLTWH(left, Y(453), w, 1.2 * u);
    final paint = Paint()
      ..shader = LinearGradient(
        colors: <Color>[
          theme.primary.withValues(alpha: 0.0),
          theme.primary.withValues(alpha: 0.55),
          theme.primary.withValues(alpha: 0.55),
          theme.primary.withValues(alpha: 0.0),
        ],
        stops: const <double>[0.0, 0.2, 0.8, 1.0],
      ).createShader(Rect.fromLTWH(X(640) - 360 * u, Y(453), 720 * u, 1.2 * u));
    canvas.drawRect(rect, paint);
  }

  // ---- boot log ----

  void _paintBootLog(Canvas canvas, double Function(double) X, double Function(double) Y, double tNorm) {
    final logStart = totalMs * 0.30;
    final lineStep = totalMs * 0.045;
    final lineDur = totalMs * 0.085;
    if (_t < logStart) return;
    final left = X(640) - 292 * u;
    final prefix = assets.bootPrefix;
    final cursorStyle = _style(fontSize: 14.0 * u, color: theme.accent, weight: FontWeight.w700);
    const prefixLen = 8;
    for (var i = 0; i < assets.bootLines.length; i++) {
      final lineStart = logStart + i * lineStep;
      if (_t < lineStart) break;
      final line = assets.bootLines[i];
      final p = ((_t - lineStart) / lineDur).clamp(0.0, 1.0);
      final y = Y(466) + i * 21.0 * u;
      var x = left;
      if (p >= 1) {
        prefix.paint(canvas, Offset(x, y));
        assets.bootBody[i].paint(canvas, Offset(x + prefix.width, y));
        continue;
      }
      final reveal = (line.length * p).floor().clamp(0, line.length);
      if (reveal > 0) {
        if (reveal >= prefixLen) {
          prefix.paint(canvas, Offset(x, y));
          x += prefix.width;
          final rest = line.substring(prefixLen, reveal);
          if (rest.isNotEmpty) {
            final tp = _layout(rest, assets.bootBodyStyle);
            tp.paint(canvas, Offset(x, y));
            x += tp.width;
            tp.dispose();
          }
        } else {
          final ptp = _layout(line.substring(0, reveal), _style(fontSize: 14.0 * u, color: theme.accent, weight: FontWeight.w700));
          ptp.paint(canvas, Offset(x, y));
          x += ptp.width;
          ptp.dispose();
        }
      }
      if ((_t / 240).floor().isEven) {
        _draw(canvas, '█', x + 2 * u, y, cursorStyle);
      }
    }
  }

  // ---- progress bar ----

  void _paintProgress(Canvas canvas, double Function(double) X, double Function(double) Y, double tNorm) {
    final progStart = totalMs * 0.56;
    final progDur = totalMs * 0.25;
    if (_t < progStart) return;
    final p = ((_t - progStart) / progDur).clamp(0.0, 1.0);
    final eased = Curves.easeInOutCubic.transform(p);
    const cells = 22;
    final filled = (eased * cells).round().clamp(0, cells);
    final left = X(640) - 292 * u;
    final y = Y(592);
    final styleBase = _style(fontSize: 16.5 * u, color: theme.primary.withValues(alpha: 0.72), weight: FontWeight.w600);
    final styleFill = _style(
      fontSize: 16.5 * u,
      color: theme.accent,
      weight: FontWeight.w700,
      shadows: <Shadow>[Shadow(color: theme.accent.withValues(alpha: 0.55), blurRadius: 7 * u)],
    );
    final styleEmpty = _style(fontSize: 16.5 * u, color: theme.primary.withValues(alpha: 0.30));

    assets.barOpen.paint(canvas, Offset(left, y));
    final barLeft = left + assets.barOpen.width;
    final cellW = assets.barCell.width;
    var filledWidth = 0.0;
    if (filled > 0) {
      final fillTp = _layout('█' * filled, styleFill);
      fillTp.paint(canvas, Offset(barLeft, y));
      filledWidth = fillTp.width;
      fillTp.dispose();
      if (p < 1) {
        // 已填充段内流动的高光
        canvas.save();
        canvas.clipRect(Rect.fromLTWH(barLeft, y, filledWidth, 21 * u));
        final sx = barLeft + (((_t - progStart) / 1000.0) % 1.0) * (filledWidth + 80 * u) - 80 * u;
        final band = Rect.fromLTWH(sx, y - 2 * u, 56 * u, 25 * u);
        canvas.drawRect(
          band,
          Paint()
            ..shader = LinearGradient(
              colors: <Color>[
                Colors.white.withValues(alpha: 0.0),
                Colors.white.withValues(alpha: 0.34),
                Colors.white.withValues(alpha: 0.0),
              ],
            ).createShader(band),
        );
        canvas.restore();
      }
    }
    final empty = cells - filled;
    if (empty > 0) {
      final etp = _layout('░' * empty, styleEmpty);
      etp.paint(canvas, Offset(barLeft + filledWidth, y));
      etp.dispose();
    }
    assets.barClose.paint(canvas, Offset(barLeft + filled * cellW, y));
    final pct = (eased * 100).round().toString().padLeft(3, ' ');
    final xPct = barLeft + assets.barClose.width + cells * cellW;
    _draw(canvas, '  $pct%', xPct, y, styleBase.copyWith(color: p >= 1 ? theme.accent : theme.primary.withValues(alpha: 0.88)));
  }

  // ---- ready status ----

  void _paintStatus(Canvas canvas, Rect bounds, double Function(double) X, double Function(double) Y, double tNorm) {
    final readyAt = totalMs * 0.81;
    final left = X(640) - 292 * u;
    final y = Y(620);
    if (_t < readyAt) {
      final progStart = totalMs * 0.56;
      if (_t < progStart) return;
      final dots = '...'.substring(0, ((_t / 240).floor()) % 4);
      _draw(
        canvas,
        '>> 正在建立安全通道$dots',
        left,
        y,
        _style(fontSize: 14.5 * u, color: theme.primary.withValues(alpha: 0.55)),
      );
      return;
    }
    final since = _t - readyAt;
    final flash = since < 170 ? 1 - since / 170 : 0.0;
    final jitter = since < 190 ? (((since / 16).floor() % 2 == 0) ? 3.0 * u : -2.2 * u) : 0.0;
    final style = _style(
      fontSize: 19.0 * u,
      color: theme.accent,
      weight: FontWeight.w800,
      letterSpacing: 1.5 * u,
      shadows: <Shadow>[
        Shadow(color: theme.accent.withValues(alpha: 0.65), blurRadius: 10 * u),
        Shadow(color: theme.accent.withValues(alpha: 0.28), blurRadius: 22 * u),
      ],
    );
    const text = '>> ACCESS GRANTED';
    final tp = _layout(text, style);
    final badgeLeft = left - 10 * u + jitter;
    final badgeTop = y - 7.5 * u;
    final badgeW = tp.width + 26 * u;
    final badgeH = 34 * u;
    final rrect = RRect.fromRectAndRadius(Rect.fromLTWH(badgeLeft, badgeTop, badgeW, badgeH), Radius.circular(7 * u));
    canvas.drawRRect(rrect, Paint()..color = theme.accent.withValues(alpha: 0.10 + 0.20 * flash));
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2 * u
        ..color = theme.accent.withValues(alpha: 0.55 + 0.40 * flash),
    );
    tp.paint(canvas, Offset(badgeLeft + 13 * u, y));
    if (flash > 0.02) {
      _paintTinted(canvas, tp, Offset(badgeLeft + 13 * u, y), Colors.white.withValues(alpha: 0.75 * flash), bounds);
    }
    tp.dispose();
    final tailStyle = _style(fontSize: 13.5 * u, color: theme.primary.withValues(alpha: 0.78));
    final tailX = badgeLeft + badgeW + 10 * u;
    final tailTp = _layout('· 正在进入 CryptDrop', tailStyle);
    tailTp.paint(canvas, Offset(tailX, y + 4 * u));
    if ((_t / 300).floor().isEven) {
      _draw(canvas, '█', tailX + tailTp.width + 4 * u, y + 4 * u, style.copyWith(fontSize: 14.5 * u));
    }
    tailTp.dispose();
  }

  // ---- bottom hints / theme name ----

  void _paintBottomBar(Canvas canvas, double Function(double) X, double Function(double) Y) {
    assets.hint.paint(canvas, Offset(X(48), Y(687)));
    assets.themeLabel.paint(canvas, Offset(X(1232) - assets.themeLabel.width, Y(687)));
  }

  // ---- CRT overlays ----

  void _paintCrtOverlays(Canvas canvas, Size size, double power) {
    final w = size.width;
    final h = size.height;

    // 扫描线（收敛一点，避免把小字压糊）
    final scan = Paint()..color = Colors.black.withValues(alpha: 0.065);
    final step = math.max(2.0, 3.0 * u);
    for (var y = 0.0; y < h; y += step) {
      canvas.drawRect(Rect.fromLTWH(0, y, w, 1), scan);
    }
    // 移动扫描亮带
    final bandY = ((_t / totalMs) * 1.4 - 0.2) * h;
    final band = Rect.fromLTWH(0, bandY, w, 90 * u);
    canvas.drawRect(
      band,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            theme.primary.withValues(alpha: 0.0),
            theme.primary.withValues(alpha: 0.05),
            theme.primary.withValues(alpha: 0.0),
          ],
        ).createShader(band),
    );
    // 四周暗角
    final vignette = Paint()
      ..shader = RadialGradient(
        colors: <Color>[
          Colors.transparent,
          Colors.black.withValues(alpha: 0.24),
          Colors.black.withValues(alpha: 0.54),
        ],
        stops: const <double>[0.58, 0.86, 1.0],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, vignette);
    // 上下边缘微亮（屏幕玻璃反光）
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, 1.5 * u),
      Paint()..color = theme.primary.withValues(alpha: 0.10),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, h - 1.5 * u, w, 1.5 * u),
      Paint()..color = theme.primary.withValues(alpha: 0.08),
    );
    // 轻微闪烁
    final flicker = 0.010 + 0.010 * math.sin(_t * 0.045) + 0.005 * math.sin(_t * 0.31);
    canvas.drawRect(Offset.zero & size, Paint()..color = theme.primary.withValues(alpha: flicker.clamp(0.0, 0.028)));

    if (power < 1) {
      final lineW = w * Curves.easeOutCubic.transform(power);
      final alpha = (1 - power).clamp(0.0, 1.0);
      canvas.drawRect(
        Rect.fromLTWH((w - lineW) / 2, h / 2 - 1.5 * u, lineW, 3 * u),
        Paint()..color = theme.accent.withValues(alpha: 0.85 * alpha),
      );
      canvas.drawRect(
        Rect.fromLTWH((w - lineW) / 2, h / 2 - 8 * u, lineW, 16 * u),
        Paint()
          ..color = theme.primary.withValues(alpha: 0.18 * alpha)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 8 * u),
      );
      // 开机瞬间的白闪
      if (power < 0.28) {
        canvas.drawRect(
          Rect.fromLTWH((w - lineW) / 2, h / 2 - 2.5 * u, lineW, 5 * u),
          Paint()..color = Colors.white.withValues(alpha: 0.6 * (1 - power / 0.28)),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _IntroPainter oldDelegate) {
    return true;
  }
}

import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

/// 开机动画主题
class CdIntroTheme {
  final String id;
  final String nameEn;
  final String nameZh;
  final Color bg;
  final Color primary;
  final Color accent;
  final Color dim;

  const CdIntroTheme({
    required this.id,
    required this.nameEn,
    required this.nameZh,
    required this.bg,
    required this.primary,
    required this.accent,
    required this.dim,
  });

  static const List<CdIntroTheme> all = <CdIntroTheme>[
    CdIntroTheme(
      id: 'matrix',
      nameEn: 'MATRIX',
      nameZh: '骇客帝国',
      bg: Color(0xFF000603),
      primary: Color(0xFF00FF66),
      accent: Color(0xFFC8FFD8),
      dim: Color(0xFF0C7A37),
    ),
    CdIntroTheme(
      id: 'amber',
      nameEn: 'AMBER CRT',
      nameZh: '复古琥珀',
      bg: Color(0xFF0A0600),
      primary: Color(0xFFFFB000),
      accent: Color(0xFFFFE2A8),
      dim: Color(0xFF6B4500),
    ),
    CdIntroTheme(
      id: 'cyber',
      nameEn: 'CYBER NEON',
      nameZh: '赛博霓虹',
      bg: Color(0xFF06010F),
      primary: Color(0xFF00F0FF),
      accent: Color(0xFFFF2BD6),
      dim: Color(0xFF4B2C8A),
    ),
    CdIntroTheme(
      id: 'ice',
      nameEn: 'GLACIER ICE',
      nameZh: '极地寒冰',
      bg: Color(0xFF01060D),
      primary: Color(0xFF8BE0FF),
      accent: Color(0xFFF2FBFF),
      dim: Color(0xFF1D567A),
    ),
    CdIntroTheme(
      id: 'crimson',
      nameEn: 'CRIMSON ALERT',
      nameZh: '赤红警戒',
      bg: Color(0xFF0C0000),
      primary: Color(0xFFFF3B4A),
      accent: Color(0xFFFFD0D4),
      dim: Color(0xFF6E141E),
    ),
    CdIntroTheme(
      id: 'vapor',
      nameEn: 'VAPORWAVE',
      nameZh: '蒸汽波',
      bg: Color(0xFF12041A),
      primary: Color(0xFFFF71CE),
      accent: Color(0xFF01CDFE),
      dim: Color(0xFF6A3A8A),
    ),
    CdIntroTheme(
      id: 'mono',
      nameEn: 'MONOCHROME',
      nameZh: '极简白噪',
      bg: Color(0xFF070707),
      primary: Color(0xFFF2F2F2),
      accent: Color(0xFFFFFFFF),
      dim: Color(0xFF5C5C5C),
    ),
  ];
}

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

class _CdIntroGateState extends State<CdIntroGate> {
  late bool _showIntro;

  @override
  void initState() {
    super.initState();
    _showIntro = widget.enabled ?? defaultShowDesktopIntro();
  }

  @override
  void didUpdateWidget(covariant CdIntroGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled != null && widget.enabled != oldWidget.enabled) {
      _showIntro = widget.enabled!;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_showIntro) return widget.child;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        Positioned.fill(
          child: CdTerminalIntro(
            totalDuration: widget.totalDuration,
            persistTheme: widget.persistTheme,
            onDone: () {
              if (!mounted) return;
              setState(() => _showIntro = false);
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
  });

  final VoidCallback onDone;
  final Duration totalDuration;
  final bool persistTheme;
  final int? initialThemeIndex;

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
        }
      }).catchError((_) {});
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusNode.requestFocus();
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
  final TextPainter painter;
  final double x;
  final double speed;
  final double phase;
  final double height;
  const _RainColumn(this.painter, this.x, this.speed, this.phase, this.height);
}

class _RainLayer {
  final List<_RainColumn> columns;
  const _RainLayer(this.columns);
}

class _IntroAssets {
  final _BannerArt banner;
  final _RainLayer? rain;
  const _IntroAssets(this.banner, this.rain);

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
    // Banner：字号随窗口缩放，固定基线设计 1280x720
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
          Shadow(color: shadowColor.withValues(alpha: 0.55), blurRadius: fontSize * 0.45),
          Shadow(color: shadowColor.withValues(alpha: 0.22), blurRadius: fontSize * 1.1),
        ],
      );
      final dimStyle = monoStyle(
        fontSize: fontSize,
        color: theme.primary.withValues(alpha: 0.14),
        height: 1.0,
      );
      final bright = _layout(text, brightStyle);
      final dim = _layout(text, dimStyle);
      rows.add(_BannerRowArt(bright, dim, bright.width, text.length));
    }
    final banner = _BannerArt(fontSize, lineH, rows);

    // 背景代码雨：预排好整列字符串，绘制时只做垂直滚动，避免每帧 layout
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
        final alpha = 0.10 + rnd.nextDouble() * 0.12;
        final style = monoStyle(
          fontSize: fontSizeRain,
          color: theme.primary.withValues(alpha: alpha),
          height: 1.12,
        );
        final tp = _layout(sb.toString(), style);
        final colH = math.max(tp.height, lineH * lines);
        final x = ((c + 0.35) / cols) * width;
        final speed = 22 + rnd.nextDouble() * 48;
        final phase = rnd.nextDouble() * colH;
        columns.add(_RainColumn(tp, x, speed, phase, colH));
      }
      rain = _RainLayer(columns);
    } catch (_) {
      rain = null;
    }
    return _IntroAssets(banner, rain);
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

  static const List<String> _bootLines = <String>[
    '[  OK  ] X25519 密钥交换 · AES-256-GCM 引擎就绪',
    '[  OK  ] 多线程加解密工作池 · 并行加速已加载',
    '[  OK  ] 64 包大窗口滑动 ARQ · 防超时重传守护',
    '[  OK  ] 局域网直连 / 公网中继 · 双通道在线',
    '[  OK  ] 端到端会话隔离 · 安全码校验通过',
  ];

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

    // CRT 开机：从中间一条亮线展开
    final power = (_t / (totalMs * 0.105)).clamp(0.0, 1.0);
    final powerEased = Curves.easeOutCubic.transform(power);
    final scaleY = 0.015 + 0.985 * powerEased;

    canvas.save();
    canvas.translate(0, h / 2);
    canvas.scale(1, scaleY);
    canvas.translate(0, -h / 2);

    _paintRain(canvas, size);
    _paintCenterGlow(canvas, size);
    _paintFrame(canvas, w, h, X, Y);
    _paintBanner(canvas, X, Y);
    _paintTagline(canvas, X, Y);
    _paintDivider(canvas, X, Y);
    _paintBootLog(canvas, X, Y);
    _paintProgress(canvas, X, Y);
    _paintStatus(canvas, X, Y);
    _paintBottomBar(canvas, X, Y);

    canvas.restore();

    _paintCrtOverlays(canvas, size, power);

    if (themeFlash > 0.01) {
      canvas.drawRect(bounds, Paint()..color = theme.primary.withValues(alpha: 0.10 * themeFlash));
      // 主题切换瞬间的横向切片抖动
      final rnd = math.Random((themeFlash * 1000).round());
      for (var i = 0; i < 3; i++) {
        final y = rnd.nextDouble() * h;
        final hh = (2 + rnd.nextDouble() * 10) * u;
        canvas.drawRect(
          Rect.fromLTWH(0, y, w, hh),
          Paint()..color = theme.accent.withValues(alpha: 0.08 * themeFlash),
        );
      }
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

  double _glitchAmount() {
    // 在关键节点短暂触发横向撕裂
    final marks = <double>[0.14, 0.36, 0.62, 0.80];
    for (final m in marks) {
      final d = (_t / totalMs - m).abs();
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
      col.painter.paint(canvas, Offset(col.x, y));
      col.painter.paint(canvas, Offset(col.x, y + col.height));
    }
    canvas.restore();
  }

  void _paintCenterGlow(Canvas canvas, Size size) {
    final rect = Rect.fromCenter(center: Offset(size.width / 2, size.height * 0.42), width: size.width * 0.95, height: size.height * 1.05);
    final paint = Paint()
      ..shader = RadialGradient(
        colors: <Color>[
          theme.bg.withValues(alpha: 0.0),
          theme.bg.withValues(alpha: 0.55),
          theme.bg.withValues(alpha: 0.85),
        ],
        stops: const <double>[0.0, 0.62, 1.0],
      ).createShader(rect);
    canvas.drawRect(Offset.zero & size, paint);
  }

  // ---- top & bottom chrome ----

  void _paintFrame(Canvas canvas, double w, double h, double Function(double) X, double Function(double) Y) {
    final topStyle = _style(fontSize: 12.5 * u, color: theme.primary.withValues(alpha: 0.82), weight: FontWeight.w600, letterSpacing: 1.0 * u);
    _draw(canvas, 'CRYPTDROP // SECURE TERMINAL', X(48), Y(16), topStyle);
    final rightText = 'v1.1.4 · DESKTOP · E2EE';
    final rightStyle = _style(fontSize: 12.5 * u, color: theme.dim.withValues(alpha: 0.95), letterSpacing: 0.8 * u);
    final rtp = _layout(rightText, rightStyle);
    rtp.paint(canvas, Offset(X(1280 - 48) - rtp.width, Y(16)));
    rtp.dispose();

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
    final bottomLine = Paint()..color = theme.primary.withValues(alpha: 0.28);
    canvas.drawRect(Rect.fromLTWH(X(48), Y(674), 1184 * u, 1.0 * u), bottomLine);
  }

  // ---- ASCII banner ----

  void _paintBanner(Canvas canvas, double Function(double) X, double Function(double) Y) {
    final art = assets.banner;
    final sweep = ((_t - totalMs * 0.09) / (totalMs * 0.27)).clamp(0.0, 1.0);
    final sweeping = sweep > 0 && sweep < 1;
    final glitch = _glitchAmount();
    final centerX = X(640);
    final top = Y(52);
    final bucket = (_t / 45).floor();
    final scrambleStyle = _style(
      fontSize: art.fontSize,
      color: theme.accent,
      weight: FontWeight.w700,
      height: 1.0,
      shadows: <Shadow>[Shadow(color: theme.accent.withValues(alpha: 0.75), blurRadius: art.fontSize * 0.5)],
    );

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

      // 暗色底稿（未解密时也保留字符画轮廓）
      row.dim.paint(canvas, Offset(left, rowTop));

      if (sweep <= 0) continue;
      if (!sweeping) {
        row.bright.paint(canvas, Offset(left, rowTop));
        continue;
      }

      final cutCols = sweep * (row.cols + 16) - i * 0.55;
      if (cutCols <= 0) continue;
      final cutFraction = (cutCols / row.cols).clamp(0.0, 1.0);
      final revealWidth = row.width * cutFraction;
      if (revealWidth > 0) {
        canvas.save();
        canvas.clipRect(Rect.fromLTWH(left, rowTop - art.fontSize * 0.2, revealWidth, art.lineH + art.fontSize * 0.4));
        row.bright.paint(canvas, Offset(left, rowTop));
        canvas.restore();
      }
      if (cutFraction < 1) {
        // 解密扫描带：亮色随机噪声，向右推进
        final band = row.width * 0.11;
        canvas.save();
        canvas.clipRect(Rect.fromLTWH(left + revealWidth, rowTop - art.fontSize * 0.2, band, art.lineH + art.fontSize * 0.4));
        row.bright.paint(canvas, Offset(left, rowTop));
        final startCol = cutCols.floor();
        final endCol = math.min(row.cols, startCol + 7);
        final buf = StringBuffer();
        for (var c = math.max(0, startCol); c < endCol; c++) {
          final hash = (i * 73856093) ^ (c * 19349663) ^ (bucket * 83492791);
          buf.write(_scrambleChars[hash.abs() % _scrambleChars.length]);
        }
        if (buf.isNotEmpty) {
          _draw(canvas, buf.toString(), left + revealWidth, rowTop, scrambleStyle);
        }
        canvas.restore();
      }
    }
  }

  // ---- tagline ----

  void _paintTagline(Canvas canvas, double Function(double) X, double Function(double) Y) {
    const text = '端到端加密  ·  点对点极速传输   //   E2E ENCRYPTED P2P FILE TRANSFER';
    final start = totalMs * 0.235;
    final dur = totalMs * 0.16;
    if (_t < start) return;
    final p = ((_t - start) / dur).clamp(0.0, 1.0);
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
    final centerX = X(640);
    tp.paint(canvas, Offset(centerX - tp.width / 2, Y(424)));
    var endX = centerX + tp.width / 2;
    tp.dispose();
    if (p < 1 && ((_t / 400).floor().isEven)) {
      _draw(canvas, '▌', endX + 3 * u, Y(424), style.copyWith(color: theme.accent));
    }
  }

  void _paintDivider(Canvas canvas, double Function(double) X, double Function(double) Y) {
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

  void _paintBootLog(Canvas canvas, double Function(double) X, double Function(double) Y) {
    final logStart = totalMs * 0.32;
    final lineStep = totalMs * 0.052;
    final lineDur = totalMs * 0.10;
    if (_t < logStart) return;
    final left = X(640) - 292 * u;
    final prefixStyle = _style(
      fontSize: 14.0 * u,
      color: theme.accent,
      weight: FontWeight.w700,
      shadows: <Shadow>[Shadow(color: theme.accent.withValues(alpha: 0.45), blurRadius: 6 * u)],
    );
    final bodyStyle = _style(fontSize: 14.0 * u, color: theme.primary.withValues(alpha: 0.84));
    final cursorStyle = _style(fontSize: 14.0 * u, color: theme.accent, weight: FontWeight.w700);
    const prefixLen = 8;
    for (var i = 0; i < _bootLines.length; i++) {
      final lineStart = logStart + i * lineStep;
      if (_t < lineStart) break;
      final line = _bootLines[i];
      final p = ((_t - lineStart) / lineDur).clamp(0.0, 1.0);
      final reveal = (line.length * p).floor().clamp(0, line.length);
      final y = Y(470) + i * 22.5 * u;
      var x = left;
      if (reveal > 0) {
        final prefixShown = line.substring(0, math.min(prefixLen, reveal));
        final ptp = _layout(prefixShown, prefixStyle);
        ptp.paint(canvas, Offset(x, y));
        x += ptp.width;
        ptp.dispose();
        if (reveal > prefixLen) {
          final restShown = line.substring(prefixLen, reveal);
          final btp = _layout(restShown, bodyStyle);
          btp.paint(canvas, Offset(x, y));
          x += btp.width;
          btp.dispose();
        }
      }
      final typing = p < 1;
      if (typing && ((_t / 260).floor().isEven)) {
        _draw(canvas, '█', x + 2 * u, y, cursorStyle);
      }
    }
  }

  // ---- progress bar ----

  void _paintProgress(Canvas canvas, double Function(double) X, double Function(double) Y) {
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
      shadows: <Shadow>[Shadow(color: theme.accent.withValues(alpha: 0.6), blurRadius: 7 * u)],
    );
    final styleEmpty = _style(fontSize: 16.5 * u, color: theme.primary.withValues(alpha: 0.22));
    var x = left;
    void piece(String s, TextStyle st) {
      if (s.isEmpty) return;
      final tp = _layout(s, st);
      tp.paint(canvas, Offset(x, y));
      x += tp.width;
      tp.dispose();
    }

    piece('[', styleBase);
    piece('█' * filled, styleFill);
    piece('░' * (cells - filled), styleEmpty);
    piece(']', styleBase);
    final pct = (eased * 100).round().toString().padLeft(3, ' ');
    piece('  $pct%', styleBase.copyWith(color: p >= 1 ? theme.accent : theme.primary.withValues(alpha: 0.88)));
    if (p < 1 && ((_t / 300).floor().isEven)) {
      _draw(canvas, '▌', x + 4 * u, y, styleFill);
    }
  }

  // ---- ready status ----

  void _paintStatus(Canvas canvas, double Function(double) X, double Function(double) Y) {
    final readyAt = totalMs * 0.81;
    final left = X(640) - 292 * u;
    final y = Y(620);
    if (_t < readyAt) {
      final progStart = totalMs * 0.56;
      if (_t < progStart) return;
      final dots = '.${'.' * (((_t / 240).floor()) % 3)}';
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
    final jitter = since < 160 ? ((since / 16).floor() % 2 == 0 ? 3.0 * u : -2.0 * u) : 0.0;
    final style = _style(
      fontSize: 16.0 * u,
      color: theme.accent,
      weight: FontWeight.w700,
      letterSpacing: 1.2 * u,
      shadows: <Shadow>[Shadow(color: theme.accent.withValues(alpha: 0.6), blurRadius: 8 * u)],
    );
    final text = '>> ACCESS GRANTED';
    _draw(canvas, text, left + jitter, y, style);
    final wtp = _layout(text, style);
    final tailX = left + wtp.width + 6 * u;
    wtp.dispose();
    final tailStyle = _style(fontSize: 13.5 * u, color: theme.primary.withValues(alpha: 0.75));
    final tailTp = _layout('· 正在进入 CryptDrop', tailStyle);
    tailTp.paint(canvas, Offset(tailX, y + 1.5 * u));
    final tailEnd = tailX + tailTp.width;
    tailTp.dispose();
    if ((_t / 300).floor().isEven) {
      _draw(canvas, '█', tailEnd + 4 * u, y + 1.5 * u, style.copyWith(fontSize: 13.5 * u));
    }
  }

  // ---- bottom hints / theme name ----

  void _paintBottomBar(Canvas canvas, double Function(double) X, double Function(double) Y) {
    final hintStyle = _style(fontSize: 12.0 * u, color: theme.primary.withValues(alpha: 0.52));
    _draw(
      canvas,
      '[T / ← →] 切换主题   [1-7] 直选主题   [R] 随机主题   [ENTER] 跳过',
      X(48),
      Y(687),
      hintStyle,
    );
    final current = CdIntroTheme.all[themeIndex];
    final themeText = 'THEME ${(themeIndex + 1).toString().padLeft(2, '0')}/${CdIntroTheme.all.length} · ${current.nameEn} · ${current.nameZh}';
    final themeStyle = _style(
      fontSize: 12.5 * u,
      color: themeFlash > 0.05 ? current.accent : current.primary.withValues(alpha: 0.92),
      weight: FontWeight.w700,
      letterSpacing: 0.8 * u,
      shadows: <Shadow>[Shadow(color: current.primary.withValues(alpha: 0.45), blurRadius: 6 * u)],
    );
    final tp = _layout(themeText, themeStyle);
    tp.paint(canvas, Offset(X(1280 - 48) - tp.width, Y(687)));
    tp.dispose();
  }

  // ---- CRT overlays ----

  void _paintCrtOverlays(Canvas canvas, Size size, double power) {
    final w = size.width;
    final h = size.height;

    // 扫描线
    final scan = Paint()..color = Colors.black.withValues(alpha: 0.10);
    final step = math.max(2.0, 3.0 * u);
    for (var y = 0.0; y < h; y += step) {
      canvas.drawRect(Rect.fromLTWH(0, y, w, 1), scan);
    }
    // 移动扫描亮带
    final bandY = ((_t / (totalMs * 1.0)) * 1.4 - 0.2) * h;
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
          Colors.black.withValues(alpha: 0.30),
          Colors.black.withValues(alpha: 0.62),
        ],
        stops: const <double>[0.55, 0.85, 1.0],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, vignette);
    // 轻微闪烁
    final flicker = 0.012 + 0.012 * math.sin(_t * 0.045) + 0.006 * math.sin(_t * 0.31);
    canvas.drawRect(Offset.zero & size, Paint()..color = theme.primary.withValues(alpha: flicker.clamp(0.0, 0.03)));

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
    }
  }

  @override
  bool shouldRepaint(covariant _IntroPainter oldDelegate) {
    return true;
  }
}

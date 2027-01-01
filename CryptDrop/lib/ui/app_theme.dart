import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 当前发行版本号（动画、设置页、关于信息统一引用这里）。
const String kCdVersion = '1.1.7';

// ---------------------------------------------------------------------------
// 配色：纯颜色维度，与界面风格完全解耦，可任意搭配。
// ---------------------------------------------------------------------------

/// 配色板：只管颜色，不含任何外形语言。
class CdPalette {
  final String id;
  final String nameEn;
  final String nameZh;
  final Color bg;
  final Color primary;
  final Color accent;
  final Color dim;

  const CdPalette({
    required this.id,
    required this.nameEn,
    required this.nameZh,
    required this.bg,
    required this.primary,
    required this.accent,
    required this.dim,
  });

  static const List<CdPalette> all = <CdPalette>[
    CdPalette(
      id: 'matrix',
      nameEn: 'MATRIX',
      nameZh: '骇客绿',
      bg: Color(0xFF000603),
      primary: Color(0xFF00FF66),
      accent: Color(0xFFC8FFD8),
      dim: Color(0xFF0C7A37),
    ),
    CdPalette(
      id: 'amber',
      nameEn: 'AMBER',
      nameZh: '琥珀橙',
      bg: Color(0xFF0A0600),
      primary: Color(0xFFFFB000),
      accent: Color(0xFFFFE2A8),
      dim: Color(0xFF6B4500),
    ),
    CdPalette(
      id: 'cyber',
      nameEn: 'NEON',
      nameZh: '霓虹青',
      bg: Color(0xFF06010F),
      primary: Color(0xFF00F0FF),
      accent: Color(0xFFFF2BD6),
      dim: Color(0xFF4B2C8A),
    ),
    CdPalette(
      id: 'ice',
      nameEn: 'ICE',
      nameZh: '寒冰蓝',
      bg: Color(0xFF01060D),
      primary: Color(0xFF8BE0FF),
      accent: Color(0xFFF2FBFF),
      dim: Color(0xFF1D567A),
    ),
    CdPalette(
      id: 'crimson',
      nameEn: 'CRIMSON',
      nameZh: '警戒红',
      bg: Color(0xFF0C0000),
      primary: Color(0xFFFF3B4A),
      accent: Color(0xFFFFD0D4),
      dim: Color(0xFF6E141E),
    ),
    CdPalette(
      id: 'vapor',
      nameEn: 'VAPOR',
      nameZh: '蒸汽粉',
      bg: Color(0xFF12041A),
      primary: Color(0xFFFF71CE),
      accent: Color(0xFF01CDFE),
      dim: Color(0xFF6A3A8A),
    ),
    CdPalette(
      id: 'mono',
      nameEn: 'MOON',
      nameZh: '月灰白',
      bg: Color(0xFF070707),
      primary: Color(0xFFF2F2F2),
      accent: Color(0xFFFFFFFF),
      dim: Color(0xFF5C5C5C),
    ),
    CdPalette(
      id: 'abyss',
      nameEn: 'ABYSS',
      nameZh: '深海蓝',
      bg: Color(0xFF00101F),
      primary: Color(0xFF3FA9FF),
      accent: Color(0xFFBFE3FF),
      dim: Color(0xFF0B3B63),
    ),
    CdPalette(
      id: 'sunset',
      nameEn: 'SUNSET',
      nameZh: '落日橙',
      bg: Color(0xFF0D0306),
      primary: Color(0xFFFF7A45),
      accent: Color(0xFFFFC86B),
      dim: Color(0xFF7A2E1A),
    ),
    CdPalette(
      id: 'royal',
      nameEn: 'ROYAL',
      nameZh: '紫金',
      bg: Color(0xFF070418),
      primary: Color(0xFFB18CFF),
      accent: Color(0xFFFFD98A),
      dim: Color(0xFF3A2C7A),
    ),
    CdPalette(
      id: 'acid',
      nameEn: 'ACID',
      nameZh: '酸性绿',
      bg: Color(0xFF050A03),
      primary: Color(0xFFC6FF4D),
      accent: Color(0xFFEAFF9E),
      dim: Color(0xFF4D5A12),
    ),
  ];

  static CdPalette byId(String? id) {
    if (id == null) return all.first;
    for (final p in all) {
      if (p.id == id) return p;
    }
    return all.first;
  }
}

// ---------------------------------------------------------------------------
// 界面风格：外形语言维度（背景绘制 / 圆角体系 / 图标笔触 / 徽记），只管形状不管颜色。
// ---------------------------------------------------------------------------

class CdUiStyle {
  final String id;
  final String nameEn;
  final String nameZh;

  /// 卡片 / 控件圆角语言。
  final double cardRadius;
  final double controlRadius;

  /// 是否使用硬朗方框语言（徽记外框/角标装饰）。
  final bool sharpFrame;

  const CdUiStyle({
    required this.id,
    required this.nameEn,
    required this.nameZh,
    required this.cardRadius,
    required this.controlRadius,
    required this.sharpFrame,
  });

  static const List<CdUiStyle> all = <CdUiStyle>[
    CdUiStyle(id: 'matrix', nameEn: 'TERMINAL', nameZh: '终端矩阵', cardRadius: 4, controlRadius: 3, sharpFrame: true),
    CdUiStyle(id: 'amber', nameEn: 'CRT', nameZh: '荧光屏', cardRadius: 18, controlRadius: 15, sharpFrame: false),
    CdUiStyle(id: 'cyber', nameEn: 'NEON', nameZh: '霓虹边框', cardRadius: 5, controlRadius: 3, sharpFrame: true),
    CdUiStyle(id: 'ice', nameEn: 'FROST', nameZh: '冰晶面板', cardRadius: 12, controlRadius: 11, sharpFrame: false),
    CdUiStyle(id: 'crimson', nameEn: 'ALERT', nameZh: '警戒面板', cardRadius: 6, controlRadius: 5, sharpFrame: true),
    CdUiStyle(id: 'vapor', nameEn: 'GRID', nameZh: '落日网格', cardRadius: 24, controlRadius: 20, sharpFrame: false),
    CdUiStyle(id: 'mono', nameEn: 'SKETCH', nameZh: '极简线稿', cardRadius: 2, controlRadius: 2, sharpFrame: true),
  ];

  static CdUiStyle byId(String? id) {
    if (id == null) return all.first;
    for (final s in all) {
      if (s.id == id) return s;
    }
    return all.first;
  }
}

// ---------------------------------------------------------------------------
// 组合外观：界面风格 × 配色。外形分支读 [id]（= 风格 id），颜色读配色。
// ---------------------------------------------------------------------------

class CdLook {
  final CdUiStyle style;
  final CdPalette palette;

  const CdLook(this.style, this.palette);

  static final CdLook fallback = CdLook(CdUiStyle.all.first, CdPalette.all.first);

  /// 外形分支（背景绘制 / 图标画法 / 装饰）全部按风格 id 走。
  String get id => style.id;

  /// 展示名跟配色走（开机动画 HUD、欢迎页等）。
  String get nameEn => palette.nameEn;
  String get nameZh => palette.nameZh;

  Color get bg => palette.bg;
  Color get primary => palette.primary;
  Color get accent => palette.accent;
  Color get dim => palette.dim;

  double get cardRadius => style.cardRadius;
  double get controlRadius => style.controlRadius;
  bool get sharpFrame => style.sharpFrame;

  /// 主色较亮时前景用深色文字，避免发白看不清。
  Color get onPrimary => primary.computeLuminance() > 0.42 ? const Color(0xFF050706) : Colors.white;

  Color get onAccent => accent.computeLuminance() > 0.42 ? const Color(0xFF050706) : Colors.white;

  /// 应用界面用的抬高底色（比纯背景略亮一点，带一点主题色）。
  Color get surface => Color.lerp(bg, primary, 0.065)!;

  Color get surfaceHigh => Color.lerp(bg, primary, 0.125)!;

  Color get onSurface => Color.lerp(const Color(0xFFF3F7F5), primary, 0.06)!;

  /// 成功的语义色固定为翠绿，避免红色配色下“成功”也变红。
  Color get success => const Color(0xFF3DDC97);

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is CdLook && other.style.id == style.id && other.palette.id == palette.id);

  @override
  int get hashCode => Object.hash(style.id, palette.id);
}

/// 兼容旧调用：是否硬朗方框语言。
bool cdSharpFrame(CdLook t) => t.sharpFrame;

/// 把当前 [CdLook] 挂到 ThemeData 上，供图标/面板组件随手取用。
class CdThemeExt extends ThemeExtension<CdThemeExt> {
  const CdThemeExt(this.theme);

  final CdLook theme;

  @override
  CdThemeExt copyWith({CdLook? theme}) => CdThemeExt(theme ?? this.theme);

  @override
  CdThemeExt lerp(ThemeExtension<CdThemeExt>? other, double t) => other is CdThemeExt ? other : this;
}

/// 取当前应用外观（优先 ThemeExtension，其次全局单例）。
CdLook cdThemeOf(BuildContext context) {
  return Theme.of(context).extension<CdThemeExt>()?.theme ?? CdThemeStore.instance.value;
}

/// 全局字体回退：西文用 Segoe UI，中文回退到各平台黑体。
const List<String> cdFontFallback = <String>['Microsoft YaHei', 'PingFang SC', 'Noto Sans CJK SC', 'sans-serif'];

/// 依据外观生成整个应用的 ThemeData（统一深色、玻璃拟态 + 霓虹强调色）。
ThemeData cdBuildTheme(CdLook t) {
  final scheme = ColorScheme.fromSeed(seedColor: t.primary, brightness: Brightness.dark).copyWith(
    primary: t.primary,
    onPrimary: t.onPrimary,
    secondary: t.accent,
    onSecondary: t.onAccent,
    surface: t.surface,
    onSurface: t.onSurface,
    onSurfaceVariant: t.onSurface.withValues(alpha: 0.68),
    surfaceContainerLow: Color.lerp(t.bg, t.primary, 0.04)!,
    surfaceContainer: t.surface,
    surfaceContainerHigh: Color.lerp(t.bg, t.primary, 0.10)!,
    surfaceContainerHighest: t.surfaceHigh,
    primaryContainer: Color.lerp(t.bg, t.primary, 0.22)!,
    onPrimaryContainer: t.onSurface,
    secondaryContainer: Color.lerp(t.bg, t.accent, 0.20)!,
    onSecondaryContainer: t.onSurface,
    outline: t.primary.withValues(alpha: 0.42),
    outlineVariant: t.primary.withValues(alpha: 0.18),
    error: const Color(0xFFFF5C6C),
    onError: Colors.white,
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    fontFamily: 'Segoe UI',
    fontFamilyFallback: cdFontFallback,
    scaffoldBackgroundColor: t.bg,
    splashFactory: InkSparkle.splashFactory,
    visualDensity: VisualDensity.standard,
    extensions: <ThemeExtension<dynamic>>[CdThemeExt(t)],
  );

  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: t.onSurface, displayColor: t.onSurface),
    iconTheme: IconThemeData(color: t.onSurface.withValues(alpha: 0.85)),
    dividerTheme: DividerThemeData(color: t.primary.withValues(alpha: 0.14), thickness: 1, space: 24),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: t.primary, linearTrackColor: t.primary.withValues(alpha: 0.14), circularTrackColor: t.primary.withValues(alpha: 0.14)),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: t.surfaceHigh,
      contentTextStyle: TextStyle(color: t.onSurface, fontSize: 13.5, fontFamily: 'Segoe UI'),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: t.primary.withValues(alpha: 0.28))),
      elevation: 8,
      insetPadding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: t.primary,
        foregroundColor: t.onPrimary,
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, fontFamily: 'Segoe UI', fontFamilyFallback: cdFontFallback),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: t.onSurface,
        side: BorderSide(color: t.primary.withValues(alpha: 0.42)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14, fontFamily: 'Segoe UI', fontFamilyFallback: cdFontFallback),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: t.primary,
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5, fontFamily: 'Segoe UI', fontFamilyFallback: cdFontFallback),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: t.primary, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: t.bg.withValues(alpha: 0.55),
      isDense: true,
      labelStyle: TextStyle(color: t.onSurface.withValues(alpha: 0.66), fontSize: 13.5),
      floatingLabelStyle: TextStyle(color: t.primary, fontSize: 13),
      hintStyle: TextStyle(color: t.onSurface.withValues(alpha: 0.34), fontSize: 13.5),
      helperStyle: TextStyle(color: t.onSurface.withValues(alpha: 0.50), fontSize: 11.5),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      prefixIconColor: t.primary.withValues(alpha: 0.82),
      suffixIconColor: t.primary.withValues(alpha: 0.82),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: t.primary.withValues(alpha: 0.22))),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: t.primary.withValues(alpha: 0.22))),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: t.primary.withValues(alpha: 0.85), width: 1.5)),
      errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: scheme.error.withValues(alpha: 0.8))),
      focusedErrorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: scheme.error, width: 1.5)),
    ),
  );
}

/// 全局外观状态：开机动画、设置页、MaterialApp 都读写同一个存储。
/// 持久化键：`uiStyle`（界面风格）+ `palette`（配色）；旧键 `introTheme` 启动时迁移。
class CdThemeStore extends ValueNotifier<CdLook> {
  CdThemeStore._() : super(CdLook.fallback);

  static final CdThemeStore instance = CdThemeStore._();

  CdUiStyle get style => value.style;
  CdPalette get palette => value.palette;

  /// 启动恢复：优先新键；两个新键都缺时从旧键 `introTheme` 迁移（风格与配色同值）。
  void restore({String? uiStyle, String? palette, String? legacy}) {
    if (uiStyle != null && uiStyle.isNotEmpty) {
      final s = CdUiStyle.byId(uiStyle);
      if (value.style.id != s.id) value = CdLook(s, value.palette);
    }
    if (palette != null && palette.isNotEmpty) {
      final p = CdPalette.byId(palette);
      if (value.palette.id != p.id) value = CdLook(value.style, p);
    }
    if ((uiStyle == null || uiStyle.isEmpty) && (palette == null || palette.isEmpty) && legacy != null && legacy.isNotEmpty) {
      value = CdLook(CdUiStyle.byId(legacy), CdPalette.byId(legacy));
    }
  }

  /// 兼容旧调用：按旧键值一次性迁移风格与配色。
  void applyId(String? id) => restore(legacy: id);

  void _setStyle(CdUiStyle s) {
    if (value.style.id == s.id) return;
    value = CdLook(s, value.palette);
  }

  void _setPalette(CdPalette p) {
    if (value.palette.id == p.id) return;
    value = CdLook(value.style, p);
  }

  /// 开机动画随机/载入配色时静默同步给主界面（不写盘，保持下次开机随机惊喜）。
  void syncFromIntro(CdPalette p) => _setPalette(p);

  /// 用户在界面里主动选择：立即生效并持久化。
  void select(CdPalette p) {
    _setPalette(p);
    _persist();
  }

  void selectStyle(CdUiStyle s) {
    _setStyle(s);
    _persist();
  }

  void _persist() {
    final styleId = value.style.id;
    final paletteId = value.palette.id;
    SharedPreferences.getInstance().then((p) {
      p.setString('uiStyle', styleId);
      p.setString('palette', paletteId);
    }).catchError((Object _) {});
  }
}

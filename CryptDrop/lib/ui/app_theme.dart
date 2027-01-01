import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 当前发行版本号（动画、设置页、关于信息统一引用这里）。
const String kCdVersion = '1.1.5';

/// 全局主题定义：开机动画与主界面共用同一套配色。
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

  static CdIntroTheme byId(String? id) {
    if (id == null) return all.first;
    for (final t in all) {
      if (t.id == id) return t;
    }
    return all.first;
  }

  /// 主色较亮时前景用深色文字，避免发白看不清。
  Color get onPrimary => primary.computeLuminance() > 0.42 ? const Color(0xFF050706) : Colors.white;

  Color get onAccent => accent.computeLuminance() > 0.42 ? const Color(0xFF050706) : Colors.white;

  /// 应用界面用的抬高底色（比纯背景略亮一点，带一点主题色）。
  Color get surface => Color.lerp(bg, primary, 0.065)!;

  Color get surfaceHigh => Color.lerp(bg, primary, 0.125)!;

  Color get onSurface => Color.lerp(const Color(0xFFF3F7F5), primary, 0.06)!;

  /// 成功的语义色固定为翠绿，避免红色主题下“成功”也变红。
  Color get success => const Color(0xFF3DDC97);

  /// 主题化外形：不同主题的卡片/控件使用不同的圆角语言，而不只是换色。
  /// 矩阵/赛博/赤红/极简偏硬朗方形，琥珀/蒸汽波偏圆润，寒冰居中。
  double get cardRadius => switch (id) {
        'matrix' => 4,
        'amber' => 18,
        'cyber' => 5,
        'ice' => 12,
        'crimson' => 6,
        'vapor' => 24,
        'mono' => 2,
        _ => 14,
      };

  double get controlRadius => switch (id) {
        'matrix' => 3,
        'amber' => 15,
        'cyber' => 3,
        'ice' => 11,
        'crimson' => 5,
        'vapor' => 20,
        'mono' => 2,
        _ => 12,
      };
}

/// 是否使用硬朗方框语言（徽记外框/角标装饰）。
bool cdSharpFrame(CdIntroTheme t) => t.id == 'matrix' || t.id == 'cyber' || t.id == 'crimson' || t.id == 'mono';

/// 把当前 [CdIntroTheme] 挂到 ThemeData 上，供图标/面板组件随手取用。
class CdThemeExt extends ThemeExtension<CdThemeExt> {
  const CdThemeExt(this.theme);

  final CdIntroTheme theme;

  @override
  CdThemeExt copyWith({CdIntroTheme? theme}) => CdThemeExt(theme ?? this.theme);

  @override
  CdThemeExt lerp(ThemeExtension<CdThemeExt>? other, double t) => other is CdThemeExt ? other : this;
}

/// 取当前应用主题（优先 ThemeExtension，其次全局单例）。
CdIntroTheme cdThemeOf(BuildContext context) {
  return Theme.of(context).extension<CdThemeExt>()?.theme ?? CdThemeStore.instance.value;
}

/// 全局字体回退：西文用 Segoe UI，中文回退到各平台黑体。
const List<String> cdFontFallback = <String>['Microsoft YaHei', 'PingFang SC', 'Noto Sans CJK SC', 'sans-serif'];

/// 依据主题生成整个应用的 ThemeData（统一深色、玻璃拟态 + 霓虹强调色）。
ThemeData cdBuildTheme(CdIntroTheme t) {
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

/// 全局主题状态：开机动画、设置页、MaterialApp 都读写同一个存储（SharedPreferences: introTheme）。
class CdThemeStore extends ValueNotifier<CdIntroTheme> {
  CdThemeStore._() : super(CdIntroTheme.all.first);

  static final CdThemeStore instance = CdThemeStore._();

  /// 从持久化恢复（null / 未知 id 保持不变）。
  void applyId(String? id) {
    if (id == null || id.isEmpty) return;
    final t = CdIntroTheme.all.where((e) => e.id == id);
    if (t.isEmpty) return;
    if (value.id != t.first.id) value = t.first;
  }

  /// 开机动画随机/载入主题时静默同步给主界面（不写盘，保持下次开机随机惊喜）。
  void syncFromIntro(CdIntroTheme t) {
    if (t.id == value.id) return;
    value = t;
  }

  /// 用户在界面里主动选择主题：立即生效并持久化。
  void select(CdIntroTheme t) {
    if (t.id == value.id) return;
    value = t;
    SharedPreferences.getInstance().then((p) => p.setString('introTheme', t.id)).catchError((Object _) => false);
  }
}

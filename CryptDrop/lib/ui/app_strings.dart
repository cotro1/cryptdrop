import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 界面语言：简体中文 / English。
enum CdLang { zh, en }

const String _langKey = 'lang';

/// 全局语言状态（持久化到 SharedPreferences: lang）。
class CdLangStore extends ValueNotifier<CdLang> {
  CdLangStore._() : super(CdLang.zh);

  static final CdLangStore instance = CdLangStore._();

  void applyCode(String? code) {
    if (code == null || code.isEmpty) return;
    final next = code == 'en' ? CdLang.en : CdLang.zh;
    if (value != next) value = next;
  }

  void select(CdLang lang) {
    if (lang == value) return;
    value = lang;
    SharedPreferences.getInstance().then((p) => p.setString(_langKey, lang.name)).catchError((Object _) => false);
  }
}

/// 轻量双语助手：`t('中文', 'English')`，不引入额外依赖。
class CdStrings {
  final CdLang lang;
  const CdStrings(this.lang);

  String t(String zh, String en) => lang == CdLang.en ? en : zh;
}

/// 不依赖 BuildContext 的双语取值（用于 State 内逻辑、日志、提示）。
String cdT(String zh, String en) => CdLangStore.instance.value == CdLang.en ? en : zh;

/// 通过 InheritedWidget 把当前语言下发，语言切换时整棵界面重建。
class CdI18n extends InheritedWidget {
  final CdStrings s;

  const CdI18n({super.key, required this.s, required super.child});

  static CdStrings of(BuildContext context) {
    final w = context.dependOnInheritedWidgetOfExactType<CdI18n>();
    return w?.s ?? const CdStrings(CdLang.zh);
  }

  @override
  bool updateShouldNotify(CdI18n oldWidget) => oldWidget.s.lang != s.lang;
}

extension CdStringsContext on BuildContext {
  CdStrings get s => CdI18n.of(this);
}

/// 版本与界面选择项的持久化 key 汇总（供测试/清理引用）。
const List<String> kCdPrefKeys = <String>['introTheme', _langKey];

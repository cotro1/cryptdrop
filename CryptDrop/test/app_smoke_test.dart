import 'package:cryptdrop/main.dart';
import 'package:cryptdrop/ui/app_strings.dart';
import 'package:cryptdrop/ui/app_theme.dart';
import 'package:cryptdrop/ui/chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpApp(
  WidgetTester tester, {
  Size size = const Size(1600, 1000),
  String? lang,
  String? theme,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    if (lang != null) 'lang': lang,
    if (theme != null) 'introTheme': theme,
  });
  CdThemeStore.instance.restore(legacy: 'matrix');
  CdLangStore.instance.applyCode('zh');
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const CryptDropApp());
  await tester.pump(const Duration(milliseconds: 120));
}

Future<void> _settleEntrance(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 1100));
}

Future<void> _settleSwitch(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 520));
}

void main() {
  testWidgets('欢迎首页只有大标题、宣传语与三个按钮', (WidgetTester tester) async {
    await _pumpApp(tester);
    await _settleEntrance(tester);

    expect(tester.takeException(), isNull);
    // 字标：光晕底层 + 渐变字面
    expect(find.text('CRYPTDROP'), findsNWidgets(2));
    expect(find.text('传输文件'), findsOneWidget);
    expect(find.text('接收文件'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
    // 精简：首页不再出现旧的一键卡片/日志/高级入口
    expect(find.byType(CdActionButton), findsNWidgets(3));
    expect(find.text('一键传文件'), findsNothing);
    expect(find.text('开始加密传输'), findsNothing);
    expect(find.text('运行日志'), findsNothing);
  });

  testWidgets('欢迎首页在窄屏手机上不溢出', (WidgetTester tester) async {
    await _pumpApp(tester, size: const Size(390, 844));
    await _settleEntrance(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('CRYPTDROP'), findsNWidgets(2));
    expect(find.text('传输文件'), findsOneWidget);
    expect(find.text('接收文件'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
  });

  testWidgets('传输文件：平滑切入选择文件视图并可返回', (WidgetTester tester) async {
    await _pumpApp(tester);
    await _settleEntrance(tester);

    await tester.tap(find.text('传输文件'));
    await tester.pump();
    // 切换过程中旧首页与新面板同时在场（交叉淡入淡出）
    expect(find.text('CRYPTDROP'), findsWidgets);
    await tester.pump(const Duration(milliseconds: 520));

    expect(tester.takeException(), isNull);
    expect(find.text('选择一个文件，生成安全邀请码'), findsOneWidget);
    expect(find.text('选择文件'), findsOneWidget);
    expect(find.byTooltip('返回'), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await _settleSwitch(tester);
    expect(find.text('CRYPTDROP'), findsNWidgets(2));
    expect(find.byType(CdActionButton), findsNWidgets(3));
  });

  testWidgets('接收文件：附近设备列表与邀请码校验', (WidgetTester tester) async {
    await _pumpApp(tester, size: const Size(420, 900));
    await _settleEntrance(tester);

    await tester.tap(find.text('接收文件'));
    await _settleSwitch(tester);
    await tester.pump(const Duration(milliseconds: 200));

    expect(tester.takeException(), isNull);
    expect(find.text('同一 Wi-Fi 的附近设备'), findsOneWidget);
    expect(find.text('从剪贴板粘贴'), findsNothing);
    expect(find.text('粘贴'), findsOneWidget);
    expect(find.text('用邀请码连接'), findsOneWidget);

    // 非法邀请码给出明确错误提示
    await tester.enterText(find.byType(TextField), 'CDX bad');
    await tester.tap(find.text('用邀请码连接'));
    await tester.pump();
    expect(find.textContaining('邀请码格式不对'), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await _settleSwitch(tester);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('CRYPTDROP'), findsNWidgets(2));
  });

  testWidgets('设置：切换主题与语言并持久化，高级手动模式仍可用', (WidgetTester tester) async {
    await _pumpApp(tester);
    await _settleEntrance(tester);

    await tester.tap(find.text('设置'));
    await _settleSwitch(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('界面风格（背景与图标画法）'), findsOneWidget);
    expect(find.text('配色（可任意搭配）'), findsOneWidget);
    expect(find.text('语言'), findsOneWidget);
    expect(find.text('终端矩阵'), findsOneWidget);
    expect(find.text('骇客绿'), findsOneWidget);

    // 切换配色：霓虹青（仅颜色维度，风格不变）
    await tester.ensureVisible(find.text('霓虹青'));
    await tester.pump();
    await tester.tap(find.text('霓虹青'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(CdThemeStore.instance.value.palette.id, 'cyber');
    expect(CdThemeStore.instance.value.style.id, 'matrix');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('palette'), 'cyber');
    final ctx = tester.element(find.text('设置'));
    expect(Theme.of(ctx).colorScheme.primary, CdPalette.byId('cyber').primary);

    // 切换界面风格：荧光屏（仅外形维度，配色不变）
    await tester.ensureVisible(find.text('荧光屏'));
    await tester.pump();
    await tester.tap(find.text('荧光屏'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(CdThemeStore.instance.value.style.id, 'amber');
    expect(CdThemeStore.instance.value.palette.id, 'cyber');
    expect(prefs.getString('uiStyle'), 'amber');
    expect(CdThemeStore.instance.value, CdLook(CdUiStyle.byId('amber'), CdPalette.byId('cyber')));

    // 切换英文：整页即时变英文并持久化
    await tester.ensureVisible(find.text('English'));
    await tester.pump();
    await tester.tap(find.text('English'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(CdLangStore.instance.value, CdLang.en);
    expect(prefs.getString('lang'), 'en');
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('UI Style (backdrop & icon strokes)'), findsOneWidget);
    expect(find.text('Color (mix & match)'), findsOneWidget);
    expect(find.text('Language'), findsOneWidget);

    // 高级设置展开后仍可用（英文界面）
    await tester.tap(find.text('Advanced (Manual Mode)'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('1. Key Mode'), findsOneWidget);
    expect(find.text('Start Secure Transfer'), findsOneWidget);
  });

  testWidgets('英文偏好启动时直接显示英文欢迎页', (WidgetTester tester) async {
    await _pumpApp(tester, lang: 'en');
    await _settleEntrance(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('Transfer Files'), findsOneWidget);
    expect(find.text('Receive Files'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('传输文件'), findsNothing);
  });

  testWidgets('旧版主题偏好启动时迁移到风格+配色并生效', (WidgetTester tester) async {
    await _pumpApp(tester, theme: 'crimson');
    await tester.pump(const Duration(milliseconds: 100));
    await _settleEntrance(tester);

    expect(tester.takeException(), isNull);
    expect(CdThemeStore.instance.value.style.id, 'crimson');
    expect(CdThemeStore.instance.value.palette.id, 'crimson');
    final ctx = tester.element(find.text('传输文件'));
    expect(Theme.of(ctx).colorScheme.primary, CdPalette.byId('crimson').primary);
  });
}

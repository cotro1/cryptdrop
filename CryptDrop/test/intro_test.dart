import 'package:cryptdrop/ui/terminal_intro.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('CdIntroGate disabled shows child directly', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: CdIntroGate(enabled: false, child: Text('MAIN_UI')),
    ));
    expect(find.text('MAIN_UI'), findsOneWidget);
    expect(find.byType(CdTerminalIntro), findsNothing);
  });

  testWidgets('CdIntroGate enabled plays intro then fades into child', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: CdIntroGate(
        enabled: true,
        totalDuration: Duration(milliseconds: 300),
        persistTheme: false,
        child: Text('MAIN_UI'),
      ),
    ));
    expect(find.byType(CdTerminalIntro), findsOneWidget);
    // 开机动画期间不提前构建主界面，欢迎页的入场动画在衔接时同步播放
    expect(find.text('MAIN_UI'), findsNothing);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(CdTerminalIntro), findsOneWidget);
    // 300ms 动画完成 → 进入交叉淡入淡出衔接阶段
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(CdTerminalIntro), findsOneWidget);
    expect(find.text('MAIN_UI'), findsOneWidget);
    // 衔接结束后移除动画层
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump();
    expect(find.byType(CdTerminalIntro), findsNothing);
    expect(find.text('MAIN_UI'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('CdTerminalIntro reports theme changes through onTheme', (tester) async {
    final seen = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: CdTerminalIntro(
        onDone: () {},
        totalDuration: const Duration(seconds: 10),
        persistTheme: false,
        initialThemeIndex: 0,
        onTheme: (t) => seen.add(t.id),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(seen, isNotEmpty);
    expect(seen.first, 'matrix');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await tester.pump(const Duration(milliseconds: 50));
    expect(seen.last, 'amber');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('intro supports skip with Enter', (tester) async {
    var done = false;
    await tester.pumpWidget(MaterialApp(
      home: CdTerminalIntro(
        onDone: () => done = true,
        totalDuration: const Duration(seconds: 10),
        persistTheme: false,
        initialThemeIndex: 0,
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(); // 启动 skip 动画的 ticker
    await tester.pump(const Duration(milliseconds: 300));
    expect(done, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('intro theme cycles with keyboard and persists choice', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    var done = false;
    await tester.pumpWidget(MaterialApp(
      home: CdTerminalIntro(
        onDone: () => done = true,
        totalDuration: const Duration(seconds: 10),
        persistTheme: true,
        initialThemeIndex: 0,
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // 初始矩阵主题 MATRIX；按 T 切到下一个 AMBER CRT
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await tester.pump(const Duration(milliseconds: 50));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('introTheme'), 'amber');
    // 数字键直选：4 对应 ICE
    await tester.sendKeyEvent(LogicalKeyboardKey.digit4);
    await tester.pump(const Duration(milliseconds: 50));
    expect(prefs.getString('introTheme'), 'ice');
    // 左方向键回退：3 对应 CYBER NEON
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump(const Duration(milliseconds: 50));
    expect(prefs.getString('introTheme'), 'cyber');
    expect(done, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('intro paints through full timeline at desktop size without errors', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    var done = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CdTerminalIntro(
          onDone: () => done = true,
          totalDuration: const Duration(milliseconds: 600),
          persistTheme: false,
          initialThemeIndex: 0,
        ),
      ),
    ));
    await tester.pump();
    for (final step in <int>[80, 120, 100, 150, 120, 120]) {
      await tester.pump(Duration(milliseconds: step));
      expect(tester.takeException(), isNull);
    }
    expect(done, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('intro adapts to narrow size with side HUD hidden', (tester) async {
    tester.view.physicalSize = const Size(820, 620);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    var done = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CdTerminalIntro(
          onDone: () => done = true,
          totalDuration: const Duration(milliseconds: 500),
          persistTheme: false,
          initialThemeIndex: 5,
        ),
      ),
    ));
    await tester.pump();
    for (final step in <int>[100, 150, 150, 150]) {
      await tester.pump(Duration(milliseconds: step));
      expect(tester.takeException(), isNull);
    }
    expect(done, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

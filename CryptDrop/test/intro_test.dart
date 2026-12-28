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

  testWidgets('CdIntroGate enabled plays intro then reveals child', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: CdIntroGate(
        enabled: true,
        totalDuration: Duration(milliseconds: 300),
        persistTheme: false,
        child: Text('MAIN_UI'),
      ),
    ));
    expect(find.byType(CdTerminalIntro), findsOneWidget);
    // 主界面已经在底层预加载，但被开机动画盖住
    expect(find.text('MAIN_UI'), findsOneWidget);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(CdTerminalIntro), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byType(CdTerminalIntro), findsNothing);
    expect(find.text('MAIN_UI'), findsOneWidget);
    expect(tester.takeException(), isNull);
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
}

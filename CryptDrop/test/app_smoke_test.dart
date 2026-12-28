import 'package:cryptdrop/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('HomePage shows one-tap quick actions first (wide)', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const CryptDropApp());
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    expect(find.textContaining('CryptDrop'), findsWidgets);
    expect(find.text('一键传文件'), findsOneWidget);
    expect(find.text('发送文件'), findsWidgets);
    expect(find.text('接收文件'), findsWidgets);
    // 高级手动设置默认折叠，不干扰傻瓜模式
    expect(find.text('开始加密传输'), findsNothing);
  });

  testWidgets('Advanced manual settings expand and still work', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const CryptDropApp());
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('高级设置（手动模式）'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('1. 加密模式'), findsOneWidget);
    expect(find.text('开始加密传输'), findsOneWidget);
  });

  testWidgets('接收弹窗：附近设备 + 邀请码输入与校验', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const CryptDropApp());
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('接收文件').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.takeException(), isNull);
    expect(find.text('同一 Wi-Fi 的附近设备'), findsOneWidget);
    expect(find.text('从剪贴板粘贴'), findsOneWidget);
    expect(find.text('用邀请码连接'), findsOneWidget);

    // 非法邀请码给出明确错误提示
    await tester.enterText(find.byType(TextField).last, 'CDX bad');
    await tester.tap(find.text('用邀请码连接'));
    await tester.pump();
    expect(find.textContaining('邀请码格式不对'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('HomePage renders on narrow phone layout', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const CryptDropApp());
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    expect(find.text('一键传文件'), findsOneWidget);
    expect(find.text('发送文件'), findsWidgets);
    expect(find.text('接收文件'), findsWidgets);
  });
}

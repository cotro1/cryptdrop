# CryptDrop 客户端（Flutter）

端到端加密的跨端（Android / iOS / Windows / Linux）P2P 文件传输客户端。协议规范见 `../docs/PROTOCOL.md`，使用说明与交付物见 `../README.md`。

当前版本：`1.1.2+4`（`pubspec.yaml`）。

## 目录结构

```
lib/
  main.dart                  响应式界面（宽屏双栏 / 窄屏单列）、状态卡、配置卡、操作卡、日志卡、使用说明
  core/
    protocol.dart            协议常量、CdPacket 编解码、ACK、格式化工具、safeFileName / isValidOffer
    session.dart             密码学：PBKDF2 / X25519 / HKDF / AES-256-GCM、SAS、指纹
    x25519.dart              纯 Dart X25519（RFC 7748）
  transport/
    signaling.dart           WebSocket 信令客户端（心跳 20s、断线重连、relay 中继帧）
    stun.dart                STUN Binding Request 与本地候选收集
    udp_link.dart            UDP 打洞 + CdReliableChannel（滑动窗口 ARQ、重传、会话过滤）
    transfer.dart            单次传输状态机：握手 → offer → accept → 加密分片 → SHA-256 校验 → 清理
test/
  widget_test.dart           X25519 RFC 7748 向量、包编解码/AAD
  hardening_test.dart        文件名净化、offer 校验、格式化
  transfer_test.dart        真实信令服务器 + 三种加密模式的端到端测试（含空文件、分片边界、Android 下载目录发布、口令不一致失败提示）
  app_smoke_test.dart        宽屏/窄屏布局冒烟
```

## 常用命令

```bash
flutter pub get
flutter analyze
flutter test                  # 需要 release/<版本>/CryptDrop-SignalingServer.exe（或设 CRYPTDROP_SIGNALING_EXE）
flutter build apk --release            # 通用 APK（arm64-v8a + armeabi-v7a + x86_64）
flutter build apk --release --split-per-abi
flutter build windows --release
```

Windows 下若 `flutter build windows` 因沙箱拦截 `reg.exe` 误报找不到 Visual Studio，可改用 VS Build Tools 的 CMake 直接构建：

```bash
cmake --build build/windows/x64 --config Release --target INSTALL
```

## 实现要点

- 接收端不信任 `offer.name`，落盘前用 `CdUtil.safeFileName` 净化（防目录穿越、Windows 保留名、超长截断）。
- `CdTransfer.isValidOffer` 校验 `size / chunks / sha256` 自洽后才展示确认框。
- 空文件合法：`size=0, chunks=0`，不产生 DATA 帧，按空内容 SHA-256 校验落盘。
- 取消 / 失败 / 对端离开会删除 `.part` 临时文件；已完成的文件自动改名为 `名称 (1).ext` 避免覆盖。
- 可靠通道按 `sessionId` 过滤串包；窗口满时挂起等待 ACK 唤醒；重传超时只上报一次。
- `CdProgress` 带 `speedBps` 与 `etaSeconds`，界面直接展示。

# CryptDrop 客户端（Flutter）

端到端加密的跨端（Android / iOS / Windows / Linux）P2P 文件传输客户端。协议规范见 `../docs/PROTOCOL.md`，使用说明与交付物见 `../README.md`。

当前版本：`1.1.3+5`（`pubspec.yaml`）。1.1.3 起默认是**傻瓜模式**：一键传文件，同一 Wi-Fi 直连或 `CD3` 邀请码经公共中继零配置公网互传。

## 目录结构

```
lib/
  main.dart                  傻瓜模式一键传界面 + 高级设置 + 接收弹窗（附近设备/邀请码）+ 使用说明
  core/
    protocol.dart            协议常量、CdPacket 编解码、ACK、格式化工具、safeFileName / isValidOffer
    session.dart             密码学：PBKDF2 / X25519 / HKDF / AES-256-GCM、SAS、指纹
    x25519.dart              纯 Dart X25519（RFC 7748）
    invite.dart              邀请码 CD1(信令服务器) / CD2(局域网直连) / CD3(公网公共中继)
    local_server.dart        桌面端内置静默信令守护：健康检查、自动拉起、局域网地址挑选
  transport/
    signaling.dart           CdSignalingTransport 抽象 + WebSocket 信令客户端（心跳 20s、断线重连、relay）
    direct_link.dart         局域网直连：UDP 53539 广播发现（CdLanDiscovery/CdLanBrowser）+ TCP 直连信令
    mqtt_signaling.dart      公共 MQTT over WebSocket 中继（最小 MQTT 3.1.1 QoS0 客户端，不可枚举主题）
    hybrid_channel.dart      局域网 + 公网中继双通道竞速，先握手者生效
    stun.dart                STUN Binding Request 与本地候选收集（含域名解析、公网候选）
    udp_link.dart            UDP 打洞 + CdReliableChannel（滑动窗口 ARQ、重传、会话过滤）
    transfer.dart            单次传输状态机：握手 → offer → accept → 加密分片 → SHA-256 校验 → 清理
test/
  widget_test.dart           X25519 RFC 7748 向量、包编解码/AAD
  hardening_test.dart        文件名净化、offer 校验、格式化
  invite_test.dart           CD1/CD2/CD3 邀请码生成、解析与容错
  transfer_test.dart         信令服务器 + 局域网直连 + 公网中继 E2E（含空文件、分片边界、Android 下载目录发布、口令不一致失败提示）
  app_smoke_test.dart        宽屏/窄屏布局与接收弹窗冒烟
```

## 常用命令

```bash
flutter pub get
flutter analyze
flutter test                                  # 共 32 项；公网中继 E2E 默认跳过（31 项通过）
CRYPTDROP_NET_TEST=1 flutter test             # 32 项全过，额外跑公网中继 E2E（需外网）
flutter build apk --release                   # 通用 APK（arm64-v8a + armeabi-v7a + x86_64）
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
- **握手竞态**：接收端 `ready` 可能早于发送端本地派生完成到达，发送端用 `_peerReady` 记录并在 `_tryFinishHandshake` 完成后补发 offer（`_offerStarted` 防重），避免空文件/小文件直连偶发卡在“加密就绪”。
- **傻瓜模式发送**：`_quickSend` 选文件 → `CdTransfer(direct: true, brokerUrls: 公共中继)` → `CdHybridChannel`（局域网直连 + MQTT 中继）→ `onBrokerReady` 回调生成 `CD3` 邀请码；12 秒内公网中继没就绪则降级显示 `CD2` 局域网邀请码并标红提示。
- **傻瓜模式接收**：`_quickReceive` → 接收弹窗：`CdLanBrowser` 列出附近设备（点击即用 TCP 直连）；或粘贴 `CD3`/`CD2`/`CD1` 邀请码分别走公网中继 / 局域网直连 / 自建信令服务器。
- **公共中继安全**：主题 `cryptdrop/v1/<sha256("cryptdrop-mqtt-v1|房间码|令牌") 前 32 hex>` 不可枚举；`join` 心跳每 1.2s 重发直到发现对端；中继消息只含握手元数据与端到端密文；STUN 只在拿到公网候选后才发起 UDP 打洞。
- **桌面端静默守护**：`CdLocalServer.ensureLocal()` 优先复用 `127.0.0.1:8787/health`，否则 `Process.start` 同目录 `CryptDrop-SignalingDaemon.exe`（windowed，无黑窗）；新版傻瓜模式已不依赖它。

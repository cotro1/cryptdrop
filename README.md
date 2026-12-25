# CryptDrop · 端到端加密 P2P 文件传输

一套 Flutter 代码覆盖 **Android / iOS / Windows / Linux**，通过公网信令服务器协调 UDP 打洞直连（P2P），打洞失败自动降级为 **只传密文** 的中继通道。服务端与中继永远无法获得密钥或文件明文。

当前版本 **1.1.0**。

## 交付物（本目录）

| 文件 | 说明 |
| --- | --- |
| `CryptDrop-Server-GUI.exe` | **图形化信令服务器控制台**（一键启停、实时房间/设备/流量统计、日志、复制地址） |
| `CryptDrop-SignalingServer.exe` | 信令服务器命令行版（Windows 可执行程序，可部署在公网 VPS） |
| `CryptDrop-Windows-Setup.exe` | Windows x64 自解压安装包（含 Flutter Release 程序） |
| `CryptDrop-Windows-x64.zip` | Windows x64 便携版（解压即运行） |
| `CryptDrop-Android-arm64.apk` | Android arm64-v8a 安装包 |
| `CryptDrop/` | Flutter 四端共用源码（Android / iOS / Windows / Linux 工程齐全） |
| `signaling/` | 信令服务器源码、配置示例、README、打包脚本 |
| `scripts/` | 四端一键构建/打包脚本（Windows / Android / iOS / Linux）与图标生成脚本 |
| `docs/PROTOCOL.md` | 完整加密与传输协议规范 |

> **各端交付状态（1.1.0）**
>
> | 平台 | 状态 | 产物 / 说明 |
> | --- | --- | --- |
> | Windows x64 | ✅ 已出包 | `CryptDrop-Windows-Setup.exe`、`CryptDrop-Windows-x64.zip` |
> | Android arm64 | ✅ 已出包 | `CryptDrop-Android-arm64.apk`（尚未真机验证） |
> | iOS | 🟡 工程就绪，需 macOS 构建 | 图标、Info.plist 权限、免签名 IPA / 签名 IPA 脚本已备好，在 macOS 上执行 `bash scripts/build_ios.sh`（签名分发：`TEAM_ID=xxx bash scripts/build_ios.sh signed`） |
> | Linux x64 | 🟡 工程就绪，需 Linux 构建 | 窗口标题/图标、AppImage 打包已修好，在 Ubuntu/Debian 上执行 `bash scripts/build_linux.sh`，产物在 `dist/` |
>
> **为什么这台机器上没有 iOS / Linux 包**：iOS 必须在 macOS + Xcode 下编译签名；Flutter Linux 桌面端只能原生编译（需 GTK3 开发环境），不支持从 Windows 交叉编译。本机 Windows 的 WSL 被安全策略列入程序黑名单、且未安装 Docker，因此无法在本机补出这两个平台的包。把 `CryptDrop/` 与 `scripts/` 拷到对应系统执行脚本即可，脚本会先检查环境再给出明确的安装提示。

## 功能速览

- **三种密钥协商**：X25519 临时 ECDH（6 位安全码 + 二维码核对）、房间码 + 共享口令（PBKDF2）、预共享 32 字节密钥（HKDF）。
- **P2P 优先，中继兜底**：STUN 取公网候选 → 双方互发 PUNCH 打洞 → 10 秒内失败自动切到 WebSocket 密文中继，协议和可靠性机制完全一致。
- **可靠的加密传输**：AES-256-GCM 分片加密（64KB/片）+ 滑动窗口 ARQ（累计 + 选择性 ACK）+ 整文件 SHA-256 校验。
- **异常清理**：取消、对端离开、校验失败都会删除 `.part` 半成品；同名文件自动改名为 `名称 (1).ext`，不覆盖已有文件。
- **实时反馈**：进度、速率、剩余时间、当前链路（P2P 直连 / 加密中继）、发送方设备名。
- **响应式界面**：宽屏左右双栏，窄屏单列；右上角「使用说明」内置三步上手。

## 快速开始

### 1. 部署信令服务器（需要一台有公网 IP 的机器）

Windows 本机演示（命令行版）：

```bat
CryptDrop-SignalingServer.exe --host 0.0.0.0 --port 8787
```

或者双击 `CryptDrop-Server-GUI.exe` 用图形化控制台启停、看统计。

Linux VPS 上推荐直接用源码运行（同一份 `signaling/signaling_server.py`）：

```bash
python3 -m pip install websockets
python3 signaling/signaling_server.py --host 0.0.0.0 --port 8787
```

防火墙放行 TCP `8787`；公网使用建议用 nginx 反代 + Let's Encrypt 证书升级为 `wss://`，详见 `signaling/README.md`。
健康检查：`http://<服务器>:8787/health`。

### 2. 两台设备安装客户端并配对

1. 两端填写相同的 **信令服务器地址**（例如 `wss://signal.example.com` 或 `ws://1.2.3.4:8787`）与相同的 **6 位房间码**（可点骰子随机生成、点复制按钮发给对方）。
2. 两端选择同一种 **加密模式**：
   - **X25519 扫码配对（推荐）**：各自生成临时 ECDH 密钥，握手后界面显示 6 位安全码和二维码，双方核对一致即可确认无中间人，无需预置口令。
   - **房间码 + 口令**：PBKDF2-HMAC-SHA256（12 万次）派生 AES-256-GCM 密钥，两端输入同样的口令。
   - **预共享密钥**：一端点刷新生成 52 位 Base32 密钥，离线告诉对方填进去。
3. 一端选「发送文件」并选择文件（界面显示文件名和大小），另一端选「接收文件」（可选保存目录），两端各点一次「开始加密传输」。
4. 接收端收到请求后会弹出确认框，显示发送方设备名、文件名、大小和预计链路，点「接受并保存」。
5. 进度条下方实时显示速度与剩余时间；完成后显示保存路径，双方状态变为成功。

> 几秒内建连成功就是 `P2P UDP 直连`，否则自动退到 `端到端加密中继`（服务器只转发密文，无法解密）。中途取消或任一方离开会清掉半成品文件。

## 安全设计

- 文件按 64KB 分片，每片使用独立 nonce 的 **AES-256-GCM** 加密，AAD 绑定会话 ID、包类型、序号与标志位，防重放/跨会话搬运；接收端先校验包头 `sessionId`，不属于本会话的包直接丢弃。
- 密钥由本地派生，永不上传信令服务器；中继帧为完整加密包（含认证标签）。
- `X25519` 模式在界面展示双方安全码（SAS）与二维码，核对一致可确认无中间人；同时展示密钥指纹。
- **接收端不信任对端文件名**：`offer.name` 一律净化为单段安全文件名（去掉路径分隔符、控制字符、结尾点/空格，避开 Windows 保留设备名），杜绝 `../../` 目录穿越；同时校验 `chunks` 与 `size`/`sha256` 自洽，不合法直接拒绝。
- 空文件（`size=0, chunks=0`）可正常传输并校验（空内容的 SHA-256）。
- ACK/PUNCH 等控制帧不加密，仅含公开元数据（房间号、公网 IP:端口、设备名）。

## 自动化测试

```bash
cd CryptDrop
flutter test                 # 共 15 项
```

- `test/widget_test.dart`：X25519 RFC 7748 向量、包编解码与 AAD；
- `test/hardening_test.dart`：文件名净化（目录穿越 / 保留名 / 控制字符 / 超长）、offer 校验规则、格式化工具；
- `test/transfer_test.dart`：启动真实信令服务器，三种加密模式 + 空文件 + 分片边界（64000×2+1）的端到端传输与 SHA-256 核对。

转测试需要能找到 `CryptDrop-SignalingServer.exe`：默认按 `../CryptDrop-SignalingServer.exe` 与旧目录 `D:/opencode/send/CryptDrop-SignalingServer.exe` 查找，也可以用环境变量 `CRYPTDROP_SIGNALING_EXE` 指定。

## 构建脚本

```bat
scripts\build_windows.bat     :: 生成 Windows Release + 安装包
scripts\build_android.bat     :: 生成 Android arm64 APK
```

```bash
# macOS + Xcode
bash scripts/build_ios.sh              # 免签名 IPA -> dist/CryptDrop-iOS-1.1.0-unsigned.ipa（Sideloadly/AltStore 重签安装）
TEAM_ID=你的TeamID bash scripts/build_ios.sh signed   # 签名 IPA -> dist/CryptDrop-iOS-1.1.0.ipa（分发/TestFlight）

# Ubuntu/Debian（需 flutter、clang、cmake、ninja-build、pkg-config、libgtk-3-dev、libblkid-dev、liblzma-dev）
bash scripts/build_linux.sh            # tar.gz -> dist/；装了 appimagetool 时额外产出 AppImage
```

> 两个脚本都会先自检系统与工具链，环境不对会直接退出并给出安装命令，不会走到一半才报错。图标可用 `python scripts/gen_icon.py` 一次重生成（Android mipmap / Windows ICO / iOS AppIcon / Linux 图标）。

## 源码结构

```
CryptDrop/lib/
  core/protocol.dart     协议常量、包头编解码、ACK、格式化与文件名净化
  core/session.dart      密码学：PBKDF2 / X25519 / HKDF / AES-256-GCM、SAS 与指纹
  core/x25519.dart      纯 Dart X25519（RFC 7748）
  transport/signaling.dart  WebSocket 信令客户端（心跳、自动重连）
  transport/stun.dart       STUN 客户端与本地候选收集
  transport/udp_link.dart   UDP 打洞 + 可靠 ARQ 通道（加密解密、窗口、重传）
  transport/transfer.dart   一次传输的完整状态机（握手→offer→accept→数据→校验）
  main.dart                响应式 UI（配置 / 进度 / 操作 / 日志 / 使用说明）
```

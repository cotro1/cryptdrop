# CryptDrop · 端到端加密 P2P 文件传输

一套 Flutter 代码覆盖 **Android / iOS / Windows / Linux**，通过公网信令服务器协调 UDP 打洞直连（P2P），打洞失败自动降级为 **只传密文** 的中继通道。服务端与中继永远无法获得密钥或文件明文。

当前版本 **1.1.2**（`pubspec.yaml`: `1.1.2+4`）。

## 程序与安装包（统一存放）

> **所有程序主体（各平台安装包、可执行文件、信令服务器）统一放在 [`release/CryptDrop-1.1.2/`](release/CryptDrop-1.1.2/)**，源码与脚本只在仓库目录，不再散落在根目录。

`release/CryptDrop-1.1.2/` 内容（另附 `README.md` 与本目录 `SHA256SUMS.txt`）：

| 文件 | 平台 | 说明 |
| --- | --- | --- |
| `CryptDrop-Windows-Setup.exe` | Windows x64 | 自解压安装包（解压到 `CryptDrop` 并启动） |
| `CryptDrop-Windows-x64.zip` | Windows x64 | 便携版（解压即运行 `cryptdrop.exe`） |
| `CryptDrop-Windows-x64\` | Windows x64 | **客户端程序本体（已解包文件夹）**，直接双击其中的 `cryptdrop.exe`；必须与 `flutter_windows.dll`、`data\` 同目录 |
| `CryptDrop-Android-universal.apk` | Android | **推荐**：通用包，含 arm64-v8a / armeabi-v7a / x86_64，真机与 x86_64 模拟器都能装 |
| `CryptDrop-Android-arm64-v8a.apk` | Android | 分架构包（现代真机，体积更小） |
| `CryptDrop-Android-armeabi-v7a.apk` | Android | 分架构包（32 位老设备） |
| `CryptDrop-Android-x86_64.apk` | Android | 分架构包（x86_64 模拟器） |
| `CryptDrop-iOS-1.1.2-unsigned.ipa` | iOS 12.0+ | **免签名** IPA，需用 Sideloadly / AltStore / 爱思助手 以 Apple ID 重签后安装 |
| `cryptdrop_1.1.2_amd64.deb` | Linux x64 | Debian/Ubuntu 安装包：`sudo apt install ./cryptdrop_1.1.2_amd64.deb` |
| `CryptDrop-Linux-x64.AppImage` | Linux x64 | 单文件 AppImage：`chmod +x` 后直接运行 |
| `CryptDrop-Linux-x64.tar.gz` | Linux x64 | 便携版：解压后运行 `./cryptdrop` |
| `CryptDrop-Server-GUI.exe` | 服务端（Windows） | 图形化信令服务器控制台（一键启停、房间/设备/流量统计、日志、复制地址） |
| `CryptDrop-SignalingServer.exe` | 服务端（Windows） | 信令服务器命令行版（可部署在公网 Windows VPS） |

源码与工具目录（根目录）：

| 目录 / 文件 | 说明 |
| --- | --- |
| `CryptDrop/` | Flutter 四端共用源码（Android / iOS / Windows / Linux 工程齐全） |
| `signaling/` | 信令服务器源码、配置示例、README、打包脚本（构建输出到 `release/CryptDrop-<版本>/`） |
| `scripts/` | 四端一键构建/打包脚本（Windows / Android / iOS / Linux）与图标生成脚本 |
| `docs/PROTOCOL.md` | 完整加密与传输协议规范 |
| `.github/workflows/build-installers.yml` | GitHub Actions：云端 Linux + iOS 构建，工件上传到 CI Artifacts（源仓库 `cotro1/cryptdrop`） |
| `release/CryptDrop-1.1.2/` | 本版本全部程序主体 |

> **各端状态（1.1.2）**
>
> | 平台 | 状态 | 产物 / 验证 |
> | --- | --- | --- |
> | Windows x64 | ✅ 已出包 | `CryptDrop-Windows-Setup.exe`、`CryptDrop-Windows-x64.zip`、已解包可直接运行的 `CryptDrop-Windows-x64\` 文件夹（本机构建，`cryptdrop.exe` 版本资源 1.1.2+4；已与 Android 1.1.2 完成端到端联调） |
> | Android | ✅ 已出包 | universal + 3 个分架构 APK（本机构建，release 密钥签名，v1+v2 签名校验通过）。**已在 x86_64 Android 14 模拟器实测**：安装、启动、界面渲染、系统文件选择器正常；与 Windows 客户端完成端到端收发，接收文件保存到系统 `下载/CryptDrop/`，同名自动 `名称 (1).ext`；arm64 真机尚未实测 |
> | Linux x64 | ✅ 已出包 | `.deb` / `.AppImage` / `.tar.gz`（GitHub Actions `ubuntu-22.04` 构建，Flutter 3.27.4；`.deb` 为 xz 压缩，兼容 Debian 11 / Ubuntu 20.04+） |
> | iOS | ✅ 已出包（免签名） | `CryptDrop-iOS-1.1.2-unsigned.ipa`（GitHub Actions `macos-15-intel` + Xcode 构建）。**未签名**，真机安装需 Apple ID 重签；App Store / TestFlight 分发需 Apple Developer 证书：`TEAM_ID=xxx bash scripts/build_ios.sh signed` |
>
> 说明：本机是 Windows，iOS 与 Linux 原生安装包无法本地交叉编译（WSL 被安全策略禁用、无 Docker），因此由 GitHub Actions 的 macOS / Ubuntu runner 云端构建。

### 1.1.2 修复（Android 接收落盘位置 + 连接/解密错误处理）

- **Android 接收文件“无效”/找不到**：1.1.1 接收完成后写在应用私有目录（`/data/user/0/com.cryptsend.cryptdrop/app_flutter/`），文件管理器和其它应用都看不到；现在 SHA-256 校验通过后通过 MediaStore 发布到公共 **`下载/CryptDrop/`**（Android 10+ 免存储权限；Android 9 及以下写公共下载目录），同名自动改为 `名称 (1).ext`，并删除临时文件。接收界面固定显示「保存位置：系统『下载/CryptDrop』」，不再提供在 Android 上不可靠的自定义目录选择。
- **口令/密钥不一致时接收端静默卡在“传输进行中”**：可靠通道 `_deliverChain.then(onValue, onError:)` 捕不到 `onValue` 内 `decrypt` 抛出的 `SecretBoxAuthenticationError`，变成未处理异常，`onFatal` 从未触发。现改为闭包内 `try/catch`，双方都会立刻提示「解密失败：请检查双方口令/密钥是否一致，或数据是否被篡改」，而非静默等待。新增回归测试。
- **信令日志误报“已连接”**：原来在 WebSocket 握手完成前就打印「已连接信令服务器，等待对端加入房间」，遇到连接被拒/超时会先显示一次假“已连接”。现在等 `channel.ready` 握手成功后才提示已连接并发送 `join`；失败提示补充中文原因（服务器没启动/地址端口不对/连接超时/域名无法解析）。
- **Android 默认信令地址**：Android 上 `127.0.0.1` 指向手机自己，现默认留空并给出填写示例（同一 Wi-Fi 填运行服务器电脑的局域网 IP，例如 `ws://192.168.1.10:8787`；跨网络填公网 VPS 或域名）；桌面端仍默认 `ws://127.0.0.1:8787`。
- **实测**：x86_64 Android 14 模拟器（LDPlayer，经 `adb reverse tcp:8787 tcp:8787` 连 PC 信令服务器）与 Windows 客户端完成端到端传输，文件保存到 `/sdcard/Download/CryptDrop/send_test.txt`，再次接收同名文件自动存为 `send_test (1).txt`，字节数一致。
- 版本号 `1.1.2+4`（Android versionCode=4）；`flutter test` 共 19 项通过。

### 1.1.1 修复（Android 崩溃）

- **问题**：1.1.0 的 `CryptDrop-Android-arm64.apk` 只包含 arm64-v8a 的 `libflutter.so/libapp.so`，在 x86_64 模拟器（以及 32 位设备）上启动即崩：`UnsatisfiedLinkError: dlopen failed: ".../libflutter.so" is for EM_AARCH64 (183) instead of EM_X86_64 (62)`。
- **修复**：改为构建**通用 APK**（`flutter build apk --release`，同时含 arm64-v8a / armeabi-v7a / x86_64），并另出 3 个分架构 APK；签名从 debug key 换成独立的 release 密钥（`E://cryptdrop-keys//` 与 `CryptDrop/android/key.properties`，不进仓库）。模拟器实测启动正常、无崩溃日志；文件选择器可正常打开。
- 版本号统一升到 `1.1.1+3`（Android versionCode=3）。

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
release\CryptDrop-1.1.2\CryptDrop-SignalingServer.exe --host 0.0.0.0 --port 8787
```

或者双击 `release\CryptDrop-1.1.2\CryptDrop-Server-GUI.exe` 用图形化控制台启停、看统计。

Linux VPS 上推荐直接用源码运行（同一份 `signaling/signaling_server.py`）：

```bash
python3 -m pip install websockets
python3 signaling/signaling_server.py --host 0.0.0.0 --port 8787
```

防火墙放行 TCP `8787`；公网使用建议用 nginx 反代 + Let's Encrypt 证书升级为 `wss://`，详见 `signaling/README.md`。
健康检查：`http://<服务器>:8787/health`。

### 2. 两台设备安装客户端并配对

1. 两端填写相同的 **信令服务器地址**（例如 `wss://signal.example.com` 或 `ws://1.2.3.4:8787`；Android 不预填本机地址，需填服务器所在电脑的局域网 IP 或公网地址）与相同的 **6 位房间码**（可点骰子随机生成、点复制按钮发给对方）。
2. 两端选择同一种 **加密模式**：
   - **X25519 扫码配对（推荐）**：各自生成临时 ECDH 密钥，握手后界面显示 6 位安全码和二维码，双方核对一致即可确认无中间人，无需预置口令。
   - **房间码 + 口令**：PBKDF2-HMAC-SHA256（12 万次）派生 AES-256-GCM 密钥，两端输入同样的口令。
   - **预共享密钥**：一端点刷新生成 52 位 Base32 密钥，离线告诉对方填进去。
3. 一端选「发送文件」并选择文件（界面显示文件名和大小），另一端选「接收文件」（桌面端可选保存目录；Android 固定保存到系统「下载/CryptDrop」），两端各点一次「开始加密传输」。
4. 接收端收到请求后会弹出确认框，显示发送方设备名、文件名、大小和预计链路，点「接受并保存」。
5. 进度条下方实时显示速度与剩余时间；完成后显示保存路径，双方状态变为成功（Android 为 `下载/CryptDrop/文件名`）。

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
flutter test                 # 共 19 项
```

- `test/widget_test.dart`：X25519 RFC 7748 向量、包编解码与 AAD；
- `test/hardening_test.dart`：文件名净化（目录穿越 / 保留名 / 控制字符 / 超长）、offer 校验规则、格式化工具；
- `test/transfer_test.dart`：启动真实信令服务器，三种加密模式 + 空文件 + 分片边界（64000×2+1）的端到端传输与 SHA-256 核对；Android 发布到系统下载目录（模拟 publisher：校验参数、成功后删除临时文件）；口令不一致时接收方明确失败并提示。

端到端测试需要能找到 `CryptDrop-SignalingServer.exe`：优先环境变量 `CRYPTDROP_SIGNALING_EXE`，其次 `../release/<版本>/CryptDrop-SignalingServer.exe`（自动取版本号最大的目录），再回退到仓库根旧位置。

## 构建脚本

所有脚本都会把产物直接输出到 `release/CryptDrop-<版本>/`（版本号取自 `pubspec.yaml`）：

```bat
scripts\build_windows.bat     :: Windows Release + 便携 zip + 自解压安装包
scripts\build_android.bat     :: Android universal APK + arm64-v8a / armeabi-v7a / x86_64 分架构 APK（release 签名并校验）
```

```bash
# macOS + Xcode
bash scripts/build_ios.sh              # 免签名 IPA -> release/CryptDrop-<version>/CryptDrop-iOS-<version>-unsigned.ipa
TEAM_ID=你的TeamID bash scripts/build_ios.sh signed   # 签名 IPA -> release/CryptDrop-<version>/CryptDrop-iOS-<version>.ipa

# Ubuntu/Debian（需 flutter、clang、cmake、ninja-build、pkg-config、libgtk-3-dev、libblkid-dev、liblzma-dev）
bash scripts/build_linux.sh            # tar.gz + .deb；装了 appimagetool 时额外产出 AppImage
```

> iOS / Linux 脚本会先自检系统与工具链，环境不对直接退出并给出安装命令。图标可用 `python scripts/gen_icon.py` 一次重生成（Android mipmap / Windows ICO / iOS AppIcon / Linux 图标）。
> Windows 本机若 Flutter 误报找不到 Visual Studio 工具链（`reg query` 被策略拦截导致），可直接用 VS 自带 CMake 重建：`"D:/VSBuildTools/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin/cmake.exe" --build build/windows/x64 --config Release --target INSTALL`，再手动执行 `build_windows.bat` 里的 7z 打包两步。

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

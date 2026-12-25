# CryptDrop 协议规范 v1

## 目标
端到端加密的跨端（Android / iOS / Windows / Linux）文件传输：
- 信令服务器只负责房间发现、打洞协调与（可选）密文中继，**永远不接触密钥和明文**。
- 优先 UDP 打洞直连 P2P；打洞失败自动降级为通过信令服务器的密文中继。
- 支持三种密钥协商/加密模式。

## 角色与房间
- `peerId`：16 字节随机数的大写十六进制（32 字符），每次启动生成。
- `room`：6 位大写字母数字房间码（去掉易混淆字符 `0O1I`）。
- 一个房间最多 2 个设备；第 3 个设备收到 `error: room full`。

## WebSocket 信令协议（JSON 文本帧）
默认地址 `ws://<host>:8787/signaling`，心跳 `ping`/`pong` 每 20s。

客户端 → 服务端：
```json
{"t":"join","room":"ABCDEF","peer":"<peerId>","name":"设备名"}
{"t":"signal","room":"ABCDEF","to":"<peerId>","data":{...}}
{"t":"relay","room":"ABCDEF","to":"<peerId>","seq":123,"data":"<base64 of encrypted UDP packet>"}
{"t":"ping"}
```

服务端 → 客户端：
```json
{"t":"welcome","peer":"<peerId>","room":"ABCDEF"}
{"t":"peer","peer":"<otherPeerId>","name":"对端设备名"}
{"t":"peer_left","peer":"<otherPeerId>"}
{"t":"signal","from":"<peerId>","data":{...}}
{"t":"relay","from":"<peerId>","seq":123,"data":"<base64>"}
{"t":"pong"}
{"t":"error","msg":"..."}
```
服务端校验 room/peer 归属，只转发到同一房间另一成员；`relay` 帧限速 50MB/房间/分钟，单帧 <= 128KB。

## 密钥模式

### 1. password（房间码 + 共享口令）
- 发起方生成 `salt`（16 字节随机，通过 signal `params` 明文发送，非秘密）。
- `key = PBKDF2-HMAC-SHA256(password, salt = room + "|" + salt, iterations = 120000, dkLen = 32)`。
- 加密：AES-256-GCM。

### 2. ecdh（X25519 + 二维码/6 位安全码比对）
- 双方各自生成临时 X25519 公私钥（32 字节私钥 clamped，RFC 7748）。
- 通过 signal `params` 交换 `x25519Pub`（32 字节 base64）与 `salt`（16 字节）。
- `shared = X25519(priv, peerPub)`（32 字节）。
- `transcript = SHA256(sorted(pubA, pubB) || saltA || saltB)`。
- `key = HKDF-SHA256(ikm = shared || transcript, salt = transcript, info = "CryptDrop-v1-ecdh", 32)`。
- 安全码 `SAS = (SHA256(transcript || "sas") 前 4 字节按大端 uint32) % 1000000`，6 位补零；双方核对一致即可确认无中间人。
- 二维码内容：`CDROP1:<room>|<SAS>|<x25519Pub base64>`。

### 3. preshared（预共享 32 字节密钥）
- 双方预先导入相同的 Base32 编码 32 字节密钥（App 可生成）。
- `key = HKDF-SHA256(ikm = psk, salt = saltA || saltB, info = "CryptDrop-v1-psk", 32)`。

## 传输层

### STUN 与打洞
- UDP Socket 绑定 `0.0.0.0:0`，向 STUN 服务器（默认 `stun.l.google.com:19302`、备用 `stun.cloudflare.com:3478`）发送 Binding Request，得到 `srflx` 公网地址端口；同时收集本机内网地址。
- 通过 signal 交换 `hello`：`{"k":"hello","pub":"ip:port","locals":[...],"name":"..."}`。
- 收到对端候选后，双方向所有候选地址每 100ms 发送 `PUNCH` 包，持续 10s。
- 收到合法 `PUNCH` 的一方回 `PONG`，把该源地址记为活跃路径，并通过 signal 发送 `{"k":"p2p_ready"}`。
- 10s 内未建立则自动降级到 WebSocket `relay`（仅密文）。

### UDP 数据包格式（20 字节头 + 密文）
```
偏移  长度  字段
0     4     magic = 'CDD1' (0x43 0x44 0x44 0x31)
4     1     type: 0x01 DATA, 0x02 ACK, 0x03 PUNCH, 0x04 PONG, 0x05 CLOSE, 0x06 FILE_CTL
5     8     sessionId（由 signal 协商的随机数，用于解复用/防串包）
13    4     seq（大端 uint32，FILE_CTL 用 0，文件块从 1 开始）
17    2     payloadLen（大端 uint16，<= 65000）
19    1     flags（bit0: 需要 ACK；bit1: 首包；bit2: 末包）
20    N     密文 = AES-256-GCM(plaintext)
```
- nonce（12 字节）= `sessionNonce(4) || 0x01(1) || seq(4) || 0x00 0x00 0x00`。
  `sessionNonce` 来自 key 派生时的附加输出；第 5 字节固定 `0x01`——当前只有发送端产生加密数据（接收端只回明文 ACK），两个方向不会出现相同 nonce。若将来支持双向加密数据，必须把该字节升级为方向号（1=发送方，2=接收方）。
- AAD = `sessionId(8) || type(1) || seq(4) || flags(1)`（共 14 字节），防止重放与跨会话/跨方向搬运。接收端先校验包头的 `sessionId` 与当前会话一致，不一致直接丢弃。
- `PUNCH` / `PONG` / `ACK` / `CLOSE` 不加密（只含公开帧头，`PUNCH` 额外带 8 字节 sessionId 供识别）。

### 可靠传输（滑动窗口 ARQ）
- 窗口 16 包（每包明文 <= 64KB，密文 <= 65552B）。
- 发送端为每个未确认包维护重传计时，200ms 起指数退避至 1s，最多 12 次。
- 接收端对收到的每个 DATA/FILE_CTL 立即回 ACK（含累计确认序号 + 32 位选择性确认位掩码），重复包直接丢弃（按 seq 去重）。
- 按序交付上层；乱序缓存在 map 中等待缺口填满。

### 文件传输流程
1. 发送方选文件 → 计算整文件 SHA-256 → 分片（64KB）。空文件合法：`size=0`、`chunks=0`，不发送任何 DATA 帧。
2. 通过可靠通道发送 `FILE_CTL` 消息（seq=0，加密的 JSON）：
   `{"k":"offer","name":"...","size":12345,"sha256":"...","chunks":N}`。
   - `name` 发送前净化成单段文件名（去掉 `\ / : * ? " < > |` 与控制字符、结尾点和空格，避开 CON/PRN/AUX/NUL/COM1-9/LPT1-9 等 Windows 保留名，超长截断并保留扩展名）。
   - 接收方必须重新做同样的净化（不信任对端）+ 校验 `chunks == ceil(size/64000)`、`size >= 0`、`sha256` 为 64 位十六进制；不合法直接回 `reject` 并中止。
3. 接收方弹窗确认后回 `{"k":"accept"}`（或 `{"k":"reject"}`）。
4. 发送方依次发送 seq=1..N 的加密分片；接收方按序写入 `.<session>.part` 临时文件，并按收到的分片计数判定完成（不按字节数估算）。
5. 完成后接收方校验 SHA-256，回 `{"k":"done","ok":true}` 并按 `名称 (1).ext` 规则避开同名文件后落盘；双方显示成功/失败。
6. 任一方取消时发送 signal `{"k":"cancel"}`（对端离开房间同样视为中止），接收方删除未完成的 `.part` 临时文件。

### 降级中继
- 中继模式下，UDP 数据包（含上述完整头与密文）经 base64 编码封装进 WebSocket `relay` 帧，逻辑完全相同（ACK/重传/分片/校验一致）。
- 服务端仅按 `to` 转发，不解析、不存储。

## 安全说明
- 所有文件明文仅在发送端加密、接收端解密；密钥从不上传信令服务器。
- `password` 模式安全性取决于口令强度，建议 >= 12 位随机口令；`ecdh` 模式需核对 6 位 SAS 或二维码以防中间人；`preshared` 模式需通过离线安全渠道交换密钥。
- PUNCH/HELLO 等元数据（设备名、公网 IP、房间号）对信令服务器可见。
- `accept` / `reject` / `done` 等流控信令未做消息认证，信令服务器或中间人可造成传输中断（拒绝服务），但**不能读取或篡改文件内容**：所有文件数据均有 AES-256-GCM 认证标签，且接收端完成整文件 SHA-256 校验。
- 中继模式受信令服务器限速（50 MB/房间/分钟），大文件建议优先打洞直连；直连模式下服务端不参与任何数据转发。

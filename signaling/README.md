# CryptDrop 信令服务器

实现 `docs/PROTOCOL.md` 中的 WebSocket JSON 信令协议，仅负责房间发现、打洞协调与密文中继；**不接触、不记录、不保存任何明文或密钥**。

## 本地运行

```bash
pip install websockets
python signaling_server.py --host 0.0.0.0 --port 8787
python signaling_server.py --config config.json   # 可选配置文件，参考 config.example.json
```

- WebSocket 地址：`ws://<host>:8787/signaling`（同时兼容 `/`）
- 健康检查：`http://<host>:8787/health`，返回 `{"ok":true,"rooms":N,"peers":M,"relayedBytes":B}`
- 按 `Ctrl+C` 优雅退出

`config.example.json` 中的字段均可选，命令行 `--host` / `--port` 优先级高于配置文件：

| 字段 | 默认值 | 说明 |
| --- | --- | --- |
| `host` / `port` | `0.0.0.0` / `8787` | 监听地址与端口 |
| `health` | `true` | 是否开启 `/health` |
| `max_relay_b64_chars` | `180000` | 单个 `relay` 帧 base64 长度上限 |
| `relay_rate_bytes_per_min` | `52428800` | 每房间每分钟中继流量上限（50 MiB） |
| `keepalive_timeout_sec` | `60` | 超过该时间无心跳则断开连接 |
| `room_idle_ttl_sec` | `7200` | 房间空闲过期时间（2 小时） |
| `ws_ping_interval_sec` / `ws_ping_timeout_sec` | `20` / `20` | WebSocket 协议层 ping/pong |

## 打包为独立可执行文件

在 Windows 上双击或执行：

```bat
build_exe.bat
```

会生成 `D:\opencode\send\CryptDrop-SignalingServer.exe`，可直接运行：

```bat
D:\opencode\send\CryptDrop-SignalingServer.exe --port 8787
```

## 公网 VPS 部署

1. 准备一台有公网 IP 的 Linux VPS（如 Ubuntu 22.04/24.04），安装 Python 3.10+（推荐 3.14）：

   ```bash
   sudo apt update && sudo apt install -y python3 python3-pip
   pip install websockets
   ```

2. 上传 `signaling_server.py`（可选 `config.example.json` 改名为 `config.json`），用 systemd 托管：

   ```ini
   # /etc/systemd/system/cryptdrop-signaling.service
   [Unit]
   Description=CryptDrop Signaling Server
   After=network-online.target

   [Service]
   Type=simple
   User=nobody
   WorkingDirectory=/opt/cryptdrop-signaling
   ExecStart=/usr/bin/python3 /opt/cryptdrop-signaling/signaling_server.py --config /opt/cryptdrop-signaling/config.json
   Restart=always
   RestartSec=3
   NoNewPrivileges=true

   [Install]
   WantedBy=multi-user.target
   ```

   ```bash
   sudo systemctl daemon-reload
   sudo systemctl enable --now cryptdrop-signaling
   sudo systemctl status cryptdrop-signaling
   ```

3. 防火墙只放行业务端口 **8787**（TCP）：

   ```bash
   # UFW
   sudo ufw allow 8787/tcp
   sudo ufw enable
   # 或 firewalld
   sudo firewall-cmd --permanent --add-port=8787/tcp
   sudo firewall-cmd --reload
   ```

   云厂商安全组（阿里云 / 腾讯云 / AWS / Vultr 等）同样需要放行 TCP 8787；如配置 WSS 反向代理，可只对外放行 443，并让本机 8787 仅监听 `127.0.0.1`。

## 强烈建议：nginx 反向代理 + WSS

移动网络、企业 Wi-Fi 常拦截明文 WebSocket，且明文信令会暴露设备名、IP 候选等元数据。建议用 nginx 终止 TLS 并提供 `wss://`：

```nginx
server {
    listen 443 ssl http2;
    server_name drop.example.com;

    ssl_certificate     /etc/letsencrypt/live/drop.example.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/drop.example.com/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;

    location /signaling {
        proxy_pass http://127.0.0.1:8787;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_read_timeout 120s;
        proxy_send_timeout 120s;
        proxy_buffering off;
    }

    location = /health {
        proxy_pass http://127.0.0.1:8787/health;
        access_log off;
    }
}
```

此时配置服务器只监听本机：`--host 127.0.0.1 --port 8787`，客户端填写 `wss://drop.example.com`。证书可用 `certbot --nginx` 免费签发。

## 安全说明

- **端到端加密**：文件明文只在发送端加密、接收端解密；密钥（口令、X25519 私钥、预共享密钥）从不上传到信令服务器。服务器仅按 `to` 转发 `signal` 元数据与 base64 密文 UDP 包。
- **可见元数据**：房间码、设备名、公网 IP / STUN 候选对信令服务器可见；使用 WSS 可防止链路窃听与篡改。
- **房间隔离**：房间码为 6 位大写字母数字（去除易混淆的 `0O1I`），每房间最多 2 个设备，第三个收到 `{"t":"error","msg":"room full"}`；服务端校验 `room` 与 `to` 归属，只向同房另一成员转发。
- **资源防护**：单帧 base64 ≤ 180000 字符、单房间中继限速 50 MiB/分钟、心跳 60s 超时断线、空闲房间 2 小时清理。
- **日志**：仅记录房间码、在线设备数和累计中继字节数，不记录设备名、peer ID、信令内容或密文；生产环境建议限制日志文件访问权限并定期轮转。
- **密钥协商验证**：`ecdh` 模式务必核对 6 位安全码（SAS）或二维码；`password` 模式建议使用 ≥ 12 位随机口令；`preshared` 模式需通过离线安全渠道交换密钥。
- 公网部署时不要把数据库、调试端口或管理接口暴露在外网，仅开放 8787（或直接仅开放 443 WSS）。

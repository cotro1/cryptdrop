# -*- coding: utf-8 -*-
"""CryptDrop 信令服务器图形化控制面板（Tkinter，无需额外依赖）。

功能：
- 一键启动 / 停止信令服务（优先调用同目录打包好的 CryptDrop-SignalingServer.exe）
- 实时显示监听地址、房间数、在线设备数、累计中继密文字节
- 实时服务日志、复制连接地址、浏览器打开健康检查
"""
from __future__ import annotations

import json
import os
import queue
import socket
import subprocess
import sys
import threading
import tkinter as tk
from pathlib import Path
from tkinter import messagebox, ttk
from urllib.request import urlopen

def _app_dir() -> Path:
    """程序所在目录。PyInstaller onefile 下 __file__ 在临时解包目录里，必须用 sys.executable。"""
    if getattr(sys, "frozen", False):
        return Path(sys.executable).resolve().parent
    return Path(__file__).resolve().parent


BASE_DIR = _app_dir()


def _candidate_dirs() -> list[Path]:
    dirs: list[Path] = [BASE_DIR]
    for d in (BASE_DIR / "signaling", BASE_DIR / "release", BASE_DIR.parent, Path.cwd()):
        if d not in dirs:
            dirs.append(d)
    return dirs


def find_backend() -> list[str] | None:
    """按优先级定位信令服务端，返回不含 --host/--port 的启动命令前缀。"""
    exe_names = ["CryptDrop-SignalingServer.exe"] if os.name == "nt" else [
        "CryptDrop-SignalingServer", "CryptDrop-SignalingServer.exe"]
    for d in _candidate_dirs():
        for name in exe_names:
            p = d / name
            if p.is_file():
                return [str(p)]
        if not getattr(sys, "frozen", False):
            # 源码方式运行时才可用当前 Python 解释器直接跑脚本
            for py in (d / "signaling_server.py", d / "signaling" / "signaling_server.py"):
                if py.is_file():
                    return [sys.executable, str(py)]
    return None


class ServerGui:
    def __init__(self, root: tk.Tk):
        self.root = root
        self.root.title("CryptDrop 信令服务器 · 图形控制台")
        self.root.geometry("780x560")
        self.root.minsize(660, 480)

        self.proc: subprocess.Popen | None = None
        self.log_q: queue.Queue[str] = queue.Queue()
        self.running = False

        style = ttk.Style()
        try:
            style.theme_use("clam")
        except tk.TclError:
            pass

        self._build_ui()
        self.root.protocol("WM_DELETE_WINDOW", self._on_close)
        self.root.after(200, self._poll)
        self.root.after(1000, self._poll_health)

    def _build_ui(self):
        outer = ttk.Frame(self.root, padding=16)
        outer.pack(fill=tk.BOTH, expand=True)

        # 标题栏
        header = ttk.Frame(outer)
        header.pack(fill=tk.X, pady=(0, 14))
        ttk.Label(header, text="🔐 CryptDrop 信令控制台",
                  font=("Segoe UI", 16, "bold")).pack(side=tk.LEFT)
        self.status_lbl = ttk.Label(header, text="● 未启动", foreground="#888888",
                                    font=("Segoe UI", 10, "bold"))
        self.status_lbl.pack(side=tk.RIGHT)

        # 配置区
        cfg = ttk.LabelFrame(outer, text=" 监听配置 ", padding=12)
        cfg.pack(fill=tk.X, pady=(0, 12))

        ttk.Label(cfg, text="监听地址：").grid(row=0, column=0, sticky="w", padx=(0, 6))
        self.host_var = tk.StringVar(value="0.0.0.0")
        ttk.Entry(cfg, textvariable=self.host_var, width=18).grid(row=0, column=1, sticky="w")

        ttk.Label(cfg, text="端口：").grid(row=0, column=2, sticky="w", padx=(18, 6))
        self.port_var = tk.StringVar(value="8787")
        ttk.Entry(cfg, textvariable=self.port_var, width=10).grid(row=0, column=3, sticky="w")

        self.start_btn = ttk.Button(cfg, text="▶ 启动服务", command=self.start)
        self.start_btn.grid(row=0, column=4, padx=(24, 6))
        self.stop_btn = ttk.Button(cfg, text="■ 停止服务", command=self.stop, state=tk.DISABLED)
        self.stop_btn.grid(row=0, column=5)
        cfg.columnconfigure(6, weight=1)

        # 连接信息
        info = ttk.LabelFrame(outer, text=" 客户端填写的信令地址 ", padding=12)
        info.pack(fill=tk.X, pady=(0, 12))
        self.addr_var = tk.StringVar(value="ws://<本机IP>:8787")
        ttk.Entry(info, textvariable=self.addr_var, font=("Consolas", 11),
                  state="readonly").pack(side=tk.LEFT, fill=tk.X, expand=True, padx=(0, 8))
        ttk.Button(info, text="复制地址", command=self.copy_addr).pack(side=tk.LEFT, padx=(0, 6))
        ttk.Button(info, text="健康检查", command=self.open_health).pack(side=tk.LEFT)

        # 统计卡片
        stats = ttk.Frame(outer)
        stats.pack(fill=tk.X, pady=(0, 12))
        self.stat_vars = {}
        for i, (key, title) in enumerate([("rooms", "活跃房间"), ("peers", "在线设备"),
                                          ("relayedBytes", "中继密文"), ("uptime", "运行时长")]):
            card = ttk.LabelFrame(stats, text=f" {title} ", padding=10)
            card.grid(row=0, column=i, sticky="ew", padx=(0, 8) if i < 3 else 0)
            stats.columnconfigure(i, weight=1)
            var = tk.StringVar(value="0")
            self.stat_vars[key] = var
            ttk.Label(card, textvariable=var, font=("Segoe UI", 14, "bold")).pack()

        # 日志区
        log_frame = ttk.LabelFrame(outer, text=" 服务日志（仅记录房间与流量摘要，不含明文/密钥） ", padding=8)
        log_frame.pack(fill=tk.BOTH, expand=True)
        self.log_text = tk.Text(log_frame, height=14, wrap=tk.WORD, font=("Consolas", 10),
                                bg="#1b1f24", fg="#d6e2e8", insertbackground="#d6e2e8")
        scroll = ttk.Scrollbar(log_frame, orient=tk.VERTICAL, command=self.log_text.yview)
        self.log_text.configure(yscrollcommand=scroll.set)
        self.log_text.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)
        scroll.pack(side=tk.RIGHT, fill=tk.Y)

        footer = ttk.Label(outer, text="提示：部署到公网 VPS 并放行 TCP 端口；公网建议使用 wss:// 反向代理。",
                           foreground="#666666")
        footer.pack(anchor="w", pady=(8, 0))

    def _append_log(self, text: str):
        self.log_text.insert(tk.END, text.rstrip() + "\n")
        self.log_text.see(tk.END)
        if int(self.log_text.index("end-1c").split(".")[0]) > 500:
            self.log_text.delete("1.0", "200.0")

    def _pump(self, pipe, tag: str):
        try:
            for line in iter(pipe.readline, ""):
                if line.strip():
                    self.log_q.put(f"[{tag}] {line}")
        except (ValueError, OSError):
            pass
        finally:
            try:
                pipe.close()
            except OSError:
                pass

    def start(self):
        if self.running:
            return
        host = self.host_var.get().strip() or "0.0.0.0"
        try:
            port = int(self.port_var.get().strip())
            if not (1 <= port <= 65535):
                raise ValueError
        except ValueError:
            messagebox.showerror("端口无效", "请输入 1-65535 之间的端口号")
            return

        base = find_backend()
        if base is None:
            searched = "\n".join(f"  · {d}" for d in _candidate_dirs())
            messagebox.showerror(
                "缺少服务程序",
                "未找到 CryptDrop-SignalingServer.exe（或 signaling_server.py）。\n"
                "请把 CryptDrop-SignalingServer.exe 与本程序放在同一目录后重试。\n\n"
                f"已查找的目录：\n{searched}",
            )
            return
        cmd = base + ["--host", host, "--port", str(port)]

        creation = subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0
        try:
            self.proc = subprocess.Popen(
                cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                text=True, encoding="utf-8", errors="replace",
                creationflags=creation,
            )
        except OSError as e:
            messagebox.showerror("启动失败", str(e))
            return

        threading.Thread(target=self._pump, args=(self.proc.stdout, "INFO"), daemon=True).start()
        threading.Thread(target=self._pump, args=(self.proc.stderr, "LOG"), daemon=True).start()
        self.running = True
        self.start_btn.configure(state=tk.DISABLED)
        self.stop_btn.configure(state=tk.NORMAL)
        self.host_var.set(host)
        self.port_var.set(str(port))
        self.status_lbl.configure(text="● 运行中", foreground="#0f9d58")
        self._append_log(f"已启动信令服务：{host}:{port}")

        display_host = "127.0.0.1" if host in ("0.0.0.0", "::") else host
        if display_host == "127.0.0.1":
            try:
                s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
                s.connect(("8.8.8.8", 80))
                display_host = s.getsockname()[0]
                s.close()
            except OSError:
                pass
        self.addr_var.set(f"ws://{display_host}:{port}")

    def stop(self):
        self.running = False
        if self.proc and self.proc.poll() is None:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                self.proc.kill()
        self.proc = None
        self.start_btn.configure(state=tk.NORMAL)
        self.stop_btn.configure(state=tk.DISABLED)
        self.status_lbl.configure(text="● 未启动", foreground="#888888")
        for k in ("rooms", "peers", "relayedBytes", "uptime"):
            self.stat_vars[k].set("0")
        self._append_log("服务已停止")

    def copy_addr(self):
        self.root.clipboard_clear()
        self.root.clipboard_append(self.addr_var.get())
        self._append_log("已复制信令地址到剪贴板")

    def open_health(self):
        import webbrowser
        port = self.port_var.get().strip()
        webbrowser.open(f"http://127.0.0.1:{port}/health")

    def _poll(self):
        try:
            while True:
                self._append_log(self.log_q.get_nowait())
        except queue.Empty:
            pass
        if self.proc is not None and self.proc.poll() is not None and self.running:
            self.running = False
            self.start_btn.configure(state=tk.NORMAL)
            self.stop_btn.configure(state=tk.DISABLED)
            self.status_lbl.configure(text="● 进程已退出", foreground="#d93025")
            self._append_log("信令服务进程意外退出")
        self.root.after(250, self._poll)

    def _poll_health(self):
        if self.running:
            port = self.port_var.get().strip()
            try:
                with urlopen(f"http://127.0.0.1:{port}/health", timeout=1) as resp:
                    data = json.loads(resp.read().decode("utf-8"))
                self.stat_vars["rooms"].set(str(data.get("rooms", 0)))
                self.stat_vars["peers"].set(str(data.get("peers", 0)))
                rb = data.get("relayedBytes", 0)
                self.stat_vars["relayedBytes"].set(
                    f"{rb / 1048576:.1f} MB" if rb >= 1048576 else f"{rb / 1024:.1f} KB" if rb >= 1024 else f"{rb} B"
                )
            except Exception:
                pass
        self.root.after(1200, self._poll_health)

    def _on_close(self):
        self.stop()
        self.root.destroy()


def main():
    if "--selftest" in sys.argv:
        # 自检：退出码 0 表示能找到信令服务端
        sys.exit(0 if find_backend() else 2)
    root = tk.Tk()
    ServerGui(root)
    root.mainloop()


if __name__ == "__main__":
    main()

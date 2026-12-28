#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""CryptDrop signaling server (protocol v1).

Implements the JSON WebSocket signaling contract in docs/PROTOCOL.md:
room discovery, NAT-hole-punching coordination, and (optional) ciphertext relay.

The server NEVER sees plaintext or keys: it only forwards opaque JSON `signal`
payloads and base64-encoded encrypted UDP packets (`relay`). Logs contain only
room codes, peer counts, and relayed byte counts.

Requires Python 3.10+ (tested on Python 3.14) and `websockets`.
"""

from __future__ import annotations

import argparse
import asyncio
import base64
import binascii
import json
import logging
import re
import secrets
import sys
import time
from collections import deque
from dataclasses import dataclass, field
from http import HTTPStatus
from pathlib import Path
from typing import Any

from websockets.asyncio.server import ServerConnection, serve
from websockets.datastructures import Headers
from websockets.exceptions import ConnectionClosed, WebSocketException
from websockets.http11 import Request, Response

# --------------------------------------------------------------------------- #
# Constants (matching docs/PROTOCOL.md)
# --------------------------------------------------------------------------- #

# Room code: 6 uppercase alphanumeric chars, excluding ambiguous 0/O/1/I.
ROOM_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
ROOM_RE = re.compile(r"^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$")
# peerId: 16 random bytes as uppercase hex (32 chars); accept lowercase hex too.
PEER_RE = re.compile(r"^[0-9A-Fa-f]{32}$")

MAX_PEERS_PER_ROOM = 2
MAX_RELAY_B64_CHARS = 180_000
RELAY_RATE_BYTES_PER_MIN = 50 * 1024 * 1024  # 50 MiB / room / minute
RELAY_RATE_WINDOW_SEC = 60.0
KEEPALIVE_TIMEOUT_SEC = 60.0
ROOM_IDLE_TTL_SEC = 2 * 60 * 60  # 2 hours
WS_PING_INTERVAL_SEC = 20.0
WS_PING_TIMEOUT_SEC = 20.0
WS_MAX_FRAME_BYTES = 256 * 1024  # room for MAX_RELAY_B64_CHARS + JSON envelope
MAX_TEXT_MESSAGE_CHARS = 256 * 1024
MAX_SIGNAL_DATA_BYTES = 128 * 1024
MAX_NAME_CHARS = 64
REAPER_INTERVAL_SEC = 5.0
SEND_TIMEOUT_SEC = 5.0

WS_PATH = "/signaling"
ALT_WS_PATH = "/"
HEALTH_PATH = "/health"

log = logging.getLogger("cryptdrop.signaling")
# Keep websockets' own access/debug logs quiet; only our room/peer/byte summaries are logged.
ws_log = logging.getLogger("cryptdrop.ws")
ws_log.setLevel(logging.WARNING)


# --------------------------------------------------------------------------- #
# Configuration
# --------------------------------------------------------------------------- #


@dataclass
class Config:
    host: str = "0.0.0.0"
    port: int = 8787
    health: bool = True
    max_relay_b64_chars: int = MAX_RELAY_B64_CHARS
    relay_rate_bytes_per_min: int = RELAY_RATE_BYTES_PER_MIN
    keepalive_timeout_sec: float = KEEPALIVE_TIMEOUT_SEC
    room_idle_ttl_sec: float = ROOM_IDLE_TTL_SEC
    ws_ping_interval_sec: float = WS_PING_INTERVAL_SEC
    ws_ping_timeout_sec: float = WS_PING_TIMEOUT_SEC

    @classmethod
    def from_file(cls, path: str | Path) -> "Config":
        data = json.loads(Path(path).read_text(encoding="utf-8"))
        if not isinstance(data, dict):
            raise ValueError("config root must be a JSON object")
        allowed = set(cls.__dataclass_fields__)
        unknown = set(data) - allowed
        if unknown:
            raise ValueError(f"unknown config keys: {', '.join(sorted(unknown))}")
        cfg = cls(**data)
        cfg.validate()
        return cfg

    def validate(self) -> None:
        if not (0 <= self.port <= 65535):
            raise ValueError("port must be between 0 and 65535")
        if self.max_relay_b64_chars <= 0 or self.max_relay_b64_chars > 1_000_000:
            raise ValueError("max_relay_b64_chars out of range")
        if self.relay_rate_bytes_per_min <= 0:
            raise ValueError("relay_rate_bytes_per_min must be positive")
        if self.keepalive_timeout_sec <= 0 or self.room_idle_ttl_sec <= 0:
            raise ValueError("timeout values must be positive")


# --------------------------------------------------------------------------- #
# State
# --------------------------------------------------------------------------- #


@dataclass
class Peer:
    ws: ServerConnection
    peer_id: str
    name: str
    room: str
    last_seen: float = field(default_factory=time.monotonic)


@dataclass
class Room:
    code: str
    peers: dict[str, Peer] = field(default_factory=dict)
    last_activity: float = field(default_factory=time.monotonic)
    # Sliding 60s window for relay bandwidth accounting (decoded byte sizes).
    relay_window: deque[tuple[float, int]] = field(default_factory=deque)


def generate_room_code() -> str:
    """Return a sample room code from the protocol's unambiguous alphabet."""
    return "".join(secrets.choice(ROOM_ALPHABET) for _ in range(6))


class SignalingServer:
    """In-memory room registry and JSON protocol dispatcher (single event loop)."""

    def __init__(self, cfg: Config) -> None:
        self.cfg = cfg
        self.rooms: dict[str, Room] = {}
        self.total_relayed_bytes = 0
        self._reaper_task: asyncio.Task[None] | None = None

    # -- HTTP --------------------------------------------------------------- #

    def process_request(self, connection: ServerConnection, request: Request):
        """Serve plain HTTP GET /health on the same port; gate WS upgrade paths."""
        path = request.path
        if path == HEALTH_PATH:
            if not self.cfg.health:
                return self._http_response(HTTPStatus.NOT_FOUND, b'{"error":"not found"}')
            if request.method != "GET":
                return self._http_response(
                    HTTPStatus.METHOD_NOT_ALLOWED, b'{"error":"method not allowed"}'
                )
            body = json.dumps(
                {
                    "ok": True,
                    "rooms": len(self.rooms),
                    "peers": sum(len(r.peers) for r in self.rooms.values()),
                    "relayedBytes": self.total_relayed_bytes,
                },
                separators=(",", ":"),
            ).encode("utf-8")
            return self._http_response(HTTPStatus.OK, body, json_body=True)

        if path not in (WS_PATH, ALT_WS_PATH):
            return self._http_response(HTTPStatus.NOT_FOUND, b'{"error":"not found"}')
        return None  # allow WebSocket handshake

    @staticmethod
    def _http_response(status: HTTPStatus, body: bytes, json_body: bool = False) -> Response:
        headers = Headers({"Content-Length": str(len(body)), "Cache-Control": "no-store"})
        if json_body:
            headers["Content-Type"] = "application/json; charset=utf-8"
        else:
            headers["Content-Type"] = "text/plain; charset=utf-8"
        return Response(status.value, status.phrase, headers, body)

    # -- Protocol helpers --------------------------------------------------- #

    @staticmethod
    async def _send(peer: Peer, msg: dict[str, Any]) -> bool:
        """Send one JSON text frame; return False if the peer is gone."""
        try:
            await asyncio.wait_for(
                peer.ws.send(json.dumps(msg, separators=(",", ":"), ensure_ascii=False)),
                timeout=SEND_TIMEOUT_SEC,
            )
            return True
        except (ConnectionClosed, WebSocketException, asyncio.TimeoutError, OSError):
            return False

    @staticmethod
    async def _error(ws: ServerConnection, msg: str) -> None:
        try:
            await ws.send(json.dumps({"t": "error", "msg": msg}, separators=(",", ":")))
        except (ConnectionClosed, WebSocketException, OSError):
            pass

    def _other_peer(self, room: Room, peer_id: str) -> Peer | None:
        for pid, p in room.peers.items():
            if pid != peer_id:
                return p
        return None

    async def _detach(self, peer: Peer, notify: bool = True) -> None:
        """Remove a peer from its room and notify the remaining member."""
        room = self.rooms.get(peer.room)
        if room is None or room.peers.get(peer.peer_id) is not peer:
            peer.room = ""
            return
        del room.peers[peer.peer_id]
        peer.room = ""
        room.last_activity = time.monotonic()
        if notify:
            other = self._other_peer(room, peer.peer_id)
            if other is not None:
                await self._send(other, {"t": "peer_left", "peer": peer.peer_id})
        if not room.peers:
            del self.rooms[room.code]
            log.info("room=%s peers=0 (removed idle room)", room.code)
        else:
            log.info("room=%s peers=%d (peer left)", room.code, len(room.peers))

    # -- WebSocket handler ------------------------------------------------- #

    async def handle(self, ws: ServerConnection) -> None:
        """Handle one WebSocket connection from connect to disconnect."""
        peer: Peer | None = None
        try:
            async for raw in ws:
                if peer is not None:
                    peer.last_seen = time.monotonic()
                if len(raw) > MAX_TEXT_MESSAGE_CHARS:
                    await self._error(ws, "message too large")
                    continue
                try:
                    msg = json.loads(raw)
                except (ValueError, UnicodeDecodeError):
                    await self._error(ws, "invalid json")
                    continue
                if not isinstance(msg, dict):
                    await self._error(ws, "invalid message")
                    continue

                mtype = msg.get("t")
                if mtype == "ping":
                    await self._send_raw(ws, {"t": "pong"})
                elif mtype == "join":
                    peer = await self._on_join(ws, msg, peer)
                    if peer is None:
                        return  # room full / bad join; error already sent
                elif mtype == "leave":
                    return  # optional courtesy message sent by the Flutter client
                elif mtype == "signal":
                    await self._on_signal(peer, msg, ws)
                elif mtype == "relay":
                    await self._on_relay(peer, msg, ws)
                else:
                    await self._error(ws, "unknown message type")
        except (ConnectionClosed, WebSocketException):
            pass
        finally:
            if peer is not None:
                await self._detach(peer)

    @staticmethod
    async def _send_raw(ws: ServerConnection, msg: dict[str, Any]) -> None:
        try:
            await ws.send(json.dumps(msg, separators=(",", ":")))
        except (ConnectionClosed, WebSocketException, OSError):
            pass

    async def _on_join(
        self, ws: ServerConnection, msg: dict[str, Any], current: Peer | None
    ) -> Peer | None:
        room_code = msg.get("room")
        peer_id = msg.get("peer")
        name = msg.get("name", "")

        if not isinstance(room_code, str) or not ROOM_RE.fullmatch(room_code):
            await self._error(ws, "invalid room")
            return current
        if not isinstance(peer_id, str) or not PEER_RE.fullmatch(peer_id):
            await self._error(ws, "invalid peer")
            return current
        if not isinstance(name, str):
            await self._error(ws, "invalid name")
            return current
        # Strip control characters and bound length; names are forwarded only.
        name = "".join(ch for ch in name if ch.isprintable())[:MAX_NAME_CHARS]

        # Re-join / room switch for an already-joined connection.
        if current is not None:
            if current.room == room_code and current.peer_id == peer_id:
                current.name = name
                current.last_seen = time.monotonic()
                return current
            await self._detach(current)

        room = self.rooms.get(room_code)
        if room is not None and len(room.peers) >= MAX_PEERS_PER_ROOM:
            await self._error(ws, "room full")
            try:
                await ws.close(code=1008, reason="room full")
            except (ConnectionClosed, WebSocketException, OSError):
                pass
            return None

        if room is None:
            room = Room(code=room_code)
            self.rooms[room_code] = room

        if peer_id in room.peers:
            # Peer ID conflict in the same room: reject the duplicate.
            await self._error(ws, "peer already in room")
            return None

        now = time.monotonic()
        room.last_activity = now
        peer = Peer(ws=ws, peer_id=peer_id, name=name, room=room_code, last_seen=now)
        other = next(iter(room.peers.values()), None)  # at most 1 existing peer
        room.peers[peer_id] = peer

        await self._send(peer, {"t": "welcome", "peer": peer_id, "room": room_code})
        if other is not None:
            await self._send(peer, {"t": "peer", "peer": other.peer_id, "name": other.name})
            await self._send(other, {"t": "peer", "peer": peer.peer_id, "name": peer.name})
        log.info("room=%s peers=%d (peer joined)", room_code, len(room.peers))
        return peer

    async def _on_signal(
        self, peer: Peer | None, msg: dict[str, Any], ws: ServerConnection
    ) -> None:
        if peer is None:
            await self._error(ws, "join first")
            return
        if msg.get("room") != peer.room:
            await self._error(ws, "room mismatch")
            return
        target_id = msg.get("to")
        if not isinstance(target_id, str) or target_id == peer.peer_id:
            await self._error(ws, "invalid target")
            return
        room = self.rooms.get(peer.room)
        if room is None or target_id not in room.peers:
            await self._error(ws, "peer not in room")
            return
        data = msg.get("data")
        if not isinstance(data, dict):
            await self._error(ws, "invalid signal data")
            return
        # Bound signal metadata size (HELLO/params/SAS) independently of relay.
        if len(json.dumps(data, ensure_ascii=False).encode("utf-8")) > MAX_SIGNAL_DATA_BYTES:
            await self._error(ws, "signal data too large")
            return
        room.last_activity = time.monotonic()
        await self._send(room.peers[target_id], {"t": "signal", "from": peer.peer_id, "data": data})

    async def _on_relay(
        self, peer: Peer | None, msg: dict[str, Any], ws: ServerConnection
    ) -> None:
        if peer is None:
            await self._error(ws, "join first")
            return
        if msg.get("room") != peer.room:
            await self._error(ws, "room mismatch")
            return
        target_id = msg.get("to")
        if not isinstance(target_id, str) or target_id == peer.peer_id:
            await self._error(ws, "invalid target")
            return
        seq = msg.get("seq")
        if not isinstance(seq, int) or isinstance(seq, bool) or seq < 0 or seq > 0xFFFFFFFF:
            await self._error(ws, "invalid seq")
            return
        data = msg.get("data")
        if not isinstance(data, str) or len(data) > self.cfg.max_relay_b64_chars:
            await self._error(ws, "relay frame too large")
            return
        try:
            decoded = base64.b64decode(data, validate=True)
        except (binascii.Error, ValueError):
            await self._error(ws, "invalid base64")
            return

        room = self.rooms.get(peer.room)
        if room is None or target_id not in room.peers:
            await self._error(ws, "peer not in room")
            return

        now = time.monotonic()
        # Prune expired entries and enforce 50 MiB/room/minute sliding window.
        cutoff = now - RELAY_RATE_WINDOW_SEC
        while room.relay_window and room.relay_window[0][0] <= cutoff:
            room.relay_window.popleft()
        used = sum(size for _, size in room.relay_window)
        size = len(decoded)
        if used + size > self.cfg.relay_rate_bytes_per_min:
            await self._error(ws, "rate limit exceeded")
            return
        room.relay_window.append((now, size))
        room.last_activity = now

        # Forward verbatim: the server never parses or stores ciphertext payloads.
        ok = await self._send(
            room.peers[target_id],
            {"t": "relay", "from": peer.peer_id, "seq": seq, "data": data},
        )
        if ok:
            self.total_relayed_bytes += size
            log.info("room=%s peers=%d relayedBytes=%d", room.code, len(room.peers), size)

    # -- Maintenance -------------------------------------------------------- #

    async def _reaper(self) -> None:
        """Drop dead connections (>60s idle) and expire rooms (>2h idle)."""
        while True:
            await asyncio.sleep(REAPER_INTERVAL_SEC)
            now = time.monotonic()
            for peer in [p for r in self.rooms.values() for p in list(r.peers.values())]:
                if now - peer.last_seen > self.cfg.keepalive_timeout_sec:
                    room = self.rooms.get(peer.room)
                    log.info(
                        "room=%s peers=%d (keepalive timeout)",
                        peer.room,
                        len(room.peers) if room else 0,
                    )
                    await self._detach(peer, notify=False)
                    try:
                        await peer.ws.close(code=1001, reason="keepalive timeout")
                    except (ConnectionClosed, WebSocketException, OSError):
                        pass
            for code, room in list(self.rooms.items()):
                if now - room.last_activity > self.cfg.room_idle_ttl_sec:
                    del self.rooms[code]
                    log.info("room=%s peers=0 (expired after idle TTL)", code)
            # Periodic aggregate summary (room / peer count / bytes only).
            if self.rooms:
                for room in self.rooms.values():
                    log.info(
                        "room=%s peers=%d relayedBytes=%d",
                        room.code,
                        len(room.peers),
                        sum(s for _, s in room.relay_window),
                    )

    def start_reaper(self) -> None:
        self._reaper_task = asyncio.create_task(self._reaper())

    async def stop(self) -> None:
        if self._reaper_task is not None:
            self._reaper_task.cancel()
            try:
                await self._reaper_task
            except asyncio.CancelledError:
                pass
            self._reaper_task = None


# --------------------------------------------------------------------------- #
# Entry point
# --------------------------------------------------------------------------- #


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="CryptDrop WebSocket signaling server")
    parser.add_argument("--host", default=None, help="listen address (default 0.0.0.0)")
    parser.add_argument("--port", type=int, default=None, help="listen port (default 8787)")
    parser.add_argument("--config", default=None, help="path to config.json")
    return parser.parse_args(argv)


def _safe_print(*args: Any, **kwargs: Any) -> None:
    """Windowed (no-console) builds have no stdout; printing must never crash the server."""
    out = sys.stdout
    if out is None:
        return
    try:
        print(*args, file=out, **kwargs)
    except (OSError, ValueError, AttributeError):
        pass


def print_banner(host: str, port: int, example_room: str) -> None:
    _safe_print("=" * 66, flush=True)
    _safe_print("  CryptDrop Signaling Server  (protocol v1)", flush=True)
    _safe_print(f"  WebSocket : ws://{host}:{port}{WS_PATH}   (also accepts /)", flush=True)
    _safe_print(f"  Health    : http://{host}:{port}{HEALTH_PATH}", flush=True)
    _safe_print(f"  Example room code: {example_room}", flush=True)
    _safe_print("  Ctrl+C to stop", flush=True)
    _safe_print("=" * 66, flush=True)


async def run(cfg: Config) -> None:
    state = SignalingServer(cfg)
    state.start_reaper()
    try:
        async with serve(
            state.handle,
            cfg.host,
            cfg.port,
            process_request=state.process_request,
            ping_interval=cfg.ws_ping_interval_sec,
            ping_timeout=cfg.ws_ping_timeout_sec,
            max_size=WS_MAX_FRAME_BYTES,
            compression="deflate",
            logger=ws_log,
        ) as server:
            # Report the real port when --port 0 is used.
            bound_port = server.sockets[0].getsockname()[1] if server.sockets else cfg.port
            print_banner(cfg.host, bound_port, generate_room_code())
            await server.serve_forever()
    finally:
        await state.stop()


def main() -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    if hasattr(sys.stderr, "reconfigure"):
        sys.stderr.reconfigure(encoding="utf-8", errors="replace")
    if sys.stderr is None:
        # Windowed/silent build: no console; drop log output instead of failing on writes.
        logging.basicConfig(level=logging.CRITICAL + 1, handlers=[logging.NullHandler()])
    else:
        logging.basicConfig(
            level=logging.INFO,
            format="%(asctime)s %(levelname)s [signaling] %(message)s",
            datefmt="%Y-%m-%d %H:%M:%S",
        )
    args = parse_args()
    cfg = Config.from_file(args.config) if args.config else Config()
    if args.host is not None:
        cfg.host = args.host
    if args.port is not None:
        cfg.port = args.port
    try:
        cfg.validate()
        asyncio.run(run(cfg))
    except KeyboardInterrupt:
        _safe_print("\nShutting down gracefully...", flush=True)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        log.error("startup failed: %s", exc)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

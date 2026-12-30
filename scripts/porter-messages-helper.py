#!/usr/bin/env python3
"""Owner-only local Messages read-only helper for Porter.

Runs under launchd (local.porter.broker) on a 0700-directory / 0600 Unix domain socket
(~/Library/Application Support/Porter/porter.sock) and verifies peer UID via LOCAL_PEERCRED.
Reads ~/Library/Messages/chat.db in strict read-only URI mode (?mode=ro).
Never logs, prints, or persists raw message bodies, phone numbers, handles, or OTP codes.
"""

from contextlib import closing
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import socket
import sqlite3
import struct
import sys
import time

APPLE_EPOCH_OFFSET = 978307200  # 2001-01-01T00:00:00Z
SOL_LOCAL = 0
LOCAL_PEERCRED = 0x001

PUBLIC_BRANDS = {
    "ring", "vercel", "github", "google", "apple", "openai", "anthropic", "claude",
    "cursor", "openrouter", "muse", "devin", "grok", "stripe", "link", "discord",
    "poke", "wabi", "hark", "pally", "notion", "linear", "shopify", "shop", "amazon",
    "roblox", "plaud", "wispr", "granola", "uber", "lyft", "cloudflare", "tailscale",
}
_PUBLIC_BRAND_RES = [(brand, re.compile(rf"\b{re.escape(brand)}\b")) for brand in sorted(PUBLIC_BRANDS)]
_OTP_PATTERNS_6_TO_8 = [
    re.compile(r"(?i)(?:verification|security|log[- ]?in|sign[- ]?in|one[- ]?time|passcode|otp|auth|confirm)[^0-9]{0,32}\b(\d{6,8})\b"),
    re.compile(r"(?i)\b(\d{6,8})\b[^0-9\n]{0,36}\b(?:verification|security|log[- ]?in|sign[- ]?in|one[- ]?time|passcode|otp|code)\b"),
    re.compile(r"(?i)\bcode\s*(?:is|:)?\s*(\d{6,8})\b"),
    re.compile(r"\b(\d{6})\b"),
]
_OTP_PATTERN_4_TO_5 = re.compile(r"(?i)\b(?:code|otp|pin|passcode)\s*(?:is|:)\s*(\d{4,5})\b")
_CALENDAR_YEAR_RE = re.compile(r"^(?:19|20)\d{2}$")


def decode_attributed_body(blob):
    """Extract UTF-8 NSString payload from Messages attributedBody blob."""
    if not blob:
        return ""
    data = bytes(blob)
    prefix = b"NSString\x01\x94\x84\x01+"
    idx = data.find(prefix)
    if idx < 0:
        return ""
    data = data[idx + len(prefix):]
    if not data:
        return ""
    n = data[0]
    count = {129: 2, 130: 4}.get(n, 0)
    size = int.from_bytes(data[1:1 + count], "little") if count else n
    if not 0 < size <= len(data) - count - 1:
        return ""
    try:
        return data[1 + count:1 + count + size].decode("utf-8", errors="ignore")
    except Exception:
        return ""


def apple_date_to_unix(val):
    if not val:
        return 0.0
    v = float(val)
    # macOS Ventura+ stores nanoseconds since 2001-01-01; older versions stored seconds.
    if v > 1e12:
        v = v / 1e9
    return v + APPLE_EPOCH_OFFSET


def extract_otp(text):
    for rx in _OTP_PATTERNS_6_TO_8:
        m = rx.search(text)
        if m:
            return m.group(1)
    # 4-5 digit OTP only when explicitly labeled and not a calendar year (1900-2099).
    m4 = _OTP_PATTERN_4_TO_5.search(text)
    if m4 and not _CALENDAR_YEAR_RE.match(m4.group(1)):
        return m4.group(1)
    return None


def clean_recipient_id(raw):
    val = str(raw or "").strip()
    if len(val) > 2 and val[1] == ":" and val[0] in ("P", "E", "p", "e"):
        val = val[2:].strip()
    return val


def open_chat_db():
    path = Path.home() / "Library" / "Messages" / "chat.db"
    return closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=2.0))


def check_peer_uid(conn):
    try:
        # struct xucred on macOS: cr_version (I), cr_uid (I), cr_ngroups (h), ...
        raw = conn.getsockopt(SOL_LOCAL, LOCAL_PEERCRED, 76)
        _, peer_uid = struct.unpack_from("II", raw, 0)
        return peer_uid == os.getuid()
    except OSError:
        return False


def handle_request(req):
    op = req.get("op")
    if op == "ping":
        return {"ok": True, "pid": os.getpid()}

    if op == "baseline":
        try:
            with open_chat_db() as c:
                row = c.execute("SELECT coalesce(max(ROWID), 0) FROM message").fetchone()
                return {"ok": True, "max_rowid": int(row[0] or 0)}
        except sqlite3.Error as exc:
            return {"ok": False, "error": f"chat_db_unavailable:{type(exc).__name__}"}

    if op == "primary_recipient":
        try:
            with open_chat_db() as c:
                row = c.execute(
                    """SELECT coalesce(nullif(destination_caller_id, ''), nullif(account_login, ''), nullif(account, ''), '')
                       FROM message
                       WHERE is_from_me = 0 AND error = 0
                         AND service IN ('SMS', 'iMessage')
                         AND coalesce(nullif(destination_caller_id, ''), nullif(account_login, ''), nullif(account, ''), '') != ''
                       ORDER BY ROWID DESC LIMIT 1"""
                ).fetchone()
                return {"ok": True, "recipient_raw": clean_recipient_id(row[0] if row else "")}
        except sqlite3.Error as exc:
            return {"ok": False, "error": f"chat_db_unavailable:{type(exc).__name__}"}

    if op == "public_otp_brands":
        # Non-secret diagnostic: checks ONLY whether public allowlisted service brand names
        # appear in recent verification messages. Never returns text, handles, or codes.
        limit = min(max(int(req.get("limit", 400)), 10), 1500)
        matched = {}
        try:
            with open_chat_db() as c:
                rows = c.execute(
                    """SELECT m.service, m.date, m.text, m.attributedBody
                       FROM message m
                       WHERE m.is_from_me = 0 AND m.error = 0
                         AND m.associated_message_type = 0 AND m.is_system_message = 0
                         AND m.service IN ('SMS', 'iMessage')
                       ORDER BY m.ROWID DESC LIMIT ?""",
                    (limit,),
                ).fetchall()
            for service, dt, text, body in rows:
                msg_text = (text or decode_attributed_body(body) or "").strip()
                if not msg_text or not extract_otp(msg_text):
                    continue
                low = msg_text.lower()
                for brand, brand_rx in _PUBLIC_BRAND_RES:
                    if brand_rx.search(low):
                        prev = matched.get(brand, {"service": service, "count": 0, "latest_unix": 0.0})
                        ts = apple_date_to_unix(dt)
                        prev["count"] += 1
                        if ts > prev["latest_unix"]:
                            prev["latest_unix"] = ts
                            prev["service"] = service
                        matched[brand] = prev
            return {"ok": True, "brands": matched}
        except sqlite3.Error as exc:
            return {"ok": False, "error": f"chat_db_unavailable:{type(exc).__name__}"}

    if op == "poll_otp":
        after_rowid = int(req.get("after_rowid", 0))
        not_before_unix = float(req.get("not_before_unix", 0.0))
        brand_keywords = [str(k).lower() for k in (req.get("brand_keywords") or []) if str(k).strip()]
        brand_keyword_res = [(kw, re.compile(rf"\b{re.escape(kw)}\b")) for kw in brand_keywords]
        allow_from_me = bool(req.get("allow_from_me", False))
        candidates = []
        try:
            with open_chat_db() as c:
                rows = c.execute(
                    """SELECT m.ROWID, m.guid, m.date, m.is_from_me, m.service, m.text, m.attributedBody,
                              coalesce(h.id, '') as handle_id,
                              coalesce(nullif(m.destination_caller_id, ''), nullif(m.account_login, ''), nullif(m.account, ''), '') as dest_id
                       FROM message m
                       LEFT JOIN handle h ON h.ROWID = m.handle_id
                       WHERE m.ROWID > ? AND m.error = 0
                         AND m.associated_message_type = 0 AND m.is_system_message = 0
                         AND m.service IN ('SMS', 'iMessage')
                       ORDER BY m.ROWID ASC LIMIT 80""",
                    (after_rowid,),
                ).fetchall()
            for rowid, guid, dt, is_from_me, service, text, body, handle_id, dest_id in rows:
                if is_from_me and not allow_from_me:
                    continue
                received_unix = apple_date_to_unix(dt)
                if not_before_unix and received_unix < (not_before_unix - 10.0):
                    continue
                msg_text = (text or decode_attributed_body(body) or "").strip()
                if not msg_text:
                    continue
                code = extract_otp(msg_text)
                if not code:
                    continue
                low = (msg_text + " " + (handle_id or "")).lower()
                matched_brand = None
                for kw, kw_rx in brand_keyword_res:
                    if kw_rx.search(low):
                        matched_brand = kw
                        break
                if brand_keywords and not matched_brand:
                    continue
                candidates.append({
                    "rowid": int(rowid),
                    "message_id": str(guid or f"rowid:{rowid}"),
                    "received_unix": received_unix,
                    "service": str(service or "SMS"),
                    "sender_brand": matched_brand or "matched",
                    "recipient_raw": clean_recipient_id(dest_id),
                    "is_from_me": bool(is_from_me),
                    "code": code,
                })
            return {"ok": True, "candidates": candidates}
        except sqlite3.Error as exc:
            return {"ok": False, "error": f"chat_db_unavailable:{type(exc).__name__}"}

    return {"ok": False, "error": "unknown_op"}


def serve(sock_path: Path):
    sock_path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    os.chmod(sock_path.parent, 0o700)
    if sock_path.exists():
        sock_path.unlink()

    server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    server.bind(str(sock_path))
    os.chmod(sock_path, 0o600)
    server.listen(16)
    server.settimeout(1.0)

    stopping = False

    def _stop(_sig, _frame):
        nonlocal stopping
        stopping = True

    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)

    try:
        while not stopping:
            try:
                conn, _ = server.accept()
            except socket.timeout:
                continue
            with conn:
                if not check_peer_uid(conn):
                    conn.sendall(b'{"ok":false,"error":"unauthorized_peer"}\n')
                    continue
                conn.settimeout(5.0)
                buf = b""
                while b"\n" not in buf and len(buf) < 65536:
                    chunk = conn.recv(4096)
                    if not chunk:
                        break
                    buf += chunk
                try:
                    req = json.loads(buf.decode("utf-8").strip() or "{}")
                    resp = handle_request(req)
                except Exception:
                    resp = {"ok": False, "error": "invalid_request"}
                conn.sendall((json.dumps(resp) + "\n").encode("utf-8"))
    finally:
        server.close()
        try:
            sock_path.unlink(missing_ok=True)
        except OSError:
            pass


if __name__ == "__main__":
    default_sock = Path.home() / "Library" / "Application Support" / "Porter" / "porter.sock"
    sock = Path(sys.argv[1]) if len(sys.argv) > 1 else default_sock
    serve(sock)

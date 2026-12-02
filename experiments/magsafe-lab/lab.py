#!/usr/bin/env python3
"""
MagSafe 3 Agent LED + Clamshell No-Sleep Experiment Lab
Requires root (sudo) for:
  1. pmset -a disablesleep 1/0
  2. SMC ACLC writes via ./magsafe_led
"""

import argparse
import http.server
import json
import os
import signal
import subprocess
import sys
import threading
import time
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent
LED_BIN = BASE_DIR / "magsafe_led"

# Zero-conflict software-driven ACLC patterns (never mimics native solid orange/green or pure-amber fault blink)
STATE_PATTERNS = {
    "idle": [("system", 2.0)],
    # 绿色双闪心跳：Agent 正在安心干活，合盖后电脑未休眠
    "working": [
        ("green", 0.42),
        ("off", 0.38),
        ("green", 0.42),
        ("off", 1.80),
    ],
    # 绿色轻快三连闪：Agent 等待决策/审批
    "waiting": [
        ("green", 0.38),
        ("off", 0.35),
        ("green", 0.38),
        ("off", 0.35),
        ("green", 0.38),
        ("off", 1.40),
    ],
    # 绿 ↔ 橙 慢速交替：任务已完成
    "done": [
        ("green", 1.10),
        ("orange", 1.10),
    ],
    # 橙 ↔ 绿 快速交替：报错/异常（给足 SMC 切色冗余，避免被误认为充电头故障）
    "error": [
        ("orange", 0.45),
        ("green", 0.45),
    ],
}

current_state = "idle"
state_lock = threading.Lock()
stop_event = threading.Event()
caffeinate_proc = None


def run_cmd(args, check=False):
    return subprocess.run(args, capture_output=True, text=True, check=check)


def is_lid_closed() -> bool:
    res = run_cmd(["ioreg", "-r", "-k", "AppleClamshellState", "-d", "4"])
    return '"AppleClamshellState" = Yes' in res.stdout


def set_led(mode: str):
    if not LED_BIN.exists():
        print(f"[ERROR] Missing binary: {LED_BIN}", file=sys.stderr)
        return
    res = run_cmd([str(LED_BIN), mode])
    if res.returncode != 0:
        print(f"[WARN] magsafe_led {mode} failed: {res.stderr.strip()}", file=sys.stderr)


def enable_no_clamshell_sleep():
    global caffeinate_proc
    print("🔒 关闭系统合盖休眠 (pmset -a disablesleep 1 + caffeinate -s)...")
    res = run_cmd(["pmset", "-a", "disablesleep", "1"])
    if res.returncode != 0:
        print(f"[ERROR] pmset failed: {res.stderr.strip()}", file=sys.stderr)
        sys.exit(1)
    caffeinate_proc = subprocess.Popen(["caffeinate", "-s"])


def cleanup(*_args):
    if stop_event.is_set():
        return
    stop_event.set()
    print("\n🧹 正在安全恢复系统设置...")
    if caffeinate_proc and caffeinate_proc.poll() is None:
        caffeinate_proc.terminate()
    run_cmd(["pmset", "-a", "disablesleep", "0"])
    set_led("system")
    print("✅ 已恢复：合盖休眠 (disablesleep=0) & MagSafe 系统默认充电指示灯 (ACLC=0x00)")


def led_worker(lid_only: bool):
    last_lid = None
    last_hw_mode = None
    while not stop_event.is_set():
        lid = is_lid_closed()
        if lid != last_lid:
            print(f"💻 屏幕盖状态变化: {'已合盖 (Closed)' if lid else '已打开 (Open)'}", flush=True)
            last_lid = lid

        with state_lock:
            st = current_state

        if lid_only and not lid:
            if last_hw_mode != "system":
                set_led("system")
                last_hw_mode = "system"
            stop_event.wait(0.5)
            continue

        pattern = STATE_PATTERNS.get(st, STATE_PATTERNS["idle"])
        for mode, duration in pattern:
            if stop_event.is_set():
                break
            # Re-check if state changed mid-pattern
            with state_lock:
                if current_state != st:
                    break
            if lid_only and not is_lid_closed():
                break
            set_led(mode)
            last_hw_mode = mode
            stop_event.wait(duration)


def run_demo(lid_only: bool):
    global current_state
    sequence = [
        ("working", "绿色双闪心跳 — Agent 正在运行中", 8),
        ("waiting", "绿↔橙慢速交替 — Agent 等待人工审批", 8),
        ("done", "绿色轻快三连闪 — Agent 任务已完成", 8),
        ("error", "橙-绿-橙快速警报 — Agent 执行出错", 6),
    ]
    print("\n🎬 进入 Demo 自动演练模式（按 Ctrl+C 随时退出并恢复系统设置）")
    if lid_only:
        print("👉 当前为 --lid-only 模式：请【插上 MagSafe 3 充电线】并【合上电脑盖子】观察指示灯！")
    else:
        print("👉 请【插上 MagSafe 3 充电线】，现在就可以观察指示灯，也可以直接合上盖子测试！")

    t = threading.Thread(target=led_worker, args=(lid_only,), daemon=True)
    t.start()

    try:
        while not stop_event.is_set():
            for st, desc, sec in sequence:
                if stop_event.is_set():
                    break
                with state_lock:
                    current_state = st
                print(f"✨ 状态切换 -> [{st}] {desc} (持续 {sec}s)", flush=True)
                stop_event.wait(sec)
    except KeyboardInterrupt:
        pass


class StateHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        return  # quiet HTTP logs

    def _send_json(self, code, payload):
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        global current_state
        if self.path == "/status":
            with state_lock:
                st = current_state
            self._send_json(200, {"state": st, "lidClosed": is_lid_closed(), "validStates": list(STATE_PATTERNS.keys())})
            return

        if self.path.startswith("/state/"):
            new_state = self.path.split("/state/", 1)[1].strip("/")
            if new_state not in STATE_PATTERNS:
                self._send_json(400, {"error": f"Unknown state '{new_state}'", "validStates": list(STATE_PATTERNS.keys())})
                return
            with state_lock:
                current_state = new_state
            print(f"📡 收到状态指令 -> [{new_state}] (lidClosed={is_lid_closed()})", flush=True)
            self._send_json(200, {"ok": True, "state": new_state, "lidClosed": is_lid_closed()})
            return

        self._send_json(404, {"error": "Use GET /status or GET /state/<name>"})


def run_daemon(port: int, lid_only: bool):
    print(f"\n🚀 本地灯光网关已启动: http://127.0.0.1:{port} (lid_only={lid_only})")
    print("可用测试命令：")
    for st in ("working", "waiting", "done", "error", "idle"):
        print(f"  curl http://127.0.0.1:{port}/state/{st}")
    print("按 Ctrl+C 退出并自动恢复合盖休眠与充电灯。\n", flush=True)

    t = threading.Thread(target=led_worker, args=(lid_only,), daemon=True)
    t.start()

    server = http.server.ThreadingHTTPServer(("127.0.0.1", port), StateHandler)
    server.timeout = 0.5
    try:
        while not stop_event.is_set():
            server.handle_request()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


def main():
    if os.geteuid() != 0:
        print("❌ 请使用 sudo 运行此实验脚本，例如：")
        print(f"   sudo python3 {sys.argv[0]} demo")
        sys.exit(1)

    parser = argparse.ArgumentParser(description="MagSafe 3 + Clamshell No-Sleep Lab")
    parser.add_argument("mode", choices=["demo", "daemon"], default="demo", nargs="?")
    parser.add_argument("--lid-only", action="store_true", help="仅在合盖时接管 MagSafe 指示灯，开盖恢复系统默认")
    parser.add_argument("--port", type=int, default=4789, help="daemon 模式监听端口 (默认 4789)")
    args = parser.parse_args()

    signal.signal(signal.SIGINT, cleanup)
    signal.signal(signal.SIGTERM, cleanup)

    enable_no_clamshell_sleep()
    try:
        if args.mode == "demo":
            run_demo(args.lid_only)
        else:
            run_daemon(args.port, args.lid_only)
    finally:
        cleanup()


if __name__ == "__main__":
    main()

#!/bin/bash
# 一键构建补丁 → 启动本地补丁服务 → 启动示例 App（默认 macOS）。
#
# 用法（在仓库根目录或任意目录执行均可）：
#   ./run_demo.sh
#
# 可选环境变量：
#   DF_PORT=8765        补丁服务端口（默认 8765；被占用时会先结束占用进程再启动）
#   DF_DEVICE=macos     flutter run -d 的目标设备（默认 macos）
#   DF_SERVER_ONLY=1    只启动补丁服务（调试/验证用，不启动 App）
# 额外参数会原样传给 `flutter run`，例如：./run_demo.sh --release
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

PORT="${DF_PORT:-8765}"
DEVICE="${DF_DEVICE:-macos}"
SERVER_ONLY="${DF_SERVER_ONLY:-0}"
SERVER_LOG="${TMPDIR:-/tmp}/dynamic_flame_patch_server_${PORT}.log"
SERVER_URL="http://127.0.0.1:${PORT}/patch/dynamic_flame_example.zip"

DART_BIN="${DART_BIN:-$(command -v dart || echo /Users/jd/fvm/default/bin/dart)}"
FLUTTER_BIN="${FLUTTER_BIN:-$(command -v flutter || echo /Users/jd/fvm/default/bin/flutter)}"

SERVER_PID=""
STARTED_SERVER=0
port_listener_pids() {
  lsof -nP -tiTCP:"$PORT" -sTCP:LISTEN 2>/dev/null || true
}
stop_pid() {
  local pid="$1"
  [ -z "$pid" ] && return 0
  kill "$pid" 2>/dev/null || true
  for _ in 1 2 3 4 5; do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep 0.1
  done
  kill -9 "$pid" 2>/dev/null || true
}
cleanup() {
  trap - EXIT INT TERM
  if [ "$STARTED_SERVER" = "1" ]; then
    # dart run 的子进程可能不响应 SIGTERM，统一先 TERM 再 KILL，并兜底清理端口监听进程。
    for pid in $(port_listener_pids) $SERVER_PID; do
      stop_pid "$pid"
    done
    wait "$SERVER_PID" 2>/dev/null || true
  fi
}
trap cleanup EXIT INT TERM

echo "[1/3] 生成补丁（example/lib → example/patch + example/patch.zip）..."
"$ROOT/example/tool/build_patches.sh"

echo "[2/3] 检查端口 ${PORT} ..."
if ! command -v lsof >/dev/null 2>&1; then
  echo "警告：未找到 lsof，无法自动检查端口 ${PORT} 是否被占用" >&2
else
  PIDS="$(port_listener_pids)"
  if [ -n "$PIDS" ]; then
    echo "端口 ${PORT} 已被占用，结束占用进程：$(echo "$PIDS" | tr '\n' ' ')"
    for pid in $PIDS; do
      stop_pid "$pid"
    done
    for _ in $(seq 1 10); do
      PIDS="$(port_listener_pids)"
      [ -z "$PIDS" ] && break
      sleep 0.2
    done
    if [ -n "$PIDS" ]; then
      echo "进程未退出，强制结束：$(echo "$PIDS" | tr '\n' ' ')"
      kill -9 $PIDS 2>/dev/null || true
      sleep 0.3
    fi
    if [ -n "$(port_listener_pids)" ]; then
      echo "端口 ${PORT} 仍被占用，无法启动补丁服务" >&2
      exit 1
    fi
  fi
fi

echo "    启动补丁服务：http://127.0.0.1:${PORT}/patch/dynamic_flame_example.zip"
echo "    服务日志：${SERVER_LOG}"
"$DART_BIN" run "$ROOT/example/tool/patch_server.dart" --port "$PORT" >"$SERVER_LOG" 2>&1 &
SERVER_PID=$!
STARTED_SERVER=1

READY=0
for _ in $(seq 1 100); do
  if ! kill -0 "$SERVER_PID" 2>/dev/null; then
    echo "补丁服务启动失败，日志：" >&2
    cat "$SERVER_LOG" >&2 || true
    exit 1
  fi
  if curl -fsS "http://127.0.0.1:${PORT}/" >/dev/null 2>&1; then
    READY=1
    break
  fi
  sleep 0.2
done
if [ "$READY" != "1" ]; then
  echo "等待补丁服务就绪超时，日志：" >&2
  cat "$SERVER_LOG" >&2 || true
  exit 1
fi
echo "    补丁服务已就绪（PID ${SERVER_PID}）"

if [ "$SERVER_ONLY" = "1" ]; then
  echo "DF_SERVER_ONLY=1：仅启动补丁服务，按 Ctrl+C 退出"
  wait "$SERVER_PID"
  exit 0
fi

echo "[3/3] 启动示例 App（device=${DEVICE}，DF_PATCH_URL=${SERVER_URL}）..."
cd "$ROOT/example"
"$FLUTTER_BIN" run -d "$DEVICE" \
  --dart-define="DF_PATCH_URL=$SERVER_URL" "$@"

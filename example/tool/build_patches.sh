#!/bin/bash
# 将一个 lib 生成一个 patch 目录 + 一个补丁 zip（参照 dynamic_flutter 的产物布局）：
#   example/lib/  →  example/patch/
#     manifest.json          # 协议 1.1：scripts[] 入口表 + modules[] 模块表
#     flame.js               # Flame 对象代理（World / Component / PositionComponent / ShapeComponent）
#     runtime.js             # 可热更运行时支撑（HandleObject / FlameProxy / df.handles / df.flame 等）+ 自定义框架类（GameScene 等）
#     scripts/shooter_scene.js
#     scripts/model/*.js
#     packages/flame_svg.js  # 宿主 example/js/*.js 原样拷贝（三方库 JS）
#   example/lib/  →  example/patch.zip（同一份产物打包，供服务端 / CDN 下发）
#
# Demo 默认通过本地补丁服务拉取 zip；也可在仓库根目录一键执行完整流程
#（构建补丁 + 清理 8765 端口占用并重启服务 + 启动 App）：
#   ./run_demo.sh
# 分步执行：
#   dart run example/tool/patch_server.dart
#   cd example && flutter run -d macos
# 编辑 lib 下的 Dart 源码后重新执行本脚本，服务端立刻提供新 zip，
# App 启动/轮询先用同目录 manifest.json 轻量检查 buildId，有更新才下载 zip 热切换并保留进度。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

DART_BIN="${DART_BIN:-$(command -v dart || echo /Users/jd/fvm/default/bin/dart)}"
"$DART_BIN" run packages/dynamic_flame_generator/bin/build_patch.dart \
  --src "$ROOT/example/lib" --out "$ROOT/example/patch" --js "$ROOT/example/js"

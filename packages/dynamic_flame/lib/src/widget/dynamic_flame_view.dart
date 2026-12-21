import 'package:flame/game.dart';
import 'package:flutter/material.dart';

import '../capabilities/hud/hud_state.dart';
import '../game/dynamic_flame_game.dart';

/// 宿主视图：承载 [GameWidget]，并把键盘 / 指针事件喂给 [DynamicFlameGame.input]，
/// 同时在最上层渲染 HUD（分数 / 提示 / 结算遮罩）与运行时状态条。
class DynamicFlameView extends StatefulWidget {
  final DynamicFlameGame game;
  final bool autofocus;
  final bool showStatusBar;

  const DynamicFlameView({
    super.key,
    required this.game,
    this.autofocus = true,
    this.showStatusBar = true,
  });

  @override
  State<DynamicFlameView> createState() => _DynamicFlameViewState();
}

class _DynamicFlameViewState extends State<DynamicFlameView> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'DynamicFlameView');

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent e) {
    if (!_focusNode.hasFocus) _focusNode.requestFocus();
    widget.game.input.handlePointerDown(e.localPosition.dx, e.localPosition.dy);
  }

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    // 焦点必须由本视图独占：Flame 的 GameWidget 默认 `autofocus: true`，会在
    // initState 里为自己的 FocusNode 抢走 primary focus，并且（当游戏不是
    // KeyboardEvents 时）把所有按键标记为 handled，导致这里的键盘回调永远收不到事件。
    // 所以：① GameWidget 关闭 autofocus；② 由本视图的 Focus 持有焦点并返回 handled
    // （阻止方向键/空格被上层默认快捷键吃掉，或触发焦点遍历）；③ 点击画面时重新拿回焦点；
    // ④ 失焦时清空按键状态，避免 KeyUp 丢失导致按键“卡住”。
    return Focus(
      focusNode: _focusNode,
      autofocus: widget.autofocus,
      onKeyEvent: (node, event) {
        game.input.handleKeyEvent(event);
        return KeyEventResult.handled;
      },
      onFocusChange: (hasFocus) {
        if (!hasFocus) game.input.reset();
      },
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _onPointerDown,
        onPointerMove: (e) =>
            game.input.handlePointerMove(e.localPosition.dx, e.localPosition.dy),
        onPointerUp: (e) =>
            game.input.handlePointerUp(e.localPosition.dx, e.localPosition.dy),
        onPointerCancel: (e) =>
            game.input.handlePointerUp(e.localPosition.dx, e.localPosition.dy),
        child: Stack(
          fit: StackFit.expand,
          children: [
            GameWidget<DynamicFlameGame>(game: game, autofocus: false),
            Positioned.fill(
              child: IgnorePointer(
                child: _HudOverlay(
                  game: game,
                  showStatusBar: widget.showStatusBar,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HudOverlay extends StatelessWidget {
  final DynamicFlameGame game;
  final bool showStatusBar;

  const _HudOverlay({required this.game, required this.showStatusBar});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<HudData>(
      valueListenable: game.hud.value,
      builder: (context, hud, _) {
        return ValueListenableBuilder<RuntimeStatus>(
          valueListenable: game.status,
          builder: (context, status, _) {
            return SafeArea(
              child: Stack(
                children: [
                  Positioned(
                    left: 16,
                    top: 14,
                    child: Text(
                      'SCORE ${hud.score}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.2,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  if (hud.message.isNotEmpty)
                    Positioned(
                      left: 16,
                      right: 16,
                      top: 46,
                      child: Text(
                        hud.message,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFF9FE8FF),
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  if (hud.gameOver)
                    Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 28, vertical: 20),
                        decoration: BoxDecoration(
                          color: const Color(0xCC0B1020),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0x55FFFFFF)),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              'GAME OVER',
                              style: TextStyle(
                                color: Color(0xFFFF6B6B),
                                fontSize: 30,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 2,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '最终得分 ${hud.score}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              '按 Space 或点击屏幕重新开始',
                              style: TextStyle(
                                color: Color(0xCCFFFFFF),
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (showStatusBar)
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0x99000000),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              status.summary.isEmpty ? '—' : status.summary,
                              style: const TextStyle(
                                color: Color(0xCCFFFFFF),
                                fontSize: 11,
                                fontFamily: 'monospace',
                              ),
                            ),
                            if (status.lastError != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  '最近错误：${status.lastError}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFFFF8A8A),
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
import 'package:flutter/foundation.dart';

/// HUD 数据（宿主渲染的屏幕空间 UI，脚本通过 `Hud.*` 操作修改）。
@immutable
class HudData {
  final int score;
  final bool gameOver;
  final String message;

  const HudData({
    this.score = 0,
    this.gameOver = false,
    this.message = '',
  });

  HudData copyWith({int? score, bool? gameOver, String? message}) => HudData(
        score: score ?? this.score,
        gameOver: gameOver ?? this.gameOver,
        message: message ?? this.message,
      );
}

class HudState {
  final ValueNotifier<HudData> value = ValueNotifier(const HudData());

  void setScore(int score) {
    value.value = value.value.copyWith(score: score);
  }

  void setGameOver(bool gameOver) {
    value.value = value.value.copyWith(gameOver: gameOver);
  }

  void setMessage(String message) {
    value.value = value.value.copyWith(message: message);
  }

  void dispose() {
    value.dispose();
  }
}
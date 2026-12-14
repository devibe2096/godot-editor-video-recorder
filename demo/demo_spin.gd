@tool
extends Node2D
## 録画とフレーム送りを試すためのデモ。四角形が回転しながら色を変える。
## @tool なので、実行しなくてもエディターの 2D ビューで動き、そのまま録画を試せる。
## ノードの位置を画面の中央に置き、原点を中心に描く。

const HALF_SIZE := Vector2(576, 324)

var _time := 0.0


func _process(delta: float) -> void:
	_time += delta
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(-HALF_SIZE, HALF_SIZE * 2.0), Color(0.12, 0.13, 0.18))
	draw_set_transform(Vector2.ZERO, _time * 3.0, Vector2.ONE)
	draw_rect(Rect2(-80, -80, 160, 160), Color.from_hsv(fmod(_time * 0.3, 1.0), 0.8, 1.0))

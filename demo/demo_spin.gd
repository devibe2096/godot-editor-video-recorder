extends Node2D
## 録画とフレーム送りを試すためのデモ。四角形が回転しながら色を変える。

var _time := 0.0


func _process(delta: float) -> void:
	_time += delta
	queue_redraw()


func _draw() -> void:
	var center := get_viewport_rect().size * 0.5
	draw_set_transform(center, _time * 3.0, Vector2.ONE)
	draw_rect(Rect2(-80, -80, 160, 160), Color.from_hsv(fmod(_time * 0.3, 1.0), 0.8, 1.0))

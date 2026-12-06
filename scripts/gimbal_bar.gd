extends Control
## Barra vertical con el ángulo de la cámara: de +20° (arriba) a -90° (mirando al suelo).

var _angle := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_angle(deg: float) -> void:
	if absf(deg - _angle) > 0.05:
		_angle = deg
		queue_redraw()


func _y_for(deg: float) -> float:
	return remap(deg, 20.0, -90.0, 6.0, size.y - 6.0)


func _draw() -> void:
	var x := size.x / 2.0
	draw_rect(Rect2(x - 3.0, 4.0, 6.0, size.y - 8.0), Color(0, 0, 0, 0.45))
	draw_line(Vector2(x - 8.0, _y_for(0.0)), Vector2(x + 8.0, _y_for(0.0)), Color(1, 1, 1, 0.7), 2.0)
	var y := _y_for(_angle)
	draw_circle(Vector2(x, y), 9.0, Color(0.35, 0.8, 1.0))

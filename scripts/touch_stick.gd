extends Control
## Palanca virtual táctil. `value`: x a la derecha positivo, y hacia arriba positivo, rango -1..1.
## Vuelve al centro al soltar, como las palancas del control de DJI.

var value := Vector2.ZERO
var radius := 110.0
var _touch := -1


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed and _touch == -1 and get_global_rect().has_point(touch.position):
			_touch = touch.index
			_update(touch.position)
		elif not touch.pressed and touch.index == _touch:
			_touch = -1
			value = Vector2.ZERO
			queue_redraw()
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _touch:
			_update(drag.position)


func _update(pos: Vector2) -> void:
	var center: Vector2 = get_global_rect().get_center()
	var d: Vector2 = (pos - center) / radius
	if d.length() > 1.0:
		d = d.normalized()
	value = Vector2(d.x, -d.y)
	queue_redraw()


func _draw() -> void:
	var c: Vector2 = size / 2.0
	draw_circle(c, radius, Color(0, 0, 0, 0.18))
	draw_arc(c, radius, 0.0, TAU, 48, Color(1, 1, 1, 0.55), 2.0)
	draw_line(c - Vector2(radius, 0), c + Vector2(radius, 0), Color(1, 1, 1, 0.2), 1.0)
	draw_line(c - Vector2(0, radius), c + Vector2(0, radius), Color(1, 1, 1, 0.2), 1.0)
	draw_circle(c + Vector2(value.x, -value.y) * radius, 36.0, Color(1, 1, 1, 0.6))

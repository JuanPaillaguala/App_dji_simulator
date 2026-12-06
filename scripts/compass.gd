extends Control
## Brújula de navegación: el dron siempre apunta hacia arriba; el anillo gira con el rumbo.
## Muestra el norte y la dirección y distancia al punto de despegue (H).

var _heading := 0.0
var _home := Vector3.ZERO


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_nav(heading: float, home_offset: Vector3) -> void:
	_heading = heading
	_home = home_offset
	queue_redraw()


## Convierte una dirección del mundo (x, z) a la pantalla, con el frente del dron hacia arriba.
func _to_screen(dir: Vector2) -> Vector2:
	# frente del dron en el mundo = (-sin h, -cos h); derecha = (cos h, -sin h)
	var fwd := Vector2(-sin(_heading), -cos(_heading))
	var right := Vector2(cos(_heading), -sin(_heading))
	return Vector2(dir.dot(right), -dir.dot(fwd))


func _draw() -> void:
	var c := size / 2.0
	var r := minf(size.x, size.y) / 2.0 - 4.0
	var font := ThemeDB.fallback_font
	draw_circle(c, r, Color(0.05, 0.06, 0.08, 0.5))
	draw_arc(c, r, 0.0, TAU, 64, Color(1, 1, 1, 0.6), 2.0)
	draw_arc(c, r * 0.5, 0.0, TAU, 48, Color(1, 1, 1, 0.18), 1.0)

	# Marcas de los puntos cardinales (norte = -Z en el mundo)
	var cardinals := [["N", Vector2(0, -1)], ["E", Vector2(1, 0)], ["S", Vector2(0, 1)], ["O", Vector2(-1, 0)]]
	for item: Array in cardinals:
		var p: Vector2 = c + _to_screen(item[1] as Vector2) * (r - 16.0)
		var col := Color(1, 0.35, 0.3) if item[0] == "N" else Color(1, 1, 1, 0.8)
		draw_string(font, p + Vector2(-7, 7), str(item[0]), HORIZONTAL_ALIGNMENT_LEFT, -1, 20, col)

	# Punto de despegue
	var flat := Vector2(_home.x, _home.z)
	var dist := flat.length()
	if dist > 0.5:
		var dir := _to_screen(flat / dist)
		var hp: Vector2 = c + dir * minf(r - 30.0, 18.0 + dist * 0.6)
		draw_circle(hp, 11.0, Color(1, 0.7, 0.1, 0.9))
		draw_string(font, hp + Vector2(-6, 6), "H", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.BLACK)
	else:
		draw_circle(c + Vector2(0, 18), 9.0, Color(1, 0.7, 0.1, 0.9))

	# El dron: flecha fija hacia arriba
	var tri := PackedVector2Array([c + Vector2(0, -16), c + Vector2(11, 12), c + Vector2(0, 6), c + Vector2(-11, 12)])
	draw_colored_polygon(tri, Color(0.35, 0.8, 1.0))

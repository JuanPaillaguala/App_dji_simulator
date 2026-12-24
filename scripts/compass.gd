extends Control
## Indicador de actitud con brújula (toca para cambiar a minimapa).
## Actitud: el dron apunta arriba, el anillo gira con el rumbo y la línea del horizonte
## muestra cuánto se inclina. Marca el norte, el punto de despegue (H) y al piloto (P).
## Minimapa: vista desde arriba con el norte arriba, 1 píxel ≈ 1 metro.

var map_mode := false
var pond := Vector3.ZERO
var pond_radius := 0.0
var road_x := 0.0
## Siguiente objetivo de la prueba de vuelo (vector desde el dron).
var has_target := false
var target := Vector3.ZERO

var _heading := 0.0
var _home := Vector3.ZERO
var _pilot := Vector3.ZERO
var _pitch := 0.0
var _roll := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		map_mode = not map_mode
		queue_redraw()
		accept_event()


## home_offset y pilot_offset: vectores desde el dron. pitch/roll en radianes.
func set_nav(heading: float, home_offset: Vector3, pilot_offset: Vector3, pitch: float, roll: float) -> void:
	_heading = heading
	_home = home_offset
	_pilot = pilot_offset
	_pitch = pitch
	_roll = roll
	queue_redraw()


func _to_screen(dir: Vector2) -> Vector2:
	# frente del dron = (-sin h, -cos h); derecha = (cos h, -sin h); el frente va arriba
	var fwd := Vector2(-sin(_heading), -cos(_heading))
	var right := Vector2(cos(_heading), -sin(_heading))
	return Vector2(dir.dot(right), -dir.dot(fwd))


func _marker(p: Vector2, letter: String, col: Color) -> void:
	var font := ThemeDB.fallback_font
	draw_circle(p, 11.0, col)
	draw_string(font, p + Vector2(-6, 6), letter, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.BLACK)


func _draw() -> void:
	var c := size / 2.0
	var r := minf(size.x, size.y) / 2.0 - 4.0
	draw_circle(c, r, Color(0.05, 0.06, 0.08, 0.55))
	if map_mode:
		_draw_map(c, r)
	else:
		_draw_attitude(c, r)
	draw_arc(c, r, 0.0, TAU, 64, Color(1, 1, 1, 0.6), 2.0)
	var font := ThemeDB.fallback_font
	draw_string(font, c + Vector2(-r, r + 2), "Mapa" if map_mode else "Actitud", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 1, 1, 0.6))


func _draw_attitude(c: Vector2, r: float) -> void:
	var font := ThemeDB.fallback_font
	# Horizonte: se desplaza con la inclinación hacia delante y gira con la lateral
	var inner := r * 0.55
	var offset := clampf(_pitch / deg_to_rad(40.0), -1.0, 1.0) * inner * 0.8
	var dir := Vector2(cos(_roll), sin(_roll))
	var normal := Vector2(-dir.y, dir.x)
	var mid := c + normal * offset
	draw_arc(c, inner, 0.0, TAU, 40, Color(1, 1, 1, 0.2), 1.0)
	draw_line(mid - dir * inner, mid + dir * inner, Color(0.4, 0.85, 1.0, 0.9), 2.0)

	var cardinals := [["N", Vector2(0, -1)], ["E", Vector2(1, 0)], ["S", Vector2(0, 1)], ["O", Vector2(-1, 0)]]
	for item: Array in cardinals:
		var p: Vector2 = c + _to_screen(item[1] as Vector2) * (r - 15.0)
		var col := Color(1, 0.35, 0.3) if item[0] == "N" else Color(1, 1, 1, 0.8)
		draw_string(font, p + Vector2(-7, 7), str(item[0]), HORIZONTAL_ALIGNMENT_LEFT, -1, 19, col)

	var marks: Array = [[_pilot, "P", Color(0.6, 0.9, 1.0)], [_home, "H", Color(1, 0.7, 0.1)]]
	if has_target:
		marks.append([target, "O", Color(0.3, 1.0, 0.45)])
	for item: Array in marks:
		var v: Vector3 = item[0]
		var flat := Vector2(v.x, v.z)
		var dist := flat.length()
		var p2: Vector2 = c
		if dist > 0.5:
			p2 = c + _to_screen(flat / dist) * minf(r - 32.0, 16.0 + dist * 0.6)
		_marker(p2, str(item[1]), item[2] as Color)

	var tri := PackedVector2Array([c + Vector2(0, -15), c + Vector2(10, 11), c + Vector2(0, 5), c + Vector2(-10, 11)])
	draw_colored_polygon(tri, Color(0.35, 0.8, 1.0))


func _draw_map(c: Vector2, r: float) -> void:
	# Norte arriba; el dron en el centro. Escala: 1 píxel = 1 metro.
	var home := Vector2(_home.x, _home.z)  # desde el dron
	var drone_world := -home  # el despegue está en (0, 0)
	var to_map := func(world_xz: Vector2) -> Vector2: return c + (world_xz - drone_world)
	var road_a: Vector2 = to_map.call(Vector2(road_x, -60.0))
	var road_b: Vector2 = to_map.call(Vector2(road_x, 60.0))
	draw_line(road_a, road_b, Color(0.75, 0.6, 0.4, 0.8), 5.0)
	var pond_p: Vector2 = to_map.call(Vector2(pond.x, pond.z))
	if pond_p.distance_to(c) < r + pond_radius:
		draw_circle(pond_p, pond_radius, Color(0.25, 0.5, 0.8, 0.8))
	var hp: Vector2 = to_map.call(Vector2.ZERO)
	if hp.distance_to(c) > r - 12.0:
		hp = c + (hp - c).normalized() * (r - 12.0)
	_marker(hp, "H", Color(1, 0.7, 0.1))
	var pp: Vector2 = to_map.call(Vector2(_pilot.x, _pilot.z) + drone_world)
	if pp.distance_to(c) > r - 12.0:
		pp = c + (pp - c).normalized() * (r - 12.0)
	_marker(pp, "P", Color(0.6, 0.9, 1.0))
	if has_target:
		var tp := c + Vector2(target.x, target.z)
		if tp.distance_to(c) > r - 12.0:
			tp = c + (tp - c).normalized() * (r - 12.0)
		_marker(tp, "O", Color(0.3, 1.0, 0.45))
	draw_string(ThemeDB.fallback_font, c + Vector2(-7, -r + 22), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 19, Color(1, 0.35, 0.3))
	# El dron gira en el mapa según su rumbo
	var fwd := Vector2(-sin(_heading), -cos(_heading))
	var right := Vector2(cos(_heading), -sin(_heading))
	var tri := PackedVector2Array([c + fwd * 15.0, c - fwd * 11.0 + right * 10.0, c - fwd * 5.0, c - fwd * 11.0 - right * 10.0])
	draw_colored_polygon(tri, Color(0.35, 0.8, 1.0))

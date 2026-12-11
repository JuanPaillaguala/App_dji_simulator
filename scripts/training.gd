extends Node3D
## Pruebas de vuelo: arma las pistas (aros, plataformas de aterrizaje, slalom y torre para órbita)
## y lleva la cuenta de la prueba elegida en el Menú: paso actual, tiempo y récords.

signal message(text: String, seconds: float)
signal sound(sound_name: String)

const World := preload("res://scripts/world.gd")

const EXERCISES: Array[String] = ["free", "rings", "landing", "slalom", "orbit"]
const NAMES := {
	"free": "Vuelo libre",
	"rings": "Circuito de aros",
	"landing": "Aterrizaje de precisión",
	"slalom": "Slalom entre postes",
	"orbit": "Órbita a la torre",
}
const HELP := {
	"free": "Vuela donde quieras. Las pistas de práctica siguen ahí.",
	"rings": "Pasa por los 8 aros en orden. El aro verde es el siguiente.",
	"landing": "Aterriza en las plataformas 1, 2 y 3 (la 3 está sobre una torre). Cuenta el centro.",
	"slalom": "Pasa entre cada poste y su bandera, alternando lados, hacia el norte.",
	"orbit": "Da una vuelta completa a la torre a 12-35 m, con la cámara mirándola.",
}
const RECORDS_PATH := "user://records.cfg"

const RING_HEIGHTS: Array[float] = [3.0, 5.0, 8.0, 12.0, 9.0, 5.0, 10.0, 4.0]
const RING_RADIUS := 2.0
const PAD_RADIUS := 1.0
const GATE_HALF_W := 3.5
const ORBIT_MIN := 12.0
const ORBIT_MAX := 35.0
const ORBIT_MIN_ALT := 4.0
const ORBIT_AIM := 35.0  # grados que puede desviarse la cámara de la torre

var world: Node3D
## false en los escenarios reales: ahí no se arman las pistas.
var build_tracks := true
var drone: CharacterBody3D
var exercise := "free"
var records := {}

## Puertas: {center, normal, side, half_w, half_h (0 = aro redondo), mat, node}
var _rings: Array = []
var _gates: Array = []
var _pads: Array = []  # {pos, mat, label}
var _tower_top := Vector3.ZERO
var _orbit_guide: MeshInstance3D
var _beacon: MeshInstance3D

var _step := 0
var _time := 0.0
var _running := false
var _done := false
var _failed := false
var _prev := Vector3.ZERO
var _orbit_angle := 0.0
var _orbit_last := 0.0
var _orbit_ok := false
var _hint_cd := 0.0
var _landing_scores: Array[float] = []

var _mat_idle: StandardMaterial3D
var _mat_next: StandardMaterial3D
var _mat_done: StandardMaterial3D


func _ready() -> void:
	_mat_idle = _mat(Color(0.95, 0.55, 0.12))
	_mat_next = _mat(Color(0.2, 1.0, 0.35), true)
	_mat_done = _mat(Color(0.45, 0.47, 0.5))
	_load_records()
	if build_tracks:
		_build_rings()
		_build_slalom()
		_build_pads()
		_build_tower()
	_build_beacon()
	start("free")


func _mat(color: Color, glow := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.5
	if glow:
		m.emission_enabled = true
		m.emission = color
		m.emission_energy_multiplier = 0.6
	return m


func _ground(x: float, z: float) -> float:
	return float(world.call("height_at", x, z))


# ---------------------------------------------------------------- construcción de las pistas

func _build_rings() -> void:
	var torus := TorusMesh.new()
	torus.inner_radius = RING_RADIUS
	torus.outer_radius = RING_RADIUS + 0.3
	torus.rings = 32
	torus.ring_segments = 8
	var stand := CylinderMesh.new()
	stand.top_radius = 0.06
	stand.bottom_radius = 0.08
	stand.height = 1.0
	stand.radial_segments = 6
	var stand_mat := _mat(Color(0.3, 0.3, 0.32))
	var ball := SphereShape3D.new()
	ball.radius = 0.2
	var c := World.RINGS_CENTER
	var n := RING_HEIGHTS.size()
	for i in n:
		var a := TAU * float(i) / float(n)
		var x := c.x + sin(a) * World.RINGS_RADIUS
		var z := c.z + cos(a) * World.RINGS_RADIUS
		var g := _ground(x, z)
		var center := Vector3(x, g + RING_HEIGHTS[i], z)
		# Se recorre en sentido antihorario visto desde arriba
		var normal := Vector3(cos(a), 0.0, -sin(a))
		var body := StaticBody3D.new()
		body.position = center
		body.basis = Basis.looking_at(normal, Vector3.UP) * Basis(Vector3.RIGHT, PI / 2.0)
		add_child(body)
		var mi := MeshInstance3D.new()
		mi.mesh = torus
		mi.material_override = _mat_idle
		body.add_child(mi)
		for k in 12:
			var ang := TAU * float(k) / 12.0
			var cs := CollisionShape3D.new()
			cs.shape = ball
			cs.position = Vector3(cos(ang), 0.0, sin(ang)) * (RING_RADIUS + 0.15)
			body.add_child(cs)
		# Soporte desde el suelo hasta el aro
		var h := RING_HEIGHTS[i] - RING_RADIUS - 0.3
		var post := MeshInstance3D.new()
		post.mesh = stand
		post.material_override = stand_mat
		post.scale = Vector3(1, h, 1)
		post.position = Vector3(x, g + h / 2.0, z)
		add_child(post)
		_rings.append({"center": center, "normal": normal, "side": normal.cross(Vector3.UP).normalized(),
			"half_w": RING_RADIUS, "half_h": 0.0, "mesh": mi})


func _build_slalom() -> void:
	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.12
	pole_mesh.bottom_radius = 0.12
	pole_mesh.height = 6.0
	pole_mesh.radial_segments = 10
	var pole_shape := CylinderShape3D.new()
	pole_shape.radius = 0.12
	pole_shape.height = 6.0
	var flag_pole := CylinderMesh.new()
	flag_pole.top_radius = 0.03
	flag_pole.bottom_radius = 0.03
	flag_pole.height = 2.4
	flag_pole.radial_segments = 6
	var cloth := BoxMesh.new()
	cloth.size = Vector3(0.02, 0.5, 0.7)
	var white := _mat(Color(0.95, 0.95, 0.95))
	var blue := _mat(Color(0.15, 0.4, 0.95))
	for k in World.SLALOM_POLES:
		var z := World.SLALOM_Z0 - k * World.SLALOM_STEP
		var x := World.SLALOM_X
		var g := _ground(x, z)
		var pole := StaticBody3D.new()
		pole.position = Vector3(x, g + 3.0, z)
		add_child(pole)
		var mi := MeshInstance3D.new()
		mi.mesh = pole_mesh
		mi.material_override = _mat_idle
		pole.add_child(mi)
		var cs := CollisionShape3D.new()
		cs.shape = pole_shape
		pole.add_child(cs)
		# La bandera marca el otro lado de la puerta; los lados se alternan
		var side := 1.0 if k % 2 == 0 else -1.0
		var fx := x + side * GATE_HALF_W * 2.0
		var fg := _ground(fx, z)
		var fp := MeshInstance3D.new()
		fp.mesh = flag_pole
		fp.material_override = white
		fp.position = Vector3(fx, fg + 1.2, z)
		add_child(fp)
		var fc := MeshInstance3D.new()
		fc.mesh = cloth
		fc.material_override = blue
		fc.position = Vector3(fx, fg + 2.1, z + 0.35)
		add_child(fc)
		var gx := x + side * GATE_HALF_W
		var gg := _ground(gx, z)
		_gates.append({"center": Vector3(gx, gg + 4.0, z), "normal": Vector3(0, 0, -1), "side": Vector3(1, 0, 0),
			"half_w": GATE_HALF_W, "half_h": 4.0, "mesh": mi, "pole_x": x, "dir": side})


func _build_pads() -> void:
	var disc := CylinderMesh.new()
	disc.top_radius = PAD_RADIUS
	disc.bottom_radius = PAD_RADIUS
	disc.height = 0.04
	disc.radial_segments = 32
	var ring := TorusMesh.new()
	ring.inner_radius = PAD_RADIUS * 0.45
	ring.outer_radius = PAD_RADIUS * 0.5
	ring.rings = 24
	ring.ring_segments = 4
	var white := _mat(Color(0.95, 0.95, 0.95))
	for i in World.PADS.size():
		var p: Vector3 = World.PADS[i]
		var y := _ground(p.x, p.z)
		if i == World.PADS.size() - 1:
			# Plataforma elevada: torre de concreto con el punto de aterrizaje arriba
			var tower := StaticBody3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(4.0, World.PLATFORM_HEIGHT + 1.0, 4.0)
			var tmi := MeshInstance3D.new()
			tmi.mesh = bm
			tmi.material_override = _mat(Color(0.62, 0.62, 0.6))
			tower.add_child(tmi)
			var shape := BoxShape3D.new()
			shape.size = bm.size
			var cs := CollisionShape3D.new()
			cs.shape = shape
			tower.add_child(cs)
			tower.position = Vector3(p.x, y - 1.0 + bm.size.y / 2.0, p.z)
			add_child(tower)
			y += World.PLATFORM_HEIGHT
		var top := Vector3(p.x, y, p.z)
		var pad := MeshInstance3D.new()
		pad.mesh = disc
		pad.material_override = _mat_idle
		pad.position = top + Vector3(0, 0.02, 0)
		add_child(pad)
		var rmi := MeshInstance3D.new()
		rmi.mesh = ring
		rmi.material_override = white
		rmi.position = top + Vector3(0, 0.045, 0)
		add_child(rmi)
		var lbl := Label3D.new()
		lbl.text = str(i + 1)
		lbl.font_size = 96
		lbl.pixel_size = 0.006
		lbl.modulate = Color.WHITE
		lbl.outline_size = 0
		lbl.rotation = Vector3(-PI / 2.0, 0, 0)
		lbl.position = top + Vector3(0, 0.05, 0)
		add_child(lbl)
		_pads.append({"pos": top, "mesh": pad})


func _build_tower() -> void:
	var t := World.TOWER
	var g := _ground(t.x, t.z)
	const H := 20.0
	var body := StaticBody3D.new()
	body.position = Vector3(t.x, g, t.z)
	add_child(body)
	var red := _mat(Color(0.85, 0.2, 0.15))
	var white := _mat(Color(0.92, 0.92, 0.92))
	var seg := BoxMesh.new()
	seg.size = Vector3(1.2, H / 5.0, 1.2)
	for k in 5:
		var mi := MeshInstance3D.new()
		mi.mesh = seg
		mi.material_override = red if k % 2 == 0 else white
		mi.position = Vector3(0, H / 10.0 + k * H / 5.0, 0)
		body.add_child(mi)
	var shape := BoxShape3D.new()
	shape.size = Vector3(1.2, H, 1.2)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.position = Vector3(0, H / 2.0, 0)
	body.add_child(cs)
	var lamp := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.35
	sm.height = 0.7
	lamp.mesh = sm
	lamp.material_override = _mat(Color(1, 0.15, 0.1), true)
	lamp.position = Vector3(0, H + 0.35, 0)
	body.add_child(lamp)
	_tower_top = Vector3(t.x, g + H, t.z)
	# Círculo guía en el suelo a la distancia ideal
	_orbit_guide = MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 19.7
	tm.outer_radius = 20.3
	tm.rings = 64
	tm.ring_segments = 3
	_orbit_guide.mesh = tm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(1, 0.85, 0.2, 0.55)
	gm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	gm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_orbit_guide.material_override = gm
	_orbit_guide.scale = Vector3(1, 0.3, 1)
	_orbit_guide.position = Vector3(t.x, g + 0.15, t.z)
	_orbit_guide.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_orbit_guide)


## Columna de luz sobre el siguiente objetivo, para encontrarlo desde lejos.
func _build_beacon() -> void:
	_beacon = MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.5
	cm.bottom_radius = 0.5
	cm.height = 60.0
	cm.radial_segments = 8
	cm.cap_top = false
	cm.cap_bottom = false
	_beacon.mesh = cm
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.3, 1.0, 0.45, 0.22)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	_beacon.material_override = m
	_beacon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_beacon)


# ---------------------------------------------------------------- estado de la prueba

## Empieza (o reinicia) una prueba. El tiempo corre desde el despegue.
func start(ex: String) -> void:
	exercise = ex if NAMES.has(ex) else "free"
	_step = 0
	_time = 0.0
	_running = false
	_done = false
	_failed = false
	_orbit_angle = 0.0
	_orbit_ok = false
	_landing_scores.clear()
	if drone != null:
		_prev = drone.global_position
	_refresh_visuals()


func restart() -> void:
	start(exercise)


func on_crash() -> void:
	if exercise != "free" and not _done:
		_failed = true
		_running = false
		message.emit("Prueba fallida por el choque. Se reinicia al volver al despegue", 3.0)


func _refresh_visuals() -> void:
	for i in _rings.size():
		_set_mat(_rings[i], i, exercise == "rings")
	for i in _gates.size():
		_set_mat(_gates[i], i, exercise == "slalom")
	for i in _pads.size():
		var mesh: MeshInstance3D = _pads[i]["mesh"]
		if exercise != "landing":
			mesh.material_override = _mat_idle
		elif i < _step:
			mesh.material_override = _mat_done
		elif i == _step:
			mesh.material_override = _mat_next
		else:
			mesh.material_override = _mat_idle
	if _orbit_guide:
		_orbit_guide.visible = exercise == "orbit"
	var target = current_target()
	_beacon.visible = target != null and not _done
	if target != null:
		var t: Vector3 = target
		_beacon.position = Vector3(t.x, _ground(t.x, t.z) + 30.0, t.z)


func _set_mat(item: Dictionary, i: int, active: bool) -> void:
	var mesh: MeshInstance3D = item["mesh"]
	if not active:
		mesh.material_override = _mat_idle
	elif i < _step:
		mesh.material_override = _mat_done
	elif i == _step:
		mesh.material_override = _mat_next
	else:
		mesh.material_override = _mat_idle


## Punto del siguiente objetivo (para el mapa y la columna de luz), o null.
func current_target():
	if _done:
		return null
	match exercise:
		"rings":
			return _rings[_step]["center"] if _step < _rings.size() else null
		"slalom":
			return _gates[_step]["center"] if _step < _gates.size() else null
		"landing":
			return _pads[_step]["pos"] if _step < _pads.size() else null
		"orbit":
			return _tower_top
	return null


func status_text() -> String:
	if exercise == "free":
		return ""
	var t := _fmt(_time)
	var best := ""
	if records.has(exercise):
		best = "  ·  Récord " + _fmt(float(records[exercise]))
	var prog := ""
	match exercise:
		"rings":
			prog = "Aro %d/%d" % [mini(_step + 1, _rings.size()), _rings.size()]
		"slalom":
			prog = "Puerta %d/%d" % [mini(_step + 1, _gates.size()), _gates.size()]
		"landing":
			prog = "Plataforma %d/%d" % [mini(_step + 1, _pads.size()), _pads.size()]
		"orbit":
			prog = "Órbita %d%%%s" % [int(absf(_orbit_angle) / TAU * 100.0), "" if _orbit_ok or not _running else " (pausa)"]
	var head := str(NAMES[exercise])
	if _failed:
		return "%s  ·  Fallida: pulsa Reiniciar" % head
	if _done:
		return "%s  ·  ¡Completada en %s!%s" % [head, t, best]
	return "%s  ·  %s  ·  %s%s" % [head, prog, t, best]


func _fmt(sec: float) -> String:
	return "%d:%04.1f" % [int(sec) / 60, fmod(sec, 60.0)]


func _process(delta: float) -> void:
	if drone == null or exercise == "free":
		return
	var pos := drone.global_position
	var flying: bool = drone.get("flying")
	if not _running and not _done and not _failed and flying:
		_running = true
	if _running:
		_time += delta
	_hint_cd = maxf(0.0, _hint_cd - delta)
	if _running and flying:
		match exercise:
			"rings":
				_check_gate(_rings, _prev, pos)
			"slalom":
				_check_gate(_gates, _prev, pos)
			"orbit":
				_check_orbit(pos)
	_prev = pos


## Revisa si el dron cruzó el plano de la puerta actual y si lo hizo por dentro.
func _check_gate(list: Array, a: Vector3, b: Vector3) -> void:
	if _step >= list.size():
		return
	var g: Dictionary = list[_step]
	var c: Vector3 = g["center"]
	var n: Vector3 = g["normal"]
	var da := (a - c).dot(n)
	var db := (b - c).dot(n)
	if da * db > 0.0 or da == db:
		return  # no cruzó el plano en este cuadro
	var reverse := da > 0.0
	if reverse and exercise != "rings":
		return
	var p := a + (b - a) * (da / (da - db)) - c
	var hw: float = g["half_w"]
	var hh: float = g["half_h"]
	var inside := false
	if hh <= 0.0:
		inside = p.length() < hw
	else:
		inside = absf(p.dot(g["side"] as Vector3)) < hw and p.y > -hh and p.y < hh
	if not inside:
		if exercise == "slalom" and absf(p.dot(g["side"] as Vector3)) < hw * 3.0:
			message.emit("Lado equivocado del poste: pasa entre el poste y la bandera", 2.5)
			sound.emit("error")
		return
	# Para los aros vale cruzar en ambos sentidos; avisamos si va al revés
	if reverse:
		message.emit("Aro pasado al revés, pero cuenta", 1.5)
	_step += 1
	if _step >= list.size():
		_finish()
	else:
		sound.emit("chime")
		_refresh_visuals()


func _check_orbit(pos: Vector3) -> void:
	var t := World.TOWER
	var rel := Vector2(pos.x - t.x, pos.z - t.z)
	var dist := rel.length()
	var alt := pos.y - _ground(pos.x, pos.z)
	var ang := atan2(rel.y, rel.x)
	var heading: float = drone.get("heading")
	var fwd := Vector2(-sin(heading), -cos(heading))
	var aim := rad_to_deg(fwd.angle_to(-rel.normalized()))
	var ok := dist >= ORBIT_MIN and dist <= ORBIT_MAX and alt >= ORBIT_MIN_ALT and absf(aim) <= ORBIT_AIM
	if ok and _orbit_ok:
		_orbit_angle += wrapf(ang - _orbit_last, -PI, PI)
	elif not ok and _hint_cd <= 0.0 and dist < 80.0:
		_hint_cd = 3.0
		if dist < ORBIT_MIN:
			message.emit("Muy cerca de la torre: aléjate a unos 20 m", 2.0)
		elif dist > ORBIT_MAX:
			message.emit("Acércate al círculo amarillo (unos 20 m)", 2.0)
		elif alt < ORBIT_MIN_ALT:
			message.emit("Sube un poco: al menos 4 m", 2.0)
		else:
			message.emit("Gira para que la cámara mire la torre", 2.0)
	_orbit_ok = ok
	_orbit_last = ang
	if absf(_orbit_angle) >= TAU:
		_finish()


## El dron apagó los motores en el suelo (lo llama main cuando aterriza sin chocar).
func on_landed() -> void:
	if exercise != "landing" or not _running or _done or _step >= _pads.size():
		return
	var pad: Vector3 = _pads[_step]["pos"]
	var pos := drone.global_position
	var off := Vector2(pos.x - pad.x, pos.z - pad.z).length()
	if absf(pos.y - pad.y) < 0.6 and off <= PAD_RADIUS:
		_landing_scores.append(off)
		_step += 1
		if _step >= _pads.size():
			_finish()
		else:
			message.emit("Plataforma %d: a %.2f m del centro. Despega hacia la %d" % [_step, off, _step + 1], 3.0)
			sound.emit("chime")
			_refresh_visuals()
	elif absf(pos.y - pad.y) < 0.6 and off < PAD_RADIUS * 4.0:
		message.emit("Fuera de la plataforma (%.1f m). Despega e inténtalo otra vez" % off, 3.0)
		sound.emit("error")


func _finish() -> void:
	_done = true
	_running = false
	var extra := ""
	if exercise == "landing" and not _landing_scores.is_empty():
		var sum := 0.0
		for s in _landing_scores:
			sum += s
		extra = ". Precisión media %.2f m" % (sum / _landing_scores.size())
	var is_record := not records.has(exercise) or _time < float(records[exercise])
	if is_record:
		records[exercise] = _time
		_save_records()
	message.emit("¡Prueba completada en %s%s!%s" % [_fmt(_time), " (nuevo récord)" if is_record else "", extra], 5.0)
	sound.emit("finish")
	_refresh_visuals()


func record_text(ex: String) -> String:
	return "Récord " + _fmt(float(records[ex])) if records.has(ex) else "Sin récord"


func _load_records() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(RECORDS_PATH) != OK:
		return
	for ex: String in EXERCISES:
		if cfg.has_section_key("records", ex):
			records[ex] = float(cfg.get_value("records", ex))


func _save_records() -> void:
	var cfg := ConfigFile.new()
	for ex: String in records.keys():
		cfg.set_value("records", ex, records[ex])
	cfg.save(RECORDS_PATH)

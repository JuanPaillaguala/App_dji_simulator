extends Node3D
## Arma el mundo: cielo, suelo, árboles, edificios, plataforma de despegue, dron, cámaras y pantalla.

const InputManager := preload("res://scripts/input_manager.gd")
const Drone := preload("res://scripts/drone.gd")
const Hud := preload("res://scripts/hud.gd")
const Menu := preload("res://scripts/menu.gd")
const Updater := preload("res://scripts/updater.gd")
const World := preload("res://scripts/world.gd")
const RealWorld := preload("res://scripts/real_world.gd")
const Training := preload("res://scripts/training.gd")
const Audio := preload("res://scripts/audio.gd")

const HOME := Vector3(0, 0, 0)
const CAMERA_NAMES: Array[String] = ["dron", "detrás", "piloto"]

var world: Node3D
## "parque" (el escenario inventado, con las pruebas) o un lugar real de Puerto Montt.
var scene_id := "parque"
var input_mgr: Node
var drone: CharacterBody3D
var hud: CanvasLayer
var menu: CanvasLayer
var updater: Node
var training: Node3D
var audio: Node
var chase_cam: Camera3D
var pilot_cam: Camera3D
var cam_index := 0
# Modo Google Earth (vista web encima del juego)
var _earth := false
var _earth_tk := 0
var _earth_cam := 0
var _reset_timer := 0.0

# Repetición: últimos 30 s de vuelo, guardados 30 veces por segundo
const REPLAY_FPS := 30.0
const REPLAY_FRAMES := 900
var _rec: Array = []
var _rec_timer := 0.0
var _replaying := false
var _replay_pos := 0.0
var _saved: Array = []
var _cam_before_replay := 0
const PILOT_POS := Vector3(0, 1.7, 5.0)


func _ready() -> void:
	scene_id = Menu.saved_scene()
	if scene_id == "parque":
		world = World.new()
	else:
		world = RealWorld.new()
		world.set("scene_id", scene_id)
	add_child(world)

	input_mgr = InputManager.new()
	add_child(input_mgr)

	drone = Drone.new()
	drone.set("input_src", input_mgr)
	add_child(drone)
	drone.call("reset_to", HOME, 0.0)

	training = Training.new()
	training.set("world", world)
	training.set("drone", drone)
	training.set("build_tracks", scene_id == "parque")
	add_child(training)
	audio = Audio.new()
	audio.set("drone", drone)
	add_child(audio)

	chase_cam = Camera3D.new()
	chase_cam.fov = 60.0
	chase_cam.far = 1500.0
	add_child(chase_cam)
	chase_cam.global_position = HOME + Vector3(0, 1.0, 2.5)

	pilot_cam = Camera3D.new()
	pilot_cam.fov = 55.0
	pilot_cam.far = 1500.0
	add_child(pilot_cam)
	pilot_cam.global_position = HOME + PILOT_POS

	hud = Hud.new()
	hud.set("input_src", input_mgr)
	add_child(hud)
	input_mgr.set("left_stick", hud.get("left_stick"))
	input_mgr.set("right_stick", hud.get("right_stick"))

	hud.connect("takeoff_pressed", func() -> void: drone.call("takeoff_or_land"))
	hud.connect("rth_pressed", func() -> void: drone.call("start_rth"))
	hud.connect("photo_pressed", _take_photo)
	hud.connect("replay_pressed", _toggle_replay)
	hud.connect("gimbal_drag", func(deg: float) -> void:
		drone.set("gimbal_pitch", clampf(float(drone.get("gimbal_pitch")) + deg, -90.0, 20.0)))
	drone.connect("warning", func(text: String) -> void:
		hud.call("show_message", text, 3.0)
		audio.call("play", "notice"))
	drone.connect("landed", func() -> void: training.call("on_landed"))
	training.connect("message", func(text: String, secs: float) -> void: hud.call("show_message", text, secs))
	training.connect("sound", func(s: String) -> void: audio.call("play", s))
	var comp: Control = hud.get("compass")
	if scene_id == "parque":
		comp.set("pond", World.POND)
		comp.set("pond_radius", World.POND_RADIUS)
		comp.set("road_x", World.ROAD_X)
	else:
		comp.set("road_x", 100000.0)  # el minimapa del Parque no aplica aquí
		# Se ven los volcanes a 50 km: las cámaras tienen que mirar lejos
		for cam: Camera3D in [chase_cam, pilot_cam, drone.get("fpv_camera")]:
			cam.far = 60000.0
		pilot_cam.global_position.y = float(world.call("height_at", PILOT_POS.x, PILOT_POS.z)) + 1.7
	hud.connect("mode_pressed", func() -> void:
		hud.call("set_mode", drone.call("next_mode"))
		audio.call("play", "notice"))
	hud.connect("camera_pressed", _next_camera)
	hud.connect("reset_pressed", _reset)
	drone.connect("motors_changed", func(on: bool) -> void: hud.call("set_flying", on))
	drone.connect("crashed", _on_crash)
	input_mgr.connect("rc_takeoff_land", func() -> void:
		if bool(drone.get("flying")):
			drone.call("start_rth")
		else:
			drone.call("takeoff_or_land"))
	input_mgr.connect("rc_camera", _next_camera)
	input_mgr.connect("rc_takeoff_land", func() -> void: _earth_tk += 1)
	input_mgr.connect("rc_camera", func() -> void: _earth_cam += 1)
	input_mgr.connect("rc_mode", func(m: String) -> void:
		drone.call("set_mode", m)
		hud.call("set_mode", m)
		audio.call("play", "notice"))

	updater = Updater.new()
	add_child(updater)
	menu = Menu.new()
	menu.set("input_src", input_mgr)
	menu.set("updater", updater)
	menu.set("drone", drone)
	menu.set("training", training)
	menu.set("audio", audio)
	menu.set("scene_id", scene_id)
	if scene_id != "parque":
		menu.set("credits", str(world.get("credits")))
	add_child(menu)
	hud.connect("menu_pressed", func() -> void: menu.call("open"))
	menu.connect("exercise_chosen", _start_exercise)
	menu.connect("earth_requested", _open_earth)
	updater.connect("update_available", func(v: String) -> void:
		hud.call("show_message", "Hay una versión nueva (%s): ábrela en Menú" % v, 4.0))
	updater.call("check", false)

	_set_camera(0)
	if scene_id == "parque":
		hud.call("show_message", "Espera la señal GPS y mantén pulsado Despegar", 4.0)
	else:
		hud.call("show_message", "Puerto Montt: %s. Espera la señal GPS y despega" % str(world.get("title")), 5.0)


func _set_camera(i: int) -> void:
	cam_index = i
	var fpv: Camera3D = drone.get("fpv_camera")
	match cam_index:
		0:
			fpv.current = true
		1:
			chase_cam.current = true
		_:
			pilot_cam.current = true
	hud.call("set_camera", CAMERA_NAMES[cam_index])
	audio.set("fpv", cam_index == 0)


func _next_camera() -> void:
	_set_camera((cam_index + 1) % CAMERA_NAMES.size())


func _reset() -> void:
	if _replaying:
		_stop_replay()
	_reset_timer = 0.0
	drone.call("reset_to", HOME, 0.0)
	chase_cam.global_position = HOME + Vector3(0, 1.0, 2.5)
	training.call("restart")


func _open_earth(place: String) -> void:
	if not Engine.has_singleton("Rcn1c"):
		hud.call("show_message", "El modo Google Earth funciona solo en el teléfono", 3.0)
		return
	Engine.get_singleton("Rcn1c").call("openEarth", Menu.earth_token(), place, str(drone.get("mode")))
	_earth = true
	# Mientras tanto el juego no dibuja ni simula: todo el teléfono para Google 3D
	drone.set_physics_process(false)
	get_viewport().disable_3d = true
	hud.visible = false


func _earth_frame() -> void:
	var rc: Object = Engine.get_singleton("Rcn1c")
	if not bool(rc.call("isEarthOpen")):
		_earth = false
		drone.set_physics_process(true)
		get_viewport().disable_3d = false
		hud.visible = true
		return
	rc.call("setEarthInput", JSON.stringify({
		"t": input_mgr.get("throttle"), "y": input_mgr.get("yaw"), "p": input_mgr.get("pitch"),
		"r": input_mgr.get("roll"), "g": input_mgr.get("gimbal"), "mode": str(drone.get("mode")),
		"tk": _earth_tk, "cam": _earth_cam}))


func _start_exercise(ex: String) -> void:
	if scene_id != "parque":
		hud.call("show_message", "Las pruebas están en el escenario Parque (Menú → Escenario)", 4.0)
		return
	training.call("start", ex)
	_reset()
	hud.call("show_message", str(Training.HELP[ex]), 5.0)


func _on_crash() -> void:
	hud.call("show_message", "¡Choque! Puedes verlo en Repetición", 3.0)
	audio.call("play", "crash")
	training.call("on_crash")
	_reset_timer = 3.0


func _take_photo() -> void:
	hud.call("set_overlay_visible", false)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	hud.call("set_overlay_visible", true)
	hud.call("flash")
	var stamp := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var dir := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES)
	var saved := ""
	if dir != "":
		dir = dir.path_join("SimuladorMini")
		DirAccess.make_dir_recursive_absolute(dir)
		var path := dir.path_join("vuelo_%s.jpg" % stamp)
		if img.save_jpg(path, 0.92) == OK:
			saved = path
			if Engine.has_singleton("Rcn1c"):
				Engine.get_singleton("Rcn1c").call("scanFile", path)
	if saved == "":
		var fallback := "user://vuelo_%s.jpg" % stamp
		if img.save_jpg(fallback, 0.92) == OK:
			saved = fallback
	if saved.begins_with("user://"):
		hud.call("show_message", "Foto guardada dentro de la app", 2.5)
	elif saved != "":
		hud.call("show_message", "Foto guardada en Imágenes/SimuladorMini", 2.5)
	else:
		hud.call("show_message", "No se pudo guardar la foto", 2.5)


func _record(delta: float) -> void:
	if _replaying or not bool(drone.get("flying")):
		return
	_rec_timer += delta
	if _rec_timer < 1.0 / REPLAY_FPS:
		return
	_rec_timer = 0.0
	var body: Node3D = drone.get("body")
	_rec.append([drone.global_transform, body.rotation])
	if _rec.size() > REPLAY_FRAMES:
		_rec.pop_front()


func _toggle_replay() -> void:
	if _replaying:
		_stop_replay()
		return
	if _rec.size() < 30:
		hud.call("show_message", "Vuela un poco para tener una repetición", 2.5)
		return
	var body: Node3D = drone.get("body")
	_saved = [drone.global_transform, drone.velocity, body.rotation]
	_replaying = true
	_replay_pos = 0.0
	drone.set_physics_process(false)
	_cam_before_replay = cam_index
	_set_camera(1)
	hud.call("set_replaying", true)


func _stop_replay() -> void:
	_replaying = false
	drone.global_transform = _saved[0]
	drone.velocity = _saved[1]
	var body: Node3D = drone.get("body")
	body.rotation = _saved[2]
	drone.set_physics_process(true)
	_set_camera(_cam_before_replay)
	hud.call("set_replaying", false)


func _play_replay(delta: float) -> void:
	_replay_pos += delta * REPLAY_FPS
	var i := int(_replay_pos)
	if i >= _rec.size():
		_stop_replay()
		return
	var frame: Array = _rec[i]
	drone.global_transform = frame[0]
	var body: Node3D = drone.get("body")
	body.rotation = frame[1]


func _status_text() -> Array:
	var flying: bool = drone.get("flying")
	var gps_ok: bool = drone.call("gps_ready")
	var action: String = drone.get("auto_action")
	var battery: float = drone.get("battery")
	var wind_speed: float = drone.call("wind_speed")
	var text := ""
	if _replaying:
		text = "Repetición del vuelo"
	elif not flying:
		text = "Listo para despegar (GPS)" if gps_ok else "Buscando GPS… (%d satélites)" % int(float(drone.get("gps_sats")))
	elif action == "rth":
		text = "Regresando al punto de despegue"
	elif action == "land":
		text = "Aterrizando"
	elif action == "takeoff":
		text = "Despegando"
	else:
		text = "En vuelo (GPS)"
	text += "  ·  " + str(drone.get("mode"))
	var warn := battery <= 20.0 or wind_speed > 8.0 or bool(drone.get("at_max_altitude")) or not gps_ok
	return [text, warn]


func _process(delta: float) -> void:
	if _earth:
		_earth_frame()
		return
	if _replaying:
		_play_replay(delta)
	else:
		_record(delta)
	if _reset_timer > 0.0:
		_reset_timer -= delta
		if _reset_timer <= 0.0:
			_reset()

	var heading: float = drone.get("heading")
	var dpos := drone.global_position

	# Cámara de seguimiento: detrás y un poco por encima del dron
	var behind := Vector3(sin(heading), 0.0, cos(heading)) * 2.5 + Vector3(0, 0.9, 0)
	chase_cam.global_position = chase_cam.global_position.lerp(dpos + behind, minf(1.0, 4.0 * delta))
	var cp := chase_cam.global_position
	var ground: float = world.call("height_at", cp.x, cp.z) + 0.4
	if cp.y < ground:
		chase_cam.global_position.y = ground
	if chase_cam.global_position.distance_to(dpos) > 0.2:
		chase_cam.look_at(dpos + Vector3(0, 0.1, 0), Vector3.UP)

	# Cámara del piloto: fija en tierra, mira al dron
	if pilot_cam.global_position.distance_to(dpos) > 0.5:
		pilot_cam.look_at(dpos + Vector3(0, 0.05, 0), Vector3.UP)

	var body: Node3D = drone.get("body")
	hud.call("set_nav", heading, HOME - dpos, HOME + PILOT_POS - dpos, body.rotation.x, body.rotation.z)
	var target = training.call("current_target")
	hud.call("set_task", str(training.call("status_text")), target != null, (target - dpos) if target != null else Vector3.ZERO)
	var st := _status_text()
	var dist := Vector2(dpos.x - HOME.x, dpos.z - HOME.z).length()
	var link := 4 if dist < 300.0 else (3 if dist < 600.0 else (2 if dist < 900.0 else 1))
	hud.call("set_status", st[0], st[1], int(float(drone.get("gps_sats"))), float(drone.get("battery")),
		float(drone.call("time_left")), float(drone.call("wind_speed")), link)
	var v := drone.velocity
	hud.call("set_telemetry",
		drone.get("mode"),
		dpos.y - HOME.y,
		Vector2(dpos.x - HOME.x, dpos.z - HOME.z).length(),
		Vector2(v.x, v.z).length(),
		v.y,
		drone.get("gimbal_pitch"))
	var rc_on: bool = input_mgr.get("rc_active")
	hud.call("set_controller", rc_on, str(input_mgr.get("rc_status")), float(input_mgr.get("rc_rate")),
		bool(input_mgr.call("uses_touch")))

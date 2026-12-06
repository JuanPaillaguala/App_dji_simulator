extends Node3D
## Arma el mundo: cielo, suelo, árboles, edificios, plataforma de despegue, dron, cámaras y pantalla.

const InputManager := preload("res://scripts/input_manager.gd")
const Drone := preload("res://scripts/drone.gd")
const Hud := preload("res://scripts/hud.gd")
const Menu := preload("res://scripts/menu.gd")
const Updater := preload("res://scripts/updater.gd")
const World := preload("res://scripts/world.gd")

const HOME := Vector3(0, 0, 0)
const CAMERA_NAMES: Array[String] = ["dron", "detrás", "piloto"]

var world: Node3D
var input_mgr: Node
var drone: CharacterBody3D
var hud: CanvasLayer
var menu: CanvasLayer
var updater: Node
var chase_cam: Camera3D
var pilot_cam: Camera3D
var cam_index := 0
var _reset_timer := 0.0


func _ready() -> void:
	world = World.new()
	add_child(world)

	input_mgr = InputManager.new()
	add_child(input_mgr)

	drone = Drone.new()
	drone.set("input_src", input_mgr)
	add_child(drone)
	drone.call("reset_to", HOME, 0.0)

	chase_cam = Camera3D.new()
	chase_cam.fov = 60.0
	chase_cam.far = 1500.0
	add_child(chase_cam)
	chase_cam.global_position = HOME + Vector3(0, 1.0, 2.5)

	pilot_cam = Camera3D.new()
	pilot_cam.fov = 55.0
	pilot_cam.far = 1500.0
	add_child(pilot_cam)
	pilot_cam.global_position = HOME + Vector3(0, 1.7, 5.0)

	hud = Hud.new()
	hud.set("input_src", input_mgr)
	add_child(hud)
	input_mgr.set("left_stick", hud.get("left_stick"))
	input_mgr.set("right_stick", hud.get("right_stick"))

	hud.connect("takeoff_pressed", func() -> void: drone.call("takeoff_or_land"))
	hud.connect("mode_pressed", func() -> void: hud.call("set_mode", drone.call("next_mode")))
	hud.connect("camera_pressed", _next_camera)
	hud.connect("reset_pressed", _reset)
	drone.connect("motors_changed", func(on: bool) -> void: hud.call("set_flying", on))
	drone.connect("crashed", _on_crash)
	input_mgr.connect("rc_takeoff_land", func() -> void: drone.call("takeoff_or_land"))
	input_mgr.connect("rc_camera", _next_camera)
	input_mgr.connect("rc_mode", func(m: String) -> void:
		drone.call("set_mode", m)
		hud.call("set_mode", m))

	updater = Updater.new()
	add_child(updater)
	menu = Menu.new()
	menu.set("input_src", input_mgr)
	menu.set("updater", updater)
	add_child(menu)
	hud.connect("menu_pressed", func() -> void: menu.call("open"))
	updater.connect("update_available", func(v: String) -> void:
		hud.call("show_message", "Hay una versión nueva (%s): ábrela en Menú" % v, 4.0))
	updater.call("check", false)

	_set_camera(0)
	hud.call("show_message", "Pulsa Despegar para empezar", 3.0)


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


func _next_camera() -> void:
	_set_camera((cam_index + 1) % CAMERA_NAMES.size())


func _reset() -> void:
	_reset_timer = 0.0
	drone.call("reset_to", HOME, 0.0)
	chase_cam.global_position = HOME + Vector3(0, 1.0, 2.5)


func _on_crash() -> void:
	hud.call("show_message", "¡Choque! Volviendo al inicio…", 2.0)
	_reset_timer = 2.0


func _process(delta: float) -> void:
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

	hud.call("set_nav", heading, HOME - dpos)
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

extends Node3D
## Arma el mundo: cielo, suelo, árboles, edificios, plataforma de despegue, dron, cámaras y pantalla.

const InputManager := preload("res://scripts/input_manager.gd")
const Drone := preload("res://scripts/drone.gd")
const Hud := preload("res://scripts/hud.gd")
const Menu := preload("res://scripts/menu.gd")
const Updater := preload("res://scripts/updater.gd")

const HOME := Vector3(0, 0, 0)
const CAMERA_NAMES: Array[String] = ["dron", "detrás", "piloto"]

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
	_build_environment()
	_build_ground()
	_build_props()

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


func _build_environment() -> void:
	var env := Environment.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.32, 0.52, 0.85)
	sky_mat.sky_horizon_color = Color(0.72, 0.8, 0.9)
	sky_mat.ground_horizon_color = Color(0.72, 0.8, 0.9)
	sky_mat.ground_bottom_color = Color(0.3, 0.35, 0.3)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_light_color = Color(0.72, 0.8, 0.9)
	env.fog_density = 0.0015
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 35, 0)
	sun.light_energy = 1.1
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 60.0
	add_child(sun)


func _checker_texture(a: Color, b: Color) -> ImageTexture:
	var img := Image.create_empty(64, 64, true, Image.FORMAT_RGB8)
	for x in 64:
		for y in 64:
			img.set_pixel(x, y, a if ((x / 32) + (y / 32)) % 2 == 0 else b)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _build_ground() -> void:
	var ground := StaticBody3D.new()
	add_child(ground)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1000, 1, 1000)
	shape.shape = box
	shape.position = Vector3(0, -0.5, 0)
	ground.add_child(shape)

	var plane := PlaneMesh.new()
	plane.size = Vector2(1000, 1000)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = _checker_texture(Color(0.33, 0.52, 0.25), Color(0.36, 0.56, 0.27))
	mat.uv1_scale = Vector3(250, 250, 1)  # cuadros de 2 m para notar la velocidad
	mat.roughness = 1.0
	var mi := MeshInstance3D.new()
	mi.mesh = plane
	mi.material_override = mat
	ground.add_child(mi)

	# Plataforma de despegue con una H
	var pad := MeshInstance3D.new()
	var pad_mesh := CylinderMesh.new()
	pad_mesh.top_radius = 0.6
	pad_mesh.bottom_radius = 0.6
	pad_mesh.height = 0.01
	pad.mesh = pad_mesh
	var pad_mat := StandardMaterial3D.new()
	pad_mat.albedo_color = Color(0.85, 0.5, 0.1)
	pad.material_override = pad_mat
	pad.position = HOME + Vector3(0, 0.005, 0)
	add_child(pad)
	var h_mat := StandardMaterial3D.new()
	h_mat.albedo_color = Color.WHITE
	for part: Array in [[Vector3(-0.18, 0, 0), Vector3(0.06, 0.004, 0.5)], [Vector3(0.18, 0, 0), Vector3(0.06, 0.004, 0.5)], [Vector3(0, 0, 0), Vector3(0.36, 0.004, 0.06)]]:
		var bar := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = part[1]
		bar.mesh = bm
		bar.material_override = h_mat
		bar.position = HOME + Vector3(0, 0.012, 0) + (part[0] as Vector3)
		add_child(bar)


func _build_props() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242

	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.top_radius = 0.15
	trunk_mesh.bottom_radius = 0.22
	trunk_mesh.height = 2.0
	var trunk_mat := StandardMaterial3D.new()
	trunk_mat.albedo_color = Color(0.4, 0.27, 0.15)
	var crown_mesh := CylinderMesh.new()
	crown_mesh.top_radius = 0.0
	crown_mesh.bottom_radius = 1.6
	crown_mesh.height = 4.5
	var crown_mat := StandardMaterial3D.new()
	crown_mat.albedo_color = Color(0.16, 0.38, 0.18)
	var tree_shape := CylinderShape3D.new()
	tree_shape.radius = 1.1
	tree_shape.height = 6.5

	var placed := 0
	while placed < 140:
		var pos := Vector3(rng.randf_range(-220, 220), 0, rng.randf_range(-220, 220))
		if pos.length() < 18.0:
			continue  # deja libre la zona de despegue
		var s := rng.randf_range(0.8, 1.5)
		var tree := StaticBody3D.new()
		tree.position = pos
		tree.scale = Vector3(s, s, s)
		add_child(tree)
		var trunk := MeshInstance3D.new()
		trunk.mesh = trunk_mesh
		trunk.material_override = trunk_mat
		trunk.position = Vector3(0, 1.0, 0)
		tree.add_child(trunk)
		var crown := MeshInstance3D.new()
		crown.mesh = crown_mesh
		crown.material_override = crown_mat
		crown.position = Vector3(0, 4.0, 0)
		tree.add_child(crown)
		var cs := CollisionShape3D.new()
		cs.shape = tree_shape
		cs.position = Vector3(0, 3.25, 0)
		tree.add_child(cs)
		placed += 1

	# Edificios bajos
	var colors: Array[Color] = [Color(0.8, 0.78, 0.72), Color(0.7, 0.55, 0.45), Color(0.6, 0.62, 0.68)]
	placed = 0
	while placed < 16:
		var pos := Vector3(rng.randf_range(-180, 180), 0, rng.randf_range(-180, 180))
		if pos.length() < 35.0:
			continue
		var size := Vector3(rng.randf_range(6, 14), rng.randf_range(4, 18), rng.randf_range(6, 14))
		var b := StaticBody3D.new()
		b.position = pos + Vector3(0, size.y / 2.0, 0)
		add_child(b)
		var mesh := BoxMesh.new()
		mesh.size = size
		var mat := StandardMaterial3D.new()
		mat.albedo_color = colors[placed % colors.size()]
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = mat
		b.add_child(mi)
		var shape := BoxShape3D.new()
		shape.size = size
		var cs := CollisionShape3D.new()
		cs.shape = shape
		b.add_child(cs)
		placed += 1

	# Postes de colores cerca de la plataforma para practicar recorridos
	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.12
	pole_mesh.bottom_radius = 0.12
	pole_mesh.height = 4.0
	var pole_shape := CylinderShape3D.new()
	pole_shape.radius = 0.12
	pole_shape.height = 4.0
	var pole_mat := StandardMaterial3D.new()
	pole_mat.albedo_color = Color(0.95, 0.3, 0.2)
	for p: Vector3 in [Vector3(-6, 0, -10), Vector3(6, 0, -10), Vector3(6, 0, -22), Vector3(-6, 0, -22)]:
		var pole := StaticBody3D.new()
		pole.position = p + Vector3(0, 2.0, 0)
		add_child(pole)
		var mi := MeshInstance3D.new()
		mi.mesh = pole_mesh
		mi.material_override = pole_mat
		pole.add_child(mi)
		var cs := CollisionShape3D.new()
		cs.shape = pole_shape
		pole.add_child(cs)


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
	if chase_cam.global_position.distance_to(dpos) > 0.2:
		chase_cam.look_at(dpos + Vector3(0, 0.1, 0), Vector3.UP)

	# Cámara del piloto: fija en tierra, mira al dron
	if pilot_cam.global_position.distance_to(dpos) > 0.5:
		pilot_cam.look_at(dpos + Vector3(0, 0.05, 0), Vector3.UP)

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

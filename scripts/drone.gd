extends CharacterBody3D
## Dron estabilizado parecido al Mini 4K. No simula aerodinámica: las palancas piden
## velocidades y el dron las alcanza con aceleración, como un dron con GPS.

signal crashed
signal motors_changed(on: bool)

# Velocidades por modo (aprox. ficha del Mini 4K, ajustables).
const MODE_ORDER: Array[String] = ["Cine", "Normal", "Sport"]
const MAX_H := {"Cine": 4.0, "Normal": 10.0, "Sport": 16.0}  # m/s horizontal
const MAX_UP := {"Cine": 2.0, "Normal": 4.0, "Sport": 5.0}  # m/s subida
const MAX_DOWN := {"Cine": 1.5, "Normal": 3.0, "Sport": 3.5}  # m/s bajada
const YAW_RATE := {"Cine": 40.0, "Normal": 90.0, "Sport": 150.0}  # grados/s
const ACCEL := {"Cine": 2.5, "Normal": 5.0, "Sport": 8.0}  # m/s²
const TILT := {"Cine": 10.0, "Normal": 20.0, "Sport": 30.0}  # grados de inclinación visual

const TAKEOFF_HEIGHT := 1.2
const CRASH_SPEED := 2.5

var input_src: Node
var mode := "Normal"
var flying := false
## "" (manual), "takeoff" o "land".
var auto_action := ""
var heading := 0.0
var gimbal_pitch := -10.0

var body: Node3D
var gimbal: Node3D
var fpv_camera: Camera3D

var _rotors: Array[Node3D] = []
var _rotor_speed := 0.0
var _takeoff_y := 0.0
var _down_timer := 0.0


func _ready() -> void:
	_build_model()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.30, 0.10, 0.26)
	shape.shape = box
	shape.position = Vector3(0, 0.05, 0)
	add_child(shape)
	floor_max_angle = deg_to_rad(40.0)


func _mat(color: Color, alpha := 1.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(color.r, color.g, color.b, alpha)
	if alpha < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.roughness = 0.6
	return m


func _mesh(mesh: Mesh, mat: Material, pos: Vector3, parent: Node3D) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi


func _build_model() -> void:
	body = Node3D.new()
	add_child(body)
	var grey := _mat(Color(0.55, 0.57, 0.6))
	var dark := _mat(Color(0.15, 0.15, 0.17))

	var hull := BoxMesh.new()
	hull.size = Vector3(0.09, 0.055, 0.17)
	_mesh(hull, grey, Vector3(0, 0.07, 0), body)

	var arm := BoxMesh.new()
	arm.size = Vector3(0.012, 0.012, 0.12)
	var rotor_mesh := CylinderMesh.new()
	rotor_mesh.top_radius = 0.065
	rotor_mesh.bottom_radius = 0.065
	rotor_mesh.height = 0.004
	var rotor_mat := _mat(Color(0.2, 0.2, 0.2), 0.35)
	var leg := BoxMesh.new()
	leg.size = Vector3(0.01, 0.06, 0.01)
	for p: Vector3 in [Vector3(0.1, 0, -0.08), Vector3(-0.1, 0, -0.08), Vector3(0.1, 0, 0.08), Vector3(-0.1, 0, 0.08)]:
		var a := _mesh(arm, dark, Vector3(p.x * 0.55, 0.08, p.z * 0.55), body)
		a.look_at_from_position(a.position, Vector3(p.x, 0.08, p.z), Vector3.UP)
		_mesh(leg, dark, Vector3(p.x, 0.04, p.z), body)
		var rotor := _mesh(rotor_mesh, rotor_mat, Vector3(p.x, 0.1, p.z), body)
		_rotors.append(rotor)

	# Cámara delantera (el frente del dron mira hacia -Z).
	var cam_ball := SphereMesh.new()
	cam_ball.radius = 0.02
	cam_ball.height = 0.04
	_mesh(cam_ball, dark, Vector3(0, 0.055, -0.095), body)

	# Luz trasera para saber hacia dónde mira el dron desde lejos.
	var tail := BoxMesh.new()
	tail.size = Vector3(0.04, 0.01, 0.01)
	var tail_mat := _mat(Color(0.1, 1.0, 0.3))
	tail_mat.emission_enabled = true
	tail_mat.emission = Color(0.1, 1.0, 0.3)
	_mesh(tail, tail_mat, Vector3(0, 0.07, 0.088), body)

	# Gimbal estabilizado: no se inclina con el cuerpo, solo gira con el rumbo.
	gimbal = Node3D.new()
	gimbal.position = Vector3(0, 0.055, -0.11)
	add_child(gimbal)
	fpv_camera = Camera3D.new()
	fpv_camera.fov = 52.0
	fpv_camera.near = 0.03
	fpv_camera.far = 1500.0
	gimbal.add_child(fpv_camera)


func set_mode(new_mode: String) -> void:
	mode = new_mode


func next_mode() -> String:
	var i := MODE_ORDER.find(mode)
	mode = MODE_ORDER[(i + 1) % MODE_ORDER.size()]
	return mode


func takeoff_or_land() -> void:
	if not flying:
		flying = true
		auto_action = "takeoff"
		_takeoff_y = global_position.y
		motors_changed.emit(true)
	elif auto_action == "land":
		auto_action = ""
	else:
		auto_action = "land"


func reset_to(pos: Vector3, yaw: float) -> void:
	flying = false
	auto_action = ""
	velocity = Vector3.ZERO
	global_position = pos
	heading = yaw
	rotation = Vector3(0, yaw, 0)
	body.rotation = Vector3.ZERO
	motors_changed.emit(false)


func altitude(home: Vector3) -> float:
	return global_position.y - home.y


func _physics_process(delta: float) -> void:
	# Gimbal
	gimbal_pitch = clampf(gimbal_pitch + float(input_src.get("gimbal")) * 45.0 * delta, -90.0, 20.0)
	gimbal.rotation.x = deg_to_rad(gimbal_pitch)

	_rotor_speed = move_toward(_rotor_speed, 40.0 if flying else 0.0, 60.0 * delta)
	for r in _rotors:
		r.rotate_y(_rotor_speed * delta)

	if not flying:
		velocity = Vector3.ZERO
		return

	var t: float = input_src.get("throttle")
	var y: float = input_src.get("yaw")
	var p: float = input_src.get("pitch")
	var r: float = input_src.get("roll")

	if auto_action == "takeoff":
		if global_position.y >= _takeoff_y + TAKEOFF_HEIGHT:
			auto_action = ""
		else:
			t = 0.5
			p = 0.0
			r = 0.0
			y = 0.0
	elif auto_action == "land":
		if absf(t) > 0.5 or absf(p) > 0.5 or absf(r) > 0.5:
			auto_action = ""  # el piloto toma el control y cancela el aterrizaje
		else:
			t = -0.4
			p = 0.0
			r = 0.0

	var max_h: float = MAX_H[mode]
	var accel: float = ACCEL[mode]

	heading -= y * deg_to_rad(YAW_RATE[mode]) * delta
	rotation.y = heading

	var fwd := Vector3(-sin(heading), 0.0, -cos(heading))
	var right := Vector3(cos(heading), 0.0, -sin(heading))
	var target_h: Vector3 = (fwd * p + right * r) * max_h
	if target_h.length() > max_h:
		target_h = target_h.normalized() * max_h
	var hv := Vector3(velocity.x, 0.0, velocity.z)
	var a := accel
	if target_h.length() < hv.length():
		a *= 1.4  # frena un poco más fuerte de lo que acelera
	hv = hv.move_toward(target_h, a * delta)

	var target_v: float = t * (float(MAX_UP[mode]) if t > 0.0 else float(MAX_DOWN[mode]))
	var vy := move_toward(velocity.y, target_v, accel * 1.2 * delta)

	var pre_speed := Vector3(hv.x, vy, hv.z).length()
	velocity = Vector3(hv.x, vy, hv.z)
	move_and_slide()

	# Choques contra árboles o edificios
	for i in get_slide_collision_count():
		var c := get_slide_collision(i)
		if c.get_normal().y < 0.7 and pre_speed > CRASH_SPEED:
			_crash()
			return

	# Inclinación visual del cuerpo según lo que pide el piloto
	var tilt := deg_to_rad(TILT[mode])
	body.rotation.x = lerpf(body.rotation.x, -p * tilt, minf(1.0, 6.0 * delta))
	body.rotation.z = lerpf(body.rotation.z, -r * tilt, minf(1.0, 6.0 * delta))

	# Apagar motores al quedarse en el suelo con la palanca abajo
	if is_on_floor() and t < -0.3:
		_down_timer += delta
		if _down_timer > 1.0:
			flying = false
			auto_action = ""
			body.rotation = Vector3.ZERO
			motors_changed.emit(false)
	else:
		_down_timer = 0.0


func _crash() -> void:
	flying = false
	auto_action = ""
	velocity = Vector3.ZERO
	body.rotation = Vector3(0.6, 0.0, 0.9)
	motors_changed.emit(false)
	crashed.emit()

extends CharacterBody3D
## Dron estabilizado parecido al Mini 4K. No simula aerodinámica: las palancas piden
## velocidades y el dron las alcanza con aceleración, como un dron con GPS.

signal crashed
signal motors_changed(on: bool)
signal warning(text: String)
## Apagó los motores en el suelo sin chocar.
signal landed

# Valores por modo. Subida/bajada/velocidad máxima y 40° de inclinación en Sport salen de la
# ficha oficial del Mini 4K; los de Cine y Normal son los del manual del Mini 2 (misma estructura).
# Lo demás (resistencia del aire, rapidez de reacción) está ajustado a mano para que se sienta igual.
const MODE_ORDER: Array[String] = ["Cine", "Normal", "Sport"]
const MAX_H := {"Cine": 6.0, "Normal": 10.0, "Sport": 16.0}  # m/s horizontal
const MAX_UP := {"Cine": 2.0, "Normal": 3.0, "Sport": 5.0}  # m/s subida
const MAX_DOWN := {"Cine": 1.5, "Normal": 3.0, "Sport": 3.5}  # m/s bajada
const YAW_RATE := {"Cine": 30.0, "Normal": 60.0, "Sport": 130.0}  # grados/s
const YAW_ACCEL := {"Cine": 60.0, "Normal": 200.0, "Sport": 500.0}  # grados/s²
const MAX_TILT := {"Cine": 15.0, "Normal": 25.0, "Sport": 40.0}  # grados
const TILT_RATE := {"Cine": 35.0, "Normal": 110.0, "Sport": 220.0}  # grados/s que puede cambiar la inclinación
const VEL_GAIN := {"Cine": 1.0, "Normal": 2.0, "Sport": 2.4}  # qué tan fuerte corrige la velocidad
const VERT_ACCEL := {"Cine": 1.5, "Normal": 3.0, "Sport": 5.0}  # m/s²
const EXPO := {"Cine": 0.45, "Normal": 0.25, "Sport": 0.15}  # suavidad cerca del centro de la palanca
const DRAG := 0.3  # resistencia del aire (1/s)
const G := 9.81
const MAX_ALTITUDE := 120.0

const TAKEOFF_HEIGHT := 1.2
const CRASH_SPEED := 2.5

# Batería: ~31 min en vuelo estacionario (ficha del Mini 4K); gasta más al ir rápido o subir.
const FLIGHT_TIME_S := 31.0 * 60.0
const LOW_BATTERY := 20.0
const CRITICAL_BATTERY := 8.0
# Viento: niveles del menú (m/s). El Mini 4K resiste hasta 10,7 m/s.
const WIND_SPEEDS: Array[float] = [0.0, 3.0, 7.0, 11.0]
const WIND_NAMES: Array[String] = ["Sin viento", "Suave", "Moderado", "Fuerte"]
const STRONG_WIND := 8.0
# Regreso al punto de despegue
const RTH_ALTITUDE := 30.0
const GPS_READY := 10

var input_src: Node
var mode := "Normal"
var flying := false
## "" (manual), "takeoff", "land" o "rth" (regreso al punto de despegue).
var auto_action := ""
var battery := 100.0
var gps_sats := 0.0
var wind_level := 1  # viento suave por defecto (se guarda la elección del Menú)
var wind := Vector3.ZERO
var at_max_altitude := false
var _home := Vector3.ZERO
var _rth_alt := RTH_ALTITUDE
var _warned_low := false
var _warned_critical := false
var _warned_wind := false
var _wind_noise := FastNoiseLite.new()
var _wind_angle := 0.7
var heading := 0.0
var gimbal_pitch := -10.0

var body: Node3D
var gimbal: Node3D
var fpv_camera: Camera3D

var _rotors: Array[Node3D] = []
var _rotor_speed := 0.0
var _takeoff_y := 0.0
var _down_timer := 0.0
var _home_y := 0.0
var _yaw_rate := 0.0  # grados/s actuales
## Aceleración horizontal que produce la inclinación actual (mundo).
var tilt_acc := Vector3.ZERO
var _time := 0.0
## Esfuerzo de los motores: 1 = estacionario, más al subir o acelerar (para el sonido).
var motor_load := 0.0
## Giro de las hélices de 0 (paradas) a 1 (en vuelo).
var spool := 0.0
## Distancia al suelo o techo que hay debajo (m); -1 si está muy alto.
var ground_dist := -1.0
var _ray: RayCast3D


func _ready() -> void:
	var cfg := ConfigFile.new()
	if cfg.load("user://viento.cfg") == OK:
		wind_level = clampi(int(cfg.get_value("viento", "nivel", 1)), 0, WIND_SPEEDS.size() - 1)
	_build_model()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.30, 0.10, 0.26)
	shape.shape = box
	shape.position = Vector3(0, 0.05, 0)
	add_child(shape)
	floor_max_angle = deg_to_rad(40.0)
	# Sensor hacia abajo (como los sensores de visión inferiores): protección al aterrizar
	_ray = RayCast3D.new()
	_ray.target_position = Vector3(0, -6.0, 0)
	_ray.position = Vector3(0, 0.05, 0)
	add_child(_ray)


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
	fpv_camera.fov = 46.0  # ~83° en diagonal, como la cámara del Mini 4K
	fpv_camera.near = 0.03
	fpv_camera.far = 1500.0
	gimbal.add_child(fpv_camera)


func set_mode(new_mode: String) -> void:
	mode = new_mode


func next_mode() -> String:
	var i := MODE_ORDER.find(mode)
	mode = MODE_ORDER[(i + 1) % MODE_ORDER.size()]
	return mode


func gps_ready() -> bool:
	return gps_sats >= GPS_READY


## Segundos de vuelo que quedan al ritmo de gasto en estacionario.
func time_left() -> float:
	return battery / 100.0 * FLIGHT_TIME_S


func wind_speed() -> float:
	return Vector2(wind.x, wind.z).length()


func set_wind_level(level: int) -> void:
	wind_level = clampi(level, 0, WIND_SPEEDS.size() - 1)
	_warned_wind = false
	var cfg := ConfigFile.new()
	cfg.set_value("viento", "nivel", wind_level)
	cfg.save("user://viento.cfg")


func start_rth() -> void:
	if not flying:
		return
	if auto_action == "rth":
		auto_action = ""
		warning.emit("Regreso cancelado")
		return
	auto_action = "rth"
	_rth_alt = maxf(RTH_ALTITUDE, global_position.y - _home.y)
	warning.emit("Regresando al punto de despegue")


func takeoff_or_land() -> void:
	if not flying:
		if not gps_ready():
			warning.emit("Esperando señal GPS…")
			return
		if battery <= CRITICAL_BATTERY:
			warning.emit("Batería demasiado baja para despegar")
			return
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
	_home = pos
	_home_y = pos.y
	battery = 100.0
	gps_sats = 0.0
	_warned_low = false
	_warned_critical = false
	_warned_wind = false
	at_max_altitude = false
	_yaw_rate = 0.0
	tilt_acc = Vector3.ZERO
	rotation = Vector3(0, yaw, 0)
	body.rotation = Vector3.ZERO
	body.position = Vector3.ZERO
	motors_changed.emit(false)


func altitude(home: Vector3) -> float:
	return global_position.y - home.y


func _physics_process(delta: float) -> void:
	# Gimbal
	gimbal_pitch = clampf(gimbal_pitch + float(input_src.get("gimbal")) * 45.0 * delta, -90.0, 20.0)
	gimbal.rotation.x = deg_to_rad(gimbal_pitch)

	_rotor_speed = move_toward(_rotor_speed, 40.0 if flying else 0.0, 60.0 * delta)
	spool = _rotor_speed / 40.0
	ground_dist = -1.0
	if _ray.is_colliding():
		ground_dist = global_position.y - _ray.get_collision_point().y
	for r in _rotors:
		r.rotate_y(_rotor_speed * delta)

	_time += delta
	gps_sats = minf(18.0, gps_sats + 2.5 * delta)
	_update_wind(delta)

	if not flying:
		velocity = Vector3.ZERO
		motor_load = move_toward(motor_load, 0.0, 2.0 * delta)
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
		if battery > CRITICAL_BATTERY and (absf(t) > 0.5 or absf(p) > 0.5 or absf(r) > 0.5):
			auto_action = ""  # el piloto toma el control y cancela el aterrizaje
		else:
			t = -0.4
			p = 0.0
			r = 0.0
	elif auto_action == "rth":
		if absf(t) > 0.6 or absf(p) > 0.6 or absf(r) > 0.6 or absf(y) > 0.6:
			auto_action = ""
			warning.emit("Regreso cancelado por el piloto")
		else:
			var cmd := _rth_command()
			t = cmd.x
			y = cmd.y
			p = cmd.z
			r = 0.0

	# Curva de palanca (expo): movimientos finos cerca del centro
	var e: float = EXPO[mode]
	p = p * (1.0 - e) + p * p * p * e
	r = r * (1.0 - e) + r * r * r * e
	y = y * (1.0 - e) + y * y * y * e

	# Giro con aceleración limitada: arranca y se detiene suave
	_yaw_rate = move_toward(_yaw_rate, -y * float(YAW_RATE[mode]), float(YAW_ACCEL[mode]) * delta)
	heading += deg_to_rad(_yaw_rate) * delta
	rotation.y = heading

	# Movimiento horizontal como un multirrotor real: para acelerar se inclina, y la
	# inclinación tarda en cambiar. Al soltar la palanca se inclina hacia atrás para frenar.
	var max_h: float = MAX_H[mode]
	var fwd := Vector3(-sin(heading), 0.0, -cos(heading))
	var right := Vector3(cos(heading), 0.0, -sin(heading))
	var stick := Vector2(r, p)
	if stick.length() > 1.0:
		stick = stick.normalized()
	var target_h: Vector3 = (fwd * stick.y + right * stick.x) * max_h
	var hv := Vector3(velocity.x, 0.0, velocity.z)
	var air := hv - wind  # el aire frena respecto al viento, no al suelo
	var a_cmd: Vector3 = (target_h - hv) * float(VEL_GAIN[mode]) + air * DRAG
	var max_a: float = G * tan(deg_to_rad(MAX_TILT[mode]))
	if a_cmd.length() > max_a:
		a_cmd = a_cmd.normalized() * max_a
	var diff: Vector3 = a_cmd - tilt_acc
	var max_step: float = G * deg_to_rad(TILT_RATE[mode]) * delta
	if diff.length() > max_step:
		diff = diff.normalized() * max_step
	tilt_acc += diff
	hv += (tilt_acc - air * DRAG) * delta

	# Vertical
	var target_v: float = t * (float(MAX_UP[mode]) if t > 0.0 else float(MAX_DOWN[mode]))
	var reached := global_position.y - _home_y >= MAX_ALTITUDE
	if reached and target_v > 0.0:
		target_v = 0.0
	if reached and not at_max_altitude:
		warning.emit("Altura máxima alcanzada (120 m)")
	at_max_altitude = reached
	# Protección de aterrizaje: cerca del suelo baja despacio, como el Mini con sus sensores
	var near_ground := ground_dist >= 0.0 and ground_dist < 1.2
	if near_ground and target_v < -0.7 and auto_action != "takeoff":
		target_v = -0.7
	# Efecto suelo: bajo 0,5 m el aire rebota y el dron flota y tiembla un poco
	if ground_dist >= 0.0 and ground_dist < 0.5 and auto_action != "land" and t > -0.3:
		target_v += (0.5 - ground_dist) * 0.8
	var vy_before := velocity.y
	var vy := move_toward(velocity.y, target_v, float(VERT_ACCEL[mode]) * delta)

	var pre_speed := Vector3(hv.x, vy, hv.z).length()
	velocity = Vector3(hv.x, vy, hv.z)
	move_and_slide()

	# Choques contra árboles o edificios
	for i in get_slide_collision_count():
		var c := get_slide_collision(i)
		if c.get_normal().y < 0.7 and pre_speed > CRASH_SPEED:
			_crash()
			return

	# Inclinación del cuerpo = la inclinación real que está usando para acelerar o frenar
	var a_fwd := tilt_acc.dot(fwd)
	var a_right := tilt_acc.dot(right)
	body.rotation.x = -atan(a_fwd / G)
	body.rotation.z = -atan(a_right / G)
	_drain_battery(delta, Vector2(hv.x, hv.z).length(), vy)
	# Esfuerzo de motores: sostener el peso con la inclinación + aceleración vertical
	var tilt_cos := cos(clampf(atan(tilt_acc.length() / G), 0.0, 1.2))
	var load_now := (1.0 + (vy - vy_before) / maxf(delta, 0.001) / G) / tilt_cos + wind_speed() * 0.015
	motor_load = lerpf(motor_load, clampf(load_now, 0.6, 1.7), minf(1.0, 6.0 * delta))
	# Pequeño balanceo de vuelo estacionario (más fuerte con viento y pegado al suelo)
	var wob := 1.0 + wind_speed() * 0.12
	if ground_dist >= 0.0 and ground_dist < 0.5:
		wob += 1.5
	body.position = Vector3(sin(_time * 1.7) * 0.004, sin(_time * 2.3) * 0.005, cos(_time * 1.3) * 0.004) * wob

	# Apagar motores al quedarse en el suelo con la palanca abajo
	if is_on_floor() and t < -0.3:
		_down_timer += delta
		if _down_timer > 1.0:
			flying = false
			auto_action = ""
			body.rotation = Vector3.ZERO
			body.position = Vector3.ZERO
			tilt_acc = Vector3.ZERO
			_yaw_rate = 0.0
			motors_changed.emit(false)
			landed.emit()
	else:
		_down_timer = 0.0


func _update_wind(delta: float) -> void:
	var speed: float = WIND_SPEEDS[wind_level]
	if speed <= 0.0:
		wind = Vector3.ZERO
		return
	# Dirección que cambia despacio y ráfagas de ±35 %
	_wind_angle += _wind_noise.get_noise_1d(_time * 3.0) * 0.15 * delta
	var gust := 1.0 + 0.35 * _wind_noise.get_noise_1d(_time * 40.0 + 100.0)
	wind = Vector3(cos(_wind_angle), 0.0, sin(_wind_angle)) * speed * gust
	if flying and wind_speed() > STRONG_WIND and not _warned_wind:
		_warned_wind = true
		warning.emit("Viento fuerte: vuela con cuidado")


func _drain_battery(delta: float, h_speed: float, v_speed: float) -> void:
	var factor := 1.0 + 0.5 * h_speed / 16.0 + 0.3 * maxf(0.0, v_speed) / 5.0 + 0.2 * wind_speed() / 11.0
	battery = maxf(0.0, battery - 100.0 / FLIGHT_TIME_S * factor * delta)
	if battery <= LOW_BATTERY and not _warned_low:
		_warned_low = true
		warning.emit("Batería baja (%d %%): regresa pronto" % int(battery))
	if battery <= CRITICAL_BATTERY and not _warned_critical:
		_warned_critical = true
		auto_action = "land"
		warning.emit("Batería crítica: aterrizaje forzado")
	if battery <= 0.0:
		_crash()


## Devuelve (gas, giro, avance) para volver solo al punto de despegue.
func _rth_command() -> Vector3:
	var gp := global_position
	var to_home := Vector3(_home.x - gp.x, 0.0, _home.z - gp.z)
	var dist := to_home.length()
	var alt := gp.y - _home.y
	if dist < 1.0:
		auto_action = "land"
		warning.emit("Sobre el punto de despegue: aterrizando")
		return Vector3.ZERO
	var target_alt := _rth_alt if dist > 15.0 else alt
	var t := clampf((target_alt - alt) * 0.5, -1.0, 1.0)
	var want := atan2(-to_home.x, -to_home.z)
	var diff := wrapf(want - heading, -PI, PI)
	var y := clampf(-diff * 1.5, -1.0, 1.0)
	var p := 0.0
	if absf(diff) < 0.4 and alt > target_alt - 3.0:
		p = clampf(dist / 25.0, 0.12, 1.0)
	return Vector3(t, y, p)


func _crash() -> void:
	flying = false
	auto_action = ""
	velocity = Vector3.ZERO
	tilt_acc = Vector3.ZERO
	_yaw_rate = 0.0
	body.rotation = Vector3(0.6, 0.0, 0.9)
	motors_changed.emit(false)
	crashed.emit()

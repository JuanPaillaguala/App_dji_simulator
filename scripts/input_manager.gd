extends Node
## Junta todas las formas de mandar el dron en cuatro ejes, en Modo 2 (el de DJI por defecto):
##   palanca izquierda: arriba/abajo = subir/bajar, lados = girar
##   palanca derecha:   arriba/abajo = avanzar/retroceder, lados = moverse de lado
## Fuentes: palancas táctiles, mando (Bluetooth/USB) y teclado (para probar en PC).
## Y el control DJI RC-N1C por USB-C, a través del plugin Android "Rcn1c".

signal rc_takeoff_land
signal rc_camera
signal rc_mode(mode: String)

const RC_MODES: Array[String] = ["Sport", "Normal", "Cine"]  # código del interruptor 0, 1, 2
const RC_BTN_RTH := 0x0080
const RC_BTN_FN := 0x0002

const DEADZONE := 0.08

var left_stick: Control
var right_stick: Control

var throttle := 0.0
var yaw := 0.0
var pitch := 0.0
var roll := 0.0
## -1 baja la cámara, +1 la sube.
var gimbal := 0.0
## Lo ponen los botones táctiles del gimbal.
var gimbal_touch := 0.0

## De dónde salen las órdenes: "auto", "touch" (táctil), "pad" (mando) o "rc" (RC-N1C).
var source := "auto"
## Invertir ejes del RC-N1C: gas, giro, avance, lateral.
var rc_invert := {"throttle": false, "yaw": false, "pitch": false, "roll": false}
## Últimos valores crudos del RC-N1C (para la pantalla de prueba).
var rc_values := [0.0, 0.0, 0.0, 0.0, 0.0]

const SETTINGS_PATH := "user://ajustes.cfg"

## Control RC-N1C
var rc_active := false
var rc_status := "Sin conectar"
var _rc_smooth: Array = []
var rc_active_prev := false
var rc_rate := 0.0
## Diagnóstico: dispositivos USB que ve el teléfono.
var rc_devices := ""
var rc_plugin_loaded := false
var _rc: Object
var _rc_retry := 0.0
var _rc_buttons := 0
var _rc_mode := -1


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	load_settings()
	if Engine.has_singleton("Rcn1c"):
		_rc = Engine.get_singleton("Rcn1c")
		rc_plugin_loaded = true
	else:
		rc_status = "Solo en Android"


func _poll_rc(delta: float) -> Array:
	if _rc == null:
		return []
	if not bool(_rc.call("isActive")):
		rc_active = false
		rc_active_prev = false
		_rc_retry -= delta
		if _rc_retry <= 0.0:
			_rc_retry = 2.0  # reintenta cada 2 s: así se conecta solo al enchufar el control
			_rc.call("connectController")
			rc_devices = str(_rc.call("listDevices"))
		rc_status = str(_rc.call("getStatus"))
		return []
	var st: Array = Array(_rc.call("getState"))
	if st.size() < 9:
		return []
	rc_values = st.slice(0, 5)
	if not rc_active:
		_rc_mode = -1
		_rc_buttons = int(st[5])
	rc_active = true
	rc_rate = float(st[7])
	rc_status = str(_rc.call("getStatus"))
	# Suaviza las palancas: por el modo accesorio llegan unas 9 veces por segundo
	if _rc_smooth.size() != 5 or not rc_active_prev:
		_rc_smooth = st.slice(0, 5)
	var k := clampf(delta * 18.0, 0.0, 1.0)
	for i in 5:
		_rc_smooth[i] = lerpf(float(_rc_smooth[i]), float(st[i]), k)
		st[i] = _rc_smooth[i]
	rc_active_prev = true

	var buttons := int(st[5])
	var pressed := buttons & ~_rc_buttons
	_rc_buttons = buttons
	if pressed & RC_BTN_RTH:
		rc_takeoff_land.emit()
	if pressed & RC_BTN_FN:
		rc_camera.emit()
	var mode_code := int(st[6])
	if mode_code != _rc_mode and mode_code >= 0 and mode_code < RC_MODES.size():
		_rc_mode = mode_code
		rc_mode.emit(RC_MODES[mode_code])
	return st


func _dz(v: float) -> float:
	if absf(v) < DEADZONE:
		return 0.0
	return signf(v) * (absf(v) - DEADZONE) / (1.0 - DEADZONE)


func _pick(a: float, b: float) -> float:
	return a if absf(a) >= absf(b) else b


func _key_axis(neg: Key, pos: Key) -> float:
	var v := 0.0
	if Input.is_physical_key_pressed(pos):
		v += 1.0
	if Input.is_physical_key_pressed(neg):
		v -= 1.0
	return v


func _inv(v: float, axis: String) -> float:
	return -v if rc_invert[axis] else v


## true si las palancas táctiles deben verse en pantalla.
func uses_touch() -> bool:
	return source == "touch" or (source == "auto" and not rc_active)


func set_source(s: String) -> void:
	source = s
	save_settings()


func set_invert(axis: String, on: bool) -> void:
	rc_invert[axis] = on
	save_settings()


func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	source = str(cfg.get_value("control", "source", "auto"))
	for axis: String in rc_invert.keys():
		rc_invert[axis] = bool(cfg.get_value("rc_invert", axis, false))


func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("control", "source", source)
	for axis: String in rc_invert.keys():
		cfg.set_value("rc_invert", axis, rc_invert[axis])
	cfg.save(SETTINGS_PATH)


func _process(delta: float) -> void:
	var rc := []
	if source == "auto" or source == "rc":
		rc = _poll_rc(delta)
	else:
		rc_active = false
		rc_active_prev = false  # al volver al RC, el suavizado parte de los valores nuevos
		rc_status = "Desactivado en el menú"
	if rc_active:
		# Modo 2: izquierda = gas (ly) y giro (lx); derecha = avance (ry) y lateral (rx)
		throttle = _inv(_dz(float(rc[1])), "throttle")
		yaw = _inv(_dz(float(rc[0])), "yaw")
		pitch = _inv(_dz(float(rc[3])), "pitch")
		roll = _inv(_dz(float(rc[2])), "roll")
		gimbal = _pick(_dz(float(rc[4])), gimbal_touch)
		return
	if source == "rc":
		throttle = 0.0
		yaw = 0.0
		pitch = 0.0
		roll = 0.0
		gimbal = gimbal_touch
		return

	# Mando
	var pad_t := -_dz(Input.get_joy_axis(0, JOY_AXIS_LEFT_Y))
	var pad_y := _dz(Input.get_joy_axis(0, JOY_AXIS_LEFT_X))
	var pad_p := -_dz(Input.get_joy_axis(0, JOY_AXIS_RIGHT_Y))
	var pad_r := _dz(Input.get_joy_axis(0, JOY_AXIS_RIGHT_X))

	# Táctil
	var l := Vector2.ZERO
	var r := Vector2.ZERO
	if left_stick:
		l = left_stick.get("value")
	if right_stick:
		r = right_stick.get("value")

	# Teclado: W/S subir/bajar, A/D girar, flechas avanzar y moverse de lado
	var key_t := _key_axis(KEY_S, KEY_W)
	var key_y := _key_axis(KEY_A, KEY_D)
	var key_p := _key_axis(KEY_DOWN, KEY_UP)
	var key_r := _key_axis(KEY_LEFT, KEY_RIGHT)

	if source == "touch":
		pad_t = 0.0
		pad_y = 0.0
		pad_p = 0.0
		pad_r = 0.0
	elif source == "pad":
		l = Vector2.ZERO
		r = Vector2.ZERO
	throttle = _pick(_pick(pad_t, _dz(l.y)), key_t)
	yaw = _pick(_pick(pad_y, _dz(l.x)), key_y)
	pitch = _pick(_pick(pad_p, _dz(r.y)), key_p)
	roll = _pick(_pick(pad_r, _dz(r.x)), key_r)

	var pad_g := 0.0
	if Input.is_joy_button_pressed(0, JOY_BUTTON_RIGHT_SHOULDER):
		pad_g += 1.0
	if Input.is_joy_button_pressed(0, JOY_BUTTON_LEFT_SHOULDER):
		pad_g -= 1.0
	var key_g := _key_axis(KEY_F, KEY_R)
	gimbal = _pick(_pick(pad_g, gimbal_touch), key_g)

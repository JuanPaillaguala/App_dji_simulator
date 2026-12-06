extends Node
## Junta todas las formas de mandar el dron en cuatro ejes, en Modo 2 (el de DJI por defecto):
##   palanca izquierda: arriba/abajo = subir/bajar, lados = girar
##   palanca derecha:   arriba/abajo = avanzar/retroceder, lados = moverse de lado
## Fuentes: palancas táctiles, mando (Bluetooth/USB) y teclado (para probar en PC).
## En la Fase 4 se añadirá aquí el control RC-N1C, sin tocar el resto del juego.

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


func _process(_delta: float) -> void:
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

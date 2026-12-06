extends CanvasLayer
## Pantalla de vuelo (diseño propio): barra superior de estado, botones a los lados,
## brújula con el punto de despegue y datos de vuelo abajo, palancas táctiles en las esquinas.

signal takeoff_pressed
signal camera_pressed
signal mode_pressed
signal reset_pressed
signal menu_pressed

const TouchStick := preload("res://scripts/touch_stick.gd")
const Compass := preload("res://scripts/compass.gd")

var left_stick: Control
var right_stick: Control
var input_src: Node

var _status: Label
var _controller: Label
var _gimbal: Label
var _telemetry: Label
var _message: Label
var _takeoff_btn: Button
var _mode_btn: Button
var _camera_btn: Button
var _compass: Control
var _message_time := 0.0
var _stick_labels: Array[Label] = []
var _rc_was_on := false
var _sticks_shown := true
var _flying := false
var _mode := "Normal"


func _panel_style(alpha := 0.45, radius := 10) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.06, 0.08, alpha)
	style.set_corner_radius_all(radius)
	style.set_content_margin_all(10)
	return style


func _ready() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	# Barra superior
	var bar := PanelContainer.new()
	bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	bar.offset_bottom = 66
	bar.add_theme_stylebox_override("panel", _panel_style(0.5, 0))
	root.add_child(bar)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 22)
	bar.add_child(top)
	var menu := _button("≡  Menú", top, Vector2(170, 46))
	menu.pressed.connect(func() -> void: menu_pressed.emit())
	_status = _label("", 24, top)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_gimbal = _label("", 22, top)
	_controller = _label("", 22, top)

	# Columna izquierda: despegar/aterrizar y reiniciar
	var left := VBoxContainer.new()
	left.position = Vector2(20, 90)
	left.add_theme_constant_override("separation", 12)
	root.add_child(left)
	_takeoff_btn = _button("Despegar", left)
	_takeoff_btn.pressed.connect(func() -> void: takeoff_pressed.emit())
	var reset := _button("Reiniciar", left)
	reset.pressed.connect(func() -> void: reset_pressed.emit())

	# Columna derecha: vista, modo y cámara (gimbal)
	var right := VBoxContainer.new()
	right.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	right.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	right.offset_right = -20
	right.offset_top = 90
	right.add_theme_constant_override("separation", 12)
	root.add_child(right)
	_camera_btn = _button("Vista: dron", right)
	_camera_btn.pressed.connect(func() -> void: camera_pressed.emit())
	_mode_btn = _button("Modo: Normal", right)
	_mode_btn.pressed.connect(func() -> void: mode_pressed.emit())
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 14)
	right.add_child(gap)
	var up := _button("Cámara ▲", right)
	var down := _button("Cámara ▼", right)
	up.button_down.connect(func() -> void: input_src.set("gimbal_touch", 1.0))
	up.button_up.connect(func() -> void: input_src.set("gimbal_touch", 0.0))
	down.button_down.connect(func() -> void: input_src.set("gimbal_touch", -1.0))
	down.button_up.connect(func() -> void: input_src.set("gimbal_touch", 0.0))

	# Abajo al centro: brújula y datos de vuelo
	_compass = Compass.new()
	_compass.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_compass.offset_left = -90
	_compass.offset_right = 90
	_compass.offset_top = -262
	_compass.offset_bottom = -82
	root.add_child(_compass)

	var tele := PanelContainer.new()
	tele.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	tele.grow_horizontal = Control.GROW_DIRECTION_BOTH
	tele.offset_top = -72
	tele.offset_bottom = -16
	tele.add_theme_stylebox_override("panel", _panel_style())
	root.add_child(tele)
	_telemetry = _label("", 26, tele)

	# Palancas táctiles (Modo 2)
	left_stick = _stick(root, true)
	right_stick = _stick(root, false)
	_stick_label(root, true, "Subir / Girar")
	_stick_label(root, false, "Avanzar / Lateral")

	# Mensajes
	_message = Label.new()
	_message.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_message.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_message.offset_top = 110
	_message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_message.add_theme_font_size_override("font_size", 40)
	_message.add_theme_color_override("font_outline_color", Color.BLACK)
	_message.add_theme_constant_override("outline_size", 10)
	root.add_child(_message)
	_update_status()


func _label(text: String, font_size: int, parent: Control) -> Label:
	var l := Label.new()
	l.text = text
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	l.add_theme_constant_override("outline_size", 4)
	parent.add_child(l)
	return l


func _button(text: String, parent: Control, min_size := Vector2(210, 66)) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = min_size
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 24)
	parent.add_child(b)
	return b


func _stick(root: Control, left: bool) -> Control:
	var s: Control = TouchStick.new()
	if left:
		s.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
		s.offset_left = 50
		s.offset_right = 310
	else:
		s.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
		s.offset_left = -310
		s.offset_right = -50
	s.offset_top = -300
	s.offset_bottom = -40
	root.add_child(s)
	return s


func _stick_label(root: Control, left: bool, text: String) -> void:
	var l := _label(text, 20, root)
	l.add_theme_color_override("font_color", Color(1, 1, 1, 0.8))
	_stick_labels.append(l)
	if left:
		l.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
		l.offset_left = 110
		l.offset_right = 300
	else:
		l.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
		l.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		l.offset_left = -270
		l.offset_right = -80
	l.offset_top = -334
	l.offset_bottom = -306


func _update_status() -> void:
	_status.text = ("En vuelo" if _flying else "En el suelo") + "  ·  Modo " + _mode


func set_telemetry(mode: String, alt: float, dist: float, h_speed: float, v_speed: float, gimbal: float) -> void:
	_mode = mode
	_telemetry.text = "H %.1f m    D %.0f m    VH %.1f m/s    VV %+.1f m/s" % [alt, dist, h_speed, v_speed]
	_gimbal.text = "Cámara %.0f°" % gimbal
	_update_status()


## heading en radianes (como el dron); home_offset = vector del dron al punto de despegue.
func set_nav(heading: float, home_offset: Vector3) -> void:
	_compass.call("set_nav", heading, home_offset)


func set_flying(on: bool) -> void:
	_flying = on
	_takeoff_btn.text = "Aterrizar" if on else "Despegar"
	_update_status()


func set_mode(mode: String) -> void:
	_mode = mode
	_mode_btn.text = "Modo: " + mode
	_update_status()


func set_camera(cam_name: String) -> void:
	_camera_btn.text = "Vista: " + cam_name


func set_controller(rc_on: bool, status: String, rate: float, show_sticks: bool) -> void:
	if rc_on:
		_controller.text = "RC-N1C ● %d/s" % int(rate)
	else:
		_controller.text = "Táctil / mando" if show_sticks else "RC-N1C: " + status
	if rc_on != _rc_was_on:
		_rc_was_on = rc_on
		show_message("RC-N1C conectado" if rc_on else "RC-N1C desconectado", 2.0)
	if show_sticks != _sticks_shown:
		_sticks_shown = show_sticks
		left_stick.visible = show_sticks
		right_stick.visible = show_sticks
		for l in _stick_labels:
			l.visible = show_sticks


func show_message(text: String, seconds := 2.0) -> void:
	_message.text = text
	_message_time = seconds


func _process(delta: float) -> void:
	if _message_time > 0.0:
		_message_time -= delta
		if _message_time <= 0.0:
			_message.text = ""

extends CanvasLayer
## Pantalla de vuelo: datos, botones y palancas táctiles.

signal takeoff_pressed
signal camera_pressed
signal mode_pressed
signal reset_pressed
signal menu_pressed

const TouchStick := preload("res://scripts/touch_stick.gd")

var left_stick: Control
var right_stick: Control
var input_src: Node

var _telemetry: Label
var _message: Label
var _takeoff_btn: Button
var _mode_btn: Button
var _camera_btn: Button
var _message_time := 0.0
var _controller: Label
var _stick_labels: Array[Label] = []
var _rc_was_on := false
var _sticks_shown := true


func _ready() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	# Datos de vuelo, arriba a la izquierda
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0.45)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(14)
	panel.add_theme_stylebox_override("panel", style)
	panel.position = Vector2(20, 20)
	root.add_child(panel)
	var info := VBoxContainer.new()
	panel.add_child(info)
	_telemetry = Label.new()
	_telemetry.add_theme_font_size_override("font_size", 26)
	info.add_child(_telemetry)
	_controller = Label.new()
	_controller.add_theme_font_size_override("font_size", 20)
	info.add_child(_controller)

	# Botones, arriba a la derecha
	var buttons := VBoxContainer.new()
	buttons.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	buttons.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	buttons.offset_right = -20
	buttons.offset_top = 20
	buttons.add_theme_constant_override("separation", 12)
	root.add_child(buttons)
	_takeoff_btn = _button("Despegar", buttons)
	_takeoff_btn.pressed.connect(func() -> void: takeoff_pressed.emit())
	_mode_btn = _button("Modo: Normal", buttons)
	_mode_btn.pressed.connect(func() -> void: mode_pressed.emit())
	_camera_btn = _button("Cámara: dron", buttons)
	_camera_btn.pressed.connect(func() -> void: camera_pressed.emit())
	var reset := _button("Reiniciar", buttons)
	reset.pressed.connect(func() -> void: reset_pressed.emit())
	var menu := _button("Menú", buttons)
	menu.pressed.connect(func() -> void: menu_pressed.emit())

	# Gimbal: mantener pulsado para subir o bajar la cámara
	var gimbal_box := VBoxContainer.new()
	gimbal_box.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	gimbal_box.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	gimbal_box.grow_vertical = Control.GROW_DIRECTION_BOTH
	gimbal_box.offset_right = -20
	gimbal_box.offset_top = 40
	gimbal_box.add_theme_constant_override("separation", 10)
	root.add_child(gimbal_box)
	var up := _button("Cámara ▲", gimbal_box)
	var down := _button("Cámara ▼", gimbal_box)
	up.button_down.connect(func() -> void: input_src.set("gimbal_touch", 1.0))
	up.button_up.connect(func() -> void: input_src.set("gimbal_touch", 0.0))
	down.button_down.connect(func() -> void: input_src.set("gimbal_touch", -1.0))
	down.button_up.connect(func() -> void: input_src.set("gimbal_touch", 0.0))

	# Palancas táctiles (Modo 2)
	left_stick = _stick(root, true)
	right_stick = _stick(root, false)
	_stick_label(root, true, "Subir / Girar")
	_stick_label(root, false, "Avanzar / Lateral")

	# Mensajes en el centro
	_message = Label.new()
	_message.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_message.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_message.offset_top = 120
	_message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_message.add_theme_font_size_override("font_size", 44)
	_message.add_theme_color_override("font_outline_color", Color.BLACK)
	_message.add_theme_constant_override("outline_size", 10)
	root.add_child(_message)


func _button(text: String, parent: Control) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(230, 72)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 26)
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
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 20)
	l.add_theme_color_override("font_color", Color(1, 1, 1, 0.8))
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 6)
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
	root.add_child(l)


func set_telemetry(mode: String, alt: float, dist: float, h_speed: float, v_speed: float, gimbal: float) -> void:
	_telemetry.text = "Modo %s\nAltura   %5.1f m\nDistancia %5.0f m\nVel. H   %5.1f m/s\nVel. V   %+5.1f m/s\nCámara  %4.0f°" % [
		mode, alt, dist, h_speed, v_speed, gimbal
	]


func set_flying(on: bool) -> void:
	_takeoff_btn.text = "Aterrizar" if on else "Despegar"


func set_mode(mode: String) -> void:
	_mode_btn.text = "Modo: " + mode


func set_camera(cam_name: String) -> void:
	_camera_btn.text = "Cámara: " + cam_name


func set_controller(rc_on: bool, status: String, rate: float, show_sticks: bool) -> void:
	if rc_on:
		_controller.text = "Control: RC-N1C (%d lecturas/s)" % int(rate)
	else:
		_controller.text = "Control: táctil o mando · RC-N1C: " + status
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

extends CanvasLayer
## Pantalla de vuelo (diseño propio): barra superior de estado, botones a los lados,
## indicador de actitud / minimapa y datos de vuelo abajo, palancas táctiles en las esquinas.

signal takeoff_pressed
signal rth_pressed
signal camera_pressed
signal mode_pressed
signal reset_pressed
signal menu_pressed
signal photo_pressed
signal replay_pressed
signal gimbal_drag(degrees: float)

const TouchStick := preload("res://scripts/touch_stick.gd")
const Compass := preload("res://scripts/compass.gd")
const GimbalBar := preload("res://scripts/gimbal_bar.gd")
const HOLD_TIME := 0.8

var left_stick: Control
var right_stick: Control
var input_src: Node
var compass: Control

var _root: Control
var _status: Label
var _controller: Label
var _gimbal_lbl: Label
var _wind_lbl: Label
var _gps_lbl: Label
var _signal_lbl: Label
var _battery_lbl: Label
var _telemetry: Label
var _task_panel: PanelContainer
var _task: Label
var _message: Label
var _takeoff_btn: Button
var _rth_btn: Button
var _mode_btn: Button
var _camera_btn: Button
var _replay_btn: Button
var _gimbal_bar: Control
var _flash: ColorRect
var _message_time := 0.0
var _stick_labels: Array[Label] = []
var _rc_was_on := false
var _sticks_shown := true
var _flying := false
var _replaying := false
var _drag_index := -1
# Multitáctil: Android solo manda el primer dedo como "clic" a los botones de Godot.
# Los demás dedos los repartimos aquí, así se puede pulsar un botón mientras se mueve una palanca.
var _buttons: Array[Button] = []
var _touch_buttons := {}

# Botones que se mantienen pulsados para confirmar
var _hold_btn: Button
var _hold_time := 0.0
var _hold_texts := {}


func _panel_style(alpha := 0.45, radius := 10) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.06, 0.08, alpha)
	style.set_corner_radius_all(radius)
	style.set_content_margin_all(10)
	return style


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	var root := _root

	# Barra superior
	var bar := PanelContainer.new()
	bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	bar.offset_bottom = 66
	bar.add_theme_stylebox_override("panel", _panel_style(0.5, 0))
	root.add_child(bar)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 22)
	bar.add_child(top)
	var menu := _button("≡  Menú", top, Vector2(160, 46))
	menu.pressed.connect(func() -> void: menu_pressed.emit())
	_status = _label("", 22, top)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.clip_text = true
	_gimbal_lbl = _label("", 20, top)
	_wind_lbl = _label("", 20, top)
	_gps_lbl = _label("", 20, top)
	_signal_lbl = _label("", 20, top)
	_battery_lbl = _label("", 22, top)
	_controller = _label("", 20, top)

	# Columna izquierda: despegar/aterrizar, regresar, reiniciar
	var left := VBoxContainer.new()
	left.position = Vector2(20, 90)
	left.add_theme_constant_override("separation", 12)
	root.add_child(left)
	_takeoff_btn = _hold_button("Despegar", left, func() -> void: takeoff_pressed.emit())
	_rth_btn = _hold_button("Regresar ⌂", left, func() -> void: rth_pressed.emit())
	var reset := _button("Reiniciar", left)
	reset.pressed.connect(func() -> void: reset_pressed.emit())

	# Columna derecha: vista, modo, foto, repetición y cámara (gimbal)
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
	var photo := _button("◉  Foto", right)
	photo.pressed.connect(func() -> void: photo_pressed.emit())
	_replay_btn = _button("▶  Repetición", right)
	_replay_btn.pressed.connect(func() -> void: replay_pressed.emit())
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 8)
	right.add_child(gap)
	var up := _button("Cámara ▲", right)
	var down := _button("Cámara ▼", right)
	up.button_down.connect(func() -> void: input_src.set("gimbal_touch", 1.0))
	up.button_up.connect(func() -> void: input_src.set("gimbal_touch", 0.0))
	down.button_down.connect(func() -> void: input_src.set("gimbal_touch", -1.0))
	down.button_up.connect(func() -> void: input_src.set("gimbal_touch", 0.0))

	# Indicador del ángulo de la cámara, junto a la columna derecha
	_gimbal_bar = GimbalBar.new()
	_gimbal_bar.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_gimbal_bar.offset_left = -268
	_gimbal_bar.offset_right = -244
	_gimbal_bar.offset_top = 96
	_gimbal_bar.offset_bottom = 420
	root.add_child(_gimbal_bar)

	# Abajo al centro: indicador de actitud / minimapa y datos de vuelo
	compass = Compass.new()
	compass.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	compass.offset_left = -95
	compass.offset_right = 95
	compass.offset_top = -272
	compass.offset_bottom = -82
	root.add_child(compass)

	var tele := PanelContainer.new()
	tele.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	tele.grow_horizontal = Control.GROW_DIRECTION_BOTH
	tele.offset_top = -72
	tele.offset_bottom = -16
	tele.add_theme_stylebox_override("panel", _panel_style())
	root.add_child(tele)
	_telemetry = _label("", 26, tele)

	# Prueba de vuelo en curso, bajo la barra superior
	_task_panel = PanelContainer.new()
	_task_panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_task_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_task_panel.offset_top = 74
	_task_panel.add_theme_stylebox_override("panel", _panel_style(0.5))
	_task_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_task_panel.visible = false
	root.add_child(_task_panel)
	_task = _label("", 22, _task_panel)
	_task.add_theme_color_override("font_color", Color(0.75, 1.0, 0.8))

	# Palancas táctiles (Modo 2)
	left_stick = _stick(root, true)
	right_stick = _stick(root, false)
	_stick_label(root, true, "Subir / Girar")
	_stick_label(root, false, "Avanzar / Lateral")

	# Mensajes
	_message = Label.new()
	_message.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_message.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_message.offset_top = 130
	_message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_message.add_theme_font_size_override("font_size", 38)
	_message.add_theme_color_override("font_outline_color", Color.BLACK)
	_message.add_theme_constant_override("outline_size", 10)
	root.add_child(_message)

	# Destello al sacar una foto
	_flash = ColorRect.new()
	_flash.set_anchors_preset(Control.PRESET_FULL_RECT)
	_flash.color = Color(1, 1, 1, 0)
	_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_flash)


func _label(text: String, font_size: int, parent: Control) -> Label:
	var l := Label.new()
	l.text = text
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	l.add_theme_constant_override("outline_size", 4)
	parent.add_child(l)
	return l


func _button(text: String, parent: Control, min_size := Vector2(210, 62)) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = min_size
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 24)
	parent.add_child(b)
	_buttons.append(b)
	return b


## Botón que hay que mantener pulsado (como en la app real) para evitar toques sin querer.
func _hold_button(text: String, parent: Control, action: Callable) -> Button:
	var b := _button(text, parent)
	_hold_texts[b] = text
	b.button_down.connect(func() -> void:
		_hold_btn = b
		_hold_time = 0.0)
	b.button_up.connect(func() -> void:
		if _hold_btn == b:
			_hold_btn = null
			b.text = str(_hold_texts[b]))
	b.set_meta("action", action)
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


func set_telemetry(_mode: String, alt: float, dist: float, h_speed: float, v_speed: float, gimbal: float) -> void:
	_telemetry.text = "H %.1f m    D %.0f m    VH %.1f m/s    VV %+.1f m/s" % [alt, dist, h_speed, v_speed]
	_gimbal_lbl.text = "Cám. %.0f°" % gimbal
	_gimbal_bar.call("set_angle", gimbal)


## Estado del vuelo y de los sistemas simulados.
func set_status(text: String, warn: bool, gps: int, battery: float, time_left: float, wind: float, link: int) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", Color(1, 0.75, 0.3) if warn else Color.WHITE)
	_gps_lbl.text = "GPS %d" % gps
	_gps_lbl.add_theme_color_override("font_color", Color.WHITE if gps >= 10 else Color(1, 0.5, 0.4))
	_wind_lbl.text = "Viento %.0f m/s" % wind
	_wind_lbl.add_theme_color_override("font_color", Color(1, 0.5, 0.4) if wind > 8.0 else Color.WHITE)
	_signal_lbl.text = "Señal " + "▮".repeat(link) + "▯".repeat(4 - link)
	var mins := int(time_left) / 60
	var secs := int(time_left) % 60
	_battery_lbl.text = "Batería %d%%  %d:%02d" % [int(battery), mins, secs]
	var col := Color(0.5, 1, 0.5)
	if battery <= 20.0:
		col = Color(1, 0.35, 0.3)
	elif battery <= 35.0:
		col = Color(1, 0.8, 0.3)
	_battery_lbl.add_theme_color_override("font_color", col)


func set_nav(heading: float, home_offset: Vector3, pilot_offset: Vector3, pitch: float, roll: float) -> void:
	compass.call("set_nav", heading, home_offset, pilot_offset, pitch, roll)


## Prueba de vuelo: texto de progreso y objetivo para el indicador (vector desde el dron).
func set_task(text: String, has_target: bool, target_offset: Vector3) -> void:
	_task_panel.visible = text != ""
	if _task.text != text:
		_task.text = text
	compass.set("has_target", has_target)
	compass.set("target", target_offset)


func set_flying(on: bool) -> void:
	_flying = on
	_hold_texts[_takeoff_btn] = "Aterrizar" if on else "Despegar"
	if _hold_btn != _takeoff_btn:
		_takeoff_btn.text = str(_hold_texts[_takeoff_btn])


func set_mode(mode: String) -> void:
	_mode_btn.text = "Modo: " + mode


func set_camera(cam_name: String) -> void:
	_camera_btn.text = "Vista: " + cam_name


func set_replaying(on: bool) -> void:
	_replaying = on
	_replay_btn.text = "■  Detener" if on else "▶  Repetición"


func set_controller(rc_on: bool, status: String, rate: float, show_sticks: bool) -> void:
	if rc_on:
		_controller.text = "RC-N1C ● %d/s" % int(rate)
	else:
		_controller.text = "Táctil/mando" if show_sticks else "RC: " + status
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


func flash() -> void:
	_flash.color = Color(1, 1, 1, 0.7)


func set_overlay_visible(on: bool) -> void:
	_root.visible = on


func _in_stick(pos: Vector2) -> bool:
	if not _sticks_shown:
		return false
	return left_stick.get_global_rect().has_point(pos) or right_stick.get_global_rect().has_point(pos)


func _input(event: InputEvent) -> void:
	if not (event is InputEventScreenTouch):
		return
	var t := event as InputEventScreenTouch
	if t.index == 0 or not _root.visible or get_tree().paused:
		return  # el primer dedo ya llega a los botones de forma normal
	if t.pressed:
		for b in _buttons:
			if b.is_visible_in_tree() and not b.disabled and b.get_global_rect().has_point(t.position):
				_touch_buttons[t.index] = b
				b.modulate = Color(0.7, 0.85, 1.0)
				b.button_down.emit()
				get_viewport().set_input_as_handled()
				return
		if compass.is_visible_in_tree() and compass.get_global_rect().has_point(t.position):
			compass.set("map_mode", not bool(compass.get("map_mode")))
			compass.queue_redraw()
			get_viewport().set_input_as_handled()
	elif _touch_buttons.has(t.index):
		var b: Button = _touch_buttons[t.index]
		_touch_buttons.erase(t.index)
		b.modulate = Color.WHITE
		b.button_up.emit()
		b.pressed.emit()
		get_viewport().set_input_as_handled()


## Deslizar el dedo por la zona libre de la pantalla mueve la cámara arriba y abajo.
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		var w := _root.size.x
		if t.pressed and _drag_index == -1 and t.position.y > 80.0 \
				and t.position.x > 270.0 and t.position.x < w - 290.0 and not _in_stick(t.position):
			_drag_index = t.index
		elif not t.pressed and t.index == _drag_index:
			_drag_index = -1
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if d.index == _drag_index:
			gimbal_drag.emit(-d.relative.y * 0.25)


func _process(delta: float) -> void:
	if _message_time > 0.0:
		_message_time -= delta
		if _message_time <= 0.0:
			_message.text = ""
	if _flash.color.a > 0.0:
		_flash.color.a = maxf(0.0, _flash.color.a - 2.5 * delta)
	if _hold_btn != null:
		_hold_time += delta
		var pct := int(minf(1.0, _hold_time / HOLD_TIME) * 100.0)
		_hold_btn.text = "Mantén… %d%%" % pct
		if _hold_time >= HOLD_TIME:
			var b := _hold_btn
			_hold_btn = null
			b.text = str(_hold_texts[b])
			var action: Callable = b.get_meta("action")
			action.call()

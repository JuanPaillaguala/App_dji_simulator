extends CanvasLayer
## Menú: pruebas de vuelo, elegir el control, probar el RC-N1C, viento, sonido y actualizar la app.
## Pausa el vuelo mientras está abierto.

signal exercise_chosen(exercise: String)
## Abrir el modo Google Earth en un lugar (costanera, pelluco o valle_volcanes).
signal earth_requested(place: String)

const SCENE_FILE := "user://escenario.cfg"
const EARTH_FILE := "user://cesium.cfg"
const SCENES := [["parque", "Parque (pruebas)"], ["costanera", "Costanera"], ["pelluco", "Pelluco"], ["valle_volcanes", "Valle Volcanes"]]

const Training := preload("res://scripts/training.gd")

var input_src: Node
var updater: Node
var drone: Node
var training: Node
var audio: Node
## Escenario abierto ahora ("parque" o uno real de Puerto Montt).
var scene_id := "parque"
var credits := ""
var _exercise_buttons := {}
var _records: Label
var _sound_box: CheckBox
var _volume: HSlider
var _wind_buttons: Array[Button] = []

var _source_buttons := {}
var _rc_status: Label
var _rc_values: Label
var _rc_diag: Label
var _invert_boxes := {}
var _update_status: Label
var _download_btn: Button

const SOURCES := [["auto", "Automático"], ["touch", "Táctil"], ["pad", "Mando"], ["rc", "RC-N1C"]]
const AXES := [["throttle", "Gas"], ["yaw", "Giro"], ["pitch", "Avance"], ["roll", "Lateral"]]


func _ready() -> void:
	layer = 10
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false

	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)

	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.offset_left = 120
	panel.offset_right = -120
	panel.offset_top = 50
	panel.offset_bottom = -50
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.12, 0.13, 0.16, 0.97)
	style.set_corner_radius_all(16)
	style.set_content_margin_all(28)
	panel.add_theme_stylebox_override("panel", style)
	add_child(panel)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 14)
	scroll.add_child(box)

	_label("Menú", 38, box)

	# Escenario
	_label("Escenario", 30, box)
	_label("El Parque tiene las pruebas de vuelo. Costanera, Pelluco y Valle Volcanes son lugares reales de Puerto Montt, con el relieve, la foto satelital y las casas y calles de los mapas abiertos.", 20, box, true)
	var sc_row := HFlowContainer.new()
	sc_row.add_theme_constant_override("h_separation", 12)
	sc_row.add_theme_constant_override("v_separation", 12)
	box.add_child(sc_row)
	var sc_group := ButtonGroup.new()
	for sc: Array in SCENES:
		var sb := _button(str(sc[1]), sc_row)
		sb.toggle_mode = true
		sb.button_group = sc_group
		sb.button_pressed = sc[0] == scene_id
		sb.custom_minimum_size = Vector2(240, 68)
		var sid: String = sc[0]
		sb.pressed.connect(func() -> void: _change_scene(sid))
	if credits != "":
		_label(credits, 16, box, true)

	# Modo Google Earth
	_label("Modo Google Earth (beta)", 30, box)
	_label("Vuela sobre los modelos 3D de Google de Puerto Montt. Necesita internet y tu clave gratuita de Cesium ion: en cesium.com/ion entra a «Access Tokens», copia «Default» y pégala aquí. La clave queda guardada solo en este teléfono.", 20, box, true)
	var tok_row := HBoxContainer.new()
	tok_row.add_theme_constant_override("separation", 12)
	box.add_child(tok_row)
	var tok := LineEdit.new()
	tok.placeholder_text = "Clave de Cesium ion"
	tok.secret = true
	tok.text = earth_token()
	tok.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tok.custom_minimum_size = Vector2(0, 64)
	tok.add_theme_font_size_override("font_size", 22)
	tok_row.add_child(tok)
	var tok_save := _button("Guardar clave", tok_row)
	var tok_status := _label("Clave guardada" if earth_token() != "" else "Sin clave", 20, box)
	tok_save.pressed.connect(func() -> void:
		var cfg := ConfigFile.new()
		cfg.set_value("cesium", "token", tok.text.strip_edges())
		cfg.save(EARTH_FILE)
		tok_status.text = "Clave guardada" if tok.text.strip_edges() != "" else "Sin clave")
	var earth_row := HFlowContainer.new()
	earth_row.add_theme_constant_override("h_separation", 12)
	earth_row.add_theme_constant_override("v_separation", 12)
	box.add_child(earth_row)
	for sc: Array in SCENES.slice(1):
		var eb := _button("Google Earth: " + str(sc[1]), earth_row)
		eb.custom_minimum_size = Vector2(300, 68)
		var pid: String = sc[0]
		eb.pressed.connect(func() -> void:
			if earth_token() == "":
				tok_status.text = "Primero pega y guarda la clave de Cesium ion"
				return
			close_menu()
			earth_requested.emit(pid))

	# Pruebas de vuelo
	if scene_id != "parque":
		_label("Pruebas de vuelo: están en el escenario Parque.", 22, box, true)
	_label("Pruebas de vuelo", 30, box)
	_label("Elige una prueba: el dron vuelve al punto de despegue y el tiempo corre desde que despegas. La columna verde y la «O» del indicador marcan el siguiente objetivo.", 20, box, true)
	var ex_row := HFlowContainer.new()
	ex_row.add_theme_constant_override("h_separation", 12)
	ex_row.add_theme_constant_override("v_separation", 12)
	box.add_child(ex_row)
	var ex_group := ButtonGroup.new()
	for ex: String in Training.EXERCISES:
		var eb := _button(str(Training.NAMES[ex]), ex_row)
		eb.toggle_mode = true
		eb.button_group = ex_group
		eb.custom_minimum_size = Vector2(240, 68)
		eb.pressed.connect(func() -> void:
			close_menu()
			exercise_chosen.emit(ex))
		_exercise_buttons[ex] = eb
	_records = _label("", 20, box, true)
	_records.add_theme_color_override("font_color", Color(0.75, 1.0, 0.8))

	box.add_child(HSeparator.new())

	# Control
	_label("Control", 30, box)
	_label("Automático usa el RC-N1C si está conectado; si no, el mando o la pantalla.", 20, box, true)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	box.add_child(row)
	var group := ButtonGroup.new()
	for s: Array in SOURCES:
		var b := _button(str(s[1]), row)
		b.toggle_mode = true
		b.button_group = group
		var key := str(s[0])
		b.pressed.connect(func() -> void: input_src.call("set_source", key))
		_source_buttons[key] = b

	_rc_status = _label("", 22, box)
	_rc_values = _label("", 22, box)
	_label("Conecta el teléfono al control con su cable (como para volar con DJI Fly) y enciende el control. Cierra DJI Fly antes (si Android pregunta qué app abrir, elige esta) y acepta el permiso que aparece.", 20, box, true)
	_rc_diag = _label("", 18, box, true)
	_rc_diag.add_theme_color_override("font_color", Color(0.75, 0.8, 0.9))
	_label("Invertir en el RC-N1C (si alguna palanca va al revés):", 22, box)
	var inv_row := HBoxContainer.new()
	inv_row.add_theme_constant_override("separation", 24)
	box.add_child(inv_row)
	for a: Array in AXES:
		var cb := CheckBox.new()
		cb.text = str(a[1])
		cb.focus_mode = Control.FOCUS_NONE
		cb.add_theme_font_size_override("font_size", 24)
		var axis := str(a[0])
		cb.toggled.connect(func(on: bool) -> void: input_src.call("set_invert", axis, on))
		inv_row.add_child(cb)
		_invert_boxes[axis] = cb

	box.add_child(HSeparator.new())

	# Viento
	_label("Viento", 30, box)
	_label("Con viento fuerte el dron se desvía, sobre todo en modo Cine. El Mini 4K aguanta hasta unos 10,7 m/s.", 20, box, true)
	var wind_row := HBoxContainer.new()
	wind_row.add_theme_constant_override("separation", 12)
	box.add_child(wind_row)
	var wind_group := ButtonGroup.new()
	var names := ["Sin viento", "Suave (3 m/s)", "Moderado (7 m/s)", "Fuerte (11 m/s)"]
	for i in names.size():
		var wb := _button(str(names[i]), wind_row)
		wb.toggle_mode = true
		wb.button_group = wind_group
		var level := i
		wb.pressed.connect(func() -> void: drone.call("set_wind_level", level))
		_wind_buttons.append(wb)

	box.add_child(HSeparator.new())

	# Sonido
	_label("Sonido", 30, box)
	var snd_row := HBoxContainer.new()
	snd_row.add_theme_constant_override("separation", 24)
	box.add_child(snd_row)
	_sound_box = CheckBox.new()
	_sound_box.text = "Sonido activado"
	_sound_box.focus_mode = Control.FOCUS_NONE
	_sound_box.add_theme_font_size_override("font_size", 24)
	_sound_box.toggled.connect(func(on: bool) -> void: audio.call("set_enabled", on))
	snd_row.add_child(_sound_box)
	var vol_lbl := Label.new()
	vol_lbl.text = "Volumen de motores"
	vol_lbl.add_theme_font_size_override("font_size", 22)
	snd_row.add_child(vol_lbl)
	_volume = HSlider.new()
	_volume.min_value = 0.0
	_volume.max_value = 1.0
	_volume.step = 0.05
	_volume.custom_minimum_size = Vector2(320, 48)
	_volume.focus_mode = Control.FOCUS_NONE
	_volume.value_changed.connect(func(v: float) -> void: audio.call("set_motor_volume", v))
	snd_row.add_child(_volume)

	box.add_child(HSeparator.new())

	# Actualizaciones
	_label("Actualizaciones", 30, box)
	_label("Versión instalada: " + str(updater.call("current_version")), 22, box)
	_update_status = _label(str(updater.get("status")), 22, box, true)
	var up_row := HBoxContainer.new()
	up_row.add_theme_constant_override("separation", 12)
	box.add_child(up_row)
	var check := _button("Buscar actualización", up_row)
	check.pressed.connect(func() -> void: updater.call("check", true))
	_download_btn = _button("Descargar e instalar", up_row)
	_download_btn.pressed.connect(func() -> void: updater.call("download"))
	var page := _button("Abrir página de versiones", up_row)
	page.pressed.connect(func() -> void: updater.call("open_releases"))
	updater.connect("status_changed", func(t: String) -> void: _update_status.text = t)

	box.add_child(HSeparator.new())
	var close := _button("Volver al vuelo", box)
	close.pressed.connect(close_menu)


func _label(text: String, font_size: int, parent: Control, wrap := false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(l)
	return l


func _button(text: String, parent: Control) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(200, 68)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 24)
	parent.add_child(b)
	return b


static func earth_token() -> String:
	var cfg := ConfigFile.new()
	if cfg.load(EARTH_FILE) != OK:
		return ""
	return str(cfg.get_value("cesium", "token", ""))


static func saved_scene() -> String:
	var cfg := ConfigFile.new()
	if cfg.load(SCENE_FILE) != OK:
		return "parque"
	var sid := str(cfg.get_value("escenario", "id", "parque"))
	for sc: Array in SCENES:
		if sc[0] == sid:
			return sid
	return "parque"


func _change_scene(sid: String) -> void:
	if sid == scene_id:
		close_menu()
		return
	var cfg := ConfigFile.new()
	cfg.set_value("escenario", "id", sid)
	cfg.save(SCENE_FILE)
	get_tree().paused = false
	get_tree().reload_current_scene()


func open() -> void:
	var src := str(input_src.get("source"))
	if _source_buttons.has(src):
		(_source_buttons[src] as Button).button_pressed = true
	var inv: Dictionary = input_src.get("rc_invert")
	for axis: String in _invert_boxes.keys():
		(_invert_boxes[axis] as CheckBox).set_pressed_no_signal(bool(inv[axis]))
	_update_status.text = str(updater.get("status"))
	var lvl := int(drone.get("wind_level"))
	if lvl >= 0 and lvl < _wind_buttons.size():
		_wind_buttons[lvl].button_pressed = true
	var cur := str(training.get("exercise"))
	if _exercise_buttons.has(cur):
		(_exercise_buttons[cur] as Button).set_pressed_no_signal(true)
	var rec: Array[String] = []
	for ex: String in Training.EXERCISES:
		if ex != "free":
			rec.append("%s: %s" % [Training.NAMES[ex], training.call("record_text", ex)])
	_records.text = "   ·   ".join(rec)
	_sound_box.set_pressed_no_signal(bool(audio.get("enabled")))
	_volume.set_value_no_signal(float(audio.get("motor_volume")))
	visible = true
	get_tree().paused = true


func close_menu() -> void:
	visible = false
	get_tree().paused = false


func _process(_delta: float) -> void:
	if not visible:
		return
	var on: bool = input_src.get("rc_active")
	_rc_status.text = "RC-N1C: " + ("conectado · " if on else "") + str(input_src.get("rc_status"))
	var v: Array = input_src.get("rc_values")
	if on and v.size() >= 5:
		_rc_values.text = "Gas %+.2f   Giro %+.2f   Avance %+.2f   Lateral %+.2f   Rueda %+.2f" % [
			float(v[1]), float(v[0]), float(v[3]), float(v[2]), float(v[4])]
	else:
		_rc_values.text = "Mueve las palancas con el control conectado para probarlo aquí."
	_download_btn.disabled = not bool(updater.call("has_update"))
	if bool(input_src.get("rc_plugin_loaded")):
		_rc_diag.text = "USB que ve el teléfono:\n" + str(input_src.get("rc_devices"))
	else:
		_rc_diag.text = "Lector USB no disponible en este dispositivo (solo funciona en el APK de Android)."

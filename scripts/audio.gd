extends Node
## Sonido sintetizado al iniciar (sin archivos de audio): zumbido de los motores cuyo tono y
## volumen siguen al acelerador, y pitidos de aviso (batería, altura máxima, pruebas).

const RATE := 16000
const SETTINGS_PATH := "user://sonido.cfg"

var drone: Node3D
var enabled := true
## 0..1, volumen de los motores
var motor_volume := 0.8
## En la vista del dron la cámara va pegada a los motores: bajamos un poco el volumen.
var fpv := true

var _motor: AudioStreamPlayer3D
var _players: Array[AudioStreamPlayer] = []
var _next_player := 0
var _sounds := {}
var _beep_cd := 0.0
var _alt_cd := 0.0
var _pitch := 0.4


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_load_settings()
	_motor = AudioStreamPlayer3D.new()
	_motor.stream = _make_motor()
	_motor.unit_size = 3.0
	_motor.max_db = 0.0
	_motor.volume_db = -80.0
	_motor.attenuation_filter_cutoff_hz = 9000.0
	drone.add_child(_motor)
	_motor.play()
	for i in 3:
		var p := AudioStreamPlayer.new()
		p.volume_db = -6.0
		add_child(p)
		_players.append(p)
	_sounds["beep"] = _tones([[2000.0, 0.09], [0.0, 0.07], [2000.0, 0.09]], 0.5)
	_sounds["alarm"] = _tones([[2400.0, 0.07], [0.0, 0.05], [2400.0, 0.07], [0.0, 0.05], [2400.0, 0.07]], 0.55)
	_sounds["notice"] = _tones([[1500.0, 0.12]], 0.4)
	_sounds["chime"] = _tones([[880.0, 0.1], [1320.0, 0.18]], 0.45, true)
	_sounds["finish"] = _tones([[660.0, 0.11], [880.0, 0.11], [1100.0, 0.11], [1320.0, 0.3]], 0.45, true)
	_sounds["error"] = _tones([[330.0, 0.12], [0.0, 0.04], [262.0, 0.22]], 0.45)
	_sounds["crash"] = _crash_sound()


func play(sound_name: String) -> void:
	if not enabled or not _sounds.has(sound_name):
		return
	var p := _players[_next_player]
	_next_player = (_next_player + 1) % _players.size()
	p.stream = _sounds[sound_name]
	p.play()


func set_enabled(on: bool) -> void:
	enabled = on
	_save_settings()


func set_motor_volume(v: float) -> void:
	motor_volume = clampf(v, 0.0, 1.0)
	_save_settings()


func _process(delta: float) -> void:
	if drone == null:
		return
	var spool: float = drone.get("spool")
	var load_v: float = drone.get("motor_load")
	var flying: bool = drone.get("flying")
	# Tono: arranque lento de las hélices y luego sube con el esfuerzo de los motores
	var target := 0.35 + 0.65 * spool
	if flying:
		target *= 0.7 + 0.3 * clampf(load_v, 0.6, 1.7)
	_pitch = lerpf(_pitch, target, minf(1.0, 8.0 * delta))
	_motor.pitch_scale = maxf(0.05, _pitch)
	var vol := spool * motor_volume
	if not enabled or vol < 0.01:
		_motor.volume_db = -80.0
	else:
		_motor.volume_db = linear_to_db(vol) - (8.0 if fpv else 0.0)

	# Avisos repetidos mientras dure la condición
	_beep_cd = maxf(0.0, _beep_cd - delta)
	_alt_cd = maxf(0.0, _alt_cd - delta)
	if not flying:
		return
	var battery: float = drone.get("battery")
	if battery <= 8.0 and _beep_cd <= 0.0:
		play("alarm")
		_beep_cd = 1.5
	elif battery <= 20.0 and _beep_cd <= 0.0:
		play("beep")
		_beep_cd = 6.0
	if bool(drone.get("at_max_altitude")) and _alt_cd <= 0.0:
		play("beep")
		_alt_cd = 3.0


# ---------------------------------------------------------------- síntesis

func _wav(samples: PackedFloat32Array, loop: bool) -> AudioStreamWAV:
	var peak := 0.0001
	for v in samples:
		peak = maxf(peak, absf(v))
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	var k := 0.9 / peak
	for i in samples.size():
		data.encode_s16(i * 2, int(clampf(samples[i] * k, -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = data
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = samples.size()
	return w


## Un segundo exacto de zumbido: cuatro motores algo desafinados (frecuencias enteras, así el
## bucle no hace clic), con armónicos, un leve batido y soplido de aire.
func _make_motor() -> AudioStreamWAV:
	var n := RATE
	var table := PackedFloat32Array()
	table.resize(n)
	for i in n:
		table[i] = sin(TAU * float(i) / float(n))
	var out := PackedFloat32Array()
	out.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var motors := [318, 323, 327, 314]
	var harmonics := [1.0, 0.55, 0.4, 0.2, 0.12]
	for m: int in motors:
		var am_rate := 3 + motors.find(m) * 2
		var phases: Array[int] = []
		for h in harmonics.size():
			phases.append(rng.randi_range(0, n - 1))
		for i in n:
			var v := 0.0
			for h in harmonics.size():
				v += table[(i * m * (h + 1) + phases[h]) % n] * float(harmonics[h])
			var am := 0.85 + 0.15 * table[(i * am_rate) % n]
			out[i] += v * am
	# Soplido: ruido filtrado; dos pasadas para que el final empalme con el principio
	var noise := PackedFloat32Array()
	noise.resize(n)
	for i in n:
		noise[i] = rng.randf_range(-1.0, 1.0)
	var lp := 0.0
	var air := PackedFloat32Array()
	air.resize(n)
	for pass_i in 2:
		for i in n:
			lp += (noise[i] - lp) * 0.18
			air[i] = lp
	for i in n:
		out[i] += air[i] * 6.0
	return _wav(out, true)


## Secuencia de tonos [[frecuencia, segundos], ...]; frecuencia 0 = silencio.
func _tones(parts: Array, amp: float, soft := false) -> AudioStreamWAV:
	var out := PackedFloat32Array()
	for part: Array in parts:
		var f: float = part[0]
		var count := int(float(part[1]) * RATE)
		for i in count:
			var t := float(i) / RATE
			var env := minf(1.0, minf(t, float(count - i) / RATE) * 200.0)
			if soft:
				env *= exp(-t * 6.0)
			var v := 0.0
			if f > 0.0:
				v = sin(TAU * f * t) * amp * env
				if not soft:
					v += sin(TAU * f * 2.0 * t) * amp * 0.15 * env
			out.append(v)
	return _wav(out, false)


func _crash_sound() -> AudioStreamWAV:
	var out := PackedFloat32Array()
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var lp := 0.0
	var count := int(0.6 * RATE)
	for i in count:
		var t := float(i) / RATE
		lp += (rng.randf_range(-1.0, 1.0) - lp) * 0.25
		var thump := sin(TAU * 70.0 * t) * exp(-t * 14.0)
		out.append((lp * 1.6 + thump) * exp(-t * 6.0))
	return _wav(out, false)


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	enabled = bool(cfg.get_value("sound", "enabled", true))
	motor_volume = float(cfg.get_value("sound", "motor_volume", 0.8))


func _save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("sound", "enabled", enabled)
	cfg.set_value("sound", "motor_volume", motor_volume)
	cfg.save(SETTINGS_PATH)

extends Node
## Busca versiones nuevas en las Releases de GitHub y abre la descarga del APK.

signal update_available(version: String)
signal status_changed(text: String)

const Version := preload("res://scripts/version.gd")
const API_URL := "https://api.github.com/repos/JuanPaillaguala/App_dji_simulator/releases/latest"
const RELEASES_URL := "https://github.com/JuanPaillaguala/App_dji_simulator/releases/latest"

var latest_version := ""
var download_url := ""
var status := ""
var _http: HTTPRequest
var _busy := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_http = HTTPRequest.new()
	_http.timeout = 15.0
	add_child(_http)
	_http.request_completed.connect(_on_done)


func current_version() -> String:
	return Version.VERSION


func has_update() -> bool:
	return latest_version != "" and _is_newer(latest_version, current_version())


func check(_manual: bool) -> void:
	if _busy:
		return
	_busy = true
	_set_status("Buscando actualizaciones…")
	var err := _http.request(API_URL, PackedStringArray([
		"Accept: application/vnd.github+json", "User-Agent: SimuladorMini"]))
	if err != OK:
		_busy = false
		_set_status("No se pudo buscar (error %d)" % err)


func download() -> void:
	OS.shell_open(download_url if download_url != "" else RELEASES_URL)


func open_releases() -> void:
	OS.shell_open(RELEASES_URL)


func _on_done(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_busy = false
	if result != HTTPRequest.RESULT_SUCCESS:
		_set_status("Sin conexión a internet")
		return
	if code == 404:
		_set_status("No se ven las versiones (repositorio privado). Usa «Abrir página de versiones».")
		return
	if code != 200:
		_set_status("GitHub respondió con error %d" % code)
		return
	var data: Variant = JSON.parse_string(body.get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY:
		_set_status("Respuesta de GitHub no válida")
		return
	var d: Dictionary = data
	latest_version = str(d.get("tag_name", "")).trim_prefix("v")
	download_url = ""
	for asset: Variant in d.get("assets", []):
		if typeof(asset) == TYPE_DICTIONARY and str((asset as Dictionary).get("name", "")).ends_with(".apk"):
			download_url = str((asset as Dictionary).get("browser_download_url", ""))
	if has_update():
		_set_status("Hay una versión nueva: %s" % latest_version)
		update_available.emit(latest_version)
	else:
		_set_status("Tienes la última versión (%s)" % current_version())


func _is_newer(a: String, b: String) -> bool:
	if b == "dev":
		return false
	var pa := a.split(".")
	var pb := b.split(".")
	for i in maxi(pa.size(), pb.size()):
		var x := int(pa[i]) if i < pa.size() else 0
		var y := int(pb[i]) if i < pb.size() else 0
		if x != y:
			return x > y
	return false


func _set_status(text: String) -> void:
	status = text
	status_changed.emit(text)

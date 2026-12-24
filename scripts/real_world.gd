extends Node3D
## Escenario real de Puerto Montt (Costanera, Pelluco o Valle Volcanes), armado con datos abiertos que
## prepara tools/preparar_escenarios.py: relieve, foto satelital, cobertura del suelo, edificios y calles.
## Se mueve el nodo para que el punto de despegue quede en (0, 0, 0), como en el Parque.

const World := preload("res://scripts/world.gd")

const SCENES := {
	"costanera": "Costanera",
	"pelluco": "Pelluco",
	"valle_volcanes": "Valle Volcanes",
}
const DIR := "res://escenarios/"
const TREE_CHANCE := 0.4  # parte de cada cuadro de bosque de 10 m que lleva un árbol
const CHUNK := 300.0  # m de lado de cada grupo de árboles (para dejar de dibujar los lejanos)
# Colores de fachada del sur de Chile, apagados como se ven con la luz real
const WALL_COLORS: Array[Color] = [
	Color(0.9, 0.88, 0.82), Color(0.86, 0.83, 0.74), Color(0.82, 0.76, 0.6), Color(0.72, 0.74, 0.74),
	Color(0.62, 0.7, 0.74), Color(0.7, 0.42, 0.36), Color(0.64, 0.7, 0.58), Color(0.6, 0.5, 0.4),
	Color(0.84, 0.72, 0.5), Color(0.92, 0.92, 0.9)]
const ROOF_COLORS: Array[Color] = [  # zinc gris, rojo óxido, gris oscuro, azul zinc
	Color(0.45, 0.46, 0.47), Color(0.5, 0.24, 0.2), Color(0.3, 0.31, 0.32), Color(0.35, 0.4, 0.46)]
const ROOF_PITCH := 0.55  # tangente de la inclinación del techo (unos 29°)

var scene_id := "costanera"
var title := ""
var credits := ""
## Punto de despegue en coordenadas del escenario (antes de mover el nodo).
var home_local := Vector3.ZERO

var _near := PackedFloat32Array()
var _near_n := 0
var _near_size := 0.0
var _near_step := 0.0
var _far := PackedFloat32Array()
var _far_n := 0
var _far_size := 0.0
var _far_step := 0.0
var _rng := RandomNumberGenerator.new()
## Foto satelital de la zona (también da el color de los techos).
var _photo: Image


func _ready() -> void:
	_rng.seed = 2026
	World.build_environment(self, 0.00003)
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DIR + scene_id + "/datos.json"))
	title = str(meta.get("nombre", scene_id))
	credits = str(meta.get("creditos", ""))
	_near_n = int(meta["cerca"]["n"])
	_near_size = float(meta["cerca"]["tam"])
	_near_step = _near_size / (_near_n - 1)
	_near = FileAccess.get_file_as_bytes(DIR + scene_id + "/cerca.dat").to_float32_array()
	_far_n = int(meta["lejos"]["n"])
	_far_size = float(meta["lejos"]["tam"])
	_far_step = _far_size / (_far_n - 1)
	_far = FileAccess.get_file_as_bytes(DIR + scene_id + "/lejos.dat").to_float32_array()
	var casa: Array = meta.get("casa", [0.0, 0.0])
	home_local = Vector3(float(casa[0]), 0.0, float(casa[1]))
	home_local.y = _local_height(home_local.x, home_local.z)
	position = -home_local

	_build_near_terrain()
	_build_far_terrain()
	_build_water()
	_build_roads(meta.get("calles", []))
	_build_buildings(meta.get("edificios", []))
	_build_landmarks(meta.get("hitos", []), meta.get("edificios", []))
	_build_trees()
	_build_shore_rocks()
	_build_boats()
	_build_pad()


## Altura del suelo en coordenadas del mundo (despegue en 0, 0, 0).
func height_at(x: float, z: float) -> float:
	return _local_height(x + home_local.x, z + home_local.z) - home_local.y


func _grid_height(data: PackedFloat32Array, n: int, size: float, step: float, x: float, z: float) -> float:
	var gx := clampf((x + size / 2.0) / step, 0.0, n - 1.001)
	var gz := clampf((z + size / 2.0) / step, 0.0, n - 1.001)
	var ix := int(gx)
	var iz := int(gz)
	var fx := gx - ix
	var fz := gz - iz
	var a := data[iz * n + ix]
	var b := data[iz * n + ix + 1]
	var c := data[(iz + 1) * n + ix]
	var d := data[(iz + 1) * n + ix + 1]
	return lerpf(lerpf(a, b, fx), lerpf(c, d, fx), fz)


func _local_height(x: float, z: float) -> float:
	var half := _near_size / 2.0
	if absf(x) <= half and absf(z) <= half:
		return _grid_height(_near, _near_n, _near_size, _near_step, x, z)
	return _grid_height(_far, _far_n, _far_size, _far_step, x, z)


func _land_class(x: float, z: float, cls: PackedByteArray, n: int) -> int:
	var gx := int(roundf((x + _near_size / 2.0) / _near_size * (n - 1)))
	var gz := int(roundf((z + _near_size / 2.0) / _near_size * (n - 1)))
	if gx < 0 or gz < 0 or gx >= n or gz >= n:
		return 0
	return cls[gz * n + gx]


func _terrain_shader() -> Shader:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode cull_back;

uniform sampler2D photo : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
// Cobertura del suelo suavizada: r = pasto, g = ciudad, b = bosque, a = arena o roca
uniform sampler2D cover : filter_linear, repeat_disable;
uniform sampler2D grass_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D paving_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D forest_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sand_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D detail : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float size = 2400.0;
varying vec3 wpos;
varying vec3 wnrm;

void vertex() {
	wpos = VERTEX;
	wnrm = NORMAL;
}

void fragment() {
	vec2 uv = wpos.xz / size + 0.5;
	vec3 pcol = texture(photo, uv).rgb;
	vec4 w = texture(cover, uv);
	float total = max(w.r + w.g + w.b + w.a, 0.001);
	w /= total;
	// Material de cada tipo de suelo, repetido cada pocos metros
	vec3 grass = texture(grass_tex, wpos.xz / 6.0).rgb;
	vec3 paving = texture(paving_tex, wpos.xz / 4.0).rgb;
	vec3 forest = texture(forest_tex, wpos.xz / 8.0).rgb;
	vec3 sand = texture(sand_tex, wpos.xz / 5.0).rgb;
	vec3 mat = grass * w.r + paving * w.g + forest * w.b + sand * w.a;
	// La foto da el color de cada lugar (campos, manchas, plazas); el material da la textura de cerca
	float pl = dot(pcol, vec3(0.333));
	float ml = max(dot(mat, vec3(0.333)), 0.01);
	vec3 col = mix(mat * (0.75 + 0.6 * pl / ml * 0.5), pcol, 0.45);
	// Laderas empinadas: tierra y roca
	float steep = 1.0 - smoothstep(0.72, 0.9, normalize(wnrm).y);
	col = mix(col, vec3(0.33, 0.29, 0.24) * (0.8 + 0.4 * texture(detail, wpos.xz / 9.0).r), steep * 0.7);
	// Variación grande para que no se note la repetición
	col *= mix(0.88, 1.08, texture(detail, wpos.xz / 53.0 + 0.37).r);
	ALBEDO = col * 0.9;
	ROUGHNESS = 0.95;
}
"""
	return sh


## Textura de suelo hecha con ruido: dos colores y algo de grano.
func _ground_texture(a: Color, b: Color, freq: float, seed_value: int, specks := 0.0, speck_col := Color.BLACK) -> ImageTexture:
	var nz := FastNoiseLite.new()
	nz.seed = seed_value
	nz.frequency = freq
	nz.fractal_octaves = 4
	var fine := FastNoiseLite.new()
	fine.seed = seed_value + 1
	fine.frequency = freq * 6.0
	const N := 128
	var img := Image.create_empty(N, N, false, Image.FORMAT_RGB8)
	for y in N:
		for x in N:
			# Ruido que se repite sin costura (mezcla de 4 esquinas)
			var fx := x / float(N)
			var fy := y / float(N)
			var v := (nz.get_noise_2d(x, y) * (1 - fx) * (1 - fy) + nz.get_noise_2d(x - N, y) * fx * (1 - fy)
				+ nz.get_noise_2d(x, y - N) * (1 - fx) * fy + nz.get_noise_2d(x - N, y - N) * fx * fy)
			var g := (fine.get_noise_2d(x, y) * (1 - fx) * (1 - fy) + fine.get_noise_2d(x - N, y) * fx * (1 - fy)
				+ fine.get_noise_2d(x, y - N) * (1 - fx) * fy + fine.get_noise_2d(x - N, y - N) * fx * fy)
			var c := a.lerp(b, clampf(v * 0.9 + 0.5, 0.0, 1.0))
			c = c.darkened(0.12 * maxf(0.0, -g)).lightened(0.08 * maxf(0.0, g))
			if specks > 0.0 and g > 1.0 - specks:
				c = c.lerp(speck_col, 0.5)
			img.set_pixel(x, y, c)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## Baldosas de vereda y asfalto: gris con juntas suaves.
func _paving_texture() -> ImageTexture:
	var tex := _ground_texture(Color(0.5, 0.5, 0.48), Color(0.62, 0.61, 0.58), 0.04, 41)
	var img := tex.get_image()
	img.decompress()
	img.clear_mipmaps()
	for i in 128:
		for j in [0, 64]:
			img.set_pixel(i, j, img.get_pixel(i, j).darkened(0.18))
			img.set_pixel(j, i, img.get_pixel(j, i).darkened(0.18))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## Mapa de cobertura como pesos suaves (pasto, ciudad, bosque, arena) para el suelo.
func _cover_texture() -> ImageTexture:
	var cls := FileAccess.get_file_as_bytes(DIR + scene_id + "/suelo.dat")
	var n := int(sqrt(float(cls.size())))
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGBA8)
	for z in n:
		for x in n:
			var c := cls[z * n + x]
			var w := Color(1, 0, 0, 0)  # pasto, cultivos, matorral
			match c:
				10:
					w = Color(0, 0, 1, 0)
				50:
					w = Color(0.5, 0.5, 0, 0)  # ciudad: veredas y patios con pasto
				60, 70, 80:
					w = Color(0, 0, 0, 1)  # suelo desnudo, playa
				90, 95:
					w = Color(0.6, 0, 0.4, 0)
			img.set_pixel(x, z, w)
	return ImageTexture.create_from_image(img)


func _build_near_terrain() -> void:
	var n := _near_n
	var half := _near_size / 2.0
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	verts.resize(n * n)
	normals.resize(n * n)
	for zi in n:
		for xi in n:
			var i := zi * n + xi
			var h := _near[i]
			var hl := _near[zi * n + maxi(xi - 1, 0)]
			var hr := _near[zi * n + mini(xi + 1, n - 1)]
			var hd := _near[maxi(zi - 1, 0) * n + xi]
			var hu := _near[mini(zi + 1, n - 1) * n + xi]
			verts[i] = Vector3(-half + xi * _near_step, h, -half + zi * _near_step)
			normals[i] = Vector3(hl - hr, 2.0 * _near_step, hd - hu).normalized()
	var indices := PackedInt32Array()
	indices.resize((n - 1) * (n - 1) * 6)
	var k := 0
	for zi in n - 1:
		for xi in n - 1:
			var a := zi * n + xi
			var d := a + n
			indices[k] = a
			indices[k + 1] = a + 1
			indices[k + 2] = d + 1
			indices[k + 3] = a
			indices[k + 4] = d + 1
			indices[k + 5] = d
			k += 6
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var img := Image.new()
	img.load_jpg_from_buffer(FileAccess.get_file_as_bytes(DIR + scene_id + "/foto.dat"))
	img.generate_mipmaps()
	_photo = img
	var mat := ShaderMaterial.new()
	mat.shader = _terrain_shader()
	mat.set_shader_parameter("photo", ImageTexture.create_from_image(img))
	mat.set_shader_parameter("cover", _cover_texture())
	mat.set_shader_parameter("grass_tex", _ground_texture(Color(0.2, 0.33, 0.11), Color(0.36, 0.47, 0.18), 0.03, 21, 0.08, Color(0.55, 0.55, 0.3)))
	mat.set_shader_parameter("paving_tex", _paving_texture())
	mat.set_shader_parameter("forest_tex", _ground_texture(Color(0.12, 0.16, 0.08), Color(0.25, 0.22, 0.13), 0.04, 31, 0.1, Color(0.35, 0.28, 0.18)))
	mat.set_shader_parameter("sand_tex", _ground_texture(Color(0.55, 0.5, 0.42), Color(0.66, 0.62, 0.53), 0.05, 51, 0.15, Color(0.4, 0.38, 0.35)))
	mat.set_shader_parameter("detail", _detail_texture())
	mat.set_shader_parameter("size", _near_size)

	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	add_child(mi)

	# Choques con el suelo: mapa de alturas (mucho más liviano que una malla)
	var body := StaticBody3D.new()
	add_child(body)
	var hm := HeightMapShape3D.new()
	hm.map_width = n
	hm.map_depth = n
	hm.map_data = _near
	var cs := CollisionShape3D.new()
	cs.shape = hm
	cs.scale = Vector3(_near_step, 1.0, _near_step)
	body.add_child(cs)


func _detail_texture() -> NoiseTexture2D:
	var nz := FastNoiseLite.new()
	nz.seed = 11
	nz.frequency = 0.05
	nz.fractal_octaves = 4
	var tex := NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = nz
	return tex


## Paisaje lejano: colinas, lago Llanquihue, seno de Reloncaví y los volcanes Osorno y Calbuco.
func _build_far_terrain() -> void:
	var n := _far_n
	var half := _far_size / 2.0
	var near_half := _near_size / 2.0
	var cls := FileAccess.get_file_as_bytes(DIR + scene_id + "/lejos_suelo.dat")
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	verts.resize(n * n)
	normals.resize(n * n)
	colors.resize(n * n)
	var hs := PackedFloat32Array()
	hs.resize(n * n)
	for zi in n:
		for xi in n:
			var x := -half + xi * _far_step
			var z := -half + zi * _far_step
			var i := zi * n + xi
			# En el borde de la zona cercana usar su misma altura para que no quede un escalón
			if absf(x) <= near_half + 1.0 and absf(z) <= near_half + 1.0:
				hs[i] = _grid_height(_near, _near_n, _near_size, _near_step, x, z)
			else:
				hs[i] = _far[i]
	for zi in n:
		for xi in n:
			var i := zi * n + xi
			var x := -half + xi * _far_step
			var z := -half + zi * _far_step
			var h := hs[i]
			var hl := hs[zi * n + maxi(xi - 1, 0)]
			var hr := hs[zi * n + mini(xi + 1, n - 1)]
			var hd := hs[maxi(zi - 1, 0) * n + xi]
			var hu := hs[mini(zi + 1, n - 1) * n + xi]
			var nrm := Vector3(hl - hr, 2.0 * _far_step, hd - hu).normalized()
			verts[i] = Vector3(x, h, z)
			normals[i] = nrm
			colors[i] = _far_color(cls[i], h, nrm.y)
	var indices := PackedInt32Array()
	for zi in n - 1:
		for xi in n - 1:
			var x0 := -half + xi * _far_step
			var z0 := -half + zi * _far_step
			# Hueco donde está la zona detallada
			if x0 >= -near_half - 1.0 and x0 + _far_step <= near_half + 1.0 \
					and z0 >= -near_half - 1.0 and z0 + _far_step <= near_half + 1.0:
				continue
			var a := zi * n + xi
			var d := a + n
			indices.append_array([a, a + 1, d + 1, a, d + 1, d])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 1.0
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	# Suelo sólido también fuera de la zona detallada (por si el dron se aleja mucho)
	var body := StaticBody3D.new()
	add_child(body)
	# Dentro de la zona detallada este suelo grueso se hunde: sus cuadros de 400 m quedarían
	# por encima de la playa y el mar, como una pared invisible
	var hs_col := hs.duplicate()
	for zi in n:
		for xi in n:
			var x := -half + xi * _far_step
			var z := -half + zi * _far_step
			if absf(x) < near_half - 1.0 and absf(z) < near_half - 1.0:
				hs_col[zi * n + xi] = -60.0
	var hm := HeightMapShape3D.new()
	hm.map_width = n
	hm.map_depth = n
	hm.map_data = hs_col
	var cs := CollisionShape3D.new()
	cs.shape = hm
	cs.scale = Vector3(_far_step, 1.0, _far_step)
	cs.position.y = -0.5  # un poco bajo el terreno cercano, para no chocar con él antes de tiempo
	body.add_child(cs)


func _far_color(c: int, h: float, up: float) -> Color:
	var col := Color(0.32, 0.45, 0.22)  # pradera
	match c:
		10:
			col = Color(0.13, 0.26, 0.12)  # bosque
		20:
			col = Color(0.3, 0.38, 0.2)
		40:
			col = Color(0.5, 0.5, 0.28)  # cultivo
		50:
			col = Color(0.55, 0.53, 0.5)  # ciudad
		60:
			col = Color(0.45, 0.42, 0.38)  # roca, ceniza
		70:
			col = Color(0.95, 0.96, 1.0)  # nieve
		80:
			col = Color(0.12, 0.22, 0.3)  # agua
		90:
			col = Color(0.25, 0.35, 0.22)
	# Volcanes: roca oscura arriba y nieve en la cumbre
	col = col.lerp(Color(0.33, 0.31, 0.3), smoothstep(900.0, 1300.0, h))
	col = col.lerp(Color(0.95, 0.96, 1.0), smoothstep(1500.0, 1750.0, h) * smoothstep(0.35, 0.6, up))
	return col


func _build_water() -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(_far_size, _far_size)
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode cull_disabled;
uniform sampler2D waves : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D foam_noise : filter_linear_mipmap, repeat_enable;
uniform sampler2D near_h : filter_linear, repeat_disable;  // relieve cercano: 0 = -4 m, 1 = +4 m
uniform float near_size = 2400.0;
varying vec3 wpos;
varying vec2 lpos;
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	lpos = VERTEX.xz;
}
void fragment() {
	// Dos capas de olas que se mueven en direcciones distintas
	vec2 uv = wpos.xz;
	vec3 n1 = texture(waves, uv / 23.0 + TIME * vec2(0.012, 0.007)).rgb;
	vec3 n2 = texture(waves, uv / 9.0 + TIME * vec2(-0.01, 0.016)).rgb;
	NORMAL_MAP = normalize(mix(n1, n2, 0.5));
	NORMAL_MAP_DEPTH = 0.6;
	float far = smoothstep(200.0, 4000.0, length(VERTEX));
	vec3 col = mix(vec3(0.04, 0.12, 0.13), vec3(0.08, 0.16, 0.2), far);
	float rough = 0.08;
	// Orilla: agua más clara donde es baja y espuma de las olas que revientan contra la costa
	vec2 huv = lpos / near_size + 0.5;
	if (huv.x > 0.0 && huv.y > 0.0 && huv.x < 1.0 && huv.y < 1.0) {
		float h = texture(near_h, huv).r * 8.0 - 4.0;
		col = mix(col, vec3(0.12, 0.2, 0.17), smoothstep(-4.0, -1.0, h) * 0.6);
		float n = texture(foam_noise, uv / 6.0 + TIME * vec2(0.02, -0.015)).r;
		float surf = 0.5 + 0.5 * sin(h * 5.0 + TIME * 1.6 + n * 4.0);
		float band = smoothstep(-2.2, -0.6, h);
		float foam = clamp(band * (0.55 + 0.6 * surf) * smoothstep(0.25, 0.6, n + band * 0.35), 0.0, 1.0);
		col = mix(col, vec3(0.85, 0.88, 0.88), foam);
		rough = mix(rough, 0.7, foam);
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = 0.6;
}
"""
	var nz := FastNoiseLite.new()
	nz.frequency = 0.04
	nz.fractal_octaves = 3
	var tex := NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.as_normal_map = true
	tex.bump_strength = 3.0
	tex.generate_mipmaps = true
	tex.noise = nz
	var fn := FastNoiseLite.new()
	fn.frequency = 0.08
	fn.fractal_octaves = 2
	var ftex := NoiseTexture2D.new()
	ftex.width = 128
	ftex.height = 128
	ftex.seamless = true
	ftex.generate_mipmaps = true
	ftex.noise = fn
	var himg := Image.create_empty(_near_n, _near_n, false, Image.FORMAT_L8)
	for gz in _near_n:
		for gx in _near_n:
			var v := clampf((_near[gz * _near_n + gx] + 4.0) / 8.0, 0.0, 1.0)
			himg.set_pixel(gx, gz, Color(v, v, v))
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("waves", tex)
	mat.set_shader_parameter("foam_noise", ftex)
	mat.set_shader_parameter("near_h", ImageTexture.create_from_image(himg))
	mat.set_shader_parameter("near_size", _near_size)
	var mi := MeshInstance3D.new()
	mi.mesh = plane
	mi.material_override = mat
	mi.position.y = 0.0  # nivel del mar
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _build_roads(roads: Array) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var asphalt := Color(0.24, 0.24, 0.25)
	var path := Color(0.55, 0.5, 0.42)
	var lines := SurfaceTool.new()
	lines.begin(Mesh.PRIMITIVE_TRIANGLES)
	var lamps: Array = []
	var home2 := Vector2(home_local.x, home_local.z)
	for r: Dictionary in roads:
		var p: Array = r["p"]
		var w: float = float(r["w"]) / 2.0
		var col := path if int(r["k"]) == 1 else asphalt
		# Puntos cada 8 m como máximo, para que la calle siga las lomas
		var pts: Array[Vector2] = []
		for i in range(0, p.size() - 2, 2):
			var a := Vector2(float(p[i]), float(p[i + 1]))
			var b := Vector2(float(p[i + 2]), float(p[i + 3]))
			var steps := maxi(1, int(ceilf(a.distance_to(b) / 8.0)))
			for s in steps:
				pts.append(a.lerp(b, float(s) / steps))
		pts.append(Vector2(float(p[p.size() - 2]), float(p[p.size() - 1])))
		for i in pts.size() - 1:
			var a := pts[i]
			var b := pts[i + 1]
			var dir := (b - a)
			if dir.length() < 0.01:
				continue
			var side := Vector2(-dir.y, dir.x).normalized() * w
			var ya := _local_height(a.x, a.y) + 0.12
			var yb := _local_height(b.x, b.y) + 0.12
			var v1 := Vector3(a.x - side.x, ya, a.y - side.y)
			var v2 := Vector3(a.x + side.x, ya, a.y + side.y)
			var v3 := Vector3(b.x + side.x, yb, b.y + side.y)
			var v4 := Vector3(b.x - side.x, yb, b.y - side.y)
			st.set_color(col)
			st.set_normal(Vector3.UP)
			for v in [v1, v3, v2, v1, v4, v3]:
				st.add_vertex(v)
		# Avenidas: línea central segmentada y postes de luz a los dos lados
		if int(r["k"]) == 0 and w >= 4.4:
			_road_extras(pts, w, lines, lamps, home2)
	_build_lamps(lamps)
	var line_mesh := lines.commit()
	if line_mesh.get_surface_count() > 0:
		var lm := StandardMaterial3D.new()
		lm.albedo_color = Color(0.85, 0.85, 0.82)
		lm.roughness = 0.8
		var lmi := MeshInstance3D.new()
		lmi.mesh = line_mesh
		lmi.material_override = lm
		lmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		lmi.visibility_range_end = 700.0
		add_child(lmi)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 0.9
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


## Línea central segmentada (3 m pintados, 6 m libres) y postes de luz cada 36 m en avenidas.
func _road_extras(pts: Array[Vector2], w: float, lines: SurfaceTool, lamps: Array, home2: Vector2) -> void:
	var dist := 0.0
	var next_lamp := 12.0
	var side_sign := 1.0
	lines.set_normal(Vector3.UP)
	for i in pts.size() - 1:
		var a := pts[i]
		var b := pts[i + 1]
		var seg := a.distance_to(b)
		if seg < 0.01:
			continue
		var dir := (b - a) / seg
		var nrm := Vector2(-dir.y, dir.x)
		var t := 0.0
		while t < seg:
			var phase := fmod(dist + t, 9.0)
			var step := minf(seg - t, (3.0 - phase) if phase < 3.0 else (9.0 - phase))
			if phase < 3.0 and step > 0.05:
				var p0 := a + dir * t
				var p1 := a + dir * (t + step)
				var o := nrm * 0.08
				var y0 := _local_height(p0.x, p0.y) + 0.15
				var y1 := _local_height(p1.x, p1.y) + 0.15
				for v in [Vector3(p0.x - o.x, y0, p0.y - o.y), Vector3(p1.x + o.x, y1, p1.y + o.y), Vector3(p0.x + o.x, y0, p0.y + o.y),
						Vector3(p0.x - o.x, y0, p0.y - o.y), Vector3(p1.x - o.x, y1, p1.y - o.y), Vector3(p1.x + o.x, y1, p1.y + o.y)]:
					lines.add_vertex(v)
			t += maxf(step, 0.05)
		while next_lamp < dist + seg:
			var p := a + dir * (next_lamp - dist) + nrm * (w + 0.8) * side_sign
			var y := _local_height(p.x, p.y)
			if y > 0.4 and p.distance_to(home2) > 8.0:
				# El brazo apunta hacia la calle
				var basis := Basis(Vector3.UP, atan2(nrm.x * side_sign, nrm.y * side_sign))
				lamps.append(Transform3D(basis, Vector3(p.x, y, p.y)))
			side_sign = -side_sign
			next_lamp += 18.0
		dist += seg


## Postes de luz: poste gris de 8 m con brazo y luminaria; se puede chocar con ellos.
func _build_lamps(lamps: Array) -> void:
	if lamps.is_empty():
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pole := CylinderMesh.new()
	pole.top_radius = 0.07
	pole.bottom_radius = 0.11
	pole.height = 8.0
	pole.radial_segments = 6
	pole.rings = 1
	st.append_from(pole, 0, Transform3D(Basis(), Vector3(0, 4.0, 0)))
	var arm := BoxMesh.new()
	arm.size = Vector3(0.08, 0.08, 1.6)
	st.append_from(arm, 0, Transform3D(Basis(), Vector3(0, 7.9, -0.75)))
	var head := BoxMesh.new()
	head.size = Vector3(0.35, 0.12, 0.7)
	st.append_from(head, 0, Transform3D(Basis(), Vector3(0, 7.85, -1.5)))
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.42, 0.44, 0.45)
	mat.roughness = 0.5
	mat.metallic = 0.4
	_multimesh(st.commit(), mat, lamps, [], 650.0)
	var body := StaticBody3D.new()
	add_child(body)
	var shape := CylinderShape3D.new()
	shape.radius = 0.15
	shape.height = 8.0
	for t: Transform3D in lamps:
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.position = t.origin + Vector3(0, 4.0, 0)
		body.add_child(cs)


func _multimesh(mesh: Mesh, mat: Material, transforms: Array, colors: Array, range_end: float) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = not colors.is_empty()
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in transforms.size():
		mm.set_instance_transform(i, transforms[i])
		if mm.use_colors:
			mm.set_instance_color(i, colors[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	if range_end > 0.0:
		mmi.visibility_range_end = range_end
		mmi.visibility_range_end_margin = 60.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	add_child(mmi)


## Enrocado: piedras grandes donde la costa no es playa, como en la costanera y Angelmó.
func _build_shore_rocks() -> void:
	var cls := FileAccess.get_file_as_bytes(DIR + scene_id + "/suelo.dat")
	var n := _near_n
	if cls.size() != n * n:
		return
	var half := _near_size / 2.0
	var rock := SphereMesh.new()
	rock.radius = 0.5
	rock.height = 0.8
	rock.radial_segments = 5
	rock.rings = 2
	var transforms: Array = []
	var colors: Array = []
	var home2 := Vector2(home_local.x, home_local.z)
	for gz in range(1, n - 1):
		for gx in range(1, n - 1):
			var h := _near[gz * n + gx]
			if h <= 0.2 or h > 8.0:
				continue
			var c := cls[gz * n + gx]
			if c == 60 or c == 80 or c == 10:
				continue  # playa, agua o bosque
			var a := Vector2(-half + gx * _near_step, -half + gz * _near_step)
			for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				if _near[(gz + d.y) * n + gx + d.x] > -1.0:
					continue
				var b := a + Vector2(d) * _near_step
				var side := Vector2(-d.y, d.x)
				# Banda continua de piedras desde el borde del paseo hasta el agua (como en las fotos del Minvu)
				for k in 22:
					var p := a.lerp(b, _rng.randf_range(0.2, 0.75)) + side * _rng.randf_range(-0.55, 0.55) * _near_step
					if p.distance_to(home2) < 10.0:
						continue
					var y := _local_height(p.x, p.y)
					var s := _rng.randf_range(0.8, 1.7)
					var basis := Basis.from_euler(Vector3(_rng.randf_range(-0.4, 0.4), _rng.randf() * TAU, _rng.randf_range(-0.4, 0.4)))
					basis = basis.scaled(Vector3(s * _rng.randf_range(0.8, 1.4), s * _rng.randf_range(0.6, 1.0), s))
					transforms.append(Transform3D(basis, Vector3(p.x, maxf(y, -1.0) - 0.15 * s, p.y)))
					var g := _rng.randf_range(0.26, 0.42)
					colors.append(Color(g, g * 0.96, g * 0.9))
	if transforms.is_empty():
		return
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 0.95
	_multimesh(rock, mat, transforms, colors, 800.0)


## Lanchas y botes fondeados en la bahía, todos apuntando más o menos hacia el viento.
func _build_boats() -> void:
	var n := _near_n
	var half := _near_size / 2.0
	var home2 := Vector2(home_local.x, home_local.z)
	# Distancia a tierra en celdas, para dejar los botes entre 30 y 400 m de la costa
	var cand: Array[Vector2] = []
	for gz in range(2, n - 2, 2):
		for gx in range(2, n - 2, 2):
			if _near[gz * n + gx] > -3.0:
				continue
			var near_land := false
			var r := 4
			for dz in range(-r, r + 1, 2):
				for dx in range(-r, r + 1, 2):
					var x := clampi(gx + dx, 0, n - 1)
					var z := clampi(gz + dz, 0, n - 1)
					if _near[z * n + x] > 0.0:
						near_land = true
			if not near_land:
				continue
			var p := Vector2(-half + gx * _near_step, -half + gz * _near_step)
			if p.distance_to(home2) > 60.0:
				cand.append(p)
	if cand.is_empty():
		return
	var hulls: Array = []
	var hull_cols: Array = []
	var shapes: Array = []
	var palette := [Color(0.9, 0.9, 0.88), Color(0.15, 0.3, 0.6), Color(0.7, 0.15, 0.12), Color(0.85, 0.65, 0.15), Color(0.2, 0.45, 0.3), Color(0.92, 0.92, 0.9)]
	var heading := deg_to_rad(200.0)
	var count := mini(45, cand.size() / 3 + 1)
	for i in count:
		var p := cand[_rng.randi() % cand.size()]
		p += Vector2(_rng.randf_range(-8, 8), _rng.randf_range(-8, 8))
		var too_close := false
		for t: Transform3D in hulls:
			if Vector2(t.origin.x, t.origin.z).distance_to(p) < 18.0:
				too_close = true
		if too_close:
			continue
		var s := _rng.randf_range(0.8, 1.5)
		var basis := Basis(Vector3.UP, heading + _rng.randf_range(-0.35, 0.35)).scaled(Vector3(s, s, s))
		var t := Transform3D(basis, Vector3(p.x, 0.0, p.y))
		hulls.append(t)
		hull_cols.append(palette[_rng.randi() % palette.size()])
		shapes.append([t, s])
	var hull_mat := StandardMaterial3D.new()
	hull_mat.vertex_color_use_as_albedo = true
	hull_mat.vertex_color_is_srgb = true
	hull_mat.roughness = 0.5
	hull_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_multimesh(_boat_hull_mesh(), hull_mat, hulls, hull_cols, 1500.0)
	var cabin_mat := StandardMaterial3D.new()
	cabin_mat.vertex_color_use_as_albedo = true
	cabin_mat.vertex_color_is_srgb = true
	cabin_mat.roughness = 0.6
	_multimesh(_boat_cabin_mesh(), cabin_mat, hulls, [], 1500.0)
	var body := StaticBody3D.new()
	add_child(body)
	for item: Array in shapes:
		var t: Transform3D = item[0]
		var s: float = item[1]
		var box := BoxShape3D.new()
		box.size = Vector3(3.4, 3.6, 10.0) * s
		var cs := CollisionShape3D.new()
		cs.shape = box
		cs.transform = Transform3D(t.basis.orthonormalized(), t.origin + Vector3(0, 1.0 * s, 0))
		body.add_child(cs)


## Casco de lancha de 10 m (proa hacia -Z): borda de color, obra viva roja y cubierta de madera.
func _boat_hull_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var deck := [Vector2(-1.5, 5.0), Vector2(1.5, 5.0), Vector2(1.7, 0.0), Vector2(1.2, -3.5), Vector2(0.0, -5.2),
		Vector2(-1.2, -3.5), Vector2(-1.7, 0.0)]
	var top := 1.0
	var low := -0.5
	for i in deck.size():
		var a: Vector2 = deck[i]
		var b: Vector2 = deck[(i + 1) % deck.size()]
		var a2 := Vector2(a.x * 0.55, a.y * 0.92)
		var b2 := Vector2(b.x * 0.55, b.y * 0.92)
		var nrm := Vector3(b.y - a.y, 0.2, -(b.x - a.x)).normalized()
		var mid := 0.15
		# Borda (color del bote)
		st.set_color(Color.WHITE)
		st.set_normal(nrm)
		for v in [Vector3(a.x, top, a.y), Vector3(b.x, top, b.y), Vector3(b.x * 0.9, mid, b.y * 0.97),
				Vector3(a.x, top, a.y), Vector3(b.x * 0.9, mid, b.y * 0.97), Vector3(a.x * 0.9, mid, a.y * 0.97)]:
			st.add_vertex(v)
		# Obra viva, más oscura (se multiplica por el color del bote: queda casi negra o roja oscura)
		st.set_color(Color(0.45, 0.12, 0.1))
		for v in [Vector3(a.x * 0.9, mid, a.y * 0.97), Vector3(b.x * 0.9, mid, b.y * 0.97), Vector3(b2.x, low, b2.y),
				Vector3(a.x * 0.9, mid, a.y * 0.97), Vector3(b2.x, low, b2.y), Vector3(a2.x, low, a2.y)]:
			st.add_vertex(v)
	# Cubierta
	st.set_color(Color(0.7, 0.6, 0.45))
	st.set_normal(Vector3.UP)
	for i in range(1, deck.size() - 1):
		for v: Vector2 in [deck[0], deck[i + 1], deck[i]]:
			st.add_vertex(Vector3(v.x, top - 0.05, v.y))
	return st.commit()


## Caseta blanca con ventanas oscuras, hacia popa, y un mástil corto.
func _boat_cabin_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cabin := BoxMesh.new()
	cabin.size = Vector3(2.2, 1.8, 3.2)
	st.set_color(Color(0.93, 0.93, 0.9))
	var arrays := cabin.get_mesh_arrays()
	var cols := PackedColorArray()
	cols.resize((arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())
	cols.fill(Color(0.93, 0.93, 0.9))
	arrays[Mesh.ARRAY_COLOR] = cols
	var tmp := ArrayMesh.new()
	tmp.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	st.append_from(tmp, 0, Transform3D(Basis(), Vector3(0, 1.9, 1.6)))
	var win := BoxMesh.new()
	win.size = Vector3(2.25, 0.5, 2.4)
	var wa := win.get_mesh_arrays()
	var wc := PackedColorArray()
	wc.resize((wa[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())
	wc.fill(Color(0.12, 0.15, 0.18))
	wa[Mesh.ARRAY_COLOR] = wc
	var tmp2 := ArrayMesh.new()
	tmp2.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, wa)
	st.append_from(tmp2, 0, Transform3D(Basis(), Vector3(0, 2.35, 1.5)))
	var mast := BoxMesh.new()
	mast.size = Vector3(0.12, 3.0, 0.12)
	var ma := mast.get_mesh_arrays()
	var mc := PackedColorArray()
	mc.resize((ma[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())
	mc.fill(Color(0.8, 0.8, 0.78))
	ma[Mesh.ARRAY_COLOR] = mc
	var tmp3 := ArrayMesh.new()
	tmp3.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ma)
	st.append_from(tmp3, 0, Transform3D(Basis(), Vector3(0, 3.8, 0.6)))
	return st.commit()


## Hitos que el mapa no trae bien. Torre del Mall Paseo Costanera: estructura de hormigón a la vista
## (obra gruesa), con una grúa torre arriba porque la obra se retomó en 2026.
func _build_landmarks(hitos: Array, list: Array) -> void:
	for h: Dictionary in hitos:
		if str(h.get("tipo", "")) != "torre_obra":
			continue
		var c := Vector2(float(h["x"]), float(h["z"]))
		var w := float(h["ancho"]) / 2.0
		var d := float(h["fondo"]) / 2.0
		var tall := float(h["alto"])
		# Orientación: la del edificio del mapa sobre el que se para
		var u := Vector2.RIGHT
		for b: Dictionary in list:
			var p: Array = b["p"]
			var poly := PackedVector2Array()
			for i in range(0, p.size(), 2):
				poly.append(Vector2(float(p[i]), float(p[i + 1])))
			if poly.size() >= 3 and Geometry2D.is_point_in_polygon(c, poly) and _poly_area(poly) > 500.0:
				u = _min_rect(poly)[1]
				break
		var v := Vector2(-u.y, u.x)
		var base := _local_height(c.x, c.y) - 0.5
		var k := [c - u * w - v * d, c + u * w - v * d, c + u * w + v * d, c - u * w + v * d]
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		st.set_color(Color.WHITE)
		var uu := 0.0
		for i in 4:
			uu = _wall(st, k[i], k[(i + 1) % 4], base, base + tall, uu, 6.0, 4.0)
		var top := base + tall
		st.set_normal(Vector3.UP)
		st.set_uv(Vector2(0.1, 0.1))
		for q in [k[0], k[2], k[1], k[0], k[3], k[2]]:
			st.add_vertex(Vector3(q.x, top, q.y))
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = _shell_texture()
		mat.roughness = 0.9
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		var mi := MeshInstance3D.new()
		mi.mesh = st.commit()
		mi.material_override = mat
		add_child(mi)
		# Grúa torre: mástil amarillo sobre la losa, pluma larga y contrapluma con contrapeso
		var crane := Node3D.new()
		crane.position = Vector3(c.x, top, c.y) + Vector3(u.x, 0, u.y) * (w * 0.4)
		crane.rotation.y = atan2(-u.y, u.x) + 0.6
		add_child(crane)
		var yellow := StandardMaterial3D.new()
		yellow.albedo_color = Color(0.9, 0.7, 0.1)
		yellow.roughness = 0.6
		var grey := StandardMaterial3D.new()
		grey.albedo_color = Color(0.35, 0.35, 0.35)
		var mast_h := 22.0
		for part: Array in [[Vector3(1.6, mast_h, 1.6), Vector3(0, mast_h / 2.0, 0), yellow],
				[Vector3(44.0, 1.3, 1.3), Vector3(20.0, mast_h + 0.6, 0), yellow],
				[Vector3(14.0, 1.3, 1.3), Vector3(-8.0, mast_h + 0.6, 0), yellow],
				[Vector3(4.0, 2.6, 2.0), Vector3(-13.0, mast_h - 1.2, 0), grey],
				[Vector3(2.0, 2.0, 2.0), Vector3(1.8, mast_h - 1.0, 0), grey],
				[Vector3(1.0, 6.0, 1.0), Vector3(0, mast_h + 4.0, 0), yellow]]:
			var bm := BoxMesh.new()
			bm.size = part[0]
			var pm := MeshInstance3D.new()
			pm.mesh = bm
			pm.material_override = part[2]
			pm.position = part[1]
			crane.add_child(pm)
		var body := StaticBody3D.new()
		add_child(body)
		var cs := CollisionShape3D.new()
		cs.shape = mi.mesh.create_trimesh_shape()
		body.add_child(cs)
		var cbody := StaticBody3D.new()
		crane.add_child(cbody)
		for part: Array in [[Vector3(1.6, mast_h + 7.0, 1.6), Vector3(0, (mast_h + 7.0) / 2.0, 0)],
				[Vector3(58.0, 1.6, 1.6), Vector3(13.0, mast_h + 0.6, 0)]]:
			var box := BoxShape3D.new()
			box.size = part[0]
			var bcs := CollisionShape3D.new()
			bcs.shape = box
			bcs.position = part[1]
			cbody.add_child(bcs)


## Obra gruesa: losas y pilares de hormigón gris, vanos oscuros sin vidrios. 64 px = 6 m x 4 m.
func _shell_texture() -> ImageTexture:
	var img := Image.create_empty(64, 64, true, Image.FORMAT_RGB8)
	img.fill(Color(0.3, 0.3, 0.31))
	var concrete := Color(0.72, 0.71, 0.68)
	img.fill_rect(Rect2i(0, 46, 64, 18), concrete)  # losa gruesa
	img.fill_rect(Rect2i(0, 0, 8, 64), concrete)  # pilares
	img.fill_rect(Rect2i(32, 0, 8, 64), concrete.darkened(0.05))
	img.fill_rect(Rect2i(8, 38, 24, 8), Color(0.5, 0.5, 0.5))  # antepecho
	img.fill_rect(Rect2i(40, 38, 24, 8), Color(0.5, 0.5, 0.5))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## Torre de departamentos moderna: bandas blancas de losa y ventanales de vidrio. 64 px = 6 m x 3 m.
func _tower_texture() -> ImageTexture:
	var img := Image.create_empty(64, 64, true, Image.FORMAT_RGB8)
	for y in 64:
		# Vidrio que refleja el cielo: más claro arriba
		var g := lerpf(0.55, 0.32, float(y) / 50.0)
		img.fill_rect(Rect2i(0, y, 64, 1), Color(g * 0.85, g * 0.95, g * 1.08))
	img.fill_rect(Rect2i(0, 48, 64, 16), Color.WHITE)  # losa y antepecho
	img.fill_rect(Rect2i(0, 52, 64, 2), Color(0.8, 0.8, 0.8))
	for x in [0, 21, 42]:
		img.fill_rect(Rect2i(x, 0, 2, 48), Color(0.75, 0.77, 0.78))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## Fachada de departamentos: ventanas en grilla. 64 x 64 px = 4 m de ancho x 3 m (un piso).
func _block_texture() -> ImageTexture:
	var img := Image.create_empty(64, 64, true, Image.FORMAT_RGB8)
	img.fill(Color.WHITE)
	var glass := Color(0.36, 0.42, 0.48)
	var frame := Color(0.8, 0.8, 0.8)
	for wx in [8, 38]:
		img.fill_rect(Rect2i(wx - 1, 17, 20, 24), frame)
		img.fill_rect(Rect2i(wx, 18, 18, 22), glass)
	img.fill_rect(Rect2i(0, 60, 64, 4), Color(0.85, 0.85, 0.85))  # línea de losa
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## Fachada de casa: tablas de madera horizontales (tinglado) y una ventana con marco blanco.
## 64 x 64 px = 3,5 m x 2,6 m. La columna izquierda (u < 0,25) no tiene ventana: se usa en los frontones.
func _house_texture() -> ImageTexture:
	var img := Image.create_empty(64, 64, true, Image.FORMAT_RGB8)
	img.fill(Color.WHITE)
	for y in range(0, 64, 5):
		img.fill_rect(Rect2i(0, y, 64, 1), Color(0.78, 0.78, 0.78))
		img.fill_rect(Rect2i(0, y + 1, 64, 1), Color(0.92, 0.92, 0.92))
	img.fill_rect(Rect2i(28, 18, 24, 26), Color(0.97, 0.97, 0.97))
	img.fill_rect(Rect2i(30, 20, 20, 22), Color(0.3, 0.36, 0.42))
	img.fill_rect(Rect2i(39, 20, 2, 22), Color(0.97, 0.97, 0.97))
	img.fill_rect(Rect2i(30, 30, 20, 2), Color(0.97, 0.97, 0.97))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _photo_color(x: float, z: float) -> Color:
	if _photo == null:
		return Color(0.5, 0.5, 0.5)
	var w := _photo.get_width()
	var px := clampi(int((x / _near_size + 0.5) * w), 1, w - 2)
	var pz := clampi(int((z / _near_size + 0.5) * w), 1, w - 2)
	var c := Color(0, 0, 0)
	for dz in [-1, 0, 1]:
		for dx in [-1, 0, 1]:
			c += _photo.get_pixel(px + dx, pz + dz)
	return c / 9.0


## Rectángulo de área mínima que contiene el polígono: [centro, eje largo, mitad largo, mitad ancho].
func _min_rect(poly: PackedVector2Array) -> Array:
	var hull := Geometry2D.convex_hull(poly)
	var best := []
	var best_area := INF
	for i in hull.size() - 1:
		var e := (hull[i + 1] - hull[i])
		if e.length() < 0.01:
			continue
		var u := e.normalized()
		var v := Vector2(-u.y, u.x)
		var u0 := INF
		var u1 := -INF
		var v0 := INF
		var v1 := -INF
		for q in hull:
			u0 = minf(u0, q.dot(u))
			u1 = maxf(u1, q.dot(u))
			v0 = minf(v0, q.dot(v))
			v1 = maxf(v1, q.dot(v))
		var area := (u1 - u0) * (v1 - v0)
		if area < best_area:
			best_area = area
			var c := u * (u0 + u1) / 2.0 + v * (v0 + v1) / 2.0
			if u1 - u0 >= v1 - v0:
				best = [c, u, (u1 - u0) / 2.0, (v1 - v0) / 2.0]
			else:
				best = [c, v, (v1 - v0) / 2.0, (u1 - u0) / 2.0]
	return best


func _poly_area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		var p := poly[i]
		var q := poly[(i + 1) % poly.size()]
		a += p.x * q.y - q.x * p.y
	return absf(a) / 2.0


func _quad(st: SurfaceTool, v: Array, uv: Array, nrm: Vector3) -> void:
	st.set_normal(nrm)
	for i in [0, 1, 2, 0, 2, 3]:
		st.set_uv(uv[i])
		st.add_vertex(v[i])


func _wall(st: SurfaceTool, a: Vector2, c: Vector2, base: float, top: float, u0: float, tile_w: float, tile_h: float) -> float:
	var length := a.distance_to(c)
	var u1 := u0 + length / tile_w
	var vb := (top - base) / tile_h
	var nrm := Vector3(c.y - a.y, 0.0, -(c.x - a.x)).normalized()
	_quad(st, [Vector3(a.x, base, a.y), Vector3(c.x, base, c.y), Vector3(c.x, top, c.y), Vector3(a.x, top, a.y)],
		[Vector2(u0, vb), Vector2(u1, vb), Vector2(u1, 0.0), Vector2(u0, 0.0)], nrm)
	return u1


func _build_buildings(list: Array) -> void:
	var house_walls := SurfaceTool.new()
	house_walls.begin(Mesh.PRIMITIVE_TRIANGLES)
	var block_walls := SurfaceTool.new()
	block_walls.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tower_walls := SurfaceTool.new()
	tower_walls.begin(Mesh.PRIMITIVE_TRIANGLES)
	var roofs := SurfaceTool.new()
	roofs.begin(Mesh.PRIMITIVE_TRIANGLES)
	var home2 := Vector2(home_local.x, home_local.z)
	for b: Dictionary in list:
		var p: Array = b["p"]
		var poly := PackedVector2Array()
		for i in range(0, p.size(), 2):
			poly.append(Vector2(float(p[i]), float(p[i + 1])))
		if poly.size() < 3:
			continue
		# Deja libre el punto de despegue
		var near_home := Geometry2D.is_point_in_polygon(home2, poly)
		for q in poly:
			if q.distance_to(home2) < 12.0:
				near_home = true
				break
		if near_home:
			continue
		var lo := INF
		var hi := -INF
		var cen := Vector2.ZERO
		for q in poly:
			var g := _local_height(q.x, q.y)
			lo = minf(lo, g)
			hi = maxf(hi, g)
			cen += q
		cen /= poly.size()
		if hi < 0.3:
			continue  # sobre el agua (muelles, errores del mapa)
		var base := lo - 0.5
		var hgt := float(b["h"])
		var area := _poly_area(poly)
		var wall_col: Color = WALL_COLORS[int(b["c"]) % WALL_COLORS.size()]
		# Techo: el color que muestra la foto satelital en ese lugar, acercado a colores de techo reales
		var pc := _photo_color(cen.x, cen.y)
		var roof_col: Color = pc.lerp(ROOF_COLORS[int(b["c"]) % ROOF_COLORS.size()], 0.45)
		roof_col.v = clampf(roof_col.v, 0.32, 0.72)

		var rect := _min_rect(poly) if area < 300.0 and hgt <= 9.0 else []
		if not rect.is_empty() and area / (4.0 * float(rect[2]) * float(rect[3])) > 0.65 and float(rect[3]) > 1.5:
			# Casa con techo a dos aguas sobre su rectángulo
			var c: Vector2 = rect[0]
			var u: Vector2 = rect[1]
			var v := Vector2(-u.y, u.x)
			var hu: float = rect[2]
			var hv: float = rect[3]
			var rise := hv * ROOF_PITCH
			var eave := maxf(hi + 2.5, hi + hgt - rise)
			var ridge := eave + rise
			var k := [c - u * hu - v * hv, c + u * hu - v * hv, c + u * hu + v * hv, c - u * hu + v * hv]
			house_walls.set_color(wall_col)
			var uu := 0.25
			for i in 4:
				uu = _wall(house_walls, k[i], k[(i + 1) % 4], base, eave, uu, 3.5, 2.6)
			# Frontones (triángulos) en los lados cortos, con la parte de la textura sin ventana
			for side in [[k[1], k[2]], [k[3], k[0]]]:
				var a2: Vector2 = side[0]
				var b2: Vector2 = side[1]
				var m := (a2 + b2) / 2.0
				var nrm := Vector3(b2.y - a2.y, 0.0, -(b2.x - a2.x)).normalized()
				house_walls.set_normal(nrm)
				for pt in [[a2, eave, 0.0], [m, ridge, 0.12], [b2, eave, 0.24]]:
					house_walls.set_uv(Vector2(float(pt[2]), (ridge - float(pt[1])) / 2.6))
					house_walls.add_vertex(Vector3(pt[0].x, float(pt[1]), pt[0].y))
			# Las dos aguas, con alero de 35 cm
			var oh := 0.35
			var r0 := c - u * (hu + oh)
			var r1 := c + u * (hu + oh)
			roofs.set_color(roof_col)
			for sgn in [-1.0, 1.0]:
				var e0: Vector2 = r0 + v * (hv + oh) * sgn
				var e1: Vector2 = r1 + v * (hv + oh) * sgn
				var ey := eave - oh * ROOF_PITCH
				var nrm := (Vector3(v.x * sgn, 0.0, v.y * sgn) * ROOF_PITCH + Vector3.UP).normalized()
				roofs.set_color(roof_col if sgn > 0 else roof_col.darkened(0.06))
				_quad(roofs, [Vector3(r0.x, ridge, r0.y), Vector3(r1.x, ridge, r1.y), Vector3(e1.x, ey, e1.y), Vector3(e0.x, ey, e0.y)],
					[Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO], nrm)
		else:
			# Edificio de techo plano: departamentos, galpones, locales
			if Geometry2D.is_polygon_clockwise(poly):
				poly.reverse()
			var top := hi + hgt
			var st := block_walls if hgt > 7.0 else house_walls
			st.set_color(wall_col if hgt <= 7.0 else wall_col.lerp(Color(0.85, 0.85, 0.83), 0.4))
			if hgt > 22.0:
				# Torres de departamentos de la costanera: blancas o crema con ventanales
				st = tower_walls
				st.set_color(Color(0.95, 0.94, 0.9).lerp(wall_col, 0.15))
			var uu := 0.0
			for i in poly.size():
				if st == tower_walls:
					uu = _wall(st, poly[i], poly[(i + 1) % poly.size()], base, top, uu, 6.0, 3.0)
				elif st == block_walls:
					uu = _wall(st, poly[i], poly[(i + 1) % poly.size()], base, top, uu, 4.0, 3.0)
				else:
					uu = _wall(st, poly[i], poly[(i + 1) % poly.size()], base, top, uu + 0.25, 3.5, 2.6)
			var tris := Geometry2D.triangulate_polygon(poly)
			roofs.set_color(roof_col.lerp(Color(0.5, 0.5, 0.5), 0.4))
			roofs.set_normal(Vector3.UP)
			for t in range(0, tris.size(), 3):
				for j in [0, 2, 1]:
					var q := poly[tris[t + j]]
					roofs.set_uv(Vector2.ZERO)
					roofs.add_vertex(Vector3(q.x, top, q.y))

	var meshes := []
	for item in [[house_walls, _house_texture()], [block_walls, _block_texture()], [tower_walls, _tower_texture()], [roofs, null]]:
		var mat := StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true
		mat.vertex_color_is_srgb = true
		mat.roughness = 0.85 if item[0] != tower_walls else 0.35
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED  # paredes visibles por los dos lados
		if item[1] != null:
			mat.albedo_texture = item[1]
		var mesh: ArrayMesh = (item[0] as SurfaceTool).commit()
		if mesh.get_surface_count() == 0:
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = mat
		add_child(mi)
		meshes.append(mesh)
	# Choques con los edificios
	var body := StaticBody3D.new()
	add_child(body)
	for m: ArrayMesh in meshes:
		var cs := CollisionShape3D.new()
		cs.shape = m.create_trimesh_shape()
		body.add_child(cs)


## Árboles donde el mapa de cobertura marca bosque, agrupados por zonas para no dibujar los lejanos.
func _build_trees() -> void:
	var cls := FileAccess.get_file_as_bytes(DIR + scene_id + "/suelo.dat")
	var n := int(sqrt(float(cls.size())))
	var cell := _near_size / (n - 1)
	var half := _near_size / 2.0
	var chunks := int(ceilf(_near_size / CHUNK))

	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.15
	trunk.bottom_radius = 0.25
	trunk.height = 1.0
	trunk.radial_segments = 5
	trunk.rings = 1
	var crown := SphereMesh.new()
	crown.radius = 1.0
	crown.height = 2.0
	crown.radial_segments = 8
	crown.rings = 4
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 1.0
	cone.height = 1.0
	cone.radial_segments = 7
	cone.rings = 1
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 0.9

	var groups := {}  # Vector2i -> [trunk_t, crown_t, crown_c, cone_t, cone_c]
	var shapes := {}
	var home2 := Vector2(home_local.x, home_local.z)
	var shape := CylinderShape3D.new()
	shape.radius = 1.4
	shape.height = 1.0
	for gz in n:
		for gx in n:
			if cls[gz * n + gx] != 10:
				continue
			if _rng.randf() > TREE_CHANCE:
				continue
			var x := -half + gx * cell + _rng.randf_range(-cell, cell) * 0.5
			var z := -half + gz * cell + _rng.randf_range(-cell, cell) * 0.5
			if Vector2(x, z).distance_to(home2) < 15.0:
				continue
			var y := _local_height(x, z)
			if y < 0.5:
				continue
			var key := Vector2i(clampi(int((x + half) / CHUNK), 0, chunks - 1), clampi(int((z + half) / CHUNK), 0, chunks - 1))
			if not groups.has(key):
				groups[key] = [[], [], [], [], []]
				shapes[key] = []
			var g: Array = groups[key]
			var h := _rng.randf_range(8.0, 17.0)  # bosque nativo y eucaliptos: árboles altos
			var w := h * _rng.randf_range(0.22, 0.32)
			var rot := Basis(Vector3.UP, _rng.randf() * TAU)
			var pos := Vector3(x, y, z)
			g[0].append(Transform3D(rot.scaled(Vector3(1, h * 0.45, 1)), pos + Vector3(0, h * 0.22, 0)))
			if _rng.randf() < 0.3:
				g[3].append(Transform3D(rot.scaled(Vector3(w, h * 0.8, w)), pos + Vector3(0, h * 0.55, 0)))
				g[4].append(Color(0.1, 0.22 + _rng.randf() * 0.06, 0.12))
			else:
				# Copa en dos partes irregulares, como un árbol nativo
				var gc := Color(0.13 + _rng.randf() * 0.08, 0.27 + _rng.randf() * 0.1, 0.11)
				g[1].append(Transform3D(rot.scaled(Vector3(w * 1.15, h * 0.3, w)), pos + Vector3(0, h * 0.62, 0)))
				g[2].append(gc)
				var off := rot * Vector3(w * 0.45, 0, w * 0.2)
				g[1].append(Transform3D(rot.scaled(Vector3(w * 0.8, h * 0.24, w * 0.8)), pos + off + Vector3(0, h * 0.8, 0)))
				g[2].append(gc.lightened(0.08))
			shapes[key].append(Transform3D(Basis().scaled(Vector3(w / 1.4 * 0.8, h, w / 1.4 * 0.8)), pos + Vector3(0, h * 0.5, 0)))

	for key: Vector2i in groups:
		var g: Array = groups[key]
		var center := Vector3(-half + (key.x + 0.5) * CHUNK, 0.0, -half + (key.y + 0.5) * CHUNK)
		_tree_multimesh(trunk, mat, g[0], [], center)
		_tree_multimesh(crown, mat, g[1], g[2], center)
		_tree_multimesh(cone, mat, g[3], g[4], center)
		var body := StaticBody3D.new()
		add_child(body)
		for t: Transform3D in shapes[key]:
			var cs := CollisionShape3D.new()
			var s := CylinderShape3D.new()
			s.radius = t.basis.get_scale().x * 1.4
			s.height = t.basis.get_scale().y
			cs.shape = s
			cs.position = t.origin
			body.add_child(cs)


func _tree_multimesh(mesh: Mesh, mat: Material, transforms: Array, colors: Array, center: Vector3) -> void:
	if transforms.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in transforms.size():
		var t: Transform3D = transforms[i]
		t.origin -= center
		mm.set_instance_transform(i, t)
		mm.set_instance_color(i, colors[i] if i < colors.size() else Color(0.35, 0.25, 0.17))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.position = center
	# Los árboles lejanos ya se ven en la foto satelital: no hace falta dibujarlos
	mmi.visibility_range_end = 900.0
	mmi.visibility_range_end_margin = 100.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	add_child(mmi)


## Plataforma de despegue con una H, igual a la del Parque.
func _build_pad() -> void:
	var pad := MeshInstance3D.new()
	var pad_mesh := CylinderMesh.new()
	pad_mesh.top_radius = 0.6
	pad_mesh.bottom_radius = 0.6
	pad_mesh.height = 0.05
	pad.mesh = pad_mesh
	var pad_mat := StandardMaterial3D.new()
	pad_mat.albedo_color = Color(0.85, 0.5, 0.1)
	pad.material_override = pad_mat
	pad.position = home_local + Vector3(0, 0.0, 0)
	add_child(pad)
	var h_mat := StandardMaterial3D.new()
	h_mat.albedo_color = Color.WHITE
	for part: Array in [[Vector3(-0.18, 0, 0), Vector3(0.06, 0.01, 0.5)], [Vector3(0.18, 0, 0), Vector3(0.06, 0.01, 0.5)], [Vector3(0, 0, 0), Vector3(0.36, 0.01, 0.06)]]:
		var bar := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = part[1]
		bar.mesh = bm
		bar.material_override = h_mat
		bar.position = home_local + Vector3(0, 0.03, 0) + (part[0] as Vector3)
		add_child(bar)

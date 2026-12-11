extends Node3D
## Escenario: cielo con nubes, luz, terreno con colinas y montañas, pasto, camino, laguna, árboles,
## arbustos, rocas, casas y postes. Todo se genera con código (sin archivos de modelos) y con una
## semilla fija. Las pistas de las pruebas de vuelo las arma training.gd en las zonas reservadas.

const SIZE := 1000.0  # metros de lado
const CELLS := 160  # resolución del terreno
const FLAT_RADIUS := 70.0  # zona plana alrededor del despegue
const HILL_RADIUS := 220.0  # a partir de aquí, colinas completas
const POND := Vector3(38, 0, -46)
const POND_RADIUS := 11.0
const ROAD_X := -22.0

# Pistas de las pruebas de vuelo (training.gd). Aquí no se ponen árboles ni casas.
const RINGS_CENTER := Vector3(0, 0, -85)
const RINGS_RADIUS := 32.0
const SLALOM_X := -52.0
const SLALOM_Z0 := 5.0
const SLALOM_STEP := 12.0
const SLALOM_POLES := 6
const PADS: Array[Vector3] = [Vector3(24, 0, 14), Vector3(52, 0, -12), Vector3(58, 0, 34)]
const PLATFORM_HEIGHT := 6.0  # la última plataforma está sobre una torre
const TOWER := Vector3(-30, 0, 60)
const RESERVED: Array[Vector3] = [  # x, z, radio
	Vector3(0, -85, 42), Vector3(-52, -25, 38), Vector3(24, 14, 7), Vector3(52, -12, 7),
	Vector3(58, 34, 9), Vector3(-30, 60, 32)]

var _noise := FastNoiseLite.new()
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_noise.seed = 1337
	_noise.frequency = 0.004
	_noise.fractal_octaves = 4
	_rng.seed = 4242
	build_environment(self)
	_build_terrain()
	_build_mountains()
	_build_road_and_pond()
	_build_pad()
	_build_trees()
	_build_houses()
	_build_bushes_and_rocks()
	_build_poles()


## Altura del terreno en un punto (m). Plano cerca del despegue, colinas lejos.
func height_at(x: float, z: float) -> float:
	var d := Vector2(x, z).length()
	var hills := smoothstep(FLAT_RADIUS, HILL_RADIUS, d)
	var n := _noise.get_noise_2d(x, z)  # -1..1
	var pd := Vector2(x - POND.x, z - POND.z).length()
	var gentle := _noise.get_noise_2d(x * 3.0 + 500.0, z * 3.0) * 0.6 * smoothstep(25.0, 60.0, d)
	gentle *= smoothstep(POND_RADIUS + 2.0, POND_RADIUS + 12.0, pd)  # sin lomas junto a la laguna
	gentle *= smoothstep(4.0, 9.0, absf(x - ROAD_X))  # camino plano
	var h := gentle + hills * (n * 0.5 + 0.5) * 55.0
	# La laguna es una pequeña hondonada
	h -= (1.0 - smoothstep(POND_RADIUS - 2.0, POND_RADIUS + 6.0, pd)) * 0.8
	return h


## Cielo, niebla y sol. También lo usan los escenarios reales (con menos niebla para ver los volcanes).
static func build_environment(parent: Node, fog_density := 0.0011) -> void:
	var env := Environment.new()
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = _sky_shader()
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.9
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.05
	env.glow_enabled = true
	env.glow_intensity = 0.25
	env.glow_bloom = 0.05
	env.fog_enabled = true
	env.fog_light_color = Color(0.7, 0.78, 0.88)
	env.fog_density = fog_density
	env.fog_aerial_perspective = 0.6
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.08
	env.adjustment_contrast = 1.04
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	parent.add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, 38, 0)
	sun.light_energy = 1.25
	sun.light_color = Color(1.0, 0.96, 0.9)
	sun.shadow_enabled = true
	sun.shadow_blur = 1.5
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 90.0
	parent.add_child(sun)


## Cielo propio: degradado, sol con halo y nubes (ruido proyectado sobre una bóveda).
## No usa TIME, así la luz ambiente se calcula una sola vez y no cuesta en el teléfono.
static func _sky_shader() -> Shader:
	var sh := Shader.new()
	sh.code = """
shader_type sky;

uniform vec3 top_color = vec3(0.16, 0.36, 0.74);
uniform vec3 horizon_color = vec3(0.66, 0.77, 0.9);
uniform vec3 ground_color = vec3(0.3, 0.34, 0.3);
uniform float cloud_cover = 0.52;

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash(i);
	float b = hash(i + vec2(1.0, 0.0));
	float c = hash(i + vec2(0.0, 1.0));
	float d = hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 5; i++) {
		v += amp * vnoise(p);
		p = p * 2.03 + vec2(17.1, 9.2);
		amp *= 0.5;
	}
	return v;
}

void sky() {
	vec3 dir = EYEDIR;
	float h = dir.y;
	vec3 col;
	if (h >= 0.0) {
		col = mix(horizon_color, top_color, pow(clamp(h, 0.0, 1.0), 0.55));
	} else {
		col = mix(horizon_color, ground_color, clamp(-h * 5.0, 0.0, 1.0));
	}
	float sun_amount = 0.0;
	if (LIGHT0_ENABLED) {
		float sd = max(dot(dir, LIGHT0_DIRECTION), 0.0);
		sun_amount = sd;
		col += LIGHT0_COLOR * (pow(sd, 1200.0) * 12.0 + pow(sd, 12.0) * 0.25) * step(0.0, h);
	}
	if (h > 0.0) {
		vec2 uv = dir.xz / (h + 0.1) * 1.4;
		float n = fbm(uv + vec2(3.7, 1.3));
		float c = smoothstep(cloud_cover, cloud_cover + 0.28, n);
		c *= smoothstep(0.0, 0.12, h);
		float shade = smoothstep(cloud_cover, cloud_cover + 0.45, fbm(uv * 1.3 + vec2(0.4, 0.2)));
		vec3 cloud = mix(vec3(0.97, 0.97, 0.98), vec3(0.68, 0.72, 0.8), shade * 0.8);
		cloud += vec3(1.0, 0.92, 0.75) * pow(sun_amount, 6.0) * 0.35;
		col = mix(col, cloud, c * 0.92);
	}
	COLOR = pow(col, vec3(2.2));  // los colores de arriba están en sRGB
}
"""
	return sh


func _noise_texture(colors: Array[Color], freq: float, seed_value: int, size := 1024) -> NoiseTexture2D:
	var n := FastNoiseLite.new()
	n.seed = seed_value
	n.frequency = freq
	n.fractal_octaves = 5
	var grad := Gradient.new()
	var offsets := PackedFloat32Array()
	for i in colors.size():
		offsets.append(float(i) / float(colors.size() - 1))
	grad.offsets = offsets
	grad.colors = PackedColorArray(colors)
	var tex := NoiseTexture2D.new()
	tex.width = size
	tex.height = size
	tex.seamless = true
	tex.noise = n
	tex.color_ramp = grad
	tex.generate_mipmaps = true
	return tex


func _normal_texture(freq: float, seed_value: int) -> NoiseTexture2D:
	var n := FastNoiseLite.new()
	n.seed = seed_value
	n.frequency = freq
	n.fractal_octaves = 4
	var tex := NoiseTexture2D.new()
	tex.width = 512
	tex.height = 512
	tex.seamless = true
	tex.as_normal_map = true
	tex.bump_strength = 6.0
	tex.noise = n
	return tex


## Color del suelo según el lugar: pasto con manchas, pasto seco en lo alto y roca en las laderas.
func _ground_color(x: float, z: float, h: float, up: float) -> Color:
	var patch := _noise.get_noise_2d(x * 2.5 + 900.0, z * 2.5) * 0.5 + 0.5
	var grass := Color(0.24, 0.4, 0.14).lerp(Color(0.33, 0.48, 0.19), patch)
	var dry := _noise.get_noise_2d(x * 1.3 - 300.0, z * 1.3 + 70.0)
	grass = grass.lerp(Color(0.5, 0.5, 0.27), smoothstep(0.15, 0.55, dry) * 0.7)
	grass = grass.lerp(Color(0.42, 0.44, 0.25), smoothstep(22.0, 45.0, h))
	var rock := Color(0.44, 0.42, 0.39).lerp(Color(0.36, 0.34, 0.31), patch)
	var col := grass.lerp(rock, smoothstep(0.9, 0.78, up))
	# Tierra pisada alrededor del despegue
	col = col.lerp(Color(0.42, 0.4, 0.3), (1.0 - smoothstep(2.5, 6.0, Vector2(x, z).length())) * 0.6)
	return col


func _build_terrain() -> void:
	var n := CELLS + 1
	var step := SIZE / CELLS
	var half := SIZE / 2.0
	var heights := PackedFloat32Array()
	heights.resize(n * n)
	for zi in n:
		for xi in n:
			heights[zi * n + xi] = height_at(-half + xi * step, -half + zi * step)

	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	verts.resize(n * n)
	normals.resize(n * n)
	colors.resize(n * n)
	uvs.resize(n * n)
	for zi in n:
		for xi in n:
			var i := zi * n + xi
			var x := -half + xi * step
			var z := -half + zi * step
			var h := heights[i]
			var hl := heights[zi * n + maxi(xi - 1, 0)]
			var hr := heights[zi * n + mini(xi + 1, CELLS)]
			var hd := heights[maxi(zi - 1, 0) * n + xi]
			var hu := heights[mini(zi + 1, CELLS) * n + xi]
			var nrm := Vector3(hl - hr, 2.0 * step, hd - hu).normalized()
			verts[i] = Vector3(x, h, z)
			normals[i] = nrm
			colors[i] = _ground_color(x, z, h, nrm.y)
			uvs[i] = Vector2(x, z) / 9.0

	var indices := PackedInt32Array()
	for zi in CELLS:
		for xi in CELLS:
			var a := zi * n + xi
			var b := a + 1
			var d := a + n
			var c := d + 1
			indices.append_array([a, b, c, a, c, d])

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	# Textura de detalle en grises: da grano al pasto sin cambiar su color
	mat.albedo_texture = _noise_texture(
		[Color(0.72, 0.72, 0.72), Color(0.9, 0.9, 0.9), Color(1, 1, 1), Color(0.82, 0.82, 0.82)], 0.03, 7, 512)
	mat.normal_enabled = true
	mat.normal_texture = _normal_texture(0.06, 9)
	mat.normal_scale = 0.5
	mat.roughness = 0.95
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC

	var body := StaticBody3D.new()
	add_child(body)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	body.add_child(mi)
	var cs := CollisionShape3D.new()
	cs.shape = mesh.create_trimesh_shape()
	body.add_child(cs)


## Cordillera alrededor del mapa: tapa el borde del terreno y da profundidad con la neblina.
func _build_mountains() -> void:
	const SEG := 96
	const RINGS := 7
	const R0 := 470.0
	const R1 := 980.0
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	var m := FastNoiseLite.new()
	m.seed = 99
	m.frequency = 0.9
	m.fractal_octaves = 3
	for ri in RINGS:
		var t := float(ri) / float(RINGS - 1)
		var r := lerpf(R0, R1, t)
		for si in SEG + 1:
			var ang := TAU * float(si % SEG) / float(SEG)
			var dir := Vector2(cos(ang), sin(ang))
			var peak := 70.0 + 150.0 * (m.get_noise_2d(dir.x * 1.5, dir.y * 1.5) * 0.5 + 0.5)
			var rough := m.get_noise_2d(dir.x * 6.0 + t * 3.0, dir.y * 6.0) * 0.25
			var prof := sin(clampf(t * 1.25, 0.0, 1.0) * PI * 0.5)  # sube rápido y luego se mantiene
			var y := -6.0 + peak * prof * (1.0 + rough)
			verts.append(Vector3(dir.x * r, y, dir.y * r))
			var col := Color(0.2, 0.3, 0.16).lerp(Color(0.38, 0.38, 0.36), smoothstep(60.0, 140.0, y))
			col = col.lerp(Color(0.93, 0.94, 0.97), smoothstep(175.0, 205.0, y))
			colors.append(col)
	var indices := PackedInt32Array()
	for ri in RINGS - 1:
		for si in SEG:
			var a := ri * (SEG + 1) + si
			var b := a + 1
			var d := a + SEG + 1
			var c := d + 1
			indices.append_array([a, d, c, a, c, b])
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in indices:
		st.set_color(colors[i])
		st.add_vertex(verts[i])
	st.index()
	st.generate_normals()
	var mesh := st.commit()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 1.0
	var body := StaticBody3D.new()
	add_child(body)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(mi)
	var cs := CollisionShape3D.new()
	cs.shape = mesh.create_trimesh_shape()
	body.add_child(cs)


func _build_road_and_pond() -> void:
	# Camino de tierra recto que cruza la zona plana
	var road := MeshInstance3D.new()
	var rm := PlaneMesh.new()
	rm.size = Vector2(6, 2 * FLAT_RADIUS - 10)
	road.mesh = rm
	var road_mat := StandardMaterial3D.new()
	road_mat.albedo_texture = _noise_texture([Color(0.45, 0.38, 0.28), Color(0.55, 0.47, 0.35), Color(0.5, 0.43, 0.32)], 0.05, 21, 256)
	road_mat.uv1_scale = Vector3(1, 25, 1)
	road_mat.roughness = 1.0
	road.material_override = road_mat
	road.position = Vector3(ROAD_X, 0.03, 0)
	add_child(road)

	# Laguna
	var pond := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = POND_RADIUS + 1.5
	pm.bottom_radius = POND_RADIUS + 1.5
	pm.height = 0.02
	pm.radial_segments = 48
	pond.mesh = pm
	var water := StandardMaterial3D.new()
	water.albedo_color = Color(0.12, 0.28, 0.36, 0.85)
	water.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	water.metallic = 0.2
	water.roughness = 0.05
	water.normal_enabled = true
	water.normal_texture = _normal_texture(0.08, 33)
	water.normal_scale = 0.25
	water.uv1_scale = Vector3(4, 4, 1)
	pond.material_override = water
	pond.position = POND + Vector3(0, -0.35, 0)
	add_child(pond)


func _build_pad() -> void:
	var pad := MeshInstance3D.new()
	var pad_mesh := CylinderMesh.new()
	pad_mesh.top_radius = 0.6
	pad_mesh.bottom_radius = 0.6
	pad_mesh.height = 0.01
	pad.mesh = pad_mesh
	var pad_mat := StandardMaterial3D.new()
	pad_mat.albedo_color = Color(0.9, 0.5, 0.1)
	pad.material_override = pad_mat
	pad.position = Vector3(0, 0.005, 0)
	add_child(pad)
	var h_mat := StandardMaterial3D.new()
	h_mat.albedo_color = Color.WHITE
	for part: Array in [[Vector3(-0.18, 0, 0), Vector3(0.06, 0.004, 0.5)], [Vector3(0.18, 0, 0), Vector3(0.06, 0.004, 0.5)], [Vector3(0, 0, 0), Vector3(0.36, 0.004, 0.06)]]:
		var bar := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = part[1]
		bar.mesh = bm
		bar.material_override = h_mat
		bar.position = Vector3(0, 0.012, 0) + (part[0] as Vector3)
		add_child(bar)


func _free_spot(pos: Vector3, min_dist: float) -> bool:
	if pos.length() < min_dist:
		return false
	if absf(pos.x - ROAD_X) < 6.0 and absf(pos.z) < FLAT_RADIUS + 20.0:
		return false
	if Vector2(pos.x - POND.x, pos.z - POND.z).length() < POND_RADIUS + 4.0:
		return false
	for r in RESERVED:
		if Vector2(pos.x - r.x, pos.z - r.y).length() < r.z:
			return false
	return true


func _multimesh(mesh: Mesh, mat: Material, transforms: Array[Transform3D], colors: Array[Color]) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in transforms.size():
		mm.set_instance_transform(i, transforms[i])
		mm.set_instance_color(i, colors[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	add_child(mmi)


func _build_trees() -> void:
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.12
	trunk.bottom_radius = 0.2
	trunk.height = 2.4
	trunk.radial_segments = 8
	var pine := CylinderMesh.new()  # copa de pino (cono)
	pine.top_radius = 0.0
	pine.bottom_radius = 1.0
	pine.height = 1.0
	pine.radial_segments = 10
	var leafy := SphereMesh.new()  # copa de árbol frondoso
	leafy.radius = 1.0
	leafy.height = 1.6
	leafy.radial_segments = 12
	leafy.rings = 6

	var tint_mat := StandardMaterial3D.new()
	tint_mat.vertex_color_use_as_albedo = true
	tint_mat.roughness = 0.9
	var leaf_mat := tint_mat.duplicate() as StandardMaterial3D
	leaf_mat.albedo_texture = _noise_texture([Color(0.75, 0.75, 0.75), Color(1, 1, 1), Color(0.85, 0.85, 0.85)], 0.08, 51, 256)
	leaf_mat.uv1_scale = Vector3(3, 3, 1)

	var trunk_t: Array[Transform3D] = []
	var trunk_c: Array[Color] = []
	var pine_t: Array[Transform3D] = []
	var pine_c: Array[Color] = []
	var leafy_t: Array[Transform3D] = []
	var leafy_c: Array[Color] = []
	var shape := CylinderShape3D.new()
	shape.radius = 0.9
	shape.height = 8.0

	var placed := 0
	var tries := 0
	while placed < 420 and tries < 5000:
		tries += 1
		var pos := Vector3(_rng.randf_range(-330, 330), 0, _rng.randf_range(-330, 330))
		if not _free_spot(pos, 20.0):
			continue
		# Bosquecillos: más árboles donde el ruido es alto
		if _noise.get_noise_2d(pos.x * 4.0, pos.z * 4.0) < -0.15:
			continue
		pos.y = height_at(pos.x, pos.z) - 0.1
		var s := _rng.randf_range(0.8, 1.5)
		var rot := Basis(Vector3.UP, _rng.randf() * TAU)
		trunk_t.append(Transform3D(rot.scaled(Vector3(s, s, s)), pos + Vector3(0, 1.2 * s, 0)))
		trunk_c.append(Color(0.38, 0.27, 0.18))
		if _rng.randf() < 0.55:
			var g := Color(0.1, 0.28 + _rng.randf() * 0.08, 0.14)
			for k in 3:
				var w := (1.9 - k * 0.5) * s
				var h := (2.6 - k * 0.4) * s
				pine_t.append(Transform3D(rot.scaled(Vector3(w, h, w)), pos + Vector3(0, (2.4 + k * 1.5) * s, 0)))
				pine_c.append(g)
		else:
			var g2 := Color(0.2 + _rng.randf() * 0.1, 0.38 + _rng.randf() * 0.12, 0.14)
			leafy_t.append(Transform3D(rot.scaled(Vector3(2.2 * s, 2.0 * s, 2.2 * s)), pos + Vector3(0, 3.6 * s, 0)))
			leafy_c.append(g2)
			leafy_t.append(Transform3D(rot.scaled(Vector3(1.5 * s, 1.5 * s, 1.5 * s)), pos + Vector3(0.9 * s, 4.6 * s, 0.3 * s)))
			leafy_c.append(g2.darkened(0.08))
		var body := StaticBody3D.new()
		body.position = pos + Vector3(0, 4.0 * s, 0)
		body.scale = Vector3(s, s, s)
		var cs := CollisionShape3D.new()
		cs.shape = shape
		body.add_child(cs)
		add_child(body)
		placed += 1

	_multimesh(trunk, tint_mat, trunk_t, trunk_c)
	_multimesh(pine, leaf_mat, pine_t, pine_c)
	_multimesh(leafy, leaf_mat, leafy_t, leafy_c)


func _wall_texture(base: Color) -> ImageTexture:
	# Fachada con ventanas: 64x64 px = 4 m x 4 m
	var img := Image.create_empty(64, 64, true, Image.FORMAT_RGB8)
	img.fill(base)
	var glass := Color(0.25, 0.32, 0.4)
	for wx in 2:
		for wy in 2:
			img.fill_rect(Rect2i(8 + wx * 32, 10 + wy * 32, 16, 14), glass)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _build_houses() -> void:
	var walls: Array[Color] = [Color(0.86, 0.82, 0.74), Color(0.78, 0.66, 0.55), Color(0.72, 0.74, 0.78), Color(0.9, 0.88, 0.84)]
	var roofs: Array[Color] = [Color(0.55, 0.2, 0.15), Color(0.3, 0.3, 0.33), Color(0.45, 0.28, 0.2)]
	var placed := 0
	var tries := 0
	while placed < 22 and tries < 2000:
		tries += 1
		var pos := Vector3(_rng.randf_range(-190, 190), 0, _rng.randf_range(-190, 190))
		if not _free_spot(pos, 32.0):
			continue
		var size := Vector3(_rng.randf_range(7, 14), _rng.randf_range(3.5, 9.0), _rng.randf_range(7, 12))
		if _rng.randf() < 0.2:
			size.y = _rng.randf_range(14, 22)  # algunos edificios altos
		var ground := height_at(pos.x, pos.z)
		var house := StaticBody3D.new()
		house.position = Vector3(pos.x, ground - 0.5 + size.y / 2.0, pos.z)
		house.rotation.y = _rng.randf() * TAU
		add_child(house)

		var body_mesh := BoxMesh.new()
		body_mesh.size = size + Vector3(0, 1.0, 0)
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = _wall_texture(walls[placed % walls.size()])
		mat.uv1_triplanar = true
		mat.uv1_scale = Vector3(0.25, 0.25, 0.25)
		mat.roughness = 0.85
		var mi := MeshInstance3D.new()
		mi.mesh = body_mesh
		mi.material_override = mat
		house.add_child(mi)

		# Techo a dos aguas
		var roof := PrismMesh.new()
		roof.size = Vector3(size.x + 0.8, 2.2, size.z + 0.8)
		var roof_mat := StandardMaterial3D.new()
		roof_mat.albedo_color = roofs[placed % roofs.size()]
		roof_mat.roughness = 0.8
		var rmi := MeshInstance3D.new()
		rmi.mesh = roof
		rmi.material_override = roof_mat
		rmi.position = Vector3(0, size.y / 2.0 + 0.5 + 1.1, 0)
		house.add_child(rmi)

		var shape := BoxShape3D.new()
		shape.size = Vector3(size.x, size.y + 3.2, size.z)
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.position = Vector3(0, 1.1, 0)
		house.add_child(cs)
		placed += 1


## Arbustos y rocas sueltas (sin colisión: son bajos y casi no cuestan al dibujar).
func _build_bushes_and_rocks() -> void:
	var bush := SphereMesh.new()
	bush.radius = 1.0
	bush.height = 1.4
	bush.radial_segments = 8
	bush.rings = 4
	var rock := SphereMesh.new()
	rock.radius = 1.0
	rock.height = 1.2
	rock.radial_segments = 6
	rock.rings = 3
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 0.95
	var bush_t: Array[Transform3D] = []
	var bush_c: Array[Color] = []
	var rock_t: Array[Transform3D] = []
	var rock_c: Array[Color] = []
	var tries := 0
	while (bush_t.size() < 320 or rock_t.size() < 140) and tries < 6000:
		tries += 1
		var pos := Vector3(_rng.randf_range(-300, 300), 0, _rng.randf_range(-300, 300))
		if not _free_spot(pos, 9.0):
			continue
		pos.y = height_at(pos.x, pos.z)
		var rot := Basis(Vector3.UP, _rng.randf() * TAU)
		if bush_t.size() < 320 and _rng.randf() < 0.7:
			var s := _rng.randf_range(0.5, 1.2)
			bush_t.append(Transform3D(rot.scaled(Vector3(s * 1.3, s, s * 1.1)), pos + Vector3(0, 0.25 * s, 0)))
			bush_c.append(Color(0.17 + _rng.randf() * 0.08, 0.3 + _rng.randf() * 0.1, 0.12))
		elif rock_t.size() < 140:
			var s2 := _rng.randf_range(0.25, 1.1)
			rot = rot * Basis(Vector3.RIGHT, _rng.randf_range(-0.4, 0.4))
			rock_t.append(Transform3D(rot.scaled(Vector3(s2 * 1.4, s2 * 0.8, s2)), pos + Vector3(0, 0.1 * s2, 0)))
			var g := 0.38 + _rng.randf() * 0.15
			rock_c.append(Color(g, g * 0.97, g * 0.92))
	_multimesh(bush, mat, bush_t, bush_c)
	_multimesh(rock, mat, rock_t, rock_c)


func _build_poles() -> void:
	# Postes para practicar recorridos (ocho, cuadrado) cerca del despegue
	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.1
	pole_mesh.bottom_radius = 0.1
	pole_mesh.height = 4.0
	var pole_shape := CylinderShape3D.new()
	pole_shape.radius = 0.1
	pole_shape.height = 4.0
	var red := StandardMaterial3D.new()
	red.albedo_color = Color(0.95, 0.3, 0.2)
	var white := StandardMaterial3D.new()
	white.albedo_color = Color(0.95, 0.95, 0.95)
	var stripe := CylinderMesh.new()
	stripe.top_radius = 0.105
	stripe.bottom_radius = 0.105
	stripe.height = 0.4
	for p: Vector3 in [Vector3(-6, 0, -10), Vector3(6, 0, -10), Vector3(6, 0, -22), Vector3(-6, 0, -22)]:
		var pole := StaticBody3D.new()
		pole.position = p + Vector3(0, 2.0, 0)
		add_child(pole)
		var mi := MeshInstance3D.new()
		mi.mesh = pole_mesh
		mi.material_override = red
		pole.add_child(mi)
		for k in 3:
			var s := MeshInstance3D.new()
			s.mesh = stripe
			s.material_override = white
			s.position = Vector3(0, -1.2 + k * 1.2, 0)
			pole.add_child(s)
		var cs := CollisionShape3D.new()
		cs.shape = pole_shape
		pole.add_child(cs)

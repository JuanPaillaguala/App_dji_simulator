extends Node3D
## Escenario: cielo, luz, terreno con colinas, pasto, camino, laguna, árboles, casas y postes.
## Todo se genera con código (sin archivos de modelos) y con una semilla fija.

const SIZE := 1000.0  # metros de lado
const CELLS := 160  # resolución del terreno
const FLAT_RADIUS := 70.0  # zona plana alrededor del despegue
const HILL_RADIUS := 220.0  # a partir de aquí, colinas completas
const POND := Vector3(38, 0, -46)
const POND_RADIUS := 11.0
const ROAD_X := -22.0

var _noise := FastNoiseLite.new()
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_noise.seed = 1337
	_noise.frequency = 0.004
	_noise.fractal_octaves = 4
	_rng.seed = 4242
	_build_environment()
	_build_terrain()
	_build_road_and_pond()
	_build_pad()
	_build_trees()
	_build_houses()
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


func _build_environment() -> void:
	var env := Environment.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.22, 0.42, 0.78)
	sky_mat.sky_horizon_color = Color(0.68, 0.78, 0.9)
	sky_mat.sky_curve = 0.12
	sky_mat.ground_horizon_color = Color(0.68, 0.78, 0.9)
	sky_mat.ground_bottom_color = Color(0.25, 0.3, 0.25)
	sky_mat.sun_angle_max = 20.0
	var sky := Sky.new()
	sky.sky_material = sky_mat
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
	env.fog_density = 0.0011
	env.fog_aerial_perspective = 0.6
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.08
	env.adjustment_contrast = 1.04
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, 38, 0)
	sun.light_energy = 1.25
	sun.light_color = Color(1.0, 0.96, 0.9)
	sun.shadow_enabled = true
	sun.shadow_blur = 1.5
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 90.0
	add_child(sun)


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


func _build_terrain() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var step := SIZE / CELLS
	var half := SIZE / 2.0
	for zi in CELLS:
		for xi in CELLS:
			var x0 := -half + xi * step
			var z0 := -half + zi * step
			var x1 := x0 + step
			var z1 := z0 + step
			var a := Vector3(x0, height_at(x0, z0), z0)
			var b := Vector3(x1, height_at(x1, z0), z0)
			var c := Vector3(x1, height_at(x1, z1), z1)
			var d := Vector3(x0, height_at(x0, z1), z1)
			for v: Vector3 in [a, b, c, a, c, d]:
				st.set_uv(Vector2(v.x, v.z) / 48.0)
				st.add_vertex(v)
	st.index()
	st.generate_normals()
	var mesh := st.commit()

	var mat := StandardMaterial3D.new()
	mat.albedo_texture = _noise_texture(
		[Color(0.22, 0.36, 0.14), Color(0.3, 0.46, 0.18), Color(0.38, 0.52, 0.22), Color(0.5, 0.55, 0.3)], 0.012, 7)
	mat.normal_enabled = true
	mat.normal_texture = _normal_texture(0.06, 9)
	mat.normal_scale = 0.6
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

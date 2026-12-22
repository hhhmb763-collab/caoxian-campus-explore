extends Node3D
## M2 骨架：生成校园 + 环境光照 + 俯瞰相机。
## M3 将替换为玩家控制（步行/飞行/触屏摇杆），M4 加 NPC 与细节。

var _camera: Camera3D
var _orbit_angle := 0.0

func _ready() -> void:
	_setup_environment()
	Campus.build(self)
	_setup_camera()
	_setup_hud()
	print("[M2] campus built: buildings=", Campus.buildings().size(),
		" areas=", Campus.areas().size(),
		" nodes=", get_tree().get_node_count())
	if "--screenshot" in OS.get_cmdline_user_args():
		await get_tree().create_timer(1.5).timeout
		var img := get_viewport().get_texture().get_image()
		img.save_png("/tmp/campus_m2.png")
		print("[M2] screenshot saved")
		get_tree().quit()

func _setup_environment() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	var sky := Sky.new()
	var mat := ProceduralSkyMaterial.new()
	mat.sky_top_color = Color(0.25, 0.5, 0.9)
	mat.sky_horizon_color = Color(0.75, 0.85, 0.95)
	mat.ground_bottom_color = Color(0.35, 0.42, 0.35)
	mat.ground_horizon_color = Color(0.75, 0.85, 0.95)
	sky.sky_material = mat
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.4
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_light_color = Color(0.78, 0.86, 0.94)
	env.fog_density = 0.00012
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52, -35, 0)
	sun.light_energy = 1.0
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 700.0
	add_child(sun)

func _setup_camera() -> void:
	_camera = Camera3D.new()
	_camera.fov = 60.0
	_camera.far = 1200.0
	add_child(_camera)
	_update_camera(0.0)

func _process(delta: float) -> void:
	_orbit_angle += delta * 0.03
	_update_camera(_orbit_angle)

func _update_camera(angle: float) -> void:
	# M2 俯瞰：绕校园中心缓慢环绕，验证整体布局与真实比例
	var radius := 330.0
	var pos := Vector3(sin(angle) * radius, 190.0, cos(angle) * radius)
	_camera.position = pos
	_camera.look_at(Vector3(0, 0, 0), Vector3.UP)

func _setup_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var label := Label.new()
	label.text = "曹县高级技工学校 · 校园探索 M2 骨架（数据驱动生成，430×330m 真实比例）"
	label.add_theme_font_override("font", WB.system_font())
	label.add_theme_font_size_override("font_size", 22)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
	label.add_theme_constant_override("shadow_offset_x", 2)
	label.add_theme_constant_override("shadow_offset_y", 2)
	label.position = Vector2(18, 14)
	layer.add_child(label)

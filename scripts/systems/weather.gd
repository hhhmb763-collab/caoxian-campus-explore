class_name WeatherSystem
extends Node3D
## 天气系统：大晴天/多云/雨天/下雪/打雷。切换平滑过渡（光照/雾/天空/粒子渐变约3秒）。
## 接口：setup(sun, env, sky_material) 后 set_weather("sunny"/"cloudy"/"rain"/"snow"/"storm")；
## set_target(player) 让雨雪粒子跟随玩家；set_quality(0/1/2) 缩放粒子数量。
## v0.2.0：set_quality_env(QualityEnv) 后每帧把插值后的日照/雾密度/雨雪量/
## 夜色同步给高画质环境（雾大气透视/曝光/饱和/Glow/探针，标准版无-op），
## 雨天湿感起步（覆盖层降粗糙度+探针反射增强；地面材质本体归 wb.gd 不在此改）。
## 默认大晴天，持久化在 GameSettings.weather。设置页与游戏内快捷按钮在 M3 集成。

signal weather_changed(name: String)

const NAMES := {"sunny": "大晴天", "cloudy": "多云", "rain": "雨天", "snow": "下雪", "storm": "打雷"}
# 每档参数：[日照强度, 日照颜色, 环境光强度, 雾密度, 雾颜色, 天顶色, 地平线色, 雨量(雨1.0/雷雨1.4), 雪量0-1, 地面覆盖色, 地面覆盖alpha]
# 雨粒子 amount 按雷雨峰值 1.4 定额，amount_ratio=雨量/1.4×密度，保证雷雨>雨天
const PARAMS := {
	"sunny": [1.0, Color(1, 0.97, 0.9), 0.4, 0.00012, Color(0.78, 0.86, 0.94), Color(0.25, 0.5, 0.9), Color(0.75, 0.85, 0.95), 0.0, 0.0, Color(1, 1, 1), 0.0],
	"cloudy": [0.55, Color(0.9, 0.92, 0.95), 0.5, 0.0006, Color(0.7, 0.74, 0.8), Color(0.45, 0.55, 0.68), Color(0.72, 0.76, 0.82), 0.0, 0.0, Color(0.4, 0.42, 0.45), 0.08],
	"rain": [0.35, Color(0.8, 0.85, 0.92), 0.45, 0.0022, Color(0.62, 0.68, 0.75), Color(0.35, 0.42, 0.52), Color(0.6, 0.66, 0.72), 1.0, 0.0, Color(0.16, 0.2, 0.26), 0.35],
	"snow": [0.6, Color(0.95, 0.96, 1.0), 0.65, 0.0018, Color(0.85, 0.88, 0.92), Color(0.55, 0.65, 0.78), Color(0.85, 0.88, 0.92), 0.0, 1.0, Color(0.96, 0.97, 1.0), 0.75],
	"storm": [0.28, Color(0.75, 0.8, 0.9), 0.4, 0.0028, Color(0.55, 0.6, 0.68), Color(0.28, 0.34, 0.45), Color(0.52, 0.58, 0.66), 1.4, 0.0, Color(0.13, 0.17, 0.23), 0.45],
}

var current: String = "sunny"
## 昼夜系统注入的时间缩放（M3）：日照/环境光乘数与天空压暗，天气 _apply 时叠加
var time_sun_scale: float = 1.0
var time_ambient_scale: float = 1.0
var time_sky_dark: float = 0.0 # 0=白天 1=深夜
var _sun: DirectionalLight3D
var _env: Environment
var _sky_mat: ProceduralSkyMaterial
var _quality_env: QualityEnv ## v0.2.0 高画质环境同步（可为 null，标准版内部无-op）
var _probe_refresh_pending: bool = false ## 天气过渡结束后再重采探针，避免采到中间态
var _target: Node3D
var _indoor: bool = false ## CR-27 室内关雨雪粒子(集成方按建筑 AABB 判定后注入)
var _quality: int = 1
var _rain: GPUParticles3D
var _snow: GPUParticles3D
var _ground_cover: MeshInstance3D
var _cover_mat: StandardMaterial3D
var _from: Array = []
var _to: Array = []
var _blend: float = 1.0
var _flash: float = 0.0
var _next_strike: float = 4.0
var _thunder: AudioStreamPlayer
var _rng := RandomNumberGenerator.new()

func setup(sun: DirectionalLight3D, env: Environment, sky_mat: ProceduralSkyMaterial) -> void:
	_sun = sun
	_env = env
	_sky_mat = sky_mat
	_rng.randomize()
	_rain = _make_particles(true)
	_snow = _make_particles(false)
	add_child(_rain)
	add_child(_snow)
	# 地面覆盖层：雨天变暗反光感 / 雪天积雪变白（整校一张半透明薄面）
	_cover_mat = StandardMaterial3D.new()
	_cover_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_cover_mat.albedo_color = Color(1, 1, 1, 0)
	_cover_mat.roughness = 0.25
	var quad := QuadMesh.new()
	quad.size = Vector2(440, 340)
	quad.orientation = PlaneMesh.FACE_Y
	_ground_cover = MeshInstance3D.new()
	_ground_cover.mesh = quad
	_ground_cover.material_override = _cover_mat
	_cover_mat.render_priority = 1 # CR-27 覆盖层绘制序高于路面,避免与路面共面闪烁
	_ground_cover.position.y = 0.10 # CR-27 原0.32切脚踝;路面顶约0.14~0.17,0.10贴地不切脚
	_ground_cover.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ground_cover)
	_thunder = AudioStreamPlayer.new()
	_thunder.stream = _make_thunder_stream()
	_thunder.volume_db = -6.0
	add_child(_thunder)
	_from = PARAMS[current].duplicate()
	_to = PARAMS[current].duplicate()
	_apply(_to)
	_build_streetlights() # v0.1.2 路灯(昼夜联动见文件末)
	if current == "snow":
		_spawn_snowmen()

func set_target(t: Node3D) -> void:
	_target = t

## v0.2.0 注入高画质环境（main.gd 在 setup 后调用）；不注入时行为与旧版一致。
func set_quality_env(q: QualityEnv) -> void:
	_quality_env = q

## CR-27 室内开关:室内停雨雪发射(已落粒子自然消散),雾/光照照常。
func set_indoor(indoor: bool) -> void:
	_indoor = indoor

func set_quality(q: int) -> void:
	_quality = clampi(q, 0, 2)

func set_weather(name: String) -> void:
	if not PARAMS.has(name) or name == current:
		return
	_from = _current_params()
	current = name
	_to = PARAMS[name].duplicate()
	_blend = 0.0
	_probe_refresh_pending = true # 过渡完成（约3秒）后探针按新天气重采
	weather_changed.emit(name)
	# v0.1.2 雪人:下雪生成(每次随机),切走消失
	if name == "snow":
		_spawn_snowmen()
	else:
		_clear_snowmen()

func display_name() -> String:
	return NAMES.get(current, current)

func _current_params() -> Array:
	if _blend >= 1.0:
		return _to.duplicate()
	return _lerp_params(_from, _to, _blend)

func _lerp_params(a: Array, b: Array, t: float) -> Array:
	var out: Array = []
	for i in a.size():
		if a[i] is Color:
			out.append((a[i] as Color).lerp(b[i], t))
		else:
			out.append(lerpf(float(a[i]), float(b[i]), t))
	return out

func _process(delta: float) -> void:
	if _sun == null:
		return
	if _blend < 1.0:
		_blend = minf(1.0, _blend + delta / 3.0)
		_apply(_lerp_params(_from, _to, smoothstep(0.0, 1.0, _blend)))
		if _blend >= 1.0 and _probe_refresh_pending:
			_probe_refresh_pending = false
			if _quality_env != null:
				_quality_env.refresh_probes()
	else:
		_apply(_to) # 昼夜缩放每帧叠加
	if _target != null:
		var p := _target.global_position
		_rain.global_position = Vector3(p.x, p.y + 28.0, p.z)
		_snow.global_position = Vector3(p.x, p.y + 14.0, p.z) # CR-27 雪发射降至14m,落距够到地面
	# 打雷：随机闪电（光照闪烁）+ 延迟雷声
	if current == "storm":
		_next_strike -= delta
		if _next_strike <= 0.0:
			_flash = 1.0
			_next_strike = _rng.randf_range(3.0, 9.0)
			var delay := _rng.randf_range(0.4, 1.6)
			get_tree().create_timer(delay).timeout.connect(func() -> void: _thunder.play())
	if _flash > 0.0:
		_flash = maxf(0.0, _flash - delta * 6.0)
		var flicker := _flash * (0.7 + 0.3 * sin(Time.get_ticks_msec() * 0.09))
		_sun.light_energy = float(_current_params()[0]) * time_sun_scale + flicker * 2.2
		_env.ambient_light_energy = float(_current_params()[2]) * time_ambient_scale + flicker * 0.9

	_update_streetlights(delta) # v0.1.2 路灯昼夜联动+Omni池

func _apply(p: Array) -> void:
	_sun.light_energy = float(p[0]) * time_sun_scale
	_sun.light_color = p[1]
	_env.ambient_light_energy = float(p[2]) * time_ambient_scale
	_env.fog_density = float(p[3])
	_env.fog_light_color = p[4]
	var night_top := Color(0.02, 0.04, 0.10)
	var night_hor := Color(0.08, 0.10, 0.18)
	_sky_mat.sky_top_color = (p[5] as Color).lerp(night_top, time_sky_dark)
	_sky_mat.sky_horizon_color = (p[6] as Color).lerp(night_hor, time_sky_dark)
	_sky_mat.ground_horizon_color = (p[6] as Color).lerp(night_hor, time_sky_dark)
	var density: float = [0.0, 0.55, 1.0][_quality] # 低档关粒子只留雾效，中档减半
	_rain.amount_ratio = clampf(float(p[7]) / 1.4 * density, 0.0, 1.0)
	_rain.emitting = _rain.amount_ratio > 0.01 and not _indoor # CR-27 室内不下雨
	_snow.amount_ratio = clampf(float(p[8]) * density, 0.0, 1.0)
	_snow.emitting = _snow.amount_ratio > 0.01 and not _indoor # CR-27 室内不下雪
	var cover: Color = p[9]
	cover.a = float(p[10])
	_cover_mat.albedo_color = cover
	_ground_cover.visible = cover.a > 0.01
	# v0.2.0 雨天湿感起步（仅高画质版，标准版覆盖层参数保持原样）：
	# 雨越大覆盖层越光滑反光（粗糙度 0.25→0.08、微金属感吃探针反射），
	# 积雪则变哑光。地面材质本体的湿润降粗糙度归材质 Agent（wb.gd）。
	if _quality_env != null and _quality_env.is_high_quality:
		var wet := clampf(float(p[7]), 0.0, 1.0)
		var snow_amt := clampf(float(p[8]), 0.0, 1.0)
		_cover_mat.roughness = lerpf(0.25, 0.08, wet) if wet > 0.01 \
			else lerpf(0.25, 0.60, snow_amt)
		_cover_mat.metallic = 0.05 * wet
		WB.set_wetness(wet) # CR-72 地面材质本体湿润接线（雪天 wet=0 自动恢复）
	else:
		WB.set_wetness(clampf(float(p[7]), 0.0, 1.0))
	# 同步雾/曝光/饱和/Glow/探针到高画质环境（标准版内部直接返回）。
	# 放在天空色写回之后：QualityEnv 向深蓝压天空色不会逐帧累积。
	if _quality_env != null:
		_quality_env.sync_atmosphere(float(p[0]), float(p[3]),
			float(p[7]), float(p[8]), time_sky_dark)

func _make_particles(is_rain: bool) -> GPUParticles3D:
	var gp := GPUParticles3D.new()
	gp.amount = 3640 if is_rain else 1600 # 雨: 2600×1.4 雷雨峰值定额
	gp.lifetime = 1.1 if is_rain else 8.0 # CR-27 雪寿命6->8s,14m高处落到地面不消失
	gp.local_coords = false
	gp.emitting = false
	gp.visibility_aabb = AABB(Vector3(-70, -40, -70), Vector3(140, 80, 140))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(55, 2, 55)
	pm.direction = Vector3(0.08, -1, 0) if is_rain else Vector3(0.15, -1, 0.05)
	pm.spread = 2.0 if is_rain else 14.0
	pm.initial_velocity_min = 22.0 if is_rain else 1.8
	pm.initial_velocity_max = 28.0 if is_rain else 2.8
	pm.gravity = Vector3(0, -6, 0) if is_rain else Vector3(0, -0.35, 0) # CR-27 落距约2.3*8+0.5*0.35*64≈29m>14m
	if not is_rain:
		pm.turbulence_enabled = true
		pm.turbulence_noise_strength = 1.2
	gp.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(0.025, 0.65) if is_rain else Vector2(0.14, 0.14)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.75, 0.85, 1.0, 0.5) if is_rain else Color(1, 1, 1, 0.9)
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	quad.material = mat
	gp.draw_pass_1 = quad
	return gp

## 程序化雷声：棕噪声 + 低通感衰减包络，运行时生成不依赖音频文件。
func _make_thunder_stream() -> AudioStreamWAV:
	var rate := 22050
	var seconds := 2.8
	var frames := int(rate * seconds)
	var data := PackedByteArray()
	data.resize(frames * 2)
	var last := 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 12345
	for i in frames:
		var t := float(i) / rate
		var white := rng.randf_range(-1.0, 1.0)
		last = last * 0.94 + white * 0.06 # 一阶低通
		var env := exp(-t * 1.6) * minf(1.0, t * 18.0)
		var sample := clampf(last * 9.0 * env, -1.0, 1.0)
		var v := int(sample * 32767.0)
		data[i * 2] = v & 0xFF
		data[i * 2 + 1] = (v >> 8) & 0xFF
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = rate
	stream.data = data
	return stream

# ---------------------------------------------------------------- v0.1.2 路灯 + 雪人
## 路灯:主干道/北干道/中路/广场/操场周边/篮球场周边/宿舍食堂门口布设(MultiMesh 批处理)。
## 昼夜联动:读本系统 time_sky_dark(main.gd _apply_time 注入,无 day_time 接口),
## 黄昏渐亮、清晨渐灭;设置开关接口:ProjectSettings "streetlight_mode"(auto/on/off,
## 设置 UI 写入即可,本系统 0.5s 轮询)或调用 set_streetlight_mode(),节点在 "streetlights" 组。
## 真实光源:6 盏 OmniLight 池只给玩家(_target)附近最近的灯,0.4s 节流重分配;
## 远处靠发光灯头+光晕+地面光斑假光。注:main.gd 旧路灯(主干道灯杆)与本系统重叠,
## 集成时应删除 main 旧路灯,本系统已全覆盖主干道。
## 雪人:切到下雪时在操场内场草坪/广场边随机生成 3-6 个,切走消失,每次随机不同。

var streetlight_mode: String = "auto" ## auto/on/off
var streetlight_on: bool = false
var streetlight_count: int = 0
var snowman_positions: Array[Vector3] = []
var _lamp_heads: Array[Vector3] = []
var _lamp_head_mat: StandardMaterial3D
var _lamp_halo_mat: StandardMaterial3D
var _lamp_pool_mat: StandardMaterial3D
var _lamp_halo_node: MultiMeshInstance3D
var _lamp_pool_node: MultiMeshInstance3D
var _lamp_lights: Array[OmniLight3D] = []
var _lamp_timer: float = 0.0
var _lamp_poll_timer: float = 0.0
var _lamp_intensity: float = 0.0
var _snowmen: Node3D
var _snow_mats: Dictionary = {}
var _snow_meshes: Dictionary = {}

func set_streetlight_mode(mode: String) -> void:
	if mode in ["auto", "on", "off"]:
		streetlight_mode = mode
		ProjectSettings.set_setting("streetlight_mode", mode)

func _build_streetlights() -> void:
	add_to_group("streetlights")
	var raw: Array = [] # [Vector3 杆位, Vector2 灯臂方向]
	# 西主干道 x=-82 两侧交错
	for i in range(11):
		var z := -140.0 + i * 28.0
		if i % 2 == 0:
			raw.append([Vector3(-88, 0, z), Vector2(1, 0)])
		else:
			raw.append([Vector3(-76, 0, z), Vector2(-1, 0)])
	# 东主干道 x=79 两侧交错(相位错开)
	for i in range(11):
		var z2 := -126.0 + i * 28.0
		if i % 2 == 0:
			raw.append([Vector3(73, 0, z2), Vector2(1, 0)])
		else:
			raw.append([Vector3(85, 0, z2), Vector2(-1, 0)])
	# 北干道 z=-105 两侧交错
	for i in range(11):
		var x := -180.0 + i * 36.0
		if i % 2 == 0:
			raw.append([Vector3(x, 0, -111), Vector2(0, 1)])
		else:
			raw.append([Vector3(x, 0, -99), Vector2(0, -1)])
	# 中路 z=-30 两侧交错
	for i in range(11):
		var x2 := -162.0 + i * 36.0
		if i % 2 == 0:
			raw.append([Vector3(x2, 0, -24), Vector2(0, -1)])
		else:
			raw.append([Vector3(x2, 0, -36), Vector2(0, 1)])
	# 中央广场两侧
	for i in range(5):
		var pz := 24.0 + i * 18.0
		raw.append([Vector3(-72.5, 0, pz), Vector2(1, 0)])
		raw.append([Vector3(-19.5, 0, pz), Vector2(-1, 0)])
	# 操场周边:西侧/东侧(避开东侧看台 z 22..72)/南端
	for i in range(6):
		raw.append([Vector3(80, 0, -24.0 + i * 28.5), Vector2(1, 0)])
	for ez in [-24.0, 4.5, 89.5, 118.0]:
		raw.append([Vector3(178, 0, ez), Vector2(-1, 0)])
	for ex in [101.0, 129.0, 157.0]:
		raw.append([Vector3(ex, 0, 138), Vector2(0, -1)])
	# 篮球场周边:南/北/西/东
	for i in range(4):
		var bx := 92.0 + i * 28.0
		raw.append([Vector3(bx, 0, -34), Vector2(0, -1)])
		raw.append([Vector3(bx, 0, -103.5), Vector2(0, 1)])
	for bz in [-85.0, -53.0]:
		raw.append([Vector3(80, 0, bz), Vector2(1, 0)])
		raw.append([Vector3(196, 0, bz), Vector2(-1, 0)])
	# 校门内侧
	raw.append([Vector3(-64, 0, 142), Vector2(1, 0)])
	raw.append([Vector3(-28, 0, 142), Vector2(-1, 0)])
	# 过滤:建筑内/入口步道/看台占地 + 7m 去重
	var spots: Array = []
	for entry in raw:
		var pos: Vector3 = entry[0]
		if _lamp_blocked(pos):
			continue
		var dup := false
		for kept in spots:
			if (kept[0] as Vector3).distance_to(pos) < 7.0:
				dup = true
				break
		if not dup:
			spots.append(entry)
	# 宿舍/食堂门口:每栋北排建筑入口两侧各一盏(数据驱动,豁免入口步道过滤)
	for b in Campus.buildings():
		if float(b["z"]) >= -120.0:
			continue
		var bx2 := float(b["x"])
		var front_z := float(b["z"]) + float(b["d"]) * 0.5
		for side in [-1.0, 1.0]:
			spots.append([Vector3(bx2 + side * 6.5, 0, front_z + 5.0), Vector2(0, -1)])
	streetlight_count = spots.size()
	# --- MultiMesh:灯杆/灯臂/灯头/光晕/地面光斑,共 5 个 draw call ---
	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.09
	pole_mesh.bottom_radius = 0.12
	pole_mesh.height = 6.0
	pole_mesh.radial_segments = 10
	var arm_mesh := BoxMesh.new()
	arm_mesh.size = Vector3.ONE
	var head_mesh := SphereMesh.new()
	head_mesh.radius = 0.3
	head_mesh.height = 0.6
	head_mesh.radial_segments = 12
	head_mesh.rings = 8
	var halo_mesh := QuadMesh.new()
	halo_mesh.size = Vector2(2.8, 2.8)
	var pool_mesh := QuadMesh.new()
	pool_mesh.size = Vector2(9.5, 9.5)
	pool_mesh.orientation = PlaneMesh.FACE_Y
	var pole_mat := StandardMaterial3D.new()
	pole_mat.albedo_color = Color(0.23, 0.25, 0.28)
	pole_mat.roughness = 0.6
	pole_mat.metallic = 0.4
	_lamp_head_mat = StandardMaterial3D.new()
	_lamp_head_mat.albedo_color = Color(0.92, 0.9, 0.84)
	_lamp_head_mat.emission_enabled = true
	_lamp_head_mat.emission = Color(1.0, 0.84, 0.52)
	_lamp_head_mat.emission_energy_multiplier = 0.0
	var radial := _radial_texture()
	_lamp_halo_mat = StandardMaterial3D.new()
	_lamp_halo_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_lamp_halo_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_lamp_halo_mat.albedo_texture = radial
	_lamp_halo_mat.albedo_color = Color(1.0, 0.82, 0.5, 0.0)
	_lamp_halo_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_lamp_halo_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_lamp_pool_mat = StandardMaterial3D.new()
	_lamp_pool_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_lamp_pool_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_lamp_pool_mat.albedo_texture = radial
	_lamp_pool_mat.albedo_color = Color(1.0, 0.8, 0.48, 0.0)
	_lamp_pool_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_lamp_pool_mat.render_priority = 2
	var mms: Dictionary = {}
	for key in ["pole", "arm", "head", "halo", "pool"]:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.instance_count = spots.size()
		mms[key] = mm
	(mms["pole"] as MultiMesh).mesh = pole_mesh
	(mms["arm"] as MultiMesh).mesh = arm_mesh
	(mms["head"] as MultiMesh).mesh = head_mesh
	(mms["halo"] as MultiMesh).mesh = halo_mesh
	(mms["pool"] as MultiMesh).mesh = pool_mesh
	for i in spots.size():
		var pos2: Vector3 = spots[i][0]
		var dir: Vector2 = spots[i][1]
		var head := pos2 + Vector3(dir.x * 1.25, 6.05, dir.y * 1.25)
		_lamp_heads.append(head)
		(mms["pole"] as MultiMesh).set_instance_transform(i,
			Transform3D(Basis.IDENTITY, pos2 + Vector3(0, 3.0, 0)))
		var yaw := atan2(-dir.y, dir.x)
		(mms["arm"] as MultiMesh).set_instance_transform(i,
			Transform3D(Basis.from_euler(Vector3(0, yaw, 0)).scaled(Vector3(1.35, 0.09, 0.09)),
				pos2 + Vector3(dir.x * 0.62, 5.95, dir.y * 0.62)))
		(mms["head"] as MultiMesh).set_instance_transform(i, Transform3D(Basis.IDENTITY, head))
		(mms["halo"] as MultiMesh).set_instance_transform(i, Transform3D(Basis.IDENTITY, head))
		(mms["pool"] as MultiMesh).set_instance_transform(i,
			Transform3D(Basis.IDENTITY, Vector3(head.x, 0.26, head.z)))
	var mats: Dictionary = {"pole": pole_mat, "arm": pole_mat, "head": _lamp_head_mat,
		"halo": _lamp_halo_mat, "pool": _lamp_pool_mat}
	for key in mms.keys():
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Streetlight_" + key
		mmi.multimesh = mms[key]
		mmi.material_override = mats[key]
		if key in ["head", "halo", "pool"]:
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mmi)
		if key == "halo":
			_lamp_halo_node = mmi
		elif key == "pool":
			_lamp_pool_node = mmi
	# 真实光源池:6 盏 OmniLight,无阴影,只照玩家附近
	for i in range(6):
		var omni := OmniLight3D.new()
		omni.name = "StreetlightOmni%d" % i
		omni.light_color = Color(1.0, 0.84, 0.55)
		omni.omni_range = 17.0
		omni.omni_attenuation = 1.15
		omni.shadow_enabled = false
		omni.visible = false
		add_child(omni)
		_lamp_lights.append(omni)
	print("[Weather] streetlights=", streetlight_count, " omni_pool=", _lamp_lights.size())

func _lamp_blocked(pos: Vector3) -> bool:
	# 东侧看台占地
	if pos.x > 168.0 and pos.x < 187.0 and pos.z > 18.0 and pos.z < 76.0:
		return true
	for b in Campus.buildings():
		var bx := float(b["x"])
		var bz := float(b["z"])
		var hw := float(b["w"]) * 0.5
		var hd := float(b["d"]) * 0.5
		if absf(pos.x - bx) < hw + 1.5 and absf(pos.z - bz) < hd + 1.5:
			return true
		# 南门入口步道(门前 14m、宽 18m)不挡路
		if absf(pos.x - bx) < 9.0 and pos.z > bz + hd and pos.z < bz + hd + 14.0:
			return true
	return false

func _radial_texture() -> ImageTexture:
	var size := 64
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var dx := (float(x) / (size - 1) - 0.5) * 2.0
			var dy := (float(y) / (size - 1) - 0.5) * 2.0
			var r := clampf(sqrt(dx * dx + dy * dy), 0.0, 1.0)
			var a := pow(1.0 - r, 2.0)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	return ImageTexture.create_from_image(img)

func _update_streetlights(delta: float) -> void:
	if _lamp_head_mat == null:
		return
	_lamp_timer += delta
	_lamp_poll_timer += delta
	if _lamp_poll_timer >= 0.5:
		_lamp_poll_timer = 0.0
		# 设置 UI 可能直接写 ProjectSettings,轮询同步
		var ps := str(ProjectSettings.get_setting("streetlight_mode", streetlight_mode))
		if ps in ["auto", "on", "off"]:
			streetlight_mode = ps
	var target := 0.0
	match streetlight_mode:
		"on":
			target = 1.0
		"off":
			target = 0.0
		_: # auto:黄昏(time_sky_dark 升过 0.32)渐亮,清晨渐灭
			target = smoothstep(0.32, 0.72, time_sky_dark)
	_lamp_intensity = move_toward(_lamp_intensity, target, delta * 1.4)
	streetlight_on = _lamp_intensity > 0.05
	_lamp_head_mat.emission_energy_multiplier = _lamp_intensity * 2.6
	_lamp_halo_mat.albedo_color.a = _lamp_intensity * 0.55
	_lamp_pool_mat.albedo_color.a = _lamp_intensity * 0.30
	_lamp_halo_node.visible = _lamp_intensity > 0.02
	_lamp_pool_node.visible = _lamp_intensity > 0.02
	if _lamp_timer < 0.4:
		return
	_lamp_timer = 0.0
	# OmniLight 池:只给玩家附近最近 6 盏(55m 内),距离衰减防跳变
	if _lamp_intensity <= 0.02 or _target == null:
		for omni in _lamp_lights:
			omni.visible = false
		return
	var tp := _target.global_position
	var ranked: Array = []
	for i in _lamp_heads.size():
		ranked.append([tp.distance_to(_lamp_heads[i]), i])
	ranked.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	for slot in _lamp_lights.size():
		var omni2 := _lamp_lights[slot]
		if slot < ranked.size() and float(ranked[slot][0]) < 55.0:
			var dist := float(ranked[slot][0])
			omni2.global_position = _lamp_heads[int(ranked[slot][1])]
			omni2.light_energy = _lamp_intensity * 1.7 * clampf(1.15 - dist / 55.0, 0.25, 1.0)
			omni2.visible = true
		else:
			omni2.visible = false

# ---------------------------------------------------------------- 雪人
func _spawn_snowmen() -> void:
	_clear_snowmen()
	_rng.randomize() # 每次下雪重新随机:数量/位置/大小/围巾帽子都不同
	_snowmen = Node3D.new()
	_snowmen.name = "Snowmen"
	add_child(_snowmen)
	# 候选区:[中心, x抖动, z抖动] 操场内场南北草坪 + 广场东西绿化边
	var zones: Array = [
		[Vector3(129, 0.26, -15), 20.0, 4.0],
		[Vector3(129, 0.26, 109), 20.0, 4.0],
		[Vector3(-66, 0.24, 58), 3.0, 34.0],
		[Vector3(-26, 0.24, 58), 3.0, 34.0],
	]
	var count := _rng.randi_range(3, 6)
	var attempts := 0
	while snowman_positions.size() < count and attempts < 80:
		attempts += 1
		var zone: Array = zones[_rng.randi_range(0, zones.size() - 1)]
		var center: Vector3 = zone[0]
		var pos := center + Vector3(
			_rng.randf_range(-float(zone[1]), float(zone[1])), 0,
			_rng.randf_range(-float(zone[2]), float(zone[2])))
		var too_close := false
		for kept in snowman_positions:
			if kept.distance_to(pos) < 13.0:
				too_close = true
				break
		if too_close:
			continue
		snowman_positions.append(pos)
		_build_snowman(pos)
	print("[Weather] snowmen=", snowman_positions.size(), " at ", snowman_positions)

func _clear_snowmen() -> void:
	if _snowmen != null and is_instance_valid(_snowmen):
		_snowmen.free()
	_snowmen = null
	snowman_positions.clear()

func _snow_mat(color: Color) -> StandardMaterial3D:
	var key := color.to_html()
	if not _snow_mats.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 0.85
		_snow_mats[key] = m
	return _snow_mats[key]

func _snow_mesh(kind: String) -> Mesh:
	if _snow_meshes.has(kind):
		return _snow_meshes[kind]
	var mesh: Mesh
	match kind:
		"sphere":
			var sp := SphereMesh.new()
			sp.radius = 0.5
			sp.height = 1.0
			sp.radial_segments = 14
			sp.rings = 10
			mesh = sp
		"cone":
			var co := CylinderMesh.new()
			co.top_radius = 0.0
			co.bottom_radius = 0.5
			co.height = 1.0
			co.radial_segments = 10
			mesh = co
		"torus":
			var to := TorusMesh.new()
			to.inner_radius = 0.30
			to.outer_radius = 0.5
			to.rings = 16
			to.ring_segments = 8
			mesh = to
		_:
			var cy := CylinderMesh.new()
			cy.top_radius = 0.5
			cy.bottom_radius = 0.5
			cy.height = 1.0
			cy.radial_segments = 12
			mesh = cy
	_snow_meshes[kind] = mesh
	return mesh

func _snow_part(parent: Node3D, kind: String, pos: Vector3, size: Vector3,
		color: Color, rot: Vector3 = Vector3.ZERO) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = _snow_mesh(kind)
	mi.material_override = _snow_mat(color)
	mi.position = pos
	mi.scale = size
	mi.rotation = rot
	parent.add_child(mi)

func _build_snowman(pos: Vector3) -> void:
	var root := Node3D.new()
	root.position = pos
	# 朝向:操场雪人朝场地中心,广场雪人朝广场轴线,加随机偏转
	var look := Vector3(129, 0, 47) if pos.x > 0.0 else Vector3(-46, 0, pos.z)
	root.rotation.y = atan2(look.x - pos.x, look.z - pos.z) + _rng.randf_range(-0.6, 0.6)
	var s := _rng.randf_range(0.72, 1.08)
	root.scale = Vector3.ONE * s
	_snowmen.add_child(root)
	var snow_c := Color(0.96, 0.97, 1.0)
	var black := Color(0.08, 0.08, 0.1)
	# 三段雪球
	_snow_part(root, "sphere", Vector3(0, 0.55, 0), Vector3(1.3, 1.15, 1.3), snow_c)
	_snow_part(root, "sphere", Vector3(0, 1.28, 0), Vector3(0.92, 0.88, 0.92), snow_c)
	_snow_part(root, "sphere", Vector3(0, 1.88, 0), Vector3(0.64, 0.62, 0.64), snow_c)
	# 眼睛 + 胡萝卜鼻(锥尖朝前 +Z) + 纽扣
	for side in [-1.0, 1.0]:
		_snow_part(root, "sphere", Vector3(side * 0.12, 1.98, 0.29), Vector3(0.08, 0.08, 0.08), black)
	_snow_part(root, "cone", Vector3(0, 1.86, 0.46), Vector3(0.17, 0.46, 0.17),
		Color(0.92, 0.45, 0.1), Vector3(PI / 2.0, 0, 0))
	for i in range(3):
		_snow_part(root, "sphere", Vector3(0, 1.48 - i * 0.24, 0.43 - i * 0.03),
			Vector3(0.09, 0.09, 0.09), black)
	# 树枝手臂(主枝 + 小杈)
	var branch := Color(0.35, 0.23, 0.14)
	for side2 in [-1.0, 1.0]:
		_snow_part(root, "cyl", Vector3(side2 * 0.62, 1.5, 0), Vector3(0.07, 0.9, 0.07),
			branch, Vector3(0, 0, side2 * 1.15))
		_snow_part(root, "cyl", Vector3(side2 * 0.92, 1.72, 0), Vector3(0.045, 0.4, 0.045),
			branch, Vector3(0, 0, side2 * 0.55))
	# 围巾:随机颜色,环 + 垂尾
	var scarf_colors: Array[Color] = [Color(0.8, 0.16, 0.16), Color(0.15, 0.35, 0.8),
		Color(0.9, 0.65, 0.1), Color(0.15, 0.6, 0.35), Color(0.85, 0.45, 0.65)]
	var scarf := scarf_colors[_rng.randi_range(0, scarf_colors.size() - 1)]
	_snow_part(root, "torus", Vector3(0, 1.6, 0), Vector3(0.78, 0.55, 0.78), scarf)
	_snow_part(root, "cyl", Vector3(0.2, 1.32, 0.4), Vector3(0.2, 0.55, 0.07), scarf,
		Vector3(0.15, 0, 0.1))
	# 帽子:礼帽 / 毛线帽 / 无帽 随机
	match _rng.randi_range(0, 2):
		0:
			var hat_c := Color(0.12, 0.12, 0.16)
			_snow_part(root, "cyl", Vector3(0, 2.14, 0), Vector3(1.0, 0.07, 1.0), hat_c)
			_snow_part(root, "cyl", Vector3(0, 2.36, 0), Vector3(0.66, 0.42, 0.66), hat_c,
				Vector3(0.06, 0, 0.08))
		1:
			_snow_part(root, "sphere", Vector3(0, 2.08, 0), Vector3(0.7, 0.5, 0.7), scarf)
			_snow_part(root, "sphere", Vector3(0, 2.36, 0), Vector3(0.2, 0.2, 0.2),
				Color(0.96, 0.97, 1.0))
	# 碰撞:一个球形(不穿模)
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := SphereShape3D.new()
	shape.radius = 0.62
	cs.shape = shape
	cs.position = Vector3(0, 0.7, 0)
	body.add_child(cs)
	root.add_child(body)

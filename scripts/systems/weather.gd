class_name WeatherSystem
extends Node3D
## 天气系统：大晴天/多云/雨天/下雪/打雷。切换平滑过渡（光照/雾/天空/粒子渐变约3秒）。
## 接口：setup(sun, env, sky_material) 后 set_weather("sunny"/"cloudy"/"rain"/"snow"/"storm")；
## set_target(player) 让雨雪粒子跟随玩家；set_quality(0/1/2) 缩放粒子数量。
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

func set_target(t: Node3D) -> void:
	_target = t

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
	weather_changed.emit(name)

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

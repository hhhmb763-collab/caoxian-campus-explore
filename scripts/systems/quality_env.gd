class_name QualityEnv
extends RefCounted
## 高画质环境（v0.2.0 G1 环境色调 + G3 雾/反射探针 + G5 夜景/湿感起步）。
##
## 按实际渲染方法分流（RenderingServer.get_current_rendering_method()，
## 官方文档 classes/class_renderingserver.rst：forward_plus/mobile/gl_compatibility，
## 由项目设置、--rendering-method 或硬件自动回退决定，运行时不可热切换）：
## - mobile（高画质版，forward_plus 桌面调试同等对待）：Glow、FXAA、
##   雾大气透视（fog_aerial_perspective）+ 太阳散射、反射探针、
##   Filmic 色调映射/曝光/饱和定版（GTA5 式通透阳光蓝天方向）。
## - gl_compatibility（标准版）：保持 v0.1.2 现有观感原样——不建探针、
##   不开 Glow/FXAA、不改曝光饱和，天气/昼夜参数完全由 weather.gd 决定。
## 依据：tutorials/rendering/renderers.rst 特性表（FXAA 仅 Mobile/Forward+，
## ReflectionProbe Mobile 8/mesh、Compatibility 2/mesh，Glow/雾/色调映射三者皆有）；
## tutorials/3d/environment_and_post_processing.rst（Fog/Tonemap/Reflected light）；
## classes/class_environment.rst（AgX 的 tonemap_white 固定 16.29，
## 官方明说不适合 Mobile，故高画质定版 Filmic 而非 AgX/ACES——ACES 会
## 去饱和亮部，与「通透高饱和」方向相悖）。
##
## 接口（main.gd / weather.gd 调用，settings.gd 不改）：
## - setup(env, sky_mat, sun, parent)：绑环境并按渲染方法布反射探针。
## - apply_quality(mode, shadow_level, aa_mode, viewport)：画质档联动后期开关。
##   必须在 GameSettings.apply() 之后调用——settings.gd 按 Compatibility
##   假设恒关 screen_space_aa，此处在 mobile 高档重新打开 FXAA。
##   不触碰帧率五档与自定义逐项参数本身（缩放/MSAA/阴影距离仍归 settings/main）。
## - sync_atmosphere(sun_energy, fog_density, rain_amount, snow_amount, night)：
##   weather.gd 每帧 _apply 后调用，同步雾/曝光/饱和/Glow/探针强度。
##   参数均为天气插值后的当前值，过渡期平滑跟随；标准版直接返回不改任何值。
## - refresh_probes()：时段/天气切换后强制探针重采（UPDATE_ONCE 只在
##   transform 变化时更新，官方 classes/class_reflectionprobe.rst 建议微移触发）。

const PROBE_SPOTS := [
	# [名称, 位置, 盒尺寸]；坐标取自 data/campus.json areas/buildings：
	# 中央广场 (-46,58) 57x89 / 主楼 (-46,-2) 59x41 南门前 / 操场 (129,47) 92x171 /
	# 停车场 (-46,-58) 63x48。盒只包关键区（官方：盒越大反射分辨率越低）。
	["Plaza", Vector3(-46, 6, 58), Vector3(64, 24, 96)],
	["MainBuildingFront", Vector3(-46, 8, 26), Vector3(70, 36, 44)],
	["Playground", Vector3(129, 8, 47), Vector3(96, 28, 176)],
	["Parking", Vector3(-46, 5, -58), Vector3(70, 20, 54)],
]

var rendering_method: String = ""
var is_high_quality: bool = false ## mobile/forward_plus 为 true，gl_compatibility 为 false
var tier: int = 2 ## 有效画质档 0低/1中/2高；默认最高效果（用户定版：卡了手动切换，
## 自动档仅作手动选项、不做默认降级），apply_quality 按设置推导后覆盖
var _env: Environment
var _sky_mat: ProceduralSkyMaterial
var _sun: DirectionalLight3D
var _probes: Array[ReflectionProbe] = []
var _probe_base_intensity: float = 1.0
var _probe_refresh_flip: bool = false

func setup(env: Environment, sky_mat: ProceduralSkyMaterial,
		sun: DirectionalLight3D, parent: Node3D) -> void:
	_env = env
	_sky_mat = sky_mat
	_sun = sun
	rendering_method = RenderingServer.get_current_rendering_method()
	is_high_quality = rendering_method in ["mobile", "forward_plus"]
	if is_high_quality:
		_apply_mobile_baseline()
		_build_probes(parent)
	else:
		_apply_standard_baseline()
	print("[QualityEnv] rendering_method=", rendering_method,
		" high_quality=", is_high_quality, " probes=", _probes.size())

## 标准版基线 = v0.1.2 现值逐项写死，保证不退步（weather 每帧覆写的
## 雾密度/雾色/环境光/天空色不在此列，仍归 weather.gd）。
func _apply_standard_baseline() -> void:
	_env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	_env.tonemap_exposure = 0.92
	_env.adjustment_enabled = true
	_env.adjustment_saturation = 0.88
	_env.adjustment_contrast = 1.04
	_env.glow_enabled = false
	_env.fog_aerial_perspective = 0.0
	_env.fog_sun_scatter = 0.0
	_env.fog_height_density = 0.0

## 高画质基线：通透阳光蓝天。曝光/饱和的天气/昼夜微调在 sync_atmosphere，
## 此处只定与天气无关的项（色调映射曲线、天空梯度、Glow 形状、反射源）。
func _apply_mobile_baseline() -> void:
	_env.tonemap_mode = Environment.TONE_MAPPER_FILMIC # AgX 不适合 Mobile（见文件头）
	_env.tonemap_white = 4.0 # 官方建议写实 6~8；校园亮部（白墙/路面）多，取 4 防发灰
	_env.tonemap_exposure = 1.02 # sync_atmosphere 按天气在约 0.83~1.05 间调
	_env.adjustment_enabled = true
	_env.adjustment_saturation = 1.10 # sync 按雨雪/夜晚下调，晴天定版 1.12
	_env.adjustment_contrast = 1.06
	_env.adjustment_brightness = 1.0
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	_env.background_energy_multiplier = 1.08
	# 雾：深度雾密度/颜色仍由 weather 驱动，此处开大气透视与太阳散射的基线，
	# 强度随雾密度在 sync 里衰减（官方：高密度雾时大气透视会让天空透出来）。
	_env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	_env.fog_sky_affect = 0.85 # 天空不被雾完全吞掉，保蓝天
	_env.fog_aerial_perspective = 0.65
	_env.fog_sun_scatter = 0.35
	_env.fog_height = 6.0 # 高度雾只在清晨/黄昏/雨天由 sync 打开
	_env.fog_height_density = 0.0
	# Glow（G5 夜景路灯光晕起步）：阈值压到只让灯头/招牌/车灯等亮部发光，
	# 白天不糊画面；强度随夜色在 sync 里抬升，档位开关在 apply_quality。
	_env.glow_enabled = true
	_env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	_env.glow_hdr_threshold = 0.85
	_env.glow_hdr_scale = 1.6
	_env.glow_intensity = 0.6
	_env.glow_strength = 0.9
	_env.glow_bloom = 0.04
	_env.set_glow_level(2, 0.6)
	_env.set_glow_level(3, 1.0)
	_env.set_glow_level(5, 0.7)
	# 天空梯度收紧：天顶更深蓝、地平线仍亮（天空色本身 weather 每帧覆写，
	# sync 再向深蓝压一档；curve/太阳盘参数 weather 不碰，在此定版）。
	_sky_mat.sky_curve = 0.08
	_sky_mat.ground_curve = 0.02
	_sky_mat.sun_angle_max = 18.0
	_sky_mat.sun_curve = 0.12
	if _sun != null:
		_sun.shadow_blur = 1.2 # 高画质阴影更锐（标准版保持 main 现值 1.6）

## 反射探针布点（仅 mobile/forward_plus 创建，标准版不创建）。
## UPDATE_ONCE 低成本（官方推荐静态场景）；关探针内阴影省重采开销；
## box_projection 让地面/玻璃反射贴合盒体。玻璃与车漆吃探针反射，
## 雨天 sync 抬强度做湿地面反射感（地面材质本体归材质 Agent 的 wb.gd）。
func _build_probes(parent: Node3D) -> void:
	for spot in PROBE_SPOTS:
		var probe := ReflectionProbe.new()
		probe.name = "ReflectionProbe_" + str(spot[0])
		probe.position = spot[1]
		probe.size = spot[2]
		probe.update_mode = ReflectionProbe.UPDATE_ONCE
		probe.enable_shadows = false
		probe.box_projection = true
		probe.intensity = _probe_base_intensity
		probe.max_distance = 0.0 # 0=不限（盒本身已限范围）
		parent.add_child(probe)
		_probes.append(probe)

func probe_count() -> int:
	return _probes.size()

## 强制探针重采：微移 1cm 触发 UPDATE_ONCE（官方文档建议做法），
## 往返翻转避免位置漂移。时段/天气切换时由 main/weather 调用。
func refresh_probes() -> void:
	if _probes.is_empty():
		return
	_probe_refresh_flip = not _probe_refresh_flip
	var dy := 0.01 if _probe_refresh_flip else -0.01
	for probe in _probes:
		probe.position.y += dy

## 画质档联动：高档全开（Glow+FXAA+探针+高度雾）、中档减项
## （Glow 降强、探针降强、关高度雾，FXAA 仅在未开 MSAA 时补）、
## 低档关后期（Glow/FXAA/探针/大气透视全关，只留色调映射）。
## mode 为 GameSettings.quality_mode（0低/1中/2高/3自动/4自定义）；
## 自动按 GPU 推荐档，自定义以 shadow_level 为后期档代理
## （自定义逐项本身不增删，帧率五档不受影响）。
func apply_quality(mode: int, shadow_level: int, aa_mode: int,
		viewport: Viewport) -> void:
	match mode:
		0, 1, 2:
			tier = mode
		3:
			tier = GameSettings.recommended_quality()
		_:
			tier = clampi(shadow_level, 0, 2)
	if not is_high_quality:
		# 标准版：FXAA 官方不支持（renderers.rst 特性表），恒关防残留；
		# 其余后期基线已在 setup 写死，此处不随档变化（保持现有观感）。
		if viewport != null:
			viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
		return
	match tier:
		2:
			_env.glow_enabled = true
			_env.glow_strength = 0.9
			_probe_base_intensity = 1.0
			if viewport != null:
				# CR-75 高档预设 MSAA 4x，再叠 FXAA 只增糊与开销；关 MSAA 时才补
				viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA \
					if aa_mode == 0 else Viewport.SCREEN_SPACE_AA_DISABLED
		1:
			_env.glow_enabled = true
			_env.glow_strength = 0.6
			_probe_base_intensity = 0.8
			if viewport != null:
				# 中档预设已有 MSAA 2x，再叠 FXAA 只增糊与开销；关 MSAA 时才补 FXAA
				viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA \
					if aa_mode == 0 else Viewport.SCREEN_SPACE_AA_DISABLED
		_:
			_env.glow_enabled = false
			_probe_base_intensity = 0.0
			if viewport != null:
				viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	for probe in _probes:
		probe.visible = tier > 0
		probe.intensity = _probe_base_intensity

## 天气/时段同步（weather.gd 每帧 _apply 末尾调用，参数为插值后当前值）：
## - 雾大气透视/太阳散射随雾密度衰减、夜晚衰减；
## - 高度雾只在清晨黄昏（night 中间值）与雨天打开，中低档关；
## - 曝光/饱和随日照与雨雪微调（晴天通透、雨天压暗去饱和、夜晚收曝光）；
## - 天空色向深蓝压（weather 已先写回基色，不会逐帧累积）；
## - Glow 强度随夜色抬升（路灯光晕），探针强度雨天抬升（湿反射）。
## 标准版直接返回：曝光/饱和/雾保持 v0.1.2 原样。
func sync_atmosphere(sun_energy: float, fog_density: float,
		rain_amount: float, snow_amount: float, night: float) -> void:
	if not is_high_quality or _env == null:
		return
	var wet := clampf(rain_amount, 0.0, 1.0) # 雨 1.0 / 雷雨 1.4 截断
	var snow := clampf(snow_amount, 0.0, 1.0)
	var day := 1.0 - clampf(night, 0.0, 1.0)
	if tier == 0:
		_env.fog_aerial_perspective = 0.0
		_env.fog_sun_scatter = 0.0
		_env.fog_height_density = 0.0
	else:
		_env.fog_aerial_perspective = clampf(0.70 - fog_density * 180.0, 0.15, 0.70) \
			* lerpf(0.35, 1.0, day)
		_env.fog_sun_scatter = clampf(0.40 - fog_density * 120.0, 0.03, 0.40) * day
		if tier == 2:
			# 清晨/黄昏（night≈0.5）高度雾最浓，深夜与正午为零；雨天补一层贴地雾
			var twilight := 1.0 - absf(clampf(night, 0.0, 1.0) * 2.0 - 1.0)
			_env.fog_height_density = 0.0022 * twilight * (1.0 - wet * 0.5) \
				+ 0.0010 * wet
		else:
			_env.fog_height_density = 0.0
	_env.tonemap_exposure = (0.90 + 0.15 * clampf(sun_energy, 0.0, 1.0)) \
		* lerpf(0.88, 1.0, day)
	_env.adjustment_saturation = (1.12 - 0.18 * wet - 0.06 * snow) \
		* lerpf(0.88, 1.0, day)
	# 晴天蓝天加深：日照越强压得越多，雨雪/夜晚不压（weather 基色为准）
	var blue_push := 0.32 * clampf(sun_energy, 0.0, 1.0) * day * (1.0 - wet)
	if blue_push > 0.01:
		_sky_mat.sky_top_color = _sky_mat.sky_top_color.lerp(
			Color(0.10, 0.36, 0.86), blue_push)
		_sky_mat.sky_horizon_color = _sky_mat.sky_horizon_color.lerp(
			Color(0.62, 0.78, 0.95), blue_push * 0.5)
	if _env.glow_enabled:
		_env.glow_intensity = lerpf(0.55, 1.05, clampf(night, 0.0, 1.0)) \
			* (0.75 if tier == 1 else 1.0)
	if tier > 0:
		var probe_intensity := _probe_base_intensity * (1.0 + 0.6 * wet)
		for probe in _probes:
			probe.intensity = probe_intensity

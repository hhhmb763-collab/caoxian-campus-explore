class_name QualityEnv
extends RefCounted
## 环境视觉基线（半写实 G1 视觉基础 + G6 天气昼夜，2026-12-23）。
##
## 双变体同一调色目标（docs/semi-realistic-plan.md G1）：曝光/饱和/对比/
## 天空梯度/阴影柔和/环境光接管在标准版（gl_compatibility）与高画质版
## （mobile，forward_plus 桌面调试同等对待）完全同值；高画质版只多
## Glow/FXAA/反射探针/雾大气透视等后期与反射，不再单独调色。
## 旧版两变体不一致（标准曝光 0.92/饱和 0.88/对比 1.04 且不随天气变，
## HQ 饱和晴 1.12/曝光 0.83~1.05/蓝天再压深）已废除，见 G0 审计 §2 G1。
##
## G1 基线参数表（两变体同值，weather.gd PARAMS 为天气侧同表）：
## - 色调映射 Filmic，tonemap_white=3.0；曝光由 sync_atmosphere 按日照
##   反向微调（晴正午 0.86 防吹白，雨/雷 0.93~0.94，夜 ×1.10 提暗部），
##   饱和晴 1.02（雨 -0.14/雪 -0.04/夜 ×0.92），对比 1.03，亮度 1.0。
## - 天空梯度 sky_curve=0.10/ground_curve=0.03/sun_angle_max=16/
##   sun_curve=0.10；天空/雾色在 weather PARAMS（晴天顶深蓝、地平线
##   不再近白，fog_sky_affect=0.55 防雾把天空洗成灰白）。
## - 环境光接管：ambient_source=SKY 但 sky_contribution=0.62，
##   其余由 weather 写的 ambient_light_color/energy 补——官方文档
##   classes/class_environment.rst 明说 contribution=1.0 时
##   ambient_light_energy 不生效，旧版正午全吃亮天空吹白、夜里全吃
##   黑天空成黑剪影即源于此。夜晚 ambient 有下限（weather 侧）。
## - 阴影柔和：shadow_blur=1.4（旧标准 1.6/HQ 1.2 统一）、
##   shadow_opacity=0.92、light_angular_distance=0.6（半影），
##   阴影距离/开关仍归 settings/main 画质档，默认最高档不自动降。
## - 反射源 SKY 两变体同开（玻璃/车漆吃天空反射，克制不镜面）；
##   HQ 探针在此基础上叠加，雨天增益做湿反射。
## - HQ 专属：Glow（阈值 0.90 只让灯头/窗光/招牌/车灯亮部发光，
##   强度随夜色 0.50→0.95，防夜景溢出过曝）、FXAA（无 MSAA 时）、
##   雾大气透视/太阳散射/高度雾、4 个 ReflectionProbe（UPDATE_ONCE）。
##   标准版不开 Glow/探针是性能保底，调色不退步为纯色。
##
## 依据本地官方文档 godot-docs/4.5：classes/class_environment.rst
## （AgX tonemap_white 固定 16.29 不适合 Mobile，故 Filmic；
## ambient_light_sky_contribution 语义）、
## classes/class_proceduralskymaterial.rst（sky/sun curve）、
## classes/class_light3d.rst（shadow_blur/opacity/angular_distance）、
## tutorials/rendering/renderers.rst（FXAA 仅 Mobile/Forward+，
## Glow/雾/色调映射三渲染器皆有）、classes/class_reflectionprobe.rst
## （UPDATE_ONCE 微移触发重采）。
##
## 接口（main.gd / weather.gd 调用，settings.gd 不改）：
## - setup(env, sky_mat, sun, parent)：绑环境、定基线、HQ 布探针。
## - apply_quality(mode, shadow_level, aa_mode, viewport)：画质档联动
##   HQ 后期开关。必须在 GameSettings.apply() 之后调用——settings.gd
##   按 Compatibility 假设恒关 screen_space_aa，此处 mobile 重新开 FXAA。
##   不触碰帧率五档与自定义逐项（缩放/MSAA/阴影距离归 settings/main），
##   也不改调色基线（低档只关后期，曝光/饱和不变）。
## - sync_atmosphere(sun_energy, fog_density, rain, snow, night)：
##   weather.gd 每帧 _apply 后调用。曝光/饱和两变体同算；雾大气透视/
##   高度雾/Glow/探针仅 HQ。参数为天气插值后当前值，过渡平滑跟随。
## - refresh_probes()：时段/天气切换后强制探针重采。

const PROBE_SPOTS := [
	# [名称, 位置, 盒尺寸]；坐标取自 data/campus.json areas/buildings：
	# 中央广场 (-46,58) 57x89 / 主楼 (-46,-2) 59x41 南门前 / 操场 (129,47) 92x171 /
	# 停车场 (-46,-58) 63x48。盒只包关键区（官方：盒越大反射分辨率越低）。
	["Plaza", Vector3(-46, 6, 58), Vector3(64, 24, 96)],
	["MainBuildingFront", Vector3(-46, 8, 26), Vector3(70, 36, 44)],
	["Playground", Vector3(129, 8, 47), Vector3(96, 28, 176)],
	["Parking", Vector3(-46, 5, -58), Vector3(70, 20, 54)],
]
# G1 调色基线（双变体同值；改这里即改两版，禁止再分叉）
const TONEMAP_WHITE := 3.0
const CONTRAST := 1.03
const SATURATION_SUNNY := 1.02
const AMBIENT_SKY_CONTRIBUTION := 0.62
const SHADOW_BLUR := 1.4
const SHADOW_OPACITY := 0.92
const SUN_ANGULAR_DISTANCE := 0.6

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
	_apply_shared_baseline()
	if is_high_quality:
		_apply_mobile_extras()
		_build_probes(parent)
	print("[QualityEnv] rendering_method=", rendering_method,
		" high_quality=", is_high_quality, " probes=", _probes.size())

## 双变体共享基线：调色/天空梯度/环境光接管/阴影柔和/雾天空占比。
## weather 每帧覆写的太阳/环境光能量与颜色/雾密度与颜色/天空色不在此列。
func _apply_shared_baseline() -> void:
	_env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	_env.tonemap_white = TONEMAP_WHITE
	_env.tonemap_exposure = 0.88 # sync_atmosphere 每帧按天气/昼夜覆写
	_env.adjustment_enabled = true
	_env.adjustment_saturation = SATURATION_SUNNY
	_env.adjustment_contrast = CONTRAST
	_env.adjustment_brightness = 1.0
	_env.background_energy_multiplier = 1.0 # 旧 HQ 1.08 抬天空致灰白，取消
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_env.ambient_light_sky_contribution = AMBIENT_SKY_CONTRIBUTION
	_env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	_env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	_env.fog_sky_affect = 0.55 # 旧标准默认 1.0 雾全吞天空（灰白主因之一）
	# 天空梯度：天顶深蓝收得住、地平线留亮带；太阳盘收紧防大面积泛白。
	# 天空色本身 weather 每帧覆写，curve/太阳盘参数 weather 不碰，在此定版。
	_sky_mat.sky_curve = 0.10
	_sky_mat.ground_curve = 0.03
	_sky_mat.sun_angle_max = 16.0
	_sky_mat.sun_curve = 0.10
	if _sun != null:
		_sun.shadow_blur = SHADOW_BLUR
		_sun.shadow_opacity = SHADOW_OPACITY
		_sun.light_angular_distance = SUN_ANGULAR_DISTANCE

## HQ 专属后期/反射（不含调色）：雾大气透视+太阳散射、Glow。
## 强度随天气/夜色在 sync_atmosphere 调，档位开关在 apply_quality。
func _apply_mobile_extras() -> void:
	_env.fog_aerial_perspective = 0.60
	_env.fog_sun_scatter = 0.30
	_env.fog_height = 6.0 # 高度雾只在清晨/黄昏/雨天由 sync 打开
	_env.fog_height_density = 0.0
	# Glow：阈值 0.90 只让灯头/亮窗/招牌/车灯等亮部发光，白天不糊画面；
	# softlight 混合 + 强度随夜色抬升，夜景不溢出（G6）。
	_env.glow_enabled = true
	_env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	_env.glow_hdr_threshold = 0.90
	_env.glow_hdr_scale = 1.4
	_env.glow_intensity = 0.5
	_env.glow_strength = 0.85
	_env.glow_bloom = 0.03
	_env.set_glow_level(2, 0.6)
	_env.set_glow_level(3, 1.0)
	_env.set_glow_level(5, 0.7)

## 反射探针布点（仅 mobile/forward_plus 创建，标准版不创建）。
## UPDATE_ONCE 低成本（官方推荐静态场景）；关探针内阴影省重采开销；
## box_projection 让地面/玻璃反射贴合盒体。玻璃与车漆吃探针反射，
## 雨天 sync 抬强度做湿地面反射感（地面材质本体归地面组 wb.gd）。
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
## 低档关后期（Glow/FXAA/探针/大气透视全关，只留调色基线）。
## mode 为 GameSettings.quality_mode（0低/1中/2高/3自动/4自定义）；
## 自动按 GPU 推荐档，自定义以 shadow_level 为后期档代理
## （自定义逐项本身不增删，帧率五档不受影响，默认最高不自动降）。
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
		# 调色基线 setup 已定版且不随档变化，sync 曝光/饱和照常跑。
		if viewport != null:
			viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
		return
	match tier:
		2:
			_env.glow_enabled = true
			_env.glow_strength = 0.85
			_probe_base_intensity = 1.0
			if viewport != null:
				# 高档预设 MSAA 4x，再叠 FXAA 只增糊与开销；关 MSAA 时才补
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
## - 曝光/饱和：双变体同算（G1 统一调色核心）。曝光随日照反向微调
##   （强日照压曝光防广场/墙面吹白，阴雨抬曝光补暗），夜晚抬 6% 提暗部
##   配合 weather 环境光下限，建筑不黑剪影；饱和晴 1.02、雨雪夜下调。
## - HQ 专属：雾大气透视/太阳散射随雾密度与夜色衰减；高度雾只在
##   清晨黄昏（night 中间值）与雨天打开，中低档关；Glow 强度随夜色
##   抬升（路灯/窗光光晕）；探针强度雨天抬升（湿反射）。
func sync_atmosphere(sun_energy: float, fog_density: float,
		rain_amount: float, snow_amount: float, night: float) -> void:
	if _env == null:
		return
	var wet := clampf(rain_amount, 0.0, 1.0) # 雨 1.0 / 雷雨 1.4 截断
	var snow := clampf(snow_amount, 0.0, 1.0)
	var night_c := clampf(night, 0.0, 1.0)
	var day := 1.0 - night_c
	var sun_c := clampf(sun_energy, 0.0, 1.0)
	_env.tonemap_exposure = (0.97 - 0.11 * sun_c) * lerpf(1.10, 1.0, day)
	_env.adjustment_saturation = (SATURATION_SUNNY - 0.14 * wet - 0.04 * snow) \
		* lerpf(0.92, 1.0, day)
	if not is_high_quality:
		return
	if tier == 0:
		_env.fog_aerial_perspective = 0.0
		_env.fog_sun_scatter = 0.0
		_env.fog_height_density = 0.0
	else:
		_env.fog_aerial_perspective = clampf(0.65 - fog_density * 170.0, 0.15, 0.65) \
			* lerpf(0.30, 1.0, day)
		_env.fog_sun_scatter = clampf(0.35 - fog_density * 110.0, 0.03, 0.35) * day
		if tier == 2:
			# 清晨/黄昏（night≈0.5）高度雾最浓，深夜与正午为零；雨天补贴地雾
			var twilight := 1.0 - absf(night_c * 2.0 - 1.0)
			_env.fog_height_density = 0.0020 * twilight * (1.0 - wet * 0.5) \
				+ 0.0009 * wet
		else:
			_env.fog_height_density = 0.0
	if _env.glow_enabled:
		_env.glow_intensity = lerpf(0.50, 0.95, night_c) \
			* (0.75 if tier == 1 else 1.0)
	if tier > 0:
		var probe_intensity := _probe_base_intensity * (1.0 + 0.5 * wet)
		for probe in _probes:
			probe.intensity = probe_intensity

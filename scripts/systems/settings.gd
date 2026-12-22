class_name GameSettings
extends RefCounted
## 游戏设置：帧率五档 30/45/60/90/120（默认60）；画质 低/中/高/自动/自定义。
## 预设档位本质是给逐项参数赋一组值；自定义展开逐项调节，改任一项自动切自定义。
## 全部即时生效、持久化到 user://settings.cfg。物理 tick 固定 60 + 物理插值。
## 设置界面在 M3 集成时接入 HUD，本模块提供数据与应用逻辑。
## v0.1.2 新增：路灯三档（auto/on/off）与人物模型（realistic/q 回滚开关），
## 持久化同存档，并同步写 ProjectSettings 供世界/人物侧读取：
##   streetlight_mode: String = "auto"|"on"|"off"
##   characters/model: String = "realistic"|"q"（切换后重启生效）
## ProjectSettings 只写运行时值不落盘 project.godot，重启后由 load_settings 从存档恢复。
## 音量（总/音效/环境音 0~1 + 静音）同理持久化，并双写供 audio_manager 读取：
##   ProjectSettings audio/master、audio/sfx、audio/ambient（float 0~1）、audio/muted（bool）
##   user://audio.cfg 的 [audio] 段同名键（audio_manager 启动/收到信号时重读任一即可）。
## 本模块不直接改 AudioServer 总线，实际增益由 audio_manager 按上述值应用，避免双重衰减。

const FPS_TIERS := [30, 45, 60, 90, 120]
const QUALITY_NAMES := ["低", "中", "高", "自动", "自定义"]
const SAVE_PATH := "user://settings.cfg"
const WEATHER_KEYS := ["sunny", "cloudy", "rain", "snow", "storm"] # CR-21 天气白名单
const STREETLIGHT_MODES := ["auto", "on", "off"] # 路灯：自动（随昼夜）/常开/常关
const CHARACTER_MODELS := ["realistic", "q"] # 人物模型：真实人物/Q版（回滚）
const AUDIO_CFG_PATH := "user://audio.cfg" # 音量双写文件，供 audio_manager 读取
const SETTINGS_VERSION := 2 # v2: aa_mode 去 FXAA 档（0关/1MSAA2x/2MSAA4x）
# 预设参数表：[渲染缩放, 阴影0关1低2高, 路人数, 抗锯齿0关1MSAA2x2MSAA4x, 可视距离m, 树木密度, 贴图0低1中2高]
# FXAA 在 Compatibility 渲染器下官方不支持（安卓空操作），已移除该档；
# 旧存档 aa_mode 按 0->0/1(FXAA)->1(MSAA2x)/2->1/3->2 迁移，见 load_settings。
const PRESETS := [
	[0.6, 0, 12, 0, 260.0, 0.5, 0],
	[0.8, 1, 25, 1, 420.0, 0.8, 1], # 中档抗锯齿 MSAA 2x
	[1.0, 2, 40, 2, 600.0, 1.0, 2], # 高档 MSAA 4x
]

var fps: int = 60
var quality_mode: int = 2 # 0低 1中 2高 3自动 4自定义；用户定版默认最高画质，卡了手动切，自动仅手动选项
var perf_overlay: bool = false # FPS 性能悬浮窗，默认关
var weather: String = "sunny" # 天气档位 sunny/cloudy/rain/snow/storm，默认大晴天
var third_person: bool = true # 默认第三人称（可见校服角色），可切第一人称
var streetlight_mode: String = "auto" # 路灯 auto/on/off，默认自动（夜晚亮）
var character_model: String = "realistic" # 人物模型 realistic/q，默认真实人物，q 为回滚
var master_volume: float = 1.0 # 总音量 0~1
var sfx_volume: float = 1.0 # 音效音量 0~1
var ambient_volume: float = 1.0 # 环境音音量 0~1
var muted: bool = false # 静音（不改各音量值，取消静音恢复）
var guard_easter_egg: bool = true # 门卫追逃学彩蛋（v0.2.0），默认开；关后出校门自由探索
# 逐项参数（当前生效值）
var render_scale: float = 0.8
var shadow_level: int = 1
var npc_cap: int = 25
var aa_mode: int = 1
var view_distance: float = 420.0
var tree_density_val: float = 0.8
var texture_quality: int = 1

func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) == OK:
		fps = int(cfg.get_value("display", "fps", 60))
		quality_mode = clampi(int(cfg.get_value("display", "quality_mode", 2)), 0, 4)
		weather = str(cfg.get_value("display", "weather", "sunny"))
		if not WEATHER_KEYS.has(weather):
			weather = "sunny" # CR-21 非法天气回退并在下次保存时收敛存档
		perf_overlay = bool(cfg.get_value("display", "perf_overlay", false))
		third_person = bool(cfg.get_value("display", "third_person", true))
		streetlight_mode = str(cfg.get_value("display", "streetlight_mode", "auto"))
		if not STREETLIGHT_MODES.has(streetlight_mode):
			streetlight_mode = "auto" # 非法值回退，下次保存时收敛存档
		character_model = str(cfg.get_value("display", "character_model", "realistic"))
		if not CHARACTER_MODELS.has(character_model):
			character_model = "realistic"
		master_volume = clampf(float(cfg.get_value("audio", "master", 1.0)), 0.0, 1.0)
		sfx_volume = clampf(float(cfg.get_value("audio", "sfx", 1.0)), 0.0, 1.0)
		ambient_volume = clampf(float(cfg.get_value("audio", "ambient", 1.0)), 0.0, 1.0)
		muted = bool(cfg.get_value("audio", "muted", false))
		guard_easter_egg = bool(cfg.get_value("display", "guard_easter_egg", true))
		render_scale = clampf(float(cfg.get_value("quality", "render_scale", 0.8)), 0.5, 1.0)
		shadow_level = clampi(int(cfg.get_value("quality", "shadow_level", 1)), 0, 2)
		npc_cap = clampi(int(cfg.get_value("quality", "npc_cap", 25)), 0, 60)
		aa_mode = clampi(int(cfg.get_value("quality", "aa_mode", 1)), 0, 3)
		if int(cfg.get_value("display", "settings_version", 1)) < SETTINGS_VERSION:
			# 旧编码 0关/1FXAA/2MSAA2x/3MSAA4x -> 新编码 0关/1MSAA2x/2MSAA4x
			aa_mode = [0, 1, 1, 2][aa_mode]
		aa_mode = clampi(aa_mode, 0, 2) # CR-21 新版存档里的旧值3也收敛,不再原样存回
		view_distance = clampf(float(cfg.get_value("quality", "view_distance", 420.0)), 150.0, 600.0)
		tree_density_val = clampf(float(cfg.get_value("quality", "tree_density", 0.8)), 0.0, 1.0)
		texture_quality = clampi(int(cfg.get_value("quality", "texture_quality", 1)), 0, 2)
	if not FPS_TIERS.has(fps):
		fps = 60
	if quality_mode != 4:
		_apply_preset(_preset_index())
	# 容错：settings.cfg 无音量段（旧存档/被清）但 audio.cfg 还在时以 audio.cfg 为准
	if not cfg.has_section_key("audio", "master"):
		var acfg := ConfigFile.new()
		if acfg.load(AUDIO_CFG_PATH) == OK:
			master_volume = clampf(float(acfg.get_value("audio", "master", 1.0)), 0.0, 1.0)
			sfx_volume = clampf(float(acfg.get_value("audio", "sfx", 1.0)), 0.0, 1.0)
			ambient_volume = clampf(float(acfg.get_value("audio", "ambient", 1.0)), 0.0, 1.0)
			muted = bool(acfg.get_value("audio", "muted", false))
	# 启动即发布到 ProjectSettings：世界/人物侧在生成前读到的就是存档值，
	# 不依赖玩家先打开设置页（无存档时发布默认值）。
	_publish_project_settings()

func save_settings() -> void:
	# CR-21 保存前统一收敛,非法值不回写存档
	quality_mode = clampi(quality_mode, 0, 4)
	aa_mode = clampi(aa_mode, 0, 2)
	texture_quality = clampi(texture_quality, 0, 2)
	shadow_level = clampi(shadow_level, 0, 2)
	if not WEATHER_KEYS.has(weather):
		weather = "sunny"
	if not STREETLIGHT_MODES.has(streetlight_mode):
		streetlight_mode = "auto"
	if not CHARACTER_MODELS.has(character_model):
		character_model = "realistic"
	master_volume = clampf(master_volume, 0.0, 1.0)
	sfx_volume = clampf(sfx_volume, 0.0, 1.0)
	ambient_volume = clampf(ambient_volume, 0.0, 1.0)
	var cfg := ConfigFile.new()
	cfg.set_value("display", "settings_version", SETTINGS_VERSION)
	cfg.set_value("display", "fps", fps)
	cfg.set_value("display", "quality_mode", quality_mode)
	cfg.set_value("display", "perf_overlay", perf_overlay)
	cfg.set_value("display", "weather", weather)
	cfg.set_value("display", "third_person", third_person)
	cfg.set_value("display", "streetlight_mode", streetlight_mode)
	cfg.set_value("display", "character_model", character_model)
	cfg.set_value("display", "guard_easter_egg", guard_easter_egg)
	cfg.set_value("audio", "master", master_volume)
	cfg.set_value("audio", "sfx", sfx_volume)
	cfg.set_value("audio", "ambient", ambient_volume)
	cfg.set_value("audio", "muted", muted)
	cfg.set_value("quality", "render_scale", render_scale)
	cfg.set_value("quality", "shadow_level", shadow_level)
	cfg.set_value("quality", "npc_cap", npc_cap)
	cfg.set_value("quality", "aa_mode", aa_mode)
	cfg.set_value("quality", "view_distance", view_distance)
	cfg.set_value("quality", "tree_density", tree_density_val)
	cfg.set_value("quality", "texture_quality", texture_quality)
	cfg.save(SAVE_PATH)
	_publish_project_settings() # 直改字段+save 的调用方也同步 ProjectSettings/audio.cfg

func set_fps(value: int) -> void:
	if FPS_TIERS.has(value):
		fps = value
		_apply_frame_rate()
		save_settings()

## 路灯三档 auto/on/off：持久化 + 写 ProjectSettings streetlight_mode 供世界侧读取。
## 世界侧应在昼夜变化/收到设置页 streetlight_mode_changed 信号时重读该值即时生效。
func set_streetlight_mode(value: String) -> void:
	if STREETLIGHT_MODES.has(value):
		streetlight_mode = value
		_publish_project_settings()
		save_settings()

## 人物模型 realistic/q：持久化 + 写 ProjectSettings characters/model。
## 人物在启动时按该值生成，切换后重启游戏生效（回滚选 q 再重启即恢复 Q 版）。
func set_character_model(value: String) -> void:
	if CHARACTER_MODELS.has(value):
		character_model = value
		_publish_project_settings()
		save_settings()

## 门卫彩蛋开关：持久化 + 写 ProjectSettings guard_easter_egg/enabled，
## 世界侧（guard_easter_egg.gd）经设置面板信号即时 set_enabled。
func set_guard_easter_egg(on: bool) -> void:
	guard_easter_egg = on
	save_settings()

## 音量调节：key=master/sfx/ambient（float 0~1）或 muted（bool）。
## 持久化到 settings.cfg [audio] 段，并双写 ProjectSettings + user://audio.cfg
## 供 audio_manager 读取应用（本模块不直接改 AudioServer，避免双重衰减）。
func set_audio_param(key: String, value: Variant) -> void:
	match key:
		"master":
			master_volume = clampf(float(value), 0.0, 1.0)
		"sfx":
			sfx_volume = clampf(float(value), 0.0, 1.0)
		"ambient":
			ambient_volume = clampf(float(value), 0.0, 1.0)
		"muted":
			muted = bool(value)
		_:
			return
	save_settings() # 内含 _publish_project_settings 双写

## 同步运行时 ProjectSettings（不调用 ProjectSettings.save()，不改 project.godot；
## 持久化只走 user://settings.cfg，重启后 load_settings 再发布）。
## 音量另双写 user://audio.cfg，audio_manager 读 ProjectSettings 或该文件均可。
func _publish_project_settings() -> void:
	ProjectSettings.set_setting("streetlight_mode",
		streetlight_mode if STREETLIGHT_MODES.has(streetlight_mode) else "auto")
	ProjectSettings.set_setting("characters/model",
		character_model if CHARACTER_MODELS.has(character_model) else "realistic")
	ProjectSettings.set_setting("guard_easter_egg/enabled", guard_easter_egg)
	ProjectSettings.set_setting("audio/master", clampf(master_volume, 0.0, 1.0))
	ProjectSettings.set_setting("audio/sfx", clampf(sfx_volume, 0.0, 1.0))
	ProjectSettings.set_setting("audio/ambient", clampf(ambient_volume, 0.0, 1.0))
	ProjectSettings.set_setting("audio/muted", muted)
	var acfg := ConfigFile.new()
	acfg.set_value("audio", "master", clampf(master_volume, 0.0, 1.0))
	acfg.set_value("audio", "sfx", clampf(sfx_volume, 0.0, 1.0))
	acfg.set_value("audio", "ambient", clampf(ambient_volume, 0.0, 1.0))
	acfg.set_value("audio", "muted", muted)
	acfg.save(AUDIO_CFG_PATH)

## 帧率档位真正落地（120 档曾卡 60 的修复）：
## - project.godot application/run/max_fps=120：启动时即向安卓
##   Surface/Swappy 请求最高档（旧值 60 使系统按 60Hz 建表面，
##   运行时再改 Engine.max_fps 也抬不回刷新率）；
## - display/window/vsync/vsync_mode=1（Enabled）：帧率上限=屏幕
##   刷新率，120Hz 屏可跑满 120（Disabled 在安卓无意义且撕裂，
##   Adaptive/Mailbox 在 Compatibility 下等同 Enabled，官方文档）；
## - swappy_mode=0（pipeline_forced_on）：Swappy 严格 honor
##   Engine.max_fps，不自动降档（auto 模式会自行降到 30/60）；
## - 此处每次应用都重申 max_fps + vsync，集成方在启动下一帧与
##   应用恢复前台时再调 apply()，防系统切回 60Hz 后不恢复。
func _apply_frame_rate() -> void:
	Engine.max_fps = fps
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)

## 按 GPU 名称推荐档位：骁龙 Adreno 7xx/8xx、天玑 Immortalis/Mali-G7x 为高；
## Adreno 6xx、Mali-G5x/G6x 为中；其余为低。
static func recommended_quality() -> int:
	var gpu := RenderingServer.get_video_adapter_name().to_lower()
	if "adreno (tm) 7" in gpu or "adreno (tm) 8" in gpu or "adreno 7" in gpu or "adreno 8" in gpu \
			or "immortalis" in gpu or "mali-g7" in gpu:
		return 2
	if "adreno" in gpu or "mali-g6" in gpu or "mali-g5" in gpu:
		return 1
	return 0

func _preset_index() -> int:
	return recommended_quality() if quality_mode == 3 else clampi(quality_mode, 0, 2)

func _apply_preset(idx: int) -> void:
	var p: Array = PRESETS[idx]
	render_scale = float(p[0])
	shadow_level = int(p[1])
	npc_cap = int(p[2])
	aa_mode = int(p[3])
	view_distance = float(p[4])
	tree_density_val = float(p[5])
	texture_quality = int(p[6])

## 切换画质档位 0低/1中/2高/3自动/4自定义，即时生效。
func set_quality_mode(mode: int, viewport: Viewport) -> void:
	quality_mode = clampi(mode, 0, 4)
	if quality_mode != 4:
		_apply_preset(_preset_index())
	apply(viewport)
	save_settings()

## 兼容旧接口：0/1/2 手动档，-1 自动。
func set_quality(value: int, viewport: Viewport) -> void:
	set_quality_mode(3 if value < 0 else value, viewport)

## 自定义逐项调节：改任一项自动切到自定义模式。key 见逐项参数名。
func set_custom_param(key: String, value: Variant, viewport: Viewport) -> void:
	match key:
		"render_scale":
			render_scale = clampf(snappedf(float(value), 0.05), 0.5, 1.0)
		"shadow_level":
			shadow_level = clampi(int(value), 0, 2)
		"npc_cap":
			npc_cap = clampi(int(value), 0, 60)
		"aa_mode":
			aa_mode = clampi(int(value), 0, 2)
		"view_distance":
			view_distance = clampf(float(value), 150.0, 600.0)
		"tree_density":
			tree_density_val = clampf(float(value), 0.0, 1.0)
		"texture_quality":
			texture_quality = clampi(int(value), 0, 2)
		_:
			return
	quality_mode = 4
	apply(viewport)
	save_settings()

func apply(viewport: Viewport) -> void:
	_apply_frame_rate()
	_publish_project_settings() # 集成方每次 apply 都重申，防世界侧读到旧值
	Engine.physics_ticks_per_second = 60
	if viewport != null:
		viewport.scaling_3d_scale = render_scale
		viewport.msaa_3d = [Viewport.MSAA_DISABLED,
			Viewport.MSAA_2X, Viewport.MSAA_4X][clampi(aa_mode, 0, 2)]
		# Compatibility 不支持 FXAA，恒关 screen_space_aa 防旧值残留
		viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
		# 贴图质量运行时以 mipmap bias 实现（低=+1 更省显存带宽，高=-0.5 更锐利），无需重启
		viewport.texture_mipmap_bias = [1.0, 0.0, -0.5][clampi(texture_quality, 0, 2)] # CR-21 索引前 clamp 防越界

func quality_label() -> String:
	return QUALITY_NAMES[clampi(quality_mode, 0, 4)]

func npc_count() -> int:
	return npc_cap

func shadows_enabled() -> bool:
	return shadow_level > 0

func tree_density() -> float:
	return tree_density_val

func visibility_range() -> float:
	return view_distance

## 屏幕刷新率提示：显示检测到的刷新率 + 当前档位 + Engine.max_fps 实值，
## 三者对不上时用户/日志一眼能看出卡在哪一层（系统 60Hz / 档位未生效）。
static func refresh_rate_hint(current_fps: int = 0) -> String:
	var rate := DisplayServer.screen_get_refresh_rate()
	var tier := current_fps if current_fps > 0 else Engine.max_fps
	var head := "当前档位 %d 帧（Engine.max_fps=%d）" % [tier, Engine.max_fps]
	if rate < 20.0 or rate > 360.0: # 无头/虚拟显示可能返回异常值
		return head + "；屏幕刷新率未知，90/120 档需高刷屏才有效，且更发热耗电"
	var rate_i := int(round(rate))
	if tier > rate_i + 2:
		return "%s；屏幕刷新率约 %dHz，档位超过刷新率无额外效果（实际被屏幕封顶），且更发热耗电" % [head, rate_i]
	return "%s；屏幕刷新率约 %dHz，90/120 档更发热耗电" % [head, rate_i]

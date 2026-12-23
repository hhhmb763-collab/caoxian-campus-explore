class_name SettingsPanel
extends CanvasLayer
## 设置面板：右上角「设置」按钮开关，半透明遮罩 + 居中滚动面板。
## 内容：帧率五档、画质五档 + 逐项参数（改任一项发 custom_param_changed，
## 协调者切自定义后回 bind 刷新档位显示）、天气五档、路灯三档、人物模型回滚开关、
## 版本模式（单安装包标准版/精细版，默认标准，切换保存后重启生效，
## 「立即重启」best-effort 带 --rendering-method 重启尝试切渲染器）、
## 音量（总/音效/环境音滑杆+静音，持久化并双写 ProjectSettings audio/* 与 user://audio.cfg）、
## FPS 性能悬浮窗开关、关于与更新（检测更新 + 更新日志）、
## 兼容性诊断（运行检测显示设备/GPU/内存/刷新率/变体渲染器/帧率画质与
## 推荐结论，可复制报告/上报日志中心，逻辑在 compatibility_diagnostics.gd）、
## 日志与反馈（错误上报开关 + 手动上传，M4 子 Agent E）。
## 本面板只发信号，不直接改 GameSettings；协调者统一应用 + 持久化后回 bind()。
## 例外一：日志区与兼容性诊断上报直接调 Autoload LogCenter（自带持久化），
## 诊断复制走 DisplayServer.clipboard_set；同时发信号供协调者监听。
## 例外二（v0.1.2）：路灯/人物模型经 bind 保存的 settings 引用直接调其 setter
## （持久化 + 写 ProjectSettings），不依赖协调方接线即可生效；同时发信号供世界侧
## 即时响应（路灯）/记录（人物模型重启生效）。更新日志读 data/changelog.json，
## 检测更新动态解析 scripts/systems/update_checker.gd 的 check_update(manual)，
## 两者缺失时均显示占位/提示不崩。
## 集成方式：var panel := SettingsPanel.new(); add_child(panel); panel.bind(settings)
## 并连接下方信号。

signal fps_changed(value: int)
signal quality_mode_changed(mode: int) # 0低 1中 2高 3自动 4自定义
signal custom_param_changed(key: String, value: Variant) # render_scale/shadow_level/npc_cap/aa_mode/view_distance/tree_density/texture_quality
signal perf_overlay_toggled(on: bool)
signal weather_changed(name: String) # sunny/cloudy/rain/snow/storm
signal log_reporting_toggled(on: bool) # 错误日志自动上报开关（默认开）
signal log_upload_requested # 玩家点「上传日志/反馈问题」
signal streetlight_mode_changed(mode: String) # auto/on/off，面板已持久化，世界侧重读 ProjectSettings 即时生效
signal character_model_changed(model: String) # realistic/q，面板已持久化，重启游戏生效
signal edition_changed(edition: String) # standard/fine，面板已持久化，重启游戏生效
signal guard_easter_egg_toggled(on: bool) # 门卫追逃学彩蛋开关（默认开），面板已持久化，世界侧即时 set_enabled
signal audio_param_changed(key: String, value: Variant) # master/sfx/ambient(float 0~1)/muted(bool)，面板已持久化+双写，audio_manager 重读即可
signal update_check_requested # 玩家点「检测更新」（面板已动态调用 update_checker.check_update(true)）
signal compatibility_diagnostic_completed(info: Dictionary) # 兼容性检测完成（info 见 CompatibilityDiagnostics.collect）
signal opened ## CR-05 模态互斥:集成方收到后关地图

const WEATHER_KEYS: Array[String] = ["sunny", "cloudy", "rain", "snow", "storm"]
const WEATHER_NAMES: Array[String] = ["大晴天", "多云", "雨天", "下雪", "打雷"]
const SHADOW_NAMES: Array[String] = ["关", "低", "高"]
const AA_NAMES: Array[String] = ["关", "MSAA 2x", "MSAA 4x"] # FXAA 在 Compatibility 下不支持，已移除
const TEXTURE_NAMES: Array[String] = ["低", "中", "高"]
const STREETLIGHT_KEYS: Array[String] = ["auto", "on", "off"]
const STREETLIGHT_NAMES: Array[String] = ["自动", "开", "关"]
const CHARACTER_KEYS: Array[String] = ["realistic", "q"]
const CHARACTER_NAMES: Array[String] = ["真实人物", "Q版人物"]
const EDITION_KEYS: Array[String] = ["standard", "fine"]
const EDITION_NAMES: Array[String] = ["标准版", "精细版"]
const CHANGELOG_PATH := "res://data/changelog.json"
const UPDATE_CHECKER_PATH := "res://scripts/systems/update_checker.gd"

var _root: Control # 遮罩 + 面板，关闭时整体隐藏
var _refreshing := false # bind 刷新期间屏蔽信号回环（双保险，控件本身也用 no_signal 设置）

var _fps_values: Array[int] = []
var _fps_buttons: Array[Button] = []
var _hint_label: Label
var _cur_fps: int = 60 # 打开面板时刷新提示用（档位+刷新率）
var _quality_buttons: Array[Button] = []
var _auto_status_label: Label # 自动档当前实际档/原因（仅自动档显示）
var _auto_refresh_accum: float = 0.0
var _weather_buttons: Array[Button] = []
var _perf_check: CheckButton
var _log_check: CheckButton
var _log_upload_btn: Button
var _log_status: Label

var _render_slider: HSlider
var _render_value: Label
var _shadow_buttons: Array[Button] = []
var _shadow_value: Label
var _npc_slider: HSlider
var _npc_value: Label
var _aa_buttons: Array[Button] = []
var _aa_value: Label
var _view_slider: HSlider
var _view_value: Label
var _tree_slider: HSlider
var _tree_value: Label
var _texture_buttons: Array[Button] = []
var _texture_value: Label

var _settings_ref: GameSettings # bind 保存的引用，路灯/人物模型直调 setter 用
var _streetlight_buttons: Array[Button] = []
var _character_buttons: Array[Button] = []
var _character_status: Label
var _edition_buttons: Array[Button] = []
var _edition_status: Label
var _edition_restart_btn: Button
var _running_edition: String = "" # 本次启动实际生效的版本模式（首次 bind 记录）
var _pending_edition: String = "standard" # 已保存、待重启生效的版本模式
var _master_slider: HSlider
var _master_value: Label
var _sfx_slider: HSlider
var _sfx_value: Label
var _ambient_slider: HSlider
var _ambient_value: Label
var _mute_check: CheckButton
var _guard_check: CheckButton
var _version_label: Label
var _update_check_btn: Button
var _update_status: Label
var _changelog_btn: Button
var _changelog_box: VBoxContainer
var _update_checker: Object # 动态解析/实例化的 update_checker 缓存（可为 Node 或 RefCounted）
var _scroll: ScrollContainer
var _diag_result: Label
var _diag_status: Label
var _diag_copy_btn: Button
var _diag_upload_btn: Button
var _diag_report: String = "" # 最近一次检测报告（显示/复制/上报同一份）
var _diag_upload_pending := false # 本次手动上传是诊断上报（结论回显到诊断区）
var _manual_upload_pending := false # 任一手动上传待回执（日志/诊断共用，防诊断文本被吞）

func _init() -> void:
	layer = 20
	_build_panel()
	_build_toggle_button() # 最后添加，保证在遮罩之上，面板打开时也能点它关闭
	# 未 bind 前先按 GameSettings 默认值显示（默认最高画质），避免面板初值为空
	_refresh(60, 2, "sunny", false, 1.0, 2, 40, 2, 600.0, 1.0, 2, "auto", "realistic",
		1.0, 1.0, 1.0, false, true, "standard")

## 用 settings 当前值刷新全部控件，不触发任何信号。
func bind(settings: GameSettings) -> void:
	if settings == null:
		return
	_settings_ref = settings
	if _running_edition.is_empty():
		_running_edition = settings.edition # 首次 bind 即启动生效值，之后切换只改 pending
	_refresh(settings.fps, settings.quality_mode, settings.weather,
		settings.perf_overlay, settings.render_scale, settings.shadow_level,
		settings.npc_cap, settings.aa_mode, settings.view_distance,
		settings.tree_density_val, settings.texture_quality,
		settings.streetlight_mode, settings.character_model,
		settings.master_volume, settings.sfx_volume, settings.ambient_volume,
		settings.muted, settings.guard_easter_egg, settings.edition)

func _ready() -> void:
	var lc := _log_center()
	if lc != null and lc.has_signal("upload_finished"):
		lc.upload_finished.connect(_on_log_upload_finished)
	_refresh_log_section()

## 自动档动态升降时，打开着的面板每秒同步实际档与逐项参数显示
## （档位变化由 AutoQualityController 驱动，本面板只读刷新不发信号）。
func _process(delta: float) -> void:
	if _root == null or not _root.visible or _settings_ref == null:
		return
	if _settings_ref.quality_mode != 3:
		return
	_auto_refresh_accum += delta
	if _auto_refresh_accum >= 1.0:
		_auto_refresh_accum = 0.0
		bind(_settings_ref)

func toggle_panel() -> void:
	_root.visible = not _root.visible
	if _root.visible:
		opened.emit() # CR-05 通知集成方关地图
		_hint_label.text = GameSettings.refresh_rate_hint(_cur_fps)
		_refresh_log_section()
		var _rm := RenderingServer.get_current_rendering_method()
		var _ed := _running_edition if not _running_edition.is_empty() else _pending_edition
		_version_label.text = "当前版本 v%s · %s（渲染器 %s）" % [_current_version(),
			EDITION_NAMES[EDITION_KEYS.find(_ed)] if EDITION_KEYS.has(_ed) else "标准版", _rm]
		if _changelog_box.visible:
			_rebuild_changelog() # 已展开时重读，拿到最新随包日志

## 外部打开（主界面「设置」/关于页「更新日志」/诊断截图）：
## show_changelog 展开更新日志区；run_diagnostic 运行兼容性检测并滚到诊断区。
func open_panel(show_changelog: bool = false, run_diagnostic: bool = false) -> void:
	if not _root.visible:
		toggle_panel()
	if show_changelog and not _changelog_box.visible:
		_on_changelog_toggled()
	if run_diagnostic:
		_on_diag_run_pressed()
		if _scroll != null and _diag_result != null:
			# 滚到诊断报告区（布局下一帧才定，延迟一帧再定位）
			_scroll.ensure_control_visible.call_deferred(_diag_result)

## CR-05/06 外部关闭(模态互斥/安卓返回键)
func close_panel() -> void:
	_root.visible = false

func is_open() -> bool:
	return _root.visible

func _unhandled_input(event: InputEvent) -> void:
	if _root.visible and event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and not key.echo and key.keycode == KEY_ESCAPE:
			_root.visible = false
			get_viewport().set_input_as_handled()

func _refresh(fps: int, quality_mode: int, weather: String, perf_overlay: bool,
		render_scale: float, shadow_level: int, npc_cap: int, aa_mode: int,
		view_distance: float, tree_density: float, texture_quality: int,
		streetlight_mode: String = "auto", character_model: String = "realistic",
		master_volume: float = 1.0, sfx_volume: float = 1.0,
		ambient_volume: float = 1.0, muted: bool = false,
		guard_easter_egg: bool = true, edition: String = "standard") -> void:
	_refreshing = true
	_cur_fps = fps
	_hint_label.text = GameSettings.refresh_rate_hint(fps)
	var fps_index: int = _fps_values.find(fps)
	_select(_fps_buttons, fps_index if fps_index >= 0 else 2) # 未知档位按默认 60 显示
	_select(_quality_buttons, clampi(quality_mode, 0, 4))
	if _auto_status_label != null:
		_auto_status_label.visible = quality_mode == 3
		if quality_mode == 3:
			_auto_status_label.text = _settings_ref.auto_quality_status() \
				if _settings_ref != null else "自动：按设备推荐起步，帧时/发热动态调节"
	var weather_index: int = WEATHER_KEYS.find(weather)
	_select(_weather_buttons, weather_index if weather_index >= 0 else 0)
	_perf_check.set_pressed_no_signal(perf_overlay)
	_render_slider.set_value_no_signal(clampf(render_scale, 0.5, 1.0) * 100.0)
	_render_value.text = "%d%%" % int(round(_render_slider.value))
	_select(_shadow_buttons, clampi(shadow_level, 0, 2))
	_shadow_value.text = SHADOW_NAMES[clampi(shadow_level, 0, 2)]
	_npc_slider.set_value_no_signal(clampi(npc_cap, 0, 60))
	_npc_value.text = "%d 人" % int(round(_npc_slider.value))
	_select(_aa_buttons, clampi(aa_mode, 0, 2))
	_aa_value.text = AA_NAMES[clampi(aa_mode, 0, 2)]
	_view_slider.set_value_no_signal(clampf(view_distance, 150.0, 600.0))
	_view_value.text = "%d m" % int(round(_view_slider.value))
	_tree_slider.set_value_no_signal(clampf(tree_density, 0.0, 1.0) * 100.0)
	_tree_value.text = "%d%%" % int(round(_tree_slider.value))
	_select(_texture_buttons, clampi(texture_quality, 0, 2))
	_texture_value.text = TEXTURE_NAMES[clampi(texture_quality, 0, 2)]
	var streetlight_index: int = STREETLIGHT_KEYS.find(streetlight_mode)
	_select(_streetlight_buttons, streetlight_index if streetlight_index >= 0 else 0)
	var character_index: int = CHARACTER_KEYS.find(character_model)
	_select(_character_buttons, character_index if character_index >= 0 else 0)
	_master_slider.set_value_no_signal(clampf(master_volume, 0.0, 1.0) * 100.0)
	_master_value.text = "%d%%" % int(round(_master_slider.value))
	_sfx_slider.set_value_no_signal(clampf(sfx_volume, 0.0, 1.0) * 100.0)
	_sfx_value.text = "%d%%" % int(round(_sfx_slider.value))
	_ambient_slider.set_value_no_signal(clampf(ambient_volume, 0.0, 1.0) * 100.0)
	_ambient_value.text = "%d%%" % int(round(_ambient_slider.value))
	_mute_check.set_pressed_no_signal(muted)
	_guard_check.set_pressed_no_signal(guard_easter_egg)
	_pending_edition = edition if EDITION_KEYS.has(edition) else "standard"
	var edition_index: int = EDITION_KEYS.find(_pending_edition)
	_select(_edition_buttons, edition_index if edition_index >= 0 else 0)
	_refresh_edition_status()
	_refreshing = false

func _select(buttons: Array[Button], index: int) -> void:
	for i: int in range(buttons.size()):
		buttons[i].set_pressed_no_signal(i == index)

# ---------- 信号转发：只发信号，不改 settings ----------

func _on_fps_toggled(on: bool, value: int) -> void:
	if on and not _refreshing:
		fps_changed.emit(value)

func _on_quality_toggled(on: bool, mode: int) -> void:
	if on and not _refreshing:
		quality_mode_changed.emit(mode)

func _on_weather_toggled(on: bool, key: String) -> void:
	if on and not _refreshing:
		weather_changed.emit(key)

func _on_perf_toggled(on: bool) -> void:
	if not _refreshing:
		perf_overlay_toggled.emit(on)

func _on_render_changed(value: float) -> void:
	_render_value.text = "%d%%" % int(round(value))
	if not _refreshing:
		custom_param_changed.emit("render_scale", value / 100.0)

func _on_shadow_toggled(on: bool, level: int) -> void:
	if on:
		_shadow_value.text = SHADOW_NAMES[level]
		if not _refreshing:
			custom_param_changed.emit("shadow_level", level)

func _on_npc_changed(value: float) -> void:
	_npc_value.text = "%d 人" % int(round(value))
	if not _refreshing:
		custom_param_changed.emit("npc_cap", int(round(value)))

func _on_aa_toggled(on: bool, mode: int) -> void:
	if on:
		_aa_value.text = AA_NAMES[mode]
		if not _refreshing:
			custom_param_changed.emit("aa_mode", mode)

func _on_view_changed(value: float) -> void:
	_view_value.text = "%d m" % int(round(value))
	if not _refreshing:
		custom_param_changed.emit("view_distance", value)

func _on_tree_changed(value: float) -> void:
	_tree_value.text = "%d%%" % int(round(value))
	if not _refreshing:
		custom_param_changed.emit("tree_density", value / 100.0)

func _on_texture_toggled(on: bool, level: int) -> void:
	if on:
		_texture_value.text = TEXTURE_NAMES[level]
		if not _refreshing:
			custom_param_changed.emit("texture_quality", level)

# ---------- 路灯 / 人物模型（直调 settings setter 持久化，同时发信号） ----------

func _on_streetlight_toggled(on: bool, mode: String) -> void:
	if not on or _refreshing:
		return
	if _settings_ref != null and _settings_ref.has_method("set_streetlight_mode"):
		_settings_ref.call("set_streetlight_mode", mode) # 持久化 + ProjectSettings
	else:
		ProjectSettings.set_setting("streetlight_mode", mode) # 未 bind 兜底，本次运行先行
	streetlight_mode_changed.emit(mode)

func _on_character_toggled(on: bool, model: String) -> void:
	if not on or _refreshing:
		return
	if _settings_ref != null and _settings_ref.has_method("set_character_model"):
		_settings_ref.call("set_character_model", model) # 持久化 + ProjectSettings
	else:
		ProjectSettings.set_setting("characters/model", model)
	var idx: int = CHARACTER_KEYS.find(model)
	_character_status.text = "已选择「%s」，重启游戏后生效。" % \
		(CHARACTER_NAMES[idx] if idx >= 0 else model)
	character_model_changed.emit(model)

# ---------- 版本模式（单安装包标准/精细，保存后重启生效） ----------

func _on_edition_toggled(on: bool, edition: String) -> void:
	if not on or _refreshing:
		return
	_pending_edition = edition
	if _settings_ref != null and _settings_ref.has_method("set_edition"):
		_settings_ref.call("set_edition", edition) # 持久化 + ProjectSettings
	else:
		ProjectSettings.set_setting("game/edition", edition)
	_refresh_edition_status()
	edition_changed.emit(edition)


func _refresh_edition_status() -> void:
	if _edition_status == null:
		return
	var pending_name: String = EDITION_NAMES[EDITION_KEYS.find(_pending_edition)]
	if _running_edition.is_empty() or _pending_edition == _running_edition:
		_edition_status.text = "当前为%s。默认标准版：程序化建筑 + Compatibility（兼容性优先）；" \
			% pending_name \
			+ "精细版：Blender 精细建筑 + 最高画质效果，切换后重启游戏生效。"
		_edition_restart_btn.visible = false
	else:
		_edition_status.text = "已保存为%s，重启游戏后生效。点「立即重启」尝试自动重启" \
			% pending_name \
			+ ("并切换 Vulkan（Mobile）渲染器" if _pending_edition == "fine"
				else "并切回 Compatibility 渲染器") \
			+ "；若自动重启失败请手动重启，版本模式仍会生效" \
			+ ("，但渲染器可能保持 Compatibility。" if _pending_edition == "fine" else "。")
		_edition_restart_btn.visible = true


## 立即重启（best-effort，真机未验证）：精细版带
## command_line_params=[--rendering-method, mobile] relaunch 尝试切
## Vulkan，标准版带 gl_compatibility 切回。依据协调者核查：
## OS.set_restart_on_exit 移动端无效；Godot Android activity 支持
## intent extra command_line_params 与 onNewGodotInstanceRequested
## 重启传参。任一步失败（无单例/Java 异常/intent 为空）只更新
## 状态文案提示手动重启，绝不崩溃；edition 已在切换时落盘，
## 手动重启后精细建筑仍生效，仅渲染器可能保持 Compatibility。
func _on_edition_restart_pressed() -> void:
	if _settings_ref != null:
		_settings_ref.save_settings() # 重启前再落盘一次，防进程被杀丢切换
	var method := "mobile" if _pending_edition == "fine" else "gl_compatibility"
	if not OS.has_feature("android"):
		# 桌面开发环境：set_restart_on_exit 在桌面有效，带渲染器参数重启
		OS.set_restart_on_exit(true, PackedStringArray(["--rendering-method", method]))
		get_tree().quit()
		return
	if _try_android_relaunch(method):
		get_tree().quit() # 新实例已调起，结束当前实例完成重启
	else:
		_edition_status.text = "自动重启失败，请手动重启游戏：版本模式已保存、重启后生效" \
			+ ("，精细建筑会加载，但渲染器可能保持 Compatibility。" \
				if _pending_edition == "fine" else "。")
		_edition_restart_btn.visible = false


func _try_android_relaunch(method: String) -> bool:
	if not Engine.has_singleton("AndroidRuntime") \
			or not Engine.has_singleton("JavaClassWrapper"):
		return false
	var runtime: Variant = Engine.get_singleton("AndroidRuntime")
	var wrapper: Variant = Engine.get_singleton("JavaClassWrapper")
	if runtime == null or wrapper == null:
		return false
	var activity: Variant = runtime.getActivity()
	if activity == null or wrapper.get_exception() != null:
		return false
	var pkg := str(activity.getPackageName())
	var pm: Variant = activity.getPackageManager()
	if pm == null or wrapper.get_exception() != null:
		return false
	var intent: Variant = pm.getLaunchIntentForPackage(pkg)
	if intent == null or wrapper.get_exception() != null:
		return false
	intent.putExtra("command_line_params",
		PackedStringArray(["--rendering-method", method]))
	if wrapper.get_exception() != null:
		return false
	# NEW_TASK | CLEAR_TASK：以新任务栈 relaunch，配合 Godot 的
	# onNewGodotInstanceRequested 让新实例按新渲染器参数启动
	intent.addFlags(0x10000000 | 0x00008000)
	if wrapper.get_exception() != null:
		return false
	activity.startActivity(intent)
	return wrapper.get_exception() == null

# ---------- 音量（直调 settings.set_audio_param 持久化+双写，同时发信号） ----------

func _apply_audio_param(key: String, value: Variant) -> void:
	if _settings_ref != null and _settings_ref.has_method("set_audio_param"):
		_settings_ref.call("set_audio_param", key, value)
	else:
		# 未 bind 兜底：本次运行先写 ProjectSettings + audio.cfg 供 audio_manager 读
		ProjectSettings.set_setting("audio/" + key, value)
		var acfg := ConfigFile.new()
		acfg.load("user://audio.cfg") # 保留其他键，文件不存在时 load 失败也无妨
		acfg.set_value("audio", key, value)
		acfg.save("user://audio.cfg")
	audio_param_changed.emit(key, value)

func _on_master_changed(value: float) -> void:
	_master_value.text = "%d%%" % int(round(value))
	if not _refreshing:
		_apply_audio_param("master", value / 100.0)

func _on_sfx_changed(value: float) -> void:
	_sfx_value.text = "%d%%" % int(round(value))
	if not _refreshing:
		_apply_audio_param("sfx", value / 100.0)

func _on_ambient_changed(value: float) -> void:
	_ambient_value.text = "%d%%" % int(round(value))
	if not _refreshing:
		_apply_audio_param("ambient", value / 100.0)

func _on_mute_toggled(on: bool) -> void:
	if not _refreshing:
		_apply_audio_param("muted", on)

# ---------- 关于与更新：检测更新 + 更新日志 ----------

# ---------- 门卫彩蛋（直调 settings setter 持久化，同时发信号） ----------

func _on_guard_toggled(on: bool) -> void:
	if _refreshing:
		return
	if _settings_ref != null and _settings_ref.has_method("set_guard_easter_egg"):
		_settings_ref.call("set_guard_easter_egg", on) # 持久化 + ProjectSettings
	else:
		ProjectSettings.set_setting("guard_easter_egg/enabled", on) # 未 bind 兜底
	guard_easter_egg_toggled.emit(on)

static func _current_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", "")).strip_edges()

## 点「检测更新」：动态解析 update_checker 并调 check_update(true)（manual=true）。
## 无更新/有新版的提示与下载安装由 checker 负责（含已是最新+当前版本内容入口）；
## checker 尚未随包提供时只提示稍后，不崩。
func _on_update_check_pressed() -> void:
	update_check_requested.emit()
	var checker := _resolve_update_checker()
	if checker == null or not checker.has_method("check_update"):
		_update_status.text = "更新检测暂未就绪，请稍后再试"
		return
	_update_status.text = "正在检测更新…"
	_update_check_btn.disabled = true # 防连点重复弹窗，3 秒后恢复（结果由 checker 呈现）
	checker.call("check_update", true)
	if is_inside_tree():
		get_tree().create_timer(3.0).timeout.connect(func() -> void:
			if is_instance_valid(_update_check_btn):
				_update_check_btn.disabled = false)
	else:
		_update_check_btn.disabled = false

## 解析顺序：缓存 → /root/UpdateChecker（Autoload）→ 主场景下已挂的同名/同脚本节点
## → 动态加载脚本实例化（Node 挂到本面板下进树，RefCounted 直接持有）。
func _resolve_update_checker() -> Object:
	if _update_checker != null and is_instance_valid(_update_checker) \
			and _update_checker.has_method("check_update"):
		return _update_checker
	if is_inside_tree():
		var grouped := get_tree().get_first_node_in_group("update_checker")
		if grouped != null and grouped.has_method("check_update"):
			_update_checker = grouped
			return grouped
		var named := get_node_or_null("/root/UpdateChecker")
		if named != null and named.has_method("check_update"):
			_update_checker = named
			return named
		for n: Node in get_tree().root.get_children():
			if _is_update_checker(n):
				_update_checker = n
				return n
			for m: Node in n.get_children():
				if _is_update_checker(m):
					_update_checker = m
					return m
	# FileAccess 守卫防 ResourceLoader 缓存把已移除的脚本又实例化出来
	if FileAccess.file_exists(UPDATE_CHECKER_PATH) and ResourceLoader.exists(UPDATE_CHECKER_PATH):
		var script: Variant = load(UPDATE_CHECKER_PATH)
		if script is Script and (script as Script).can_instantiate():
			var inst: Variant = (script as Script).new()
			if inst is Object and (inst as Object).has_method("check_update"):
				if inst is Node and is_inside_tree():
					(inst as Node).name = "UpdateChecker"
					add_child(inst as Node) # 进树后 checker 才能发 HTTP/弹窗
				_update_checker = inst as Object
				return _update_checker
	return null

func _is_update_checker(n: Node) -> bool:
	if not n.has_method("check_update"):
		return false
	if n.name == "UpdateChecker":
		return true
	var s: Variant = n.get_script()
	return s is Script and (s as Script).resource_path == UPDATE_CHECKER_PATH

func _on_changelog_toggled() -> void:
	_changelog_box.visible = not _changelog_box.visible
	_changelog_btn.text = "更新日志 ▾" if _changelog_box.visible else "更新日志 ▸"
	if _changelog_box.visible:
		_rebuild_changelog()

## 列表显示各版本（版本号+日期，当前版本标记并默认展开），点条目展开/收起内容。
func _rebuild_changelog() -> void:
	while _changelog_box.get_child_count() > 0:
		var child := _changelog_box.get_child(0)
		_changelog_box.remove_child(child)
		child.queue_free()
	var entries := _load_changelog()
	if entries.is_empty():
		var empty := _make_label("暂无更新日志", 18, Color(1, 1, 1, 0.7))
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_changelog_box.add_child(empty)
		return
	var current := _normalize_version(_current_version())
	for item: Variant in entries:
		var entry := item as Dictionary
		var version := str(entry.get("version", ""))
		var date := str(entry.get("date", ""))
		var notes_text := str(entry.get("notes", ""))
		var is_current := not current.is_empty() \
			and _normalize_version(version) == current
		var bare := version.trim_prefix("v").trim_prefix("V")
		# 数字开头才加 v 前缀，「未发布（…）」类条目原样显示
		var base := ("v" + bare) if bare.length() > 0 and bare[0].is_valid_int() else bare
		if not date.is_empty():
			base += " · %s" % date
		if is_current:
			base += "（当前版本）"
		var header := Button.new()
		header.focus_mode = Control.FOCUS_NONE
		header.alignment = HORIZONTAL_ALIGNMENT_LEFT
		header.custom_minimum_size = Vector2(0, 54)
		header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_style_button(header, 21)
		if is_current:
			header.add_theme_color_override("font_color", Color(0.55, 0.85, 1.0))
			header.add_theme_color_override("font_hover_color", Color(0.55, 0.85, 1.0))
		_changelog_box.add_child(header)
		var notes := _make_label(
			notes_text if not notes_text.is_empty() else "（无详细说明）",
			18, Color(1, 1, 1, 0.85))
		notes.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		notes.visible = is_current # 当前版本默认展开，其余点击展开
		_changelog_box.add_child(notes)
		header.text = base + (" ▾" if notes.visible else " ▸")
		header.pressed.connect(_on_changelog_entry_pressed.bind(header, notes, base))

func _on_changelog_entry_pressed(header: Button, notes: Label, base: String) -> void:
	notes.visible = not notes.visible
	header.text = base + (" ▾" if notes.visible else " ▸")

static func _normalize_version(v: String) -> String:
	return v.strip_edges().trim_prefix("v").trim_prefix("V").strip_edges()

## 读 data/changelog.json 并归一化为 [{version, date, notes:String}]。
## 容错格式：顶层数组 [{version,date,notes}]；对象含 versions/changelog/releases/
## items/entries/history 数组；对象以版本号为键映射 {date,notes} 或 notes。
## notes 可为字符串或字符串数组；字段别名 ver/time/changes/content/description。
## 文件不存在/为空/解析失败一律返回空数组，由界面显示占位。
static func _load_changelog() -> Array:
	if not FileAccess.file_exists(CHANGELOG_PATH):
		return []
	var text := FileAccess.get_file_as_string(CHANGELOG_PATH)
	if text.strip_edges().is_empty():
		return []
	var json := JSON.new()
	if json.parse(text) != OK: # 静默失败，不打引擎 ERROR 免触发日志上报
		return []
	var parsed: Variant = json.data
	var raw: Array = []
	if parsed is Array:
		raw = parsed as Array
	elif parsed is Dictionary:
		var d := parsed as Dictionary
		for key: String in ["versions", "changelog", "releases", "items", "entries", "history"]:
			if d.get(key) is Array:
				raw = d[key] as Array
				break
		if raw.is_empty():
			for k: Variant in d.keys():
				var v: Variant = d[k]
				if v is Dictionary:
					var e := (v as Dictionary).duplicate()
					if not e.has("version"):
						e["version"] = str(k)
					raw.append(e)
				elif v is String or v is Array:
					raw.append({"version": str(k), "notes": v})
	var out: Array = []
	for item: Variant in raw:
		if item is Dictionary:
			var e := item as Dictionary
			var version := str(e.get("version", e.get("ver", e.get("name", "")))).strip_edges()
			if version.is_empty():
				continue
			var date := str(e.get("date", e.get("time", e.get("released_at", "")))).strip_edges()
			var notes_v: Variant = e.get("notes",
				e.get("changes", e.get("content", e.get("description", ""))))
			out.append({"version": version, "date": date, "notes": _notes_to_text(notes_v)})
		elif item is String and not (item as String).strip_edges().is_empty():
			out.append({"version": str(item).strip_edges(), "date": "", "notes": ""})
	return out

static func _notes_to_text(v: Variant) -> String:
	if v is Array:
		var lines: Array[String] = []
		for line: Variant in v as Array:
			var s := str(line).strip_edges()
			if not s.is_empty():
				lines.append(s if s.begins_with("•") or s.begins_with("-") else "• " + s)
		return "\n".join(lines)
	if v is Dictionary:
		var lines: Array[String] = []
		for k: Variant in (v as Dictionary).keys():
			lines.append("%s：%s" % [str(k), str((v as Dictionary)[k])])
		return "\n".join(lines)
	return str(v).strip_edges()

# ---------- 兼容性诊断（CompatibilityDiagnostics 采集/推荐，面板只呈现） ----------

## 运行检测：用 bind 保存的 settings 引用取帧率/画质档，实际 FPS 为
## Engine.get_frames_per_second() 检测时刻快照。结果整段显示报告文本，
## 复制/上报用的就是这同一份（所见即所报）。
func _on_diag_run_pressed() -> void:
	_run_diagnostic()
	_diag_status.text = "检测完成（实际 FPS 为检测时刻快照，非跑分）；可复制或上报完整报告"

func _run_diagnostic() -> String:
	var info := CompatibilityDiagnostics.collect(_settings_ref)
	_diag_report = CompatibilityDiagnostics.report_text(info)
	_diag_result.text = _diag_report
	compatibility_diagnostic_completed.emit(info)
	return _diag_report

func _ensure_diag_report() -> String:
	# 未先点检测就复制/上报时自动检测一次，不让按钮点了没反应
	return _diag_report if not _diag_report.is_empty() else _run_diagnostic()

func _on_diag_copy_pressed() -> void:
	DisplayServer.clipboard_set(_ensure_diag_report())
	_diag_status.text = "诊断报告已复制，可粘贴到反馈/聊天中发送"

## 上报诊断：整段报告作 upload_feedback(note) 的消息体（显式操作不受
## 自动上报开关限制；info() 在关开关时会被丢弃、extra 单值又限 512 字，
## 故不用 info 附文本）。会一并发送队列待传日志，文案先明示条数。
func _on_diag_upload_pressed() -> void:
	if _manual_upload_pending:
		_diag_status.text = "已有一次手动上传待回执，请等其结论后再上报诊断（避免诊断文本未入队）"
		return
	var lc := _log_center()
	if lc == null or not bool(lc.call("is_configured")):
		_diag_status.text = "此版本未配置日志上报，诊断未上报；可点「复制诊断报告」手动反馈"
		return
	var report := _ensure_diag_report()
	var pending: int = int(lc.call("pending_count"))
	_diag_status.text = "正在上报诊断…将一并发送待传日志共 %d 条（含本次诊断）" % (pending + 1)
	_diag_upload_pending = true
	_manual_upload_pending = true
	_diag_upload_btn.disabled = true
	var accepted := bool(lc.call("upload_feedback", report))
	if not accepted and _diag_upload_pending:
		# 正常失败路径会同步发 upload_finished 清标记；走到这里说明无回执，
		# 按未上报处理并恢复按钮，不假报成功
		_diag_upload_pending = false
		_manual_upload_pending = false
		_diag_upload_btn.disabled = false
		_diag_status.text = "诊断上报未成功（未入队），可复制报告手动反馈"

# ---------- 日志与反馈（直调 Autoload LogCenter，缺失时整区禁用不报错） ----------

func _log_center() -> Node:
	return get_node_or_null("/root/LogCenter") if is_inside_tree() else null

func _refresh_log_section() -> void:
	if _log_check == null:
		return
	var lc := _log_center()
	if lc == null or not bool(lc.call("is_configured")):
		_log_check.set_pressed_no_signal(false)
		_log_check.disabled = true
		_log_upload_btn.disabled = true
		_log_status.text = "此版本未配置日志上报"
		return
	_log_check.disabled = false
	_log_upload_btn.disabled = false
	var reporting := bool(lc.call("is_error_reporting_enabled"))
	_log_check.set_pressed_no_signal(reporting)
	var pending: int = int(lc.call("pending_count"))
	if pending > 0:
		_log_status.text = "待上传 %d 条（无网自动缓存补传，手动上传会一并发送）" % pending
	elif reporting:
		_log_status.text = "无待上传日志"
	else:
		_log_status.text = "自动上报已关闭，无待上传日志"

func _on_log_reporting_toggled(on: bool) -> void:
	if _refreshing:
		return
	var lc := _log_center()
	if lc != null:
		lc.call("set_error_reporting", on) # 关闭时 LogCenter 会清除待传队列（CR-15）
	log_reporting_toggled.emit(on)
	_refresh_log_section()
	_log_status.text = "已开启自动上报（默认开启，含每次启动日志）" if on \
		else "已关闭自动上报，待传队列已清除"

func _on_log_upload_pressed() -> void:
	log_upload_requested.emit()
	var lc := _log_center()
	if lc == null:
		_log_status.text = "此版本未配置日志上报"
		return
	if _manual_upload_pending:
		_log_status.text = "已有一次手动上传待回执，请等其结论后再上传"
		return
	# CR-15：手动上传会整队发送，先明示待传条数（含本次反馈条目）
	var pending: int = int(lc.call("pending_count"))
	_log_status.text = "正在上传…将一并发送待传日志共 %d 条（含本次反馈）" % (pending + 1)
	_manual_upload_pending = true
	var accepted := bool(lc.call("upload_feedback"))
	if not accepted and _manual_upload_pending:
		_manual_upload_pending = false # 无回执的失败，恢复可点状态

func _on_log_upload_finished(success: bool, detail: String) -> void:
	_refresh_log_section() # 成功/失败都刷新待传条数，再显示本次结论
	_log_status.text = detail
	_manual_upload_pending = false
	if _diag_upload_pending:
		_diag_upload_pending = false
		if _diag_upload_btn != null:
			_diag_upload_btn.disabled = false
		_diag_status.text = ("诊断上报成功：" if success else "诊断上报未成功：") + detail

# ---------- 界面构建 ----------

func _build_toggle_button() -> void:
	# 右上角，112×56，距右/上边缘 16px：避开 HUD 右下按钮组与顶部中央位置名
	var btn := Button.new()
	btn.name = "SettingsButton"
	btn.text = "设置"
	btn.focus_mode = Control.FOCUS_NONE
	btn.anchor_left = 1.0
	btn.anchor_right = 1.0
	btn.offset_left = -128
	btn.offset_top = 16
	btn.offset_right = -16
	btn.offset_bottom = 72
	_style_button(btn, 25)
	btn.pressed.connect(toggle_panel)
	add_child(btn)

func _build_panel() -> void:
	_root = Control.new()
	_root.name = "SettingsRoot"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.visible = false
	add_child(_root)
	# 半透明遮罩：挡住面板外触摸，点遮罩关闭
	var mask := ColorRect.new()
	mask.color = Color(0, 0, 0, 0.45)
	mask.set_anchors_preset(Control.PRESET_FULL_RECT)
	mask.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			var click := event as InputEventMouseButton
			if click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
				_root.visible = false)
	_root.add_child(mask)
	# 居中面板 720×640（设计分辨率 1280×720，stretch expand 下四边留空）
	var panel := PanelContainer.new()
	panel.anchor_left = 0.5
	panel.anchor_top = 0.5
	panel.anchor_right = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -360
	panel.offset_top = -320
	panel.offset_right = 360
	panel.offset_bottom = 320
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color(0.04, 0.06, 0.10, 0.92)
	panel_style.corner_radius_top_left = 24
	panel_style.corner_radius_top_right = 24
	panel_style.corner_radius_bottom_left = 24
	panel_style.corner_radius_bottom_right = 24
	panel_style.border_color = Color(1, 1, 1, 0.25)
	panel_style.border_width_left = 2
	panel_style.border_width_top = 2
	panel_style.border_width_right = 2
	panel_style.border_width_bottom = 2
	panel_style.content_margin_left = 24
	panel_style.content_margin_right = 24
	panel_style.content_margin_top = 18
	panel_style.content_margin_bottom = 18
	panel_style.shadow_color = Color(0, 0, 0, 0.5)
	panel_style.shadow_size = 12
	panel_style.shadow_offset = Vector2(0, 4)
	panel.add_theme_stylebox_override("panel", panel_style)
	_root.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	panel.add_child(vbox)
	# 标题行：设置 + 关闭按钮
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	vbox.add_child(header)
	var title := _make_label("设置", 30)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(title)
	var close_btn := Button.new()
	close_btn.text = "关闭"
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.custom_minimum_size = Vector2(104, 54)
	_style_button(close_btn, 23)
	close_btn.pressed.connect(func() -> void: _root.visible = false)
	header.add_child(close_btn)
	vbox.add_child(_make_separator())

	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.get_v_scroll_bar().custom_minimum_size = Vector2(14, 0) # 加宽滚动条方便触摸
	vbox.add_child(_scroll)
	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 14)
	_scroll.add_child(content)

	# 1. 帧率
	content.add_child(_make_section("帧率"))
	var fps_row := _make_option_row(content)
	for i: int in range(GameSettings.FPS_TIERS.size()):
		var value: int = int(GameSettings.FPS_TIERS[i])
		_fps_values.append(value)
		var btn: Button = _add_option(fps_row, "%d" % value)
		btn.toggled.connect(_on_fps_toggled.bind(value))
		_fps_buttons.append(btn)
	_hint_label = _make_label("", 16, Color(1, 1, 1, 0.7))
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(_hint_label)
	content.add_child(_make_separator())

	# 2. 画质档位 + 逐项参数
	content.add_child(_make_section("画质"))
	var quality_row := _make_option_row(content)
	for i: int in range(GameSettings.QUALITY_NAMES.size()):
		var mode: int = i
		var btn: Button = _add_option(quality_row, str(GameSettings.QUALITY_NAMES[i]))
		btn.toggled.connect(_on_quality_toggled.bind(mode))
		_quality_buttons.append(btn)
	_auto_status_label = _make_label("", 17, Color(0.65, 0.85, 1.0))
	_auto_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_auto_status_label.visible = false
	content.add_child(_auto_status_label)
	var quality_table := _make_label(GameSettings.preset_table_text(),
		15, Color(1, 1, 1, 0.62))
	quality_table.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(quality_table)
	content.add_child(_make_label("改动下方任一参数将自动切换为「自定义」", 16, Color(1, 1, 1, 0.7)))

	var render_parts: Array = _add_slider_param(content, "渲染缩放", 50.0, 100.0, 5.0)
	_render_slider = render_parts[0] as HSlider
	_render_value = render_parts[1] as Label
	_render_slider.value_changed.connect(_on_render_changed)

	var shadow_parts: Array = _add_option_param(content, "阴影", SHADOW_NAMES)
	_shadow_buttons = shadow_parts[0] as Array[Button]
	_shadow_value = shadow_parts[1] as Label
	for i: int in range(_shadow_buttons.size()):
		var level: int = i
		_shadow_buttons[i].toggled.connect(_on_shadow_toggled.bind(level))

	var npc_parts: Array = _add_slider_param(content, "路人数量", 0.0, 60.0, 1.0)
	_npc_slider = npc_parts[0] as HSlider
	_npc_value = npc_parts[1] as Label
	_npc_slider.value_changed.connect(_on_npc_changed)

	var aa_parts: Array = _add_option_param(content, "抗锯齿", AA_NAMES)
	_aa_buttons = aa_parts[0] as Array[Button]
	_aa_value = aa_parts[1] as Label
	for i: int in range(_aa_buttons.size()):
		var mode: int = i
		_aa_buttons[i].toggled.connect(_on_aa_toggled.bind(mode))

	var view_parts: Array = _add_slider_param(content, "可视距离", 150.0, 600.0, 1.0)
	_view_slider = view_parts[0] as HSlider
	_view_value = view_parts[1] as Label
	_view_slider.value_changed.connect(_on_view_changed)

	var tree_parts: Array = _add_slider_param(content, "树木密度", 0.0, 100.0, 1.0)
	_tree_slider = tree_parts[0] as HSlider
	_tree_value = tree_parts[1] as Label
	_tree_slider.value_changed.connect(_on_tree_changed)

	var texture_parts: Array = _add_option_param(content, "贴图质量", TEXTURE_NAMES)
	_texture_buttons = texture_parts[0] as Array[Button]
	_texture_value = texture_parts[1] as Label
	for i: int in range(_texture_buttons.size()):
		var level: int = i
		_texture_buttons[i].toggled.connect(_on_texture_toggled.bind(level))
	content.add_child(_make_separator())

	# 3. 天气
	content.add_child(_make_section("天气"))
	var weather_row := _make_option_row(content)
	for i: int in range(WEATHER_KEYS.size()):
		var key: String = WEATHER_KEYS[i]
		var btn: Button = _add_option(weather_row, WEATHER_NAMES[i])
		btn.toggled.connect(_on_weather_toggled.bind(key))
		_weather_buttons.append(btn)
	content.add_child(_make_separator())

	# 3b. 路灯：自动（随昼夜，夜晚亮）/常开/常关
	content.add_child(_make_section("路灯"))
	var streetlight_row := _make_option_row(content)
	for i: int in range(STREETLIGHT_KEYS.size()):
		var mode: String = STREETLIGHT_KEYS[i]
		var btn: Button = _add_option(streetlight_row, STREETLIGHT_NAMES[i])
		btn.toggled.connect(_on_streetlight_toggled.bind(mode))
		_streetlight_buttons.append(btn)
	var streetlight_note := _make_label("自动：夜晚自动亮灯、白天熄灭；开/关为常开/常关，立即生效。", 16, Color(1, 1, 1, 0.7))
	streetlight_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(streetlight_note)
	content.add_child(_make_separator())

	# 3c. 人物模型：真实人物/Q版回滚开关，重启生效
	content.add_child(_make_section("人物模型"))
	var character_row := _make_option_row(content)
	for i: int in range(CHARACTER_KEYS.size()):
		var model: String = CHARACTER_KEYS[i]
		var btn: Button = _add_option(character_row, CHARACTER_NAMES[i])
		btn.toggled.connect(_on_character_toggled.bind(model))
		_character_buttons.append(btn)
	_character_status = _make_label("切换后重启游戏生效。回滚：选「Q版人物」→重启游戏，即恢复旧版 Q 版人物（备份保留，无需重装）；想再用真实人物选回「真实人物」重启即可。", 16, Color(1, 1, 1, 0.7))
	_character_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(_character_status)
	content.add_child(_make_separator())

	# 3c2. 版本模式：单安装包标准版（默认）/精细版，切换保存后重启生效
	content.add_child(_make_section("版本模式"))
	var edition_row := _make_option_row(content)
	for i: int in range(EDITION_KEYS.size()):
		var edition: String = EDITION_KEYS[i]
		var ebtn: Button = _add_option(edition_row, EDITION_NAMES[i])
		ebtn.toggled.connect(_on_edition_toggled.bind(edition))
		_edition_buttons.append(ebtn)
	_edition_status = _make_label("", 16, Color(1, 1, 1, 0.7))
	_edition_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(_edition_status)
	_edition_restart_btn = Button.new()
	_edition_restart_btn.text = "立即重启"
	_edition_restart_btn.focus_mode = Control.FOCUS_NONE
	_edition_restart_btn.custom_minimum_size = Vector2(0, 58)
	_style_button(_edition_restart_btn, 23)
	_edition_restart_btn.visible = false
	_edition_restart_btn.pressed.connect(_on_edition_restart_pressed)
	content.add_child(_edition_restart_btn)
	content.add_child(_make_separator())

	# 3d. 音量：总音量/音效/环境音滑杆 + 静音开关
	content.add_child(_make_section("音量"))
	var master_parts: Array = _add_slider_param(content, "总音量", 0.0, 100.0, 1.0)
	_master_slider = master_parts[0] as HSlider
	_master_value = master_parts[1] as Label
	_master_slider.value_changed.connect(_on_master_changed)
	var sfx_parts: Array = _add_slider_param(content, "音效", 0.0, 100.0, 1.0)
	_sfx_slider = sfx_parts[0] as HSlider
	_sfx_value = sfx_parts[1] as Label
	_sfx_slider.value_changed.connect(_on_sfx_changed)
	var ambient_parts: Array = _add_slider_param(content, "环境音", 0.0, 100.0, 1.0)
	_ambient_slider = ambient_parts[0] as HSlider
	_ambient_value = ambient_parts[1] as Label
	_ambient_slider.value_changed.connect(_on_ambient_changed)
	_mute_check = CheckButton.new()
	_mute_check.text = "静音"
	_mute_check.focus_mode = Control.FOCUS_NONE
	_mute_check.custom_minimum_size = Vector2(0, 56)
	_mute_check.add_theme_font_override("font", WB.system_font())
	_mute_check.add_theme_font_size_override("font_size", 23)
	_mute_check.add_theme_color_override("font_color", Color.WHITE)
	_mute_check.add_theme_color_override("font_hover_color", Color.WHITE)
	_mute_check.add_theme_color_override("font_pressed_color", Color.WHITE)
	_mute_check.add_theme_color_override("font_hover_pressed_color", Color.WHITE)
	_mute_check.add_theme_color_override("font_focus_color", Color.WHITE)
	_mute_check.toggled.connect(_on_mute_toggled)
	content.add_child(_mute_check)
	content.add_child(_make_separator())

	# 4. FPS 性能悬浮窗
	content.add_child(_make_section("性能"))
	_perf_check = CheckButton.new()
	_perf_check.text = "FPS 性能悬浮窗"
	_perf_check.focus_mode = Control.FOCUS_NONE
	_perf_check.custom_minimum_size = Vector2(0, 56)
	_perf_check.add_theme_font_override("font", WB.system_font())
	_perf_check.add_theme_font_size_override("font_size", 23)
	_perf_check.add_theme_color_override("font_color", Color.WHITE)
	_perf_check.add_theme_color_override("font_hover_color", Color.WHITE)
	_perf_check.add_theme_color_override("font_pressed_color", Color.WHITE)
	_perf_check.add_theme_color_override("font_hover_pressed_color", Color.WHITE)
	_perf_check.add_theme_color_override("font_focus_color", Color.WHITE)
	_perf_check.toggled.connect(_on_perf_toggled)
	content.add_child(_perf_check)
	content.add_child(_make_separator())

	# 4a. 门卫追逃学彩蛋：出校门门卫追赶抓回，默认开，可关自由探索
	content.add_child(_make_section("彩蛋"))
	_guard_check = CheckButton.new()
	_guard_check.text = "门卫追逃学彩蛋（默认开启）"
	_guard_check.focus_mode = Control.FOCUS_NONE
	_guard_check.custom_minimum_size = Vector2(0, 56)
	_guard_check.add_theme_font_override("font", WB.system_font())
	_guard_check.add_theme_font_size_override("font_size", 23)
	_guard_check.add_theme_color_override("font_color", Color.WHITE)
	_guard_check.add_theme_color_override("font_hover_color", Color.WHITE)
	_guard_check.add_theme_color_override("font_pressed_color", Color.WHITE)
	_guard_check.add_theme_color_override("font_hover_pressed_color", Color.WHITE)
	_guard_check.add_theme_color_override("font_focus_color", Color.WHITE)
	_guard_check.toggled.connect(_on_guard_toggled)
	content.add_child(_guard_check)
	var guard_note := _make_label("开启：出校门会被门卫追赶抓回出生点（跑步/电车/汽车/飞行都会追，约 5 秒抓到）；关闭：出校门自由探索。立即生效。", 16, Color(1, 1, 1, 0.7))
	guard_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(guard_note)
	content.add_child(_make_separator())

	# 4b. 关于与更新：当前版本 + 检测更新 + 更新日志（点击展开各版本内容）
	content.add_child(_make_section("关于与更新"))
	_version_label = _make_label("当前版本 v%s" % _current_version(), 20, Color(1, 1, 1, 0.85))
	content.add_child(_version_label)
	_update_check_btn = Button.new()
	_update_check_btn.text = "检测更新"
	_update_check_btn.focus_mode = Control.FOCUS_NONE
	_update_check_btn.custom_minimum_size = Vector2(0, 58)
	_style_button(_update_check_btn, 23)
	_update_check_btn.pressed.connect(_on_update_check_pressed)
	content.add_child(_update_check_btn)
	_update_status = _make_label("", 16, Color(1, 1, 1, 0.7))
	_update_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(_update_status)
	_changelog_btn = Button.new()
	_changelog_btn.text = "更新日志 ▸"
	_changelog_btn.focus_mode = Control.FOCUS_NONE
	_changelog_btn.custom_minimum_size = Vector2(0, 58)
	_style_button(_changelog_btn, 23)
	_changelog_btn.pressed.connect(_on_changelog_toggled)
	content.add_child(_changelog_btn)
	_changelog_box = VBoxContainer.new()
	_changelog_box.add_theme_constant_override("separation", 8)
	_changelog_box.visible = false
	content.add_child(_changelog_box)
	content.add_child(_make_separator())

	# 4c. 兼容性诊断：运行检测看本机结论/推荐，可复制报告或上报日志中心
	content.add_child(_make_section("兼容性诊断"))
	var diag_note := _make_label("检测设备型号、系统、GPU、内存、刷新率、当前变体与渲染器（标准版/高画质版 Vulkan 是否正常）、帧率与画质，并给出推荐变体/画质/帧率档。推荐为启发式判断，非真机保证，不会自动改你的设置。", 16, Color(1, 1, 1, 0.7))
	diag_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(diag_note)
	var diag_run_btn := Button.new()
	diag_run_btn.text = "运行兼容性检测"
	diag_run_btn.focus_mode = Control.FOCUS_NONE
	diag_run_btn.custom_minimum_size = Vector2(0, 58)
	_style_button(diag_run_btn, 23)
	diag_run_btn.pressed.connect(_on_diag_run_pressed)
	content.add_child(diag_run_btn)
	_diag_result = _make_label("尚未检测，点上方按钮查看本机兼容结论。", 18, Color(1, 1, 1, 0.9))
	_diag_result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(_diag_result)
	var diag_row := HBoxContainer.new()
	diag_row.add_theme_constant_override("separation", 10)
	content.add_child(diag_row)
	_diag_copy_btn = Button.new()
	_diag_copy_btn.text = "复制诊断报告"
	_diag_copy_btn.focus_mode = Control.FOCUS_NONE
	_diag_copy_btn.custom_minimum_size = Vector2(0, 58)
	_diag_copy_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_button(_diag_copy_btn, 21)
	_diag_copy_btn.pressed.connect(_on_diag_copy_pressed)
	diag_row.add_child(_diag_copy_btn)
	_diag_upload_btn = Button.new()
	_diag_upload_btn.text = "上报诊断到日志中心"
	_diag_upload_btn.focus_mode = Control.FOCUS_NONE
	_diag_upload_btn.custom_minimum_size = Vector2(0, 58)
	_diag_upload_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_button(_diag_upload_btn, 21)
	_diag_upload_btn.pressed.connect(_on_diag_upload_pressed)
	diag_row.add_child(_diag_upload_btn)
	_diag_status = _make_label("", 16, Color(1, 1, 1, 0.7))
	_diag_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(_diag_status)
	content.add_child(_make_separator())

	# 5. 日志与反馈：自动上报开关（默认开，含启动日志）+ 手动上传
	content.add_child(_make_section("日志与反馈"))
	_log_check = CheckButton.new()
	_log_check.text = "自动上报日志（默认开启）"
	_log_check.focus_mode = Control.FOCUS_NONE
	_log_check.custom_minimum_size = Vector2(0, 56)
	_log_check.add_theme_font_override("font", WB.system_font())
	_log_check.add_theme_font_size_override("font_size", 23)
	_log_check.add_theme_color_override("font_color", Color.WHITE)
	_log_check.add_theme_color_override("font_hover_color", Color.WHITE)
	_log_check.add_theme_color_override("font_pressed_color", Color.WHITE)
	_log_check.add_theme_color_override("font_hover_pressed_color", Color.WHITE)
	_log_check.add_theme_color_override("font_focus_color", Color.WHITE)
	_log_check.toggled.connect(_on_log_reporting_toggled)
	content.add_child(_log_check)
	_log_upload_btn = Button.new()
	_log_upload_btn.text = "上传日志 / 反馈问题"
	_log_upload_btn.focus_mode = Control.FOCUS_NONE
	_log_upload_btn.custom_minimum_size = Vector2(0, 58)
	_style_button(_log_upload_btn, 23)
	_log_upload_btn.pressed.connect(_on_log_upload_pressed)
	content.add_child(_log_upload_btn)
	_log_status = _make_label("", 16, Color(1, 1, 1, 0.7))
	_log_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(_log_status)
	# CR-15：如实描述上报内容——默认开、启动日志、持久安装 ID 哈希、设备型号、关开关清队列
	var privacy_note := _make_label("开启时（默认开启）每次启动会发送一条启动日志，错误/警告也会自动上报；每条包含持久安装 ID 的哈希（跨会话可关联同一安装，卸载重装后变化）、设备型号、系统与游戏版本、时间，手动反馈另附玩家坐标、画质/帧率/天气等排障数据。不含账号、手机号等信息。关闭开关会清除尚未发送的日志队列；手动上传会一并发送队列中待传的日志。", 16, Color(1, 1, 1, 0.7))
	privacy_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(privacy_note)

## 一行等宽大按钮的容器（自带 ButtonGroup 保证单选）
func _make_option_row(parent: Container) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	parent.add_child(row)
	return row

func _add_option(row: HBoxContainer, text: String) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.toggle_mode = true
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(0, 58) # 触屏大按钮
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if row.get_child_count() > 0:
		btn.button_group = (row.get_child(0) as Button).button_group
	else:
		btn.button_group = ButtonGroup.new()
	_style_button(btn, 23)
	row.add_child(btn)
	return btn

## 滑杆参数行：名称 + 滑杆 + 当前数值，返回 [HSlider, Label]
func _add_slider_param(parent: Container, param_name: String,
		min_value: float, max_value: float, step: float) -> Array:
	var row := _make_param_row(parent, param_name)
	var slider := HSlider.new()
	slider.min_value = min_value
	slider.max_value = max_value
	slider.step = step
	slider.focus_mode = Control.FOCUS_NONE
	slider.custom_minimum_size = Vector2(0, 56)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_style_slider(slider)
	row.add_child(slider)
	var value_label := _make_value_label(row)
	return [slider, value_label]

## 选项参数行：名称 + 一组单选按钮 + 当前数值，返回 [Array[Button], Label]
func _add_option_param(parent: Container, param_name: String,
		names: Array[String]) -> Array:
	var row := _make_param_row(parent, param_name)
	var options := HBoxContainer.new()
	options.add_theme_constant_override("separation", 8)
	options.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(options)
	var buttons: Array[Button] = []
	for i: int in range(names.size()):
		buttons.append(_add_option(options, names[i]))
	var value_label := _make_value_label(row)
	return [buttons, value_label]

func _make_param_row(parent: Container, param_name: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)
	var name_label := _make_label(param_name, 22)
	name_label.custom_minimum_size = Vector2(118, 0)
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(name_label)
	return row

func _make_value_label(row: HBoxContainer) -> Label:
	var label := _make_label("", 22, Color(0.75, 0.88, 1.0))
	label.custom_minimum_size = Vector2(104, 0)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)
	return label

func _make_section(text: String) -> Label:
	return _make_label(text, 25, Color(0.55, 0.78, 1.0))

func _make_label(text: String, font_size: int, color: Color = Color.WHITE) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_override("font", WB.system_font())
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE # 不挡滚动拖动
	return label

func _make_separator() -> HSeparator:
	var sep := HSeparator.new()
	var line := StyleBoxLine.new()
	line.color = Color(1, 1, 1, 0.18)
	line.thickness = 1
	sep.add_theme_stylebox_override("separator", line)
	return sep

## 与 HUD 一致的半透明深色按钮；选中态（toggle 的 pressed 样式）用更亮的蓝区分
func _style_button(btn: Button, font_size: int) -> void:
	btn.add_theme_font_override("font", WB.system_font())
	btn.add_theme_font_size_override("font_size", font_size)
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.add_theme_color_override("font_pressed_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_pressed_color", Color.WHITE)
	btn.add_theme_color_override("font_focus_color", Color.WHITE)
	btn.add_theme_stylebox_override("normal", _button_style(Color(0.05, 0.08, 0.12, 0.55)))
	btn.add_theme_stylebox_override("hover", _button_style(Color(0.10, 0.16, 0.24, 0.65)))
	btn.add_theme_stylebox_override("pressed", _button_style(Color(0.16, 0.42, 0.78, 0.95)))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())

func _button_style(bg: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.corner_radius_top_left = 16
	s.corner_radius_top_right = 16
	s.corner_radius_bottom_left = 16
	s.corner_radius_bottom_right = 16
	s.border_color = Color(1, 1, 1, 0.35)
	s.border_width_left = 2
	s.border_width_top = 2
	s.border_width_right = 2
	s.border_width_bottom = 2
	return s

## 加粗滑杆轨道 + 大号圆形滑块，方便触摸拖动
func _style_slider(slider: HSlider) -> void:
	var track := StyleBoxFlat.new()
	track.bg_color = Color(1, 1, 1, 0.18)
	track.corner_radius_top_left = 8
	track.corner_radius_top_right = 8
	track.corner_radius_bottom_left = 8
	track.corner_radius_bottom_right = 8
	track.content_margin_top = 8
	track.content_margin_bottom = 8
	slider.add_theme_stylebox_override("slider", track)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.16, 0.42, 0.78, 0.95)
	fill.corner_radius_top_left = 8
	fill.corner_radius_top_right = 8
	fill.corner_radius_bottom_left = 8
	fill.corner_radius_bottom_right = 8
	fill.content_margin_top = 8
	fill.content_margin_bottom = 8
	slider.add_theme_stylebox_override("grabber_area", fill)
	slider.add_theme_stylebox_override("grabber_area_highlight", fill)
	var grabber := _make_grabber_icon()
	slider.add_theme_icon_override("grabber", grabber)
	slider.add_theme_icon_override("grabber_highlight", grabber)

func _make_grabber_icon() -> ImageTexture:
	var size: int = 36
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var center: float = float(size - 1) / 2.0
	for y: int in range(size):
		for x: int in range(size):
			var dx: float = float(x) - center
			var dy: float = float(y) - center
			var dist: float = sqrt(dx * dx + dy * dy)
			if dist <= center - 2.0:
				img.set_pixel(x, y, Color(0.35, 0.62, 0.95))
			elif dist <= center:
				img.set_pixel(x, y, Color(1, 1, 1, 0.9))
	return ImageTexture.create_from_image(img)

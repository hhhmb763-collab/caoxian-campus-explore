class_name SettingsPanel
extends CanvasLayer
## 设置面板：右上角「设置」按钮开关，半透明遮罩 + 居中滚动面板。
## 内容：帧率五档、画质五档 + 逐项参数（改任一项发 custom_param_changed，
## 协调者切自定义后回 bind 刷新档位显示）、天气五档、FPS 性能悬浮窗开关、
## 日志与反馈（错误上报开关 + 手动上传，M4 子 Agent E）。
## 本面板只发信号，不直接改 GameSettings；协调者统一应用 + 持久化后回 bind()。
## 例外：日志区直接调 Autoload LogCenter（自带持久化），同时发信号供协调者监听。
## 集成方式：var panel := SettingsPanel.new(); add_child(panel); panel.bind(settings)
## 并连接下方信号。

signal fps_changed(value: int)
signal quality_mode_changed(mode: int) # 0低 1中 2高 3自动 4自定义
signal custom_param_changed(key: String, value: Variant) # render_scale/shadow_level/npc_cap/aa_mode/view_distance/tree_density/texture_quality
signal perf_overlay_toggled(on: bool)
signal weather_changed(name: String) # sunny/cloudy/rain/snow/storm
signal log_reporting_toggled(on: bool) # 错误日志自动上报开关（默认开）
signal log_upload_requested # 玩家点「上传日志/反馈问题」
signal opened ## CR-05 模态互斥:集成方收到后关地图

const WEATHER_KEYS: Array[String] = ["sunny", "cloudy", "rain", "snow", "storm"]
const WEATHER_NAMES: Array[String] = ["大晴天", "多云", "雨天", "下雪", "打雷"]
const SHADOW_NAMES: Array[String] = ["关", "低", "高"]
const AA_NAMES: Array[String] = ["关", "MSAA 2x", "MSAA 4x"] # FXAA 在 Compatibility 下不支持，已移除
const TEXTURE_NAMES: Array[String] = ["低", "中", "高"]

var _root: Control # 遮罩 + 面板，关闭时整体隐藏
var _refreshing := false # bind 刷新期间屏蔽信号回环（双保险，控件本身也用 no_signal 设置）

var _fps_values: Array[int] = []
var _fps_buttons: Array[Button] = []
var _hint_label: Label
var _cur_fps: int = 60 # 打开面板时刷新提示用（档位+刷新率）
var _quality_buttons: Array[Button] = []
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

func _init() -> void:
	layer = 20
	_build_panel()
	_build_toggle_button() # 最后添加，保证在遮罩之上，面板打开时也能点它关闭
	# 未 bind 前先按 GameSettings 默认值显示，避免面板初值为空
	_refresh(60, 3, "sunny", false, 0.8, 1, 25, 1, 420.0, 0.8, 1)

## 用 settings 当前值刷新全部控件，不触发任何信号。
func bind(settings: GameSettings) -> void:
	if settings == null:
		return
	_refresh(settings.fps, settings.quality_mode, settings.weather,
		settings.perf_overlay, settings.render_scale, settings.shadow_level,
		settings.npc_cap, settings.aa_mode, settings.view_distance,
		settings.tree_density_val, settings.texture_quality)

func _ready() -> void:
	var lc := _log_center()
	if lc != null and lc.has_signal("upload_finished"):
		lc.upload_finished.connect(_on_log_upload_finished)
	_refresh_log_section()

func toggle_panel() -> void:
	_root.visible = not _root.visible
	if _root.visible:
		opened.emit() # CR-05 通知集成方关地图
		_hint_label.text = GameSettings.refresh_rate_hint(_cur_fps)
		_refresh_log_section()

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
		view_distance: float, tree_density: float, texture_quality: int) -> void:
	_refreshing = true
	_cur_fps = fps
	_hint_label.text = GameSettings.refresh_rate_hint(fps)
	var fps_index: int = _fps_values.find(fps)
	_select(_fps_buttons, fps_index if fps_index >= 0 else 2) # 未知档位按默认 60 显示
	_select(_quality_buttons, clampi(quality_mode, 0, 4))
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
	# CR-15：手动上传会整队发送，先明示待传条数（含本次反馈条目）
	var pending: int = int(lc.call("pending_count"))
	_log_status.text = "正在上传…将一并发送待传日志共 %d 条（含本次反馈）" % (pending + 1)
	lc.call("upload_feedback")

func _on_log_upload_finished(_success: bool, detail: String) -> void:
	_refresh_log_section() # 成功/失败都刷新待传条数，再显示本次结论
	_log_status.text = detail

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

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.get_v_scroll_bar().custom_minimum_size = Vector2(14, 0) # 加宽滚动条方便触摸
	vbox.add_child(scroll)
	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 14)
	scroll.add_child(content)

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

class_name MainMenu
extends CanvasLayer
## 游戏主界面 + 暂停菜单 + 关于页（纯 UI 层，不碰玩家/相机/暂停状态）。
## 启动主界面：半透明竖向渐变遮罩（单张 4×256 GradientTexture2D，一次生成、
## 无 shader/无逐帧开销）压暗上下、中间透亮，背景校园环绕镜头可见；
## 中间上方大字标题 + 版本号行 + 开始游戏/联机/设置/关于四个触屏大按钮。
## 暂停模式：继续游戏/联机/设置/返回主界面。关于页为内部面板（介绍/版本/
## 更新日志入口/GitHub 仓库/返回），返回回到进入关于前的模式（主界面或暂停）。
## layer=15：盖住 HUD(10)/侧边按钮(11)，低于设置面板(20)——从菜单点「设置」
## 或关于页点「更新日志」时设置面板盖在本层之上，关闭后自动回到原模式，
## 故 settings_requested/changelog_requested 不改变本层显隐。
## process_mode=ALWAYS：协调者若用 get_tree().paused=true 暂停，暂停菜单按钮仍可点。
## 状态转换约定（协调者接信号时可再覆盖，本层先行切换保证独立可用）：
## 开始游戏先 hide_all() 再发 start_requested；继续游戏先 hide_all() 再发
## resume_requested；返回主界面先 show_menu() 再发 return_to_menu_requested。
## 集成方式：var menu := MainMenu.new(); add_child(menu)
## menu.setup("v0.2.0 · 标准版") # 版本+变体文案由协调者传入
## 并连接下方信号；ui_clicked 接点击音（每个按钮按下都会先发）。
## 实例化后默认处于主界面模式（show_menu 状态），截图/直达游戏时调 hide_all()。

signal start_requested ## 主界面「开始游戏」（本层已先 hide_all）
signal settings_requested ## 主界面/暂停「设置」（本层保持打开，设置面板盖在其上）
signal changelog_requested ## 关于页「查看更新日志」（本层保持打开，同上）
signal multiplayer_requested ## 主界面/暂停「联机」（本层保持打开，联机面板 layer18 盖其上，关面板回菜单）
signal resume_requested ## 暂停「继续游戏」（本层已先 hide_all）
signal return_to_menu_requested ## 暂停「返回主界面」（本层已先 show_menu）
signal ui_clicked ## 任一按钮按下（集成方播 UI 点击音，先于具体信号发出）

const REPO_URL := "https://github.com/hhhmb763-collab/caoxian-campus-explore"
const TITLE_TEXT := "曹县校园探索"
const ABOUT_TEXT := "按真实比例（427×326 米，1 单位 = 1 米）还原的曹县高级技工学校校园探索游戏。\n\n自由步行、疾跑、跳跃与飞行，14 栋建筑可进入（教室、宿舍、食堂、艺体楼……），有学生路人 NPC、昼夜与天气、小电车/汽车/直升机驾驶、地图传送与校园打卡。\n\n操作：左下摇杆移动（推满疾跑），拖动屏幕右侧转视角；驾驶时摇杆控制油门与转向。画质与帧率可在「设置」中切换，卡顿时手动调低即可。"

enum Mode { HIDDEN, MENU, PAUSE, ABOUT }

var _mode: int = Mode.MENU
var _about_return_mode: int = Mode.MENU # 关于页「返回」回到哪个模式
var _version_text: String = ""

var _root: Control # 渐变遮罩 + 内容，hide_all 时整体隐藏并挡住下层输入
var _margin: MarginContainer # 安全区 + 基础边距（随窗口尺寸/刘海内缩调整）
var _menu_box: VBoxContainer
var _pause_box: VBoxContainer
var _about_panel: PanelContainer
var _title_label: Label
var _pause_title_label: Label
var _version_label: Label
var _about_version_label: Label
var _big_buttons: Array[Button] = [] # 主界面+暂停的大按钮，随分辨率缩放尺寸
var _about_buttons: Array[Button] = []

func _init() -> void:
	layer = 15
	process_mode = Node.PROCESS_MODE_ALWAYS # 暂停树时菜单仍可交互
	_version_text = _default_version_text()
	_build()
	_refresh_mode()

func _ready() -> void:
	get_viewport().size_changed.connect(_apply_layout)
	_apply_layout()

## 传入当前版本+变体文案，如 "v0.2.0 · 标准版" / "v0.2.0 · 高画质版"。
## 传空字符串则回退到 project.godot 版本号 + 按渲染器判断的变体名。
func setup(version_text: String) -> void:
	set_version_text(version_text)

func set_version_text(version_text: String) -> void:
	_version_text = version_text.strip_edges()
	if _version_text.is_empty():
		_version_text = _default_version_text()
	_version_label.text = _version_text
	_about_version_label.text = "当前版本：%s" % _version_text

## 主界面模式（启动/从暂停返回时）。
func show_menu() -> void:
	_mode = Mode.MENU
	_refresh_mode()

## 暂停菜单模式（游戏内调出；是否暂停场景树由协调者决定）。
func show_pause() -> void:
	_mode = Mode.PAUSE
	_refresh_mode()

## 关于页（外部调出/截图用；返回回到当前模式，主界面或暂停）。
func show_about() -> void:
	_about_return_mode = _mode if _mode in [Mode.MENU, Mode.PAUSE] else Mode.MENU
	_mode = Mode.ABOUT
	_refresh_mode()

## 全部隐藏（开始/继续游戏后），下层 HUD 与玩家输入恢复。
func hide_all() -> void:
	_mode = Mode.HIDDEN
	_refresh_mode()

## 主界面/暂停/关于任一打开时为 true（协调者模态互斥、返回键链判断用）。
func is_open() -> bool:
	return _mode != Mode.HIDDEN

## 安卓返回键/Esc 的内部处理：关于页退回上一模式、暂停菜单继续游戏，
## 均返回 true 表示已消费；主界面/已隐藏返回 false，交协调者决定
## （主界面退出游戏、游戏中调出暂停等）。协调者在返回键链中先问本函数。
func handle_back() -> bool:
	if _mode == Mode.ABOUT:
		ui_clicked.emit()
		_mode = _about_return_mode
		_refresh_mode()
		return true
	if _mode == Mode.PAUSE:
		_on_resume_pressed()
		return true
	return false

func _unhandled_input(event: InputEvent) -> void:
	# 安卓返回键走 NOTIFICATION_WM_GO_BACK_REQUEST 由协调者统一分发（见 handle_back），
	# 这里只处理桌面 Esc；设置面板打开时它先消费 Esc，本层不会收到。
	if _mode == Mode.HIDDEN:
		return
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and not key.echo and key.keycode == KEY_ESCAPE:
			if handle_back():
				get_viewport().set_input_as_handled()

func _refresh_mode() -> void:
	_root.visible = _mode != Mode.HIDDEN
	_menu_box.visible = _mode == Mode.MENU
	_pause_box.visible = _mode == Mode.PAUSE
	_about_panel.visible = _mode == Mode.ABOUT

# ---------- 按钮回调：先发 ui_clicked，再切状态，最后发具体信号 ----------

func _on_start_pressed() -> void:
	ui_clicked.emit()
	hide_all()
	start_requested.emit()

func _on_resume_pressed() -> void:
	ui_clicked.emit()
	hide_all()
	resume_requested.emit()

func _on_return_to_menu_pressed() -> void:
	ui_clicked.emit()
	show_menu()
	return_to_menu_requested.emit()

func _on_multiplayer_pressed() -> void:
	ui_clicked.emit()
	multiplayer_requested.emit() # 本层不隐藏：联机面板(layer 18)盖住，关后回到菜单/暂停；进房由集成方切游戏

func _on_settings_pressed() -> void:
	ui_clicked.emit()
	settings_requested.emit() # 本层不隐藏：设置面板(layer 20)盖住，关后回到菜单/暂停

func _on_about_pressed() -> void:
	ui_clicked.emit()
	_about_return_mode = _mode if _mode in [Mode.MENU, Mode.PAUSE] else Mode.MENU
	_mode = Mode.ABOUT
	_refresh_mode()

func _on_about_back_pressed() -> void:
	ui_clicked.emit()
	_mode = _about_return_mode
	_refresh_mode()

func _on_changelog_pressed() -> void:
	ui_clicked.emit()
	changelog_requested.emit() # 同设置：协调者打开更新日志，本层保持在关于页

func _on_repo_pressed() -> void:
	ui_clicked.emit()
	OS.shell_open(REPO_URL)

static func _default_version_text() -> String:
	var version := str(ProjectSettings.get_setting("application/config/version", "")).strip_edges()
	var method := str(RenderingServer.get_current_rendering_method())
	var variant := "高画质版" if method in ["mobile", "forward_plus"] else "标准版"
	return "v%s · %s" % [version, variant] if not version.is_empty() else variant

# ---------- 界面构建 ----------

func _build() -> void:
	_root = Control.new()
	_root.name = "MainMenuRoot"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP # 挡住下层 HUD/视角拖动
	add_child(_root)
	_root.add_child(_make_gradient_mask())
	_margin = MarginContainer.new()
	_margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_margin)
	# 三种模式共用同一安全区容器，同一时刻只显示一个
	_menu_box = _build_menu_box()
	_margin.add_child(_menu_box)
	_pause_box = _build_pause_box()
	_margin.add_child(_pause_box)
	var about_center := CenterContainer.new()
	about_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_margin.add_child(about_center)
	_about_panel = _build_about_panel()
	about_center.add_child(_about_panel)
	set_version_text(_version_text) # 回填版本标签（构建期 _version_text 已有默认值）

## 竖向渐变遮罩：上下压暗保标题/按钮可读，中间透亮露出校园环绕镜头。
## 4×256 小纹理拉伸全屏，单 draw call、无 shader，性能友好。
func _make_gradient_mask() -> TextureRect:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.34, 0.62, 1.0])
	gradient.colors = PackedColorArray([
		Color(0.02, 0.05, 0.10, 0.60),
		Color(0.02, 0.05, 0.10, 0.16),
		Color(0.02, 0.05, 0.10, 0.26),
		Color(0.02, 0.05, 0.10, 0.66),
	])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.width = 4
	texture.height = 256
	texture.fill = GradientTexture2D.FILL_LINEAR
	texture.fill_from = Vector2(0.5, 0.0)
	texture.fill_to = Vector2(0.5, 1.0)
	var mask := TextureRect.new()
	mask.name = "GradientMask"
	mask.texture = texture
	mask.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mask.stretch_mode = TextureRect.STRETCH_SCALE
	mask.set_anchors_preset(Control.PRESET_FULL_RECT)
	mask.mouse_filter = Control.MOUSE_FILTER_IGNORE # 输入由 _root 统一挡
	return mask

func _build_menu_box() -> VBoxContainer:
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 0)
	box.add_child(_make_spacer(0.85)) # 标题落在中间偏上
	_title_label = _make_label(TITLE_TEXT, 76, Color.WHITE)
	_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title_label.add_theme_color_override("font_outline_color", Color(0.0, 0.04, 0.10, 0.65))
	_title_label.add_theme_constant_override("outline_size", 12)
	_title_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55))
	_title_label.add_theme_constant_override("shadow_offset_x", 2)
	_title_label.add_theme_constant_override("shadow_offset_y", 4)
	box.add_child(_title_label)
	box.add_child(_make_fixed_spacer(14))
	# 版本号行：半透明胶囊底小字（版本 + 标准/高画质变体）
	var version_center := CenterContainer.new()
	version_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(version_center)
	_version_label = _make_label("", 24, Color(1, 1, 1, 0.92))
	_version_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var pill := StyleBoxFlat.new()
	pill.bg_color = Color(0.04, 0.07, 0.12, 0.55)
	pill.corner_radius_top_left = 18
	pill.corner_radius_top_right = 18
	pill.corner_radius_bottom_left = 18
	pill.corner_radius_bottom_right = 18
	pill.border_color = Color(1, 1, 1, 0.28)
	pill.border_width_left = 1
	pill.border_width_top = 1
	pill.border_width_right = 1
	pill.border_width_bottom = 1
	pill.content_margin_left = 22
	pill.content_margin_right = 22
	pill.content_margin_top = 6
	pill.content_margin_bottom = 6
	_version_label.add_theme_stylebox_override("normal", pill)
	version_center.add_child(_version_label)
	box.add_child(_make_fixed_spacer(40))
	var buttons := VBoxContainer.new()
	buttons.add_theme_constant_override("separation", 18)
	buttons.add_child(_make_big_button("开始游戏", true, _on_start_pressed))
	buttons.add_child(_make_big_button("联机", false, _on_multiplayer_pressed))
	buttons.add_child(_make_big_button("设置", false, _on_settings_pressed))
	buttons.add_child(_make_big_button("关于", false, _on_about_pressed))
	box.add_child(_centered(buttons))
	box.add_child(_make_spacer(1.15))
	return box

func _build_pause_box() -> VBoxContainer:
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 0)
	box.add_child(_make_spacer(0.9))
	_pause_title_label = _make_label("暂停", 60, Color.WHITE)
	_pause_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pause_title_label.add_theme_color_override("font_outline_color", Color(0.0, 0.04, 0.10, 0.65))
	_pause_title_label.add_theme_constant_override("outline_size", 10)
	_pause_title_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55))
	_pause_title_label.add_theme_constant_override("shadow_offset_x", 2)
	_pause_title_label.add_theme_constant_override("shadow_offset_y", 4)
	box.add_child(_pause_title_label)
	box.add_child(_make_fixed_spacer(44))
	var buttons := VBoxContainer.new()
	buttons.add_theme_constant_override("separation", 18)
	buttons.add_child(_make_big_button("继续游戏", true, _on_resume_pressed))
	buttons.add_child(_make_big_button("联机", false, _on_multiplayer_pressed))
	buttons.add_child(_make_big_button("设置", false, _on_settings_pressed))
	buttons.add_child(_make_big_button("返回主界面", false, _on_return_to_menu_pressed))
	box.add_child(_centered(buttons))
	box.add_child(_make_spacer(1.1))
	return box

func _build_about_panel() -> PanelContainer:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(740, 600) # _apply_layout 按窗口再钳制
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color(0.04, 0.06, 0.10, 0.94)
	panel_style.corner_radius_top_left = 24
	panel_style.corner_radius_top_right = 24
	panel_style.corner_radius_bottom_left = 24
	panel_style.corner_radius_bottom_right = 24
	panel_style.border_color = Color(1, 1, 1, 0.25)
	panel_style.border_width_left = 2
	panel_style.border_width_top = 2
	panel_style.border_width_right = 2
	panel_style.border_width_bottom = 2
	panel_style.content_margin_left = 30
	panel_style.content_margin_right = 30
	panel_style.content_margin_top = 22
	panel_style.content_margin_bottom = 22
	panel_style.shadow_color = Color(0, 0, 0, 0.5)
	panel_style.shadow_size = 12
	panel_style.shadow_offset = Vector2(0, 4)
	panel.add_theme_stylebox_override("panel", panel_style)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 14)
	panel.add_child(vbox)
	var title := _make_label("关于", 36, Color.WHITE)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(title)
	_about_version_label = _make_label("", 21, Color(0.65, 0.82, 1.0))
	_about_version_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_about_version_label)
	vbox.add_child(_make_separator())
	# 介绍可滚动：小屏/矮屏时按钮区不被挤出面板
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.get_v_scroll_bar().custom_minimum_size = Vector2(14, 0) # 加宽滚动条方便触摸
	vbox.add_child(scroll)
	var intro := _make_label(ABOUT_TEXT, 21, Color(1, 1, 1, 0.90))
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	intro.add_theme_constant_override("line_spacing", 7)
	scroll.add_child(intro)
	vbox.add_child(_make_separator())
	var buttons := VBoxContainer.new()
	buttons.add_theme_constant_override("separation", 12)
	buttons.add_child(_make_about_button("查看更新日志", _on_changelog_pressed))
	buttons.add_child(_make_about_button("打开 GitHub 仓库", _on_repo_pressed))
	buttons.add_child(_make_about_button("返回", _on_about_back_pressed))
	vbox.add_child(buttons)
	return panel

## 触屏大按钮（主界面/暂停）：默认 440×80，_apply_layout 按分辨率缩放。
func _make_big_button(text: String, primary: bool, handler: Callable) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(440, 80)
	_style_button(btn, 34, primary)
	btn.pressed.connect(handler)
	_big_buttons.append(btn)
	return btn

func _make_about_button(text: String, handler: Callable) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(0, 62)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_button(btn, 26, false)
	btn.pressed.connect(handler)
	_about_buttons.append(btn)
	return btn

func _centered(content: Control) -> CenterContainer:
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(content)
	return center

func _make_spacer(ratio: float) -> Control:
	var spacer := Control.new()
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.size_flags_stretch_ratio = ratio
	return spacer

func _make_fixed_spacer(height: float) -> Control:
	var spacer := Control.new()
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	spacer.custom_minimum_size = Vector2(0, height)
	return spacer

func _make_label(text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_override("font", WB.system_font())
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label

func _make_separator() -> HSeparator:
	var sep := HSeparator.new()
	var line := StyleBoxLine.new()
	line.color = Color(1, 1, 1, 0.18)
	line.thickness = 1
	sep.add_theme_stylebox_override("separator", line)
	return sep

## 与设置面板/HUD 一致的半透明深色按钮，主按钮用更亮的蓝区分；
## 遮罩之上故不透明度略高于设置面板，保证亮背景下可读。
func _style_button(btn: Button, font_size: int, primary: bool) -> void:
	btn.add_theme_font_override("font", WB.system_font())
	btn.add_theme_font_size_override("font_size", font_size)
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.add_theme_color_override("font_pressed_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_pressed_color", Color.WHITE)
	btn.add_theme_color_override("font_focus_color", Color.WHITE)
	btn.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.5))
	if primary:
		btn.add_theme_stylebox_override("normal", _button_style(Color(0.13, 0.38, 0.72, 0.92)))
		btn.add_theme_stylebox_override("hover", _button_style(Color(0.18, 0.46, 0.84, 0.95)))
		btn.add_theme_stylebox_override("pressed", _button_style(Color(0.10, 0.30, 0.60, 0.98)))
	else:
		btn.add_theme_stylebox_override("normal", _button_style(Color(0.05, 0.08, 0.12, 0.72)))
		btn.add_theme_stylebox_override("hover", _button_style(Color(0.10, 0.16, 0.24, 0.82)))
		btn.add_theme_stylebox_override("pressed", _button_style(Color(0.16, 0.42, 0.78, 0.95)))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())

func _button_style(bg: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.corner_radius_top_left = 20
	s.corner_radius_top_right = 20
	s.corner_radius_bottom_left = 20
	s.corner_radius_bottom_right = 20
	s.border_color = Color(1, 1, 1, 0.35)
	s.border_width_left = 2
	s.border_width_top = 2
	s.border_width_right = 2
	s.border_width_bottom = 2
	s.shadow_color = Color(0, 0, 0, 0.35)
	s.shadow_size = 8
	s.shadow_offset = Vector2(0, 3)
	return s

# ---------- 自适应布局：横屏不同分辨率 + 刘海/挖孔安全区 ----------

## stretch=canvas_items + aspect=expand 下可见区随屏幕比例变化：
## 标题字号、按钮尺寸、关于面板尺寸都按可见区钳制缩放（1280×720 为设计基准），
## 边距 = 基础边距 + 安全区内缩（挖孔侧按钮/标题不被遮）。
func _apply_layout() -> void:
	if not is_inside_tree() or _margin == null:
		return
	var view_size := get_viewport().get_visible_rect().size
	if view_size.x <= 0.0 or view_size.y <= 0.0:
		return
	var insets := _safe_area_insets(view_size)
	_margin.add_theme_constant_override("margin_left", int(round(32.0 + insets.x)))
	_margin.add_theme_constant_override("margin_top", int(round(24.0 + insets.y)))
	_margin.add_theme_constant_override("margin_right", int(round(32.0 + insets.z)))
	_margin.add_theme_constant_override("margin_bottom", int(round(24.0 + insets.w)))
	_title_label.add_theme_font_size_override("font_size",
		int(round(clampf(minf(view_size.x / 16.0, view_size.y / 9.2), 44.0, 84.0))))
	_pause_title_label.add_theme_font_size_override("font_size",
		int(round(clampf(minf(view_size.x / 20.0, view_size.y / 11.0), 38.0, 64.0))))
	var button_size := Vector2(
		clampf(view_size.x * 0.35, 320.0, 460.0),
		clampf(view_size.y * 0.11, 64.0, 84.0))
	for btn: Button in _big_buttons:
		btn.custom_minimum_size = button_size
	var avail := view_size - Vector2(64.0 + insets.x + insets.z, 48.0 + insets.y + insets.w)
	_about_panel.custom_minimum_size = Vector2(
		clampf(avail.x, 320.0, 760.0),
		clampf(avail.y, 360.0, 620.0))

## 安全区内缩（左,上,右,下），单位为画布坐标。仅 Android/iOS 有真实挖孔数据，
## 桌面回退值是屏幕可用区、与窗口无关，故桌面直接返回零内缩。
func _safe_area_insets(view_size: Vector2) -> Vector4:
	if not (OS.has_feature("android") or OS.has_feature("ios")):
		return Vector4.ZERO
	var window_size := DisplayServer.window_get_size()
	var safe := DisplayServer.get_display_safe_area()
	if window_size.x <= 0 or window_size.y <= 0 or safe.size.x <= 0 or safe.size.y <= 0:
		return Vector4.ZERO
	# 安全区为屏幕像素坐标，按窗口尺寸比例换算到画布坐标；钳制防异常值挤没内容
	var scale := Vector2(view_size.x / float(window_size.x), view_size.y / float(window_size.y))
	return Vector4(
		clampf(float(safe.position.x) * scale.x, 0.0, 120.0),
		clampf(float(safe.position.y) * scale.y, 0.0, 80.0),
		clampf(float(window_size.x - safe.end.x) * scale.x, 0.0, 120.0),
		clampf(float(window_size.y - safe.end.y) * scale.y, 0.0, 80.0))

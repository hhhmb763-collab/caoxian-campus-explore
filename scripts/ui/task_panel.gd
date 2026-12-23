class_name TaskPanel
extends CanvasLayer
## 探索任务面板（子 Agent E）：进行中/可接任务列表（类型/目标/距离/奖励/难度/
## 进度）、接取/放弃/换一个/刷新全部、导航指引开关、积分/称号/完成数/打卡进度。
## 纯 UI 层，只调 TaskSystem 接口，不碰玩家/导航箭头本身。
## layer=18：盖住 HUD(10)/主菜单(15)，低于设置面板(20)。
## 集成方式：
##   var panel := TaskPanel.new(); add_child(panel); panel.setup(tasks) # tasks: TaskSystem
##   入口按钮（HUD 侧边钮/主菜单）调 panel.show_panel()
##   模态互斥：panel.is_open()；安卓返回键链先问 panel.handle_back()
##   panel.ui_clicked 接点击音；panel.closed 供 main 恢复输入/关模态标记。

signal closed ## 面板关闭（关闭钮/Esc/返回键/hide_panel）
signal ui_clicked ## 任一按钮按下（集成方播 UI 点击音）

const DIFFICULTY_COLORS: Array[Color] = [Color(0.45, 0.9, 0.55), Color(1.0, 0.85, 0.3),
	Color(1.0, 0.5, 0.4)] # 简单绿/普通黄/困难红

var _system: TaskSystem
var _root: Control
var _header_label: Label
var _sub_label: Label
var _list: VBoxContainer
var _refresh_timer: float = 0.0

func _init() -> void:
	layer = 18
	process_mode = Node.PROCESS_MODE_ALWAYS # 暂停树时面板仍可交互（与主菜单一致）
	_build()
	_root.visible = false

## 绑定任务系统（setup 后调一次即可；重复调会先解绑旧信号）。
func setup(system: TaskSystem) -> void:
	if _system != null and _system.task_updated.is_connected(_on_task_updated):
		_system.task_updated.disconnect(_on_task_updated)
	_system = system
	if _system != null:
		_system.task_updated.connect(_on_task_updated)
	_refresh()

func show_panel() -> void:
	_root.visible = true
	_refresh()

func hide_panel() -> void:
	if not _root.visible:
		return
	_root.visible = false
	closed.emit()

func toggle_panel() -> void:
	if _root.visible:
		hide_panel()
	else:
		show_panel()

func is_open() -> bool:
	return _root.visible

## 安卓返回键/Esc 内部处理：打开时关闭并返回 true 表示已消费。
func handle_back() -> bool:
	if _root.visible:
		ui_clicked.emit()
		hide_panel()
		return true
	return false

func _unhandled_input(event: InputEvent) -> void:
	if _root.visible and event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and not key.echo and key.keycode == KEY_ESCAPE:
			handle_back()
			get_viewport().set_input_as_handled()

func _process(delta: float) -> void:
	# 打开时每 0.5s 刷距离/倒计时（不重建卡片结构变化由 task_updated 触发，
	# 这里直接全量重建：卡片 ≤9 张，开销可忽略，换取距离/时限实时）
	if not _root.visible:
		return
	_refresh_timer += delta
	if _refresh_timer >= 0.5:
		_refresh_timer = 0.0
		_refresh()

func _on_task_updated() -> void:
	if _root.visible:
		_refresh()

# ---------------------------------------------------------------- 构建

func _build() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_root)
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.05, 0.55)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
			ui_clicked.emit()
			hide_panel())
	_root.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(680, 0)
	panel.add_theme_stylebox_override("panel", _style(Color(0.04, 0.06, 0.10, 0.94), 20))
	center.add_child(panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 26)
	margin.add_theme_constant_override("margin_right", 26)
	margin.add_theme_constant_override("margin_top", 20)
	margin.add_theme_constant_override("margin_bottom", 20)
	panel.add_child(margin)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	margin.add_child(vbox)
	# 标题行：探索任务 + 刷新全部 + 关闭
	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", 12)
	vbox.add_child(title_row)
	var title := _label("探索任务", 34, Color.WHITE)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(title)
	var refresh_btn := _button("刷新任务", Color(0.16, 0.24, 0.38, 0.95))
	refresh_btn.pressed.connect(func() -> void:
		ui_clicked.emit()
		if _system != null:
			_system.refresh_offers())
	title_row.add_child(refresh_btn)
	var close_btn := _button("关闭", Color(0.32, 0.18, 0.18, 0.95))
	close_btn.pressed.connect(func() -> void:
		ui_clicked.emit()
		hide_panel())
	title_row.add_child(close_btn)
	_header_label = _label("", 24, Color(1.0, 0.85, 0.3))
	vbox.add_child(_header_label)
	_sub_label = _label("", 20, Color(0.75, 0.82, 0.92))
	vbox.add_child(_sub_label)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(628, 400) # 逻辑视口 1280×720，面板总高须留边
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 10)
	scroll.add_child(_list)

func _refresh() -> void:
	if _system == null:
		_header_label.text = "任务系统未绑定"
		_sub_label.text = ""
		return
	_header_label.text = "积分 %d · 称号「%s」· 已完成 %d 个" % [
		_system.points, _system.current_title(), _system.completed_count]
	var sub_parts: Array[String] = []
	var next := _system.next_title()
	if not next.is_empty():
		sub_parts.append("距「%s」还差 %d 分" % [next["title"], int(next["points_needed"])])
	var checkin := _system.checkin_progress()
	if not checkin.is_empty():
		sub_parts.append("校园打卡 %d/%d" % [int(checkin.get("count", 0)), int(checkin.get("total", 0))])
	sub_parts.append("同时可接 %d 个" % _system.max_active)
	_sub_label.text = " · ".join(sub_parts)
	for child: Node in _list.get_children():
		child.queue_free()
	var active := _system.get_active()
	_list.add_child(_section_label("进行中（%d/%d）" % [active.size(), _system.max_active]))
	if active.is_empty():
		_list.add_child(_label("还没有进行中的任务，从下面接一个吧。", 20, Color(0.7, 0.75, 0.85)))
	for task: Dictionary in active:
		_list.add_child(_make_card(task, true))
	_list.add_child(_section_label("可接任务"))
	for task: Dictionary in _system.get_offers():
		_list.add_child(_make_card(task, false))
	var history := _system.get_history()
	if not history.is_empty():
		_list.add_child(_section_label("最近完成"))
		for i in mini(3, history.size()):
			var row: Dictionary = history[i]
			_list.add_child(_label("✓ %s（+%d 分）" % [row["title"], int(row["reward"])],
				19, Color(0.65, 0.8, 0.65)))

func _make_card(task: Dictionary, is_active: bool) -> PanelContainer:
	var card := PanelContainer.new()
	var border := Color(1.0, 0.85, 0.3, 0.85) if is_active else Color(1, 1, 1, 0.22)
	var style := _style(Color(0.10, 0.14, 0.20, 0.92), 14)
	style.border_color = border
	style.border_width_left = 2
	style.border_width_right = 2
	style.border_width_top = 2
	style.border_width_bottom = 2
	card.add_theme_stylebox_override("panel", style)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	card.add_child(margin)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 5)
	margin.add_child(vbox)
	var difficulty := int(task["difficulty"])
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	vbox.add_child(head)
	var title := _label(str(task["title"]), 25, Color.WHITE)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.add_child(title)
	head.add_child(_label("【%s】" % TaskSystem.DIFFICULTY_NAMES[difficulty], 21,
		DIFFICULTY_COLORS[difficulty]))
	head.add_child(_label("+%d 分" % int(task["reward"]), 21, Color(1.0, 0.85, 0.3)))
	var desc := _label(str(task["desc"]), 20, Color(0.85, 0.90, 0.97))
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(desc)
	var dist := _system.task_distance(task)
	var dist_text := "目标 %.0fm" % dist if dist >= 0.0 else "目标位置待定（找猫）"
	var meta := _label("%s · %s · %s" % [TaskSystem.TYPE_NAMES.get(str(task["type"]), str(task["type"])),
		dist_text, _system.task_progress_text(task)], 19, Color(0.72, 0.80, 0.92))
	meta.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(meta)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 10)
	buttons.alignment = BoxContainer.ALIGNMENT_END
	vbox.add_child(buttons)
	var task_id := int(task["id"])
	if is_active:
		var nav_on := _system.nav_task_id == task_id
		var nav_btn := _button("导航：开" if nav_on else "导航指引",
			Color(0.45, 0.36, 0.08, 0.95) if nav_on else Color(0.16, 0.30, 0.22, 0.95))
		nav_btn.pressed.connect(func() -> void:
			ui_clicked.emit()
			_system.toggle_nav(task_id))
		buttons.add_child(nav_btn)
		var abandon_btn := _button("放弃", Color(0.32, 0.18, 0.18, 0.95))
		abandon_btn.pressed.connect(func() -> void:
			ui_clicked.emit()
			_system.abandon_task(task_id))
		buttons.add_child(abandon_btn)
	else:
		var swap_btn := _button("换一个", Color(0.16, 0.24, 0.38, 0.95))
		swap_btn.pressed.connect(func() -> void:
			ui_clicked.emit()
			_system.refresh_offer(task_id))
		buttons.add_child(swap_btn)
		var accept_btn := _button("接取", Color(0.14, 0.38, 0.20, 0.95))
		accept_btn.disabled = _system.get_active().size() >= _system.max_active
		accept_btn.pressed.connect(func() -> void:
			ui_clicked.emit()
			_system.accept_task(task_id))
		buttons.add_child(accept_btn)
	return card

# ---------------------------------------------------------------- 小部件工厂

func _style(bg: Color, radius: int) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.corner_radius_top_left = radius
	s.corner_radius_top_right = radius
	s.corner_radius_bottom_left = radius
	s.corner_radius_bottom_right = radius
	return s

func _label(text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_override("font", WB.system_font())
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label

func _section_label(text: String) -> Label:
	return _label(text, 23, Color(0.65, 0.85, 1.0))

func _button(text: String, bg: Color) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(118, 52) # 触屏大按钮
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_override("font", WB.system_font())
	btn.add_theme_font_size_override("font_size", 22)
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.4))
	btn.add_theme_stylebox_override("normal", _style(bg, 12))
	btn.add_theme_stylebox_override("hover", _style(bg.lightened(0.12), 12))
	btn.add_theme_stylebox_override("pressed", _style(bg.darkened(0.15), 12))
	btn.add_theme_stylebox_override("disabled", _style(Color(bg, 0.4), 12))
	return btn

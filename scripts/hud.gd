class_name HUD
extends CanvasLayer
## 触屏 HUD：左下虚拟摇杆、右下按钮组（跳跃/飞行/上升/下降）、
## 顶部左操作提示、顶部中央位置名、屏幕中心准星点。
## 集成方式：var hud := HUD.new(); add_child(hud); hud.bind_player(player)
## bind_player 会自动把摇杆接给玩家并连接全部按钮，无需再手动 set_joystick。

var joystick: VirtualJoystick

var _player: Player
var _location_label: Label
var _fly_button: Button
var _up_button: Button
var _down_button: Button

func _init() -> void:
	layer = 10
	_build_joystick()
	_build_buttons()
	_build_labels()
	_build_crosshair()
	_update_fly_ui(false)

## 绑定玩家：连接跳跃/飞行/上升/下降按钮，飞行状态变化时刷新按钮文字
## 与升降按钮可见性，并把摇杆交给玩家。
func bind_player(p: Player) -> void:
	if _player == p:
		return
	if _player != null and _player.fly_changed.is_connected(_on_fly_changed):
		_player.fly_changed.disconnect(_on_fly_changed)
	_player = p
	if _player != null:
		_player.set_joystick(joystick)
		_player.fly_changed.connect(_on_fly_changed)
		_update_fly_ui(_player.flying)

## 设置顶部中央位置名（如「图书馆」「操场」），空字符串则隐藏。
func set_location(text: String) -> void:
	_location_label.text = text
	_location_label.visible = not text.is_empty()

func _on_fly_changed(enabled: bool) -> void:
	_update_fly_ui(enabled)

func _update_fly_ui(flying: bool) -> void:
	# 飞行按钮显示「点下去会变成什么」：步行时显示飞行，飞行时显示步行
	_fly_button.text = "步行" if flying else "飞行"
	_fly_button.modulate = Color(1.25, 1.15, 0.75) if flying else Color.WHITE
	_up_button.visible = flying
	_down_button.visible = flying

func _build_joystick() -> void:
	joystick = VirtualJoystick.new()
	joystick.name = "Joystick"
	# 左下角，220×220，距左/下边缘 36px
	joystick.anchor_left = 0.0
	joystick.anchor_top = 1.0
	joystick.anchor_right = 0.0
	joystick.anchor_bottom = 1.0
	joystick.offset_left = 36
	joystick.offset_top = -256
	joystick.offset_right = 256
	joystick.offset_bottom = -36
	add_child(joystick)

func _build_buttons() -> void:
	# 右下 2×2 按钮组，每钮 88×88、间距 16、距右/下边缘 36px：
	#   [上升] [飞行]
	#   [下降] [跳跃]
	var jump_btn: Button = _make_button("跳跃", -124, -124)
	jump_btn.button_down.connect(func() -> void:
		if _player != null:
			_player.press_jump())
	_fly_button = _make_button("飞行", -124, -228)
	_fly_button.pressed.connect(func() -> void:
		if _player != null:
			_player.toggle_fly())
	_up_button = _make_button("上升", -228, -228)
	_bind_vertical(_up_button, 1.0)
	_down_button = _make_button("下降", -228, -124)
	_bind_vertical(_down_button, -1.0)

## 升降按钮按住生效、松开停止；手指滑出按钮也停止，避免卡住持续升降。
func _bind_vertical(btn: Button, dir: float) -> void:
	btn.button_down.connect(func() -> void:
		if _player != null:
			_player.set_vertical(dir, true))
	btn.button_up.connect(func() -> void:
		if _player != null:
			_player.set_vertical(dir, false))
	btn.mouse_exited.connect(func() -> void:
		if _player != null:
			_player.set_vertical(dir, false))

## 在右下角锚定创建一个 88×88 按钮，(right, bottom) 为其右下角相对屏幕右下角的偏移
func _make_button(text: String, right: float, bottom: float) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.focus_mode = Control.FOCUS_NONE # 防止空格键触发被聚焦的按钮
	btn.anchor_left = 1.0
	btn.anchor_top = 1.0
	btn.anchor_right = 1.0
	btn.anchor_bottom = 1.0
	btn.offset_left = right - 88
	btn.offset_top = bottom - 88
	btn.offset_right = right
	btn.offset_bottom = bottom
	btn.add_theme_font_override("font", WB.system_font())
	btn.add_theme_font_size_override("font_size", 25)
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.add_theme_color_override("font_pressed_color", Color.WHITE)
	btn.add_theme_color_override("font_focus_color", Color.WHITE)
	btn.add_theme_stylebox_override("normal", _button_style(Color(0.05, 0.08, 0.12, 0.55)))
	btn.add_theme_stylebox_override("hover", _button_style(Color(0.05, 0.08, 0.12, 0.55)))
	btn.add_theme_stylebox_override("pressed", _button_style(Color(0.2, 0.38, 0.62, 0.75)))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	add_child(btn)
	return btn

func _button_style(bg: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.corner_radius_top_left = 24
	s.corner_radius_top_right = 24
	s.corner_radius_bottom_left = 24
	s.corner_radius_bottom_right = 24
	s.border_color = Color(1, 1, 1, 0.35)
	s.border_width_left = 2
	s.border_width_top = 2
	s.border_width_right = 2
	s.border_width_bottom = 2
	return s

func _build_labels() -> void:
	# 顶部左：操作提示小字
	var hint := Label.new()
	hint.text = "摇杆 / WASD 移动 · 拖动屏幕右侧转视角\n空格跳跃 · Shift 疾跑 · F 飞行 · Ctrl/C 下降"
	hint.add_theme_font_override("font", WB.system_font())
	hint.add_theme_font_size_override("font_size", 16)
	hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.85))
	hint.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.65))
	hint.add_theme_constant_override("shadow_offset_x", 1)
	hint.add_theme_constant_override("shadow_offset_y", 1)
	hint.position = Vector2(18, 12)
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(hint)
	# 顶部中央：当前位置名（半透明深色胶囊底）
	_location_label = Label.new()
	_location_label.text = ""
	_location_label.visible = false
	_location_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_location_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_location_label.add_theme_font_override("font", WB.system_font())
	_location_label.add_theme_font_size_override("font_size", 28)
	_location_label.add_theme_color_override("font_color", Color.WHITE)
	var pill := StyleBoxFlat.new()
	pill.bg_color = Color(0.05, 0.08, 0.12, 0.5)
	pill.corner_radius_top_left = 20
	pill.corner_radius_top_right = 20
	pill.corner_radius_bottom_left = 20
	pill.corner_radius_bottom_right = 20
	pill.content_margin_left = 22
	pill.content_margin_right = 22
	pill.content_margin_top = 6
	pill.content_margin_bottom = 6
	_location_label.add_theme_stylebox_override("normal", pill)
	_location_label.anchor_left = 0.5
	_location_label.anchor_right = 0.5
	_location_label.offset_left = -220
	_location_label.offset_right = 220
	_location_label.offset_top = 14
	_location_label.offset_bottom = 62
	_location_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_location_label)

func _build_crosshair() -> void:
	var dot := Panel.new()
	dot.name = "Crosshair"
	var s := StyleBoxFlat.new()
	s.bg_color = Color(1, 1, 1, 0.9)
	s.corner_radius_top_left = 3
	s.corner_radius_top_right = 3
	s.corner_radius_bottom_left = 3
	s.corner_radius_bottom_right = 3
	s.border_color = Color(0, 0, 0, 0.45)
	s.border_width_left = 1
	s.border_width_top = 1
	s.border_width_right = 1
	s.border_width_bottom = 1
	dot.add_theme_stylebox_override("panel", s)
	dot.anchor_left = 0.5
	dot.anchor_top = 0.5
	dot.anchor_right = 0.5
	dot.anchor_bottom = 0.5
	dot.offset_left = -3
	dot.offset_top = -3
	dot.offset_right = 3
	dot.offset_bottom = 3
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dot)

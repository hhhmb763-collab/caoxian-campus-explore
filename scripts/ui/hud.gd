class_name HUD
extends CanvasLayer
## 触屏 HUD：左下虚拟摇杆、右下按钮组（跳跃/飞行/上升/下降）、
## 顶部左操作提示、顶部中央位置名、屏幕中心准星点。
## 集成方式：var hud := HUD.new(); add_child(hud); hud.bind_player(player)
## bind_player 会自动把摇杆接给玩家并连接全部按钮，无需再手动 set_joystick。
## 模态（设置/地图）打开时协调者应调 hud.set_input_enabled(false) 关闭、
## 关闭面板后调 true；摇杆与游戏按钮走 _gui_input，上层全屏遮罩
## 本身也会挡住按下事件，此开关是双保险并负责释放按住状态。
## v0.1.2：右上快捷区「复位」按钮（signal reset_requested，集成方传送回
## 出生点）；set_vehicle_ui(kind) 驾驶模式 UI（""步行/"bike"/"car"/"heli"，
## 驾驶时隐藏跳跃/飞行、直升机显示升降钮）；升降钮同时发 lift_changed
## 供直升机接；set_vehicle_status(text) 底部中央速度/高度状态条。

## 游戏动作按钮：官方 Button 不支持多点触控（鼠标模拟同时只能按一个），
## 故自绘 Control 按触摸 index 跟踪，摇杆+视角+跳跃三指同按互不干扰。
## 真实鼠标同样可用；触摸模拟鼠标（device=DEVICE_ID_EMULATION）忽略防重复。
class TouchGameButton:
	extends Control
	signal button_down
	signal button_up

	var text: String = "":
		set(v):
			text = v
			if _label != null:
				_label.text = v
	var _label: Label
	var _touch_index: int = -1
	var _mouse_down: bool = false
	var _enabled: bool = true

	func _init() -> void:
		mouse_filter = MOUSE_FILTER_STOP
		focus_mode = FOCUS_NONE
		_label = Label.new()
		_label.set_anchors_preset(PRESET_FULL_RECT)
		_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_label.mouse_filter = MOUSE_FILTER_IGNORE
		_label.add_theme_font_override("font", WB.system_font())
		_label.add_theme_font_size_override("font_size", 25)
		_label.add_theme_color_override("font_color", Color.WHITE)
		add_child(_label)

	func is_pressed() -> bool:
		return _touch_index != -1 or _mouse_down

	func set_enabled(enabled: bool) -> void:
		_enabled = enabled
		mouse_filter = MOUSE_FILTER_STOP if enabled else MOUSE_FILTER_IGNORE
		if not enabled:
			_release()

	func _release() -> void:
		if is_pressed():
			_touch_index = -1
			_mouse_down = false
			queue_redraw()
			button_up.emit()

	func _press() -> void:
		queue_redraw()
		button_down.emit()

	func _notification(what: int) -> void:
		# 失焦/隐藏（切后台、飞行按钮隐藏升降钮）时释放，防升降卡住
		if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
			_release()
		elif what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
			_release()

	func _gui_input(event: InputEvent) -> void:
		if not _enabled:
			return
		if event is InputEventScreenTouch:
			var touch := event as InputEventScreenTouch
			if touch.pressed:
				if _touch_index == -1 and not _mouse_down:
					_touch_index = touch.index
					_press()
				accept_event()
			elif touch.index == _touch_index:
				_release() # 含 touch.canceled
				accept_event()
		elif event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.device == InputEvent.DEVICE_ID_EMULATION \
					or mb.button_index != MOUSE_BUTTON_LEFT:
				return
			if mb.pressed:
				if _touch_index == -1 and not _mouse_down:
					_mouse_down = true
					_press()
				accept_event()
			elif _mouse_down:
				_release()
				accept_event()

	func _draw() -> void:
		var bg := Color(0.2, 0.38, 0.62, 0.75) if is_pressed() \
				else Color(0.05, 0.08, 0.12, 0.55)
		var style := StyleBoxFlat.new()
		style.bg_color = bg
		style.corner_radius_top_left = 24
		style.corner_radius_top_right = 24
		style.corner_radius_bottom_left = 24
		style.corner_radius_bottom_right = 24
		style.border_color = Color(1, 1, 1, 0.35)
		style.border_width_left = 2
		style.border_width_top = 2
		style.border_width_right = 2
		style.border_width_bottom = 2
		draw_style_box(style, Rect2(Vector2.ZERO, size))

signal reset_requested ## 复位按钮：集成方退出驾驶/飞行并传送回出生点
signal lift_changed(dir: float, pressed: bool) ## 升降钮按住/松开（直升机用）
signal horn_requested ## 喇叭按钮（驾驶电车/汽车时显示，集成方播喇叭音）
signal ui_clicked ## 游戏按钮按下（集成方播 UI 点击音；喇叭钮除外）

var joystick: VirtualJoystick

var _player: Player
var _location_label: Label
var _fly_button: TouchGameButton
var _up_button: TouchGameButton
var _down_button: TouchGameButton
var _game_buttons: Array[TouchGameButton] = []
var _input_enabled: bool = true
var _jump_button: TouchGameButton
var _reset_button: TouchGameButton
var _horn_button: TouchGameButton
var _status_label: Label
var _vehicle_kind: String = "" ## "" 步行 / bike / car / heli

func _init() -> void:
	layer = 10
	_build_joystick()
	_build_buttons()
	_build_labels()
	_build_crosshair()
	_build_reset_button()
	_build_horn_button()
	_build_status_label()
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

## 模态开关：设置/地图打开时调 false，关闭后调 true。
## 禁用会释放摇杆与全部游戏按钮的按住状态，并清玩家升降/视角状态。
func set_input_enabled(enabled: bool) -> void:
	_input_enabled = enabled
	joystick.set_enabled(enabled)
	for btn in _game_buttons:
		btn.set_enabled(enabled)
	if not enabled and _player != null:
		_player.release_input_state()

func is_input_enabled() -> bool:
	return _input_enabled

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
	var driving := not _vehicle_kind.is_empty()
	_fly_button.visible = not driving
	_jump_button.visible = not driving
	_up_button.visible = flying or _vehicle_kind == "heli"
	_down_button.visible = flying or _vehicle_kind == "heli"
	if _horn_button != null:
		_horn_button.visible = _vehicle_kind in ["bike", "car"]
	if not flying and _player != null:
		_player.set_vertical(1.0, false)
		_player.set_vertical(-1.0, false)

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
	_jump_button = _make_button("跳跃", -124, -124)
	_jump_button.button_down.connect(func() -> void:
		if _player != null:
			_player.press_jump())
	_fly_button = _make_button("飞行", -124, -228)
	_fly_button.button_down.connect(func() -> void:
		if _player != null:
			_player.toggle_fly())
	_up_button = _make_button("上升", -228, -228)
	_bind_vertical(_up_button, 1.0)
	_down_button = _make_button("下降", -228, -124)
	_bind_vertical(_down_button, -1.0)

## 升降按钮按住生效、松开/取消/失焦/隐藏停止（TouchGameButton 保证发 button_up）
func _bind_vertical(btn: TouchGameButton, dir: float) -> void:
	btn.button_down.connect(func() -> void:
		lift_changed.emit(dir, true)
		if _player != null and _vehicle_kind != "heli":
			_player.set_vertical(dir, true))
	btn.button_up.connect(func() -> void:
		lift_changed.emit(dir, false)
		if _player != null:
			_player.set_vertical(dir, false))

## 驾驶模式 UI：kind "" 步行 / "bike" / "car" / "heli"。
## 驾驶时隐藏跳跃/飞行（与飞行互斥），直升机显示升降钮，状态条随之显隐。
func set_vehicle_ui(kind: String) -> void:
	_vehicle_kind = kind
	_update_fly_ui(_player.flying if _player != null else false)
	if kind.is_empty():
		set_vehicle_status("")
		lift_changed.emit(1.0, false)
		lift_changed.emit(-1.0, false)

## 底部中央载具状态（速度/高度），空字符串隐藏。
func set_vehicle_status(text: String) -> void:
	if _status_label != null:
		_status_label.text = text
		_status_label.visible = not text.is_empty()

## 右上快捷区「复位」：校服按钮（y128..176）下方，88×48。
func _build_reset_button() -> void:
	_reset_button = TouchGameButton.new()
	_reset_button.text = "复位"
	_reset_button.anchor_left = 1.0
	_reset_button.anchor_right = 1.0
	_reset_button.offset_left = -104
	_reset_button.offset_right = -16
	_reset_button.offset_top = 184
	_reset_button.offset_bottom = 232
	_reset_button.button_down.connect(func() -> void:
		ui_clicked.emit()
		reset_requested.emit())
	add_child(_reset_button)
	_game_buttons.append(_reset_button)

## 喇叭：驾驶电车/汽车时显示，右下按钮组上方（避开下车/车灯行）。
func _build_horn_button() -> void:
	_horn_button = TouchGameButton.new()
	_horn_button.text = "喇叭"
	_horn_button.visible = false
	_horn_button.anchor_left = 1.0
	_horn_button.anchor_top = 1.0
	_horn_button.anchor_right = 1.0
	_horn_button.anchor_bottom = 1.0
	_horn_button.offset_left = -212
	_horn_button.offset_right = -124
	_horn_button.offset_top = -508
	_horn_button.offset_bottom = -420
	_horn_button.button_down.connect(func() -> void: horn_requested.emit())
	add_child(_horn_button)
	_game_buttons.append(_horn_button)

func _build_status_label() -> void:
	_status_label = Label.new()
	_status_label.visible = false
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_status_label.add_theme_font_override("font", WB.system_font())
	_status_label.add_theme_font_size_override("font_size", 26)
	_status_label.add_theme_color_override("font_color", Color.WHITE)
	var pill := StyleBoxFlat.new()
	pill.bg_color = Color(0.05, 0.08, 0.12, 0.55)
	pill.corner_radius_top_left = 18
	pill.corner_radius_top_right = 18
	pill.corner_radius_bottom_left = 18
	pill.corner_radius_bottom_right = 18
	pill.content_margin_left = 20
	pill.content_margin_right = 20
	pill.content_margin_top = 5
	pill.content_margin_bottom = 5
	_status_label.add_theme_stylebox_override("normal", pill)
	_status_label.anchor_left = 0.5
	_status_label.anchor_right = 0.5
	_status_label.anchor_top = 1.0
	_status_label.anchor_bottom = 1.0
	_status_label.offset_left = -260
	_status_label.offset_right = 260
	_status_label.offset_top = -72
	_status_label.offset_bottom = -24
	_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_status_label)

## 在右下角锚定创建一个 88×88 游戏按钮，(right, bottom) 为其右下角相对屏幕右下角的偏移
func _make_button(text: String, right: float, bottom: float) -> TouchGameButton:
	var btn := TouchGameButton.new()
	btn.text = text
	btn.anchor_left = 1.0
	btn.anchor_top = 1.0
	btn.anchor_right = 1.0
	btn.anchor_bottom = 1.0
	btn.offset_left = right - 88
	btn.offset_top = bottom - 88
	btn.offset_right = right
	btn.offset_bottom = bottom
	btn.button_down.connect(func() -> void: ui_clicked.emit())
	add_child(btn)
	_game_buttons.append(btn)
	return btn

func _build_labels() -> void:
	# 顶部左：操作提示小字
	var hint := Label.new()
	# CR-18 文案按平台区分:触屏无 Shift,疾跑靠摇杆推满
	if OS.has_feature("android") or OS.has_feature("ios"):
		hint.text = "摇杆移动/驾驶(推满疾跑) · 拖动屏幕右侧转视角/转头\n视角钮切第一/第三人称(驾驶继承) · 驾驶时喇叭钮鸣笛 · 复位回出生点"
	else:
		hint.text = "摇杆 / WASD 移动驾驶(推满或 Shift 疾跑) · 拖动右侧转视角/转头\n空格跳跃/上升 · F 飞行 · V 视角 · H 喇叭 · 直升机 Q/E 平移"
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

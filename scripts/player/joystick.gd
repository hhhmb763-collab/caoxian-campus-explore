class_name VirtualJoystick
extends Control
## 虚拟摇杆：触屏与鼠标拖动均可，松手回中。
## value 为 -1..1 的二维向量，x 向右为正、y 向下为正（与屏幕坐标一致），
## 长度不超过 1（模拟量：推得越远值越大）。
## 尺寸与位置由外部通过 set size / position（或 anchors + offsets）决定，
## 底盘与摇杆头按当前 size 自适应绘制，建议 size 不小于 160×160。

## 当前摇杆值（-1..1，y 向下为正）
var value: Vector2 = Vector2.ZERO

const DEADZONE := 0.08 ## 死区：小于此幅度视为 0，之外重新映射到 0..1
const TOUCH_MOUSE_DEVICE := -2 ## 触摸模拟鼠标事件的 device 值（Godot 内部约定）

var _active_touch: int = -1 ## 正在拖动的触摸点 index，-1 表示无
var _mouse_active: bool = false
var _knob_offset: Vector2 = Vector2.ZERO ## 摇杆头相对中心的像素偏移（未加死区）

func _init() -> void:
	mouse_filter = MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(200, 200)

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_knob_offset = _clamp_offset(_knob_offset)
		queue_redraw()

## 底盘半径（像素）
func _base_radius() -> float:
	return minf(size.x, size.y) * 0.5

## 摇杆头半径（像素）
func _knob_radius() -> float:
	return _base_radius() * 0.42

## 摇杆头可移动的最大距离（像素），推到此处 value 长度为 1
func _travel() -> float:
	return maxf(_base_radius() - _knob_radius() - 4.0, 1.0)

func _clamp_offset(offset: Vector2) -> Vector2:
	var travel: float = _travel()
	if offset.length() > travel:
		return offset.normalized() * travel
	return offset

func _set_offset(offset: Vector2) -> void:
	_knob_offset = _clamp_offset(offset)
	var raw: Vector2 = _knob_offset / _travel()
	var mag: float = raw.length()
	if mag <= DEADZONE:
		value = Vector2.ZERO
	else:
		# 死区外重新映射，保证刚出死区时从 0 平滑起步、推满为 1
		value = raw.normalized() * ((mag - DEADZONE) / (1.0 - DEADZONE))
	queue_redraw()

func _release() -> void:
	_active_touch = -1
	_mouse_active = false
	_set_offset(Vector2.ZERO)

func _input(event: InputEvent) -> void:
	# 按下只认落在摇杆范围内的点；拖动与松手按 index 全程跟踪，
	# 手指滑出摇杆范围也不会丢。按下时 set_input_as_handled，
	# 保证玩家的转视角（_unhandled_input）不会同时响应。
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			if _active_touch == -1 and not _mouse_active \
					and get_global_rect().has_point(touch.position):
				_active_touch = touch.index
				_set_offset(_to_local(touch.position) - size * 0.5)
				get_viewport().set_input_as_handled()
		elif touch.index == _active_touch:
			_release()
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _active_touch:
			_set_offset(_to_local(drag.position) - size * 0.5)
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		# 触摸模拟出的鼠标事件忽略，避免与触摸事件重复处理
		if mb.device == TOUCH_MOUSE_DEVICE:
			return
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			if _active_touch == -1 and not _mouse_active \
					and get_global_rect().has_point(mb.position):
				_mouse_active = true
				_set_offset(_to_local(mb.position) - size * 0.5)
				get_viewport().set_input_as_handled()
		elif _mouse_active:
			_release()
	elif event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		if _mouse_active and motion.device != TOUCH_MOUSE_DEVICE:
			_set_offset(_to_local(motion.position) - size * 0.5)

## 视口坐标 -> 本控件局部坐标
func _to_local(viewport_pos: Vector2) -> Vector2:
	return get_global_transform().affine_inverse() * viewport_pos

func _draw() -> void:
	var center: Vector2 = size * 0.5
	var base_r: float = _base_radius()
	var knob_r: float = _knob_radius()
	var active: bool = _active_touch != -1 or _mouse_active
	# 底盘
	draw_circle(center, base_r - 2.0, Color(0.05, 0.08, 0.12, 0.42))
	draw_arc(center, base_r - 2.0, 0.0, TAU, 64, Color(1, 1, 1, 0.35), 2.0, true)
	# 方向刻度（上下左右四个小点，提示可推方向）
	for i: int in 4:
		var dir := Vector2.RIGHT.rotated(float(i) * PI * 0.5)
		draw_circle(center + dir * (base_r - 14.0), 3.0, Color(1, 1, 1, 0.4))
	# 摇杆头
	var knob_pos: Vector2 = center + _knob_offset
	var knob_color := Color(1, 1, 1, 0.75) if active else Color(1, 1, 1, 0.55)
	draw_circle(knob_pos, knob_r, knob_color)
	draw_arc(knob_pos, knob_r, 0.0, TAU, 48, Color(0.1, 0.14, 0.2, 0.35), 2.0, true)
	draw_circle(knob_pos, knob_r * 0.38, Color(0.15, 0.25, 0.4, 0.55))

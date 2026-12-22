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

var _active_touch: int = -1 ## 正在拖动的触摸点 index，-1 表示无
var _mouse_active: bool = false
var _enabled: bool = true ## 模态（设置/地图）打开时由 HUD 关闭，见 set_enabled
var _knob_offset: Vector2 = Vector2.ZERO ## 摇杆头相对中心的像素偏移（未加死区）

func _init() -> void:
	mouse_filter = MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(200, 200)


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

## 模态开关：禁用时立即回中并忽略后续输入（HUD.set_input_enabled 转发）。
## 另外摇杆已改走 _gui_input：设置/地图的全屏遮罩在上层时，
## 按下事件根本到不了摇杆，双保险。
func set_enabled(enabled: bool) -> void:
	_enabled = enabled
	mouse_filter = MOUSE_FILTER_STOP if enabled else MOUSE_FILTER_IGNORE
	if not enabled:
		_release()

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_knob_offset = _clamp_offset(_knob_offset)
		queue_redraw()
	# 失焦/隐藏时释放，避免切后台回来摇杆卡在偏置位
	elif what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_release()
	elif what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_release()

func _gui_input(event: InputEvent) -> void:
	# 官方输入顺序 _input -> _gui_input -> _unhandled_input：
	# 按下只在事件真正落到摇杆上（且未被上层模态遮罩挡住）时才开始跟踪；
	# 拖动/抬起按 index 跟踪，手指滑出范围也继续（Viewport 会把
	# 已按下控件的拖动/抬起继续投递到 _gui_input，4.4.1 实测）。
	# 事件 position 已是本控件局部坐标。
	if not _enabled:
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			if _active_touch == -1 and not _mouse_active:
				_active_touch = touch.index
				_set_offset(touch.position - size * 0.5)
				accept_event()
		elif touch.index == _active_touch:
			_release() # 含 touch.canceled
			accept_event()
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _active_touch:
			_set_offset(drag.position - size * 0.5)
			accept_event()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		# 触摸模拟出的鼠标事件忽略，避免与触摸事件重复处理
		if mb.device == InputEvent.DEVICE_ID_EMULATION:
			return
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			if _active_touch == -1 and not _mouse_active:
				_mouse_active = true
				_set_offset(mb.position - size * 0.5)
				accept_event()
		elif _mouse_active:
			_release()
			accept_event()
	elif event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		if _mouse_active and motion.device != InputEvent.DEVICE_ID_EMULATION:
			_set_offset(motion.position - size * 0.5)
			accept_event()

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

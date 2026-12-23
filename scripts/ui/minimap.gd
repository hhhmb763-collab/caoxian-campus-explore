class_name Minimap
extends CanvasLayer
## 角落小地图 + 指南针：左上角操作提示下方 170×170，北上固定
## （x 东向右、z 南向下），以玩家为中心显示半径约 90m 内的
## 建筑（按 type 配色）/场地/道路，玩家箭头居中按朝向旋转，
## 四边指南针字母 N/E/S/W（N 红色）。每 0.15s 重绘一次，不逐帧。
## 点击小地图发出 expand_requested（集成方连到 MapPanel.open_map 展开大地图）；
## 联机队友读 group "remote_players"（meta nickname/player_id）画彩色圆点+昵称缩写，
## 自己是白色箭头不重复画点，离线节点被移除后自动消失。
## 集成方式：var minimap := Minimap.new(); add_child(minimap)
## minimap.bind_player(player)；minimap.set_enabled(false) 可隐藏。
## minimap.expand_requested.connect(map_panel.open_map)
## layer=9，压在 HUD（layer=10）之下；小地图区域吃点击（展开大地图），
## 按下后拖动超过阈值视为拖动不触发展开。

signal expand_requested ## 点击小地图:集成方收到后打开大地图(MapPanel.open_map)

const MAP_POS := Vector2(16.0, 76.0) # 左上角操作提示（两行小字）下方
const MAP_SIZE := 170.0
const REFRESH_SEC := 0.15

var _view: _MapView
var _timer: Timer
var _enabled: bool = true

func _init() -> void:
	layer = 9
	_view = _MapView.new()
	_view.name = "MinimapView"
	_view.position = MAP_POS
	_view.size = Vector2(MAP_SIZE, MAP_SIZE)
	_view.clicked.connect(func() -> void: expand_requested.emit())
	add_child(_view)
	_timer = Timer.new()
	_timer.name = "MinimapRefresh"
	_timer.wait_time = REFRESH_SEC
	_timer.autostart = true
	_timer.timeout.connect(_view.queue_redraw)
	add_child(_timer)

func _ready() -> void:
	_apply_enabled()

## 绑定玩家：小地图以其位置为中心，箭头按 rotation.y 朝向旋转
## （0 朝北/-z）。传 null 则停在最后位置（未绑定时停在出生点）。
func bind_player(p: Node3D) -> void:
	_view.player = p
	_view.queue_redraw()

## 开关小地图：关闭时整层隐藏并暂停刷新定时器。
func set_enabled(on: bool) -> void:
	_enabled = on
	_apply_enabled()
	if on:
		_view.queue_redraw()

func _apply_enabled() -> void:
	visible = _enabled
	if _timer != null:
		_timer.paused = not _enabled


## 自定义绘制控件：底板/道路/场地/建筑/指南针/玩家箭头全在 _draw 里画，
## 矩形统一与绘图区求交集裁剪，完全超出显示半径的不画。
class _MapView extends Control:
	signal clicked ## 单击(按下-抬起且移动不超阈值)时发出,外层转发 expand_requested

	const VIEW_RADIUS_M := 90.0 # 显示半径（米）
	const MARGIN := 13.0 # 四边留给指南针字母的边距（px）
	const CLICK_MAX_MOVE_PX := 14.0 # 超过视为拖动,不触发展开
	const REMOTE_REFRESH_MSEC := 250 # 队友点位 0.25s 刷新一次,不逐帧查 group

	var player: Node3D

	var _buildings: Array = []
	var _areas: Array = []
	var _roads: Array = []
	var _loaded: bool = false
	var _center := Vector2.ZERO # 当前地图中心的世界坐标 (x, z)
	var _font: Font
	var _bg: StyleBoxFlat
	var _remote_cache: Array = [] # [{world:Vector2, nickname:String, color:Color}]
	var _remote_next_msec: int = 0
	var _press_id: int = -1 # -1 无按下 / -2 鼠标 / >=0 触摸 index / -3 多指取消
	var _press_pos := Vector2.ZERO
	var _press_moved: bool = false

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP # 吃点击展开大地图
		# 半透明深色圆角底，与 HUD 按钮同色系
		_bg = StyleBoxFlat.new()
		_bg.bg_color = Color(0.05, 0.08, 0.12, 0.55)
		_bg.corner_radius_top_left = 16
		_bg.corner_radius_top_right = 16
		_bg.corner_radius_bottom_left = 16
		_bg.corner_radius_bottom_right = 16
		_bg.border_color = Color(1, 1, 1, 0.35)
		_bg.border_width_left = 2
		_bg.border_width_top = 2
		_bg.border_width_right = 2
		_bg.border_width_bottom = 2

	## 点击展开:按下记录起点,抬起时移动未超阈值才算点击(拖动视角不误触);
	## 第二根手指按下直接取消本次点击。触摸模拟鼠标忽略防双发(同 MapPanel CR-19)。
	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.device == InputEvent.DEVICE_ID_EMULATION:
				return
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if mb.pressed:
					_begin_press(-2, mb.position)
				else:
					_end_press(-2, mb.position)
				accept_event()
		elif event is InputEventMouseMotion:
			var mm := event as InputEventMouseMotion
			if _press_id == -2 and mm.position.distance_to(_press_pos) > CLICK_MAX_MOVE_PX:
				_press_moved = true
		elif event is InputEventScreenTouch:
			var st := event as InputEventScreenTouch
			if st.pressed:
				_begin_press(st.index, st.position)
			else:
				_end_press(st.index, st.position)
			accept_event()
		elif event is InputEventScreenDrag:
			var sd := event as InputEventScreenDrag
			if _press_id == sd.index and sd.position.distance_to(_press_pos) > CLICK_MAX_MOVE_PX:
				_press_moved = true
			accept_event()

	func _begin_press(id: int, pos: Vector2) -> void:
		if _press_id != -1:
			_press_id = -3 # 已有手指/鼠标按下:多指操作取消点击
			return
		_press_id = id
		_press_pos = pos
		_press_moved = false

	func _end_press(id: int, pos: Vector2) -> void:
		if _press_id == id and not _press_moved \
				and pos.distance_to(_press_pos) <= CLICK_MAX_MOVE_PX:
			clicked.emit()
		if _press_id == id or _press_id == -3:
			_press_id = -1

	func _draw() -> void:
		_ensure_data()
		var center_px: Vector2 = size * 0.5
		var plot := Rect2(MARGIN, MARGIN, size.x - MARGIN * 2.0, size.y - MARGIN * 2.0)
		var scale_px: float = (size.x * 0.5 - MARGIN) / VIEW_RADIUS_M
		var heading: float = 0.0
		var has_player: bool = is_instance_valid(player)
		if has_player:
			_center = Vector2(player.global_position.x, player.global_position.z)
			heading = player.rotation.y # 0 朝北
		draw_style_box(_bg, Rect2(Vector2.ZERO, size))
		# 距离参考：45m 圈 + 十字线（很淡，只作方位感）
		draw_arc(center_px, VIEW_RADIUS_M * 0.5 * scale_px, 0.0, TAU, 48,
				Color(1, 1, 1, 0.12), 1.0, true)
		draw_line(Vector2(plot.position.x, center_px.y),
				Vector2(plot.position.x + plot.size.x, center_px.y),
				Color(1, 1, 1, 0.08), 1.0)
		draw_line(Vector2(center_px.x, plot.position.y),
				Vector2(center_px.x, plot.position.y + plot.size.y),
				Color(1, 1, 1, 0.08), 1.0)
		# 道路在最下，场地次之，建筑最上
		for r: Variant in _roads:
			var rd: Dictionary = r
			_draw_world_rect(rd, plot, center_px, scale_px,
					Color(0.58, 0.6, 0.63, 0.7), false)
		for a: Variant in _areas:
			var ad: Dictionary = a
			_draw_world_rect(ad, plot, center_px, scale_px,
					_area_color(str(ad.get("kind", ""))), false)
		for b: Variant in _buildings:
			var bd: Dictionary = b
			_draw_world_rect(bd, plot, center_px, scale_px,
					_building_color(str(bd.get("type", ""))), true)
		_refresh_remote()
		_draw_remote(plot, center_px, scale_px)
		_draw_compass(center_px)
		_draw_expand_hint()
		if has_player:
			# rotation.y=0 朝北（箭头向上）；yaw 增大朝西转（Godot 左手系绕 y）
			var dir := Vector2(-sin(heading), -cos(heading))
			_draw_arrow(center_px, dir)

	## 首次绘制时缓存数据表（建筑/场地/道路），中心先停出生点。
	func _ensure_data() -> void:
		if _loaded:
			return
		_loaded = true
		_buildings = Campus.buildings()
		_areas = Campus.areas()
		_roads = Campus.data().get("roads", [])
		var spawn: Dictionary = Campus.data().get("spawn", {})
		if not spawn.is_empty():
			_center = Vector2(float(spawn.get("x", 0.0)), float(spawn.get("z", 0.0)))

	## 把数据表里中心 x/z、尺寸 w/d 的矩形换算到地图像素并裁剪后绘制。
	func _draw_world_rect(d: Dictionary, plot: Rect2, center_px: Vector2,
			scale_px: float, color: Color, outline: bool) -> void:
		var cx: float = float(d.get("x", 0.0))
		var cz: float = float(d.get("z", 0.0))
		var w: float = float(d.get("w", 0.0))
		var dep: float = float(d.get("d", 0.0))
		if w <= 0.0 or dep <= 0.0:
			return
		var top_left := center_px + Vector2(
				cx - w * 0.5 - _center.x, cz - dep * 0.5 - _center.y) * scale_px
		var rect := Rect2(top_left, Vector2(w, dep) * scale_px)
		var clipped: Rect2 = rect.intersection(plot)
		if clipped.size.x <= 0.0 or clipped.size.y <= 0.0:
			return # 完全超出显示范围，裁剪不画
		draw_rect(clipped, color)
		if outline:
			draw_rect(clipped, Color(0, 0, 0, 0.35), false, 1.0)

	func _building_color(type: String) -> Color:
		match type:
			"main":
				return Color(0.85, 0.35, 0.3, 0.95) # 主楼红
			"teaching":
				return Color(0.35, 0.55, 0.9, 0.92) # 教学楼蓝
			"training":
				return Color(0.3, 0.7, 0.65, 0.92) # 实训楼青
			"dorm":
				return Color(0.9, 0.6, 0.3, 0.92) # 宿舍橙
			"hall":
				return Color(0.65, 0.5, 0.85, 0.92) # 党校/艺体楼紫
			"canteen":
				return Color(0.9, 0.8, 0.35, 0.92) # 食堂黄
			_:
				return Color(0.6, 0.65, 0.72, 0.92)

	func _area_color(kind: String) -> Color:
		match kind:
			"plaza":
				return Color(0.78, 0.72, 0.62, 0.75) # 中央广场米色
			"parking":
				return Color(0.45, 0.47, 0.5, 0.75) # 停车场灰
			"track":
				return Color(0.71, 0.31, 0.24, 0.8) # 操场跑道红
			"basketball":
				return Color(0.31, 0.6, 0.42, 0.8) # 篮球场绿
			_:
				return Color(0.5, 0.55, 0.5, 0.7)

	## 队友快照:每 0.25s 从 group "remote_players" 读位置/meta 缓存,
	## 绘制只用缓存。自己(player 本体)跳过不重复画点;离线节点已出 group 自动消失。
	func _refresh_remote() -> void:
		var now: int = Time.get_ticks_msec()
		if now < _remote_next_msec:
			return
		_remote_next_msec = now + REMOTE_REFRESH_MSEC
		_remote_cache.clear()
		if not is_inside_tree():
			return
		for n: Node in get_tree().get_nodes_in_group("remote_players"):
			if n == player or not (n is Node3D):
				continue
			var node := n as Node3D
			if not node.is_inside_tree():
				continue
			var nickname: String = str(node.get_meta("nickname", "玩家"))
			var pid: String = str(node.get_meta("player_id", ""))
			var key: String = pid if not pid.is_empty() else nickname
			var gp: Vector3 = node.global_position
			_remote_cache.append({
				"world": Vector2(gp.x, gp.z),
				"nickname": nickname,
				"color": _remote_color(key),
			})

	## 队友配色:按 player_id(无则昵称)哈希取色,同一人小/大地图颜色一致
	## (与 map_panel.gd 的 _remote_color 保持同一调色板)。自己是白色箭头,天然区分。
	func _remote_color(key: String) -> Color:
		match absi(key.hash()) % 6:
			0:
				return Color(0.22, 0.85, 0.45) # 绿
			1:
				return Color(0.15, 0.75, 0.9) # 青
			2:
				return Color(0.95, 0.45, 0.85) # 粉
			3:
				return Color(1.0, 0.62, 0.15) # 橙
			4:
				return Color(0.65, 0.5, 1.0) # 紫
			_:
				return Color(0.95, 0.85, 0.25) # 黄

	## 队友圆点:显示半径内画实心点+昵称缩写(前 2 字,小地图空间小);
	## 半径外钳到绘图区边缘画半透明小点指示方向,不写名字。
	func _draw_remote(plot: Rect2, center_px: Vector2, scale_px: float) -> void:
		for item: Variant in _remote_cache:
			var d: Dictionary = item
			var world: Vector2 = d.get("world", Vector2.ZERO)
			var color: Color = d.get("color", Color.GREEN)
			var p: Vector2 = center_px + (world - _center) * scale_px
			var inside: bool = plot.has_point(p)
			var draw_p := Vector2(
					clampf(p.x, plot.position.x + 6.0, plot.end.x - 6.0),
					clampf(p.y, plot.position.y + 6.0, plot.end.y - 6.0))
			var radius: float = 5.0 if inside else 3.5
			var fill: Color = color if inside else Color(color, 0.55)
			draw_circle(draw_p, radius, fill)
			draw_arc(draw_p, radius, 0.0, TAU, 20, Color(1, 1, 1, 0.9), 1.5, true)
			if inside:
				var nickname: String = str(d.get("nickname", ""))
				if not nickname.is_empty():
					if _font == null:
						_font = WB.system_font()
					var abbrev: String = nickname.substr(0, 2)
					var baseline := Vector2(draw_p.x - 28.0, draw_p.y - 9.0)
					draw_string_outline(_font, baseline, abbrev,
							HORIZONTAL_ALIGNMENT_CENTER, 56.0, 11, 4,
							Color(0, 0, 0, 0.6))
					draw_string(_font, baseline, abbrev,
							HORIZONTAL_ALIGNMENT_CENTER, 56.0, 11, Color.WHITE)

	## 右下角展开提示:双向斜箭头,表示点击可展开大地图。
	func _draw_expand_hint() -> void:
		var c := Vector2(size.x - 15.0, size.y - 15.0)
		var col := Color(1, 1, 1, 0.75)
		draw_line(c + Vector2(-4, 4), c + Vector2(4, -4), col, 1.8, true)
		draw_line(c + Vector2(4, -4), c + Vector2(0, -4), col, 1.8, true)
		draw_line(c + Vector2(4, -4), c + Vector2(4, 0), col, 1.8, true)
		draw_line(c + Vector2(-4, 4), c + Vector2(0, 4), col, 1.8, true)
		draw_line(c + Vector2(-4, 4), c + Vector2(-4, 0), col, 1.8, true)

	## 四边指南针字母，北上固定所以位置不动，N 红色突出。
	func _draw_compass(center_px: Vector2) -> void:
		var edge: float = MARGIN * 0.5
		_draw_letter("N", Vector2(center_px.x, edge), Color(1.0, 0.32, 0.26))
		_draw_letter("S", Vector2(center_px.x, size.y - edge), Color(1, 1, 1, 0.9))
		_draw_letter("W", Vector2(edge, center_px.y), Color(1, 1, 1, 0.9))
		_draw_letter("E", Vector2(size.x - edge, center_px.y), Color(1, 1, 1, 0.9))

	func _draw_letter(text: String, center: Vector2, color: Color) -> void:
		if _font == null:
			_font = WB.system_font()
		var font_size: int = 14
		# draw_string 的 pos 是基线左端，用 40px 宽居中对齐到 center.x
		var baseline := Vector2(center.x - 20.0, center.y + font_size * 0.36)
		draw_string(_font, baseline, text, HORIZONTAL_ALIGNMENT_CENTER,
				40.0, font_size, color)

	## 居中玩家箭头：白色三角带凹口，深色描边，dir 为地图像素方向。
	func _draw_arrow(center_px: Vector2, dir: Vector2) -> void:
		var perp := Vector2(-dir.y, dir.x)
		var tip: Vector2 = center_px + dir * 11.0
		var left: Vector2 = center_px - dir * 7.0 + perp * 6.0
		var notch: Vector2 = center_px - dir * 3.5
		var right: Vector2 = center_px - dir * 7.0 - perp * 6.0
		var points := PackedVector2Array([tip, left, notch, right])
		var shadow := PackedVector2Array()
		for p: Vector2 in points:
			shadow.append(p + Vector2(1.0, 1.0))
		draw_colored_polygon(shadow, Color(0, 0, 0, 0.45))
		draw_colored_polygon(points, Color.WHITE)
		var outline := PackedVector2Array([tip, left, notch, right, tip])
		draw_polyline(outline, Color(0.05, 0.08, 0.12, 0.9), 1.5, true)

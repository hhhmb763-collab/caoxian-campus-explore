class_name MapPanel
extends CanvasLayer
## 游戏内大地图：按真实比例 427×326m 绘制（北上：x 东向右、z 南向下），
## 数据直接读 Campus.data()。点击建筑/场地/校门弹出菜单，可传送或选为导航目的地。
## 集成方式：
##   var map := MapPanel.new(); add_child(map); map.bind_player(player)
##   map.teleport_requested.connect(func(name, pos, yaw): ...) # yaw_deg=0 朝北
##   map.navigate_requested.connect(func(name, pos): ...)
## 自带右上角「地图」按钮（设置按钮下方）；也可外部调 toggle_map()（M 键同样开关）。

signal teleport_requested(target_name: String, pos: Vector3, yaw_deg: float)
signal navigate_requested(target_name: String, pos: Vector3)
signal opened ## CR-05 模态互斥:集成方收到后关设置面板

const CAMPUS_W := 427.0
const CAMPUS_D := 326.0

var _player: Node3D
var _open := false
var _map_button: Button
var _overlay: ColorRect
var _canvas: MapCanvas
var _title: Label
var _legend: RichTextLabel
var _close_button: Button
var _menu: PanelContainer
var _menu_title: Label
var _entries: Array = [] # [{name,kind,type,x,z,w,d,teleport_pos,teleport_yaw,nav_pos}]
var _selected: Dictionary = {}
var _refresh_acc := 0.0

func _init() -> void:
	layer = 25
	_build_map_button()
	_build_overlay()
	_overlay.visible = false

func _ready() -> void:
	# _init 阶段 get_viewport() 为 null，窗口尺寸变化监听只能进树后连接
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(_layout):
		vp.size_changed.connect(_layout)
	if _open:
		_layout()

func bind_player(p: Node3D) -> void:
	_player = p
	_refresh_player_marker()

func is_open() -> bool:
	return _open

func toggle_map() -> void:
	if _open:
		_close()
	else:
		_open_map()

## CR-05/06 外部关闭(模态互斥/安卓返回键)
func close_map() -> void:
	if _open:
		_close()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo:
			if k.keycode == KEY_M:
				toggle_map()
				get_viewport().set_input_as_handled()
			elif k.keycode == KEY_ESCAPE and _open:
				_close()
				get_viewport().set_input_as_handled()

func _process(delta: float) -> void:
	if not _open:
		return
	_refresh_acc += delta
	if _refresh_acc >= 0.15:
		_refresh_acc = 0.0
		_refresh_player_marker()
		_canvas.queue_redraw()

# ---------------------------------------------------------------- 打开/关闭

func _open_map() -> void:
	_open = true
	opened.emit() # CR-05 通知集成方关设置,地图不叠设置
	_rebuild_entries()
	_selected = {}
	_menu.visible = false
	_overlay.visible = true
	_map_button.visible = false
	_layout()
	_refresh_player_marker()
	_canvas.queue_redraw()

func _close() -> void:
	_open = false
	_selected = {}
	_menu.visible = false
	_overlay.visible = false
	_map_button.visible = true

func _refresh_player_marker() -> void:
	if _canvas == null:
		return
	if _player != null and is_instance_valid(_player):
		var gp := _player.global_position if _player.is_inside_tree() else _player.position
		_canvas.player_world = Vector2(gp.x, gp.z)
		# 约定 yaw_deg=0 朝北，rotation.y = -deg_to_rad(yaw_deg)
		_canvas.player_yaw_deg = -rad_to_deg(_player.rotation.y)
		_canvas.has_player = true
	else:
		_canvas.has_player = false

# ---------------------------------------------------------------- 数据/落点

func _rebuild_entries() -> void:
	_entries.clear()
	var data := Campus.data()
	for a_v in Campus.areas():
		var a: Dictionary = a_v
		var x := float(a.get("x", 0.0))
		var z := float(a.get("z", 0.0))
		var w := float(a.get("w", 0.0))
		var d := float(a.get("d", 0.0))
		var kind := str(a.get("kind", ""))
		var pos := Vector3(x, 0.3, z)
		var yaw := 0.0
		match kind:
			"track": # 操场西侧跑道边，面朝东看向场地
				pos = Vector3(x - w * 0.5 + 4.0, 0.3, z)
				yaw = 90.0
			"basketball": # 篮球场南侧空地，朝北
				pos = Vector3(x, 0.3, z + d * 0.5 + 5.0)
			"parking": # 停车场南缘车道，朝北（避开车位上的车）
				pos = Vector3(x, 0.3, z + d * 0.5 - 3.0)
			_: # 中央广场中心，朝北
				pos = Vector3(x, 0.3, z)
		_entries.append({
			"name": str(a.get("name", "")), "kind": "area", "type": kind,
			"x": x, "z": z, "w": w, "d": d,
			"teleport_pos": pos, "teleport_yaw": yaw, "nav_pos": pos,
		})
	for b_v in Campus.buildings():
		var b: Dictionary = b_v
		var x := float(b.get("x", 0.0))
		var z := float(b.get("z", 0.0))
		var w := float(b.get("w", 0.0))
		var d := float(b.get("d", 0.0))
		var door_south := str(b.get("door", "south")) != "north"
		# 入口前 7m 空地，面向建筑：南门在建筑南侧朝北(0°)，北门反之(180°)
		var pos := Vector3(x, 0.3, z + d * 0.5 + 7.0) if door_south \
			else Vector3(x, 0.3, z - d * 0.5 - 7.0)
		_entries.append({
			"name": str(b.get("name", "")), "kind": "building",
			"type": str(b.get("type", "")),
			"x": x, "z": z, "w": w, "d": d,
			"teleport_pos": pos, "teleport_yaw": 0.0 if door_south else 180.0,
			"nav_pos": pos,
		})
	var gate: Dictionary = data.get("gate", {})
	var spawn: Dictionary = data.get("spawn", {})
	var gx := float(gate.get("x", -50.0))
	var gz := float(gate.get("z", 136.0))
	var spawn_pos := Vector3(float(spawn.get("x", gx)), 0.3, float(spawn.get("z", gz + 16.0)))
	_entries.append({
		"name": "校门", "kind": "gate", "type": "gate",
		"x": gx, "z": gz, "w": float(gate.get("width", 26.0)), "d": 10.0,
		"teleport_pos": spawn_pos,
		"teleport_yaw": float(spawn.get("yaw_deg", 0.0)),
		"nav_pos": Vector3(gx, 0.3, gz),
	})
	_entries.append({
		"name": "操场直升机", "kind": "area", "type": "heli",
		"x": 129.0, "z": 47.0, "w": 14.0, "d": 14.0,
		"teleport_pos": Vector3(122, 0.3, 47), "teleport_yaw": 90.0,
		"nav_pos": Vector3(122, 0.3, 47),
	})
	_canvas.entries = _entries
	_canvas.roads = data.get("roads", [])
	_canvas.selected_name = ""

# ---------------------------------------------------------------- 点击/菜单

func _on_canvas_clicked(world: Vector2, local: Vector2) -> void:
	# CR-19 去重改 device 判断(见 MapCanvas._gui_input 忽略模拟鼠标),不再用时间窗
	var hit := _hit_test(world)
	if hit.is_empty():
		_selected = {}
		_canvas.selected_name = ""
		_menu.visible = false
		_canvas.queue_redraw()
		return
	_selected = hit
	_canvas.selected_name = str(hit.get("name", ""))
	_canvas.queue_redraw()
	_menu_title.text = str(hit.get("name", ""))
	_menu.visible = true
	_menu.reset_size()
	var vp := get_viewport().get_visible_rect().size
	var want := _canvas.global_position + local + Vector2(14, 14)
	want.x = clampf(want.x, 8.0, maxf(8.0, vp.x - _menu.size.x - 8.0))
	want.y = clampf(want.y, 8.0, maxf(8.0, vp.y - _menu.size.y - 8.0))
	_menu.global_position = want

## 命中优先级：建筑 > 校门 > 场地；同类取面积最小者（重叠时更具体）
func _hit_test(world: Vector2) -> Dictionary:
	var best: Dictionary = {}
	var best_rank := 99
	var best_area := INF
	for e_v in _entries:
		var e: Dictionary = e_v
		var pad := 6.0 if str(e.get("kind", "")) == "gate" else 1.5
		var hw := float(e.get("w", 0.0)) * 0.5 + pad
		var hd := float(e.get("d", 0.0)) * 0.5 + pad
		if absf(world.x - float(e.get("x", 0.0))) > hw:
			continue
		if absf(world.y - float(e.get("z", 0.0))) > hd:
			continue
		var rank := 2
		match str(e.get("kind", "")):
			"building":
				rank = 0
			"gate":
				rank = 1
		var area := float(e.get("w", 0.0)) * float(e.get("d", 0.0))
		if rank < best_rank or (rank == best_rank and area < best_area):
			best = e
			best_rank = rank
			best_area = area
	return best

func _on_teleport_pressed() -> void:
	if _selected.is_empty():
		return
	var target_name := str(_selected.get("name", ""))
	var pos: Vector3 = _selected.get("teleport_pos", Vector3(0, 0.3, 0))
	var yaw := float(_selected.get("teleport_yaw", 0.0))
	_close()
	teleport_requested.emit(target_name, pos, yaw)

func _on_navigate_pressed() -> void:
	if _selected.is_empty():
		return
	var target_name := str(_selected.get("name", ""))
	var pos: Vector3 = _selected.get("nav_pos", Vector3(0, 0.3, 0))
	_close()
	navigate_requested.emit(target_name, pos)

# ---------------------------------------------------------------- UI 构建

func _style(bg: Color, radius: int = 24) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.corner_radius_top_left = radius
	s.corner_radius_top_right = radius
	s.corner_radius_bottom_left = radius
	s.corner_radius_bottom_right = radius
	s.border_color = Color(1, 1, 1, 0.35)
	s.border_width_left = 2
	s.border_width_top = 2
	s.border_width_right = 2
	s.border_width_bottom = 2
	return s

func _make_button(text: String, font_size: int = 25) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_override("font", WB.system_font())
	btn.add_theme_font_size_override("font_size", font_size)
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.add_theme_color_override("font_pressed_color", Color.WHITE)
	btn.add_theme_color_override("font_focus_color", Color.WHITE)
	btn.add_theme_stylebox_override("normal", _style(Color(0.05, 0.08, 0.12, 0.55)))
	btn.add_theme_stylebox_override("hover", _style(Color(0.05, 0.08, 0.12, 0.55)))
	btn.add_theme_stylebox_override("pressed", _style(Color(0.2, 0.38, 0.62, 0.75)))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	return btn

func _build_map_button() -> void:
	# 右上角、设置按钮（y=12 高48）下方：y=72，宽88 高48，右距16
	_map_button = _make_button("地图")
	_map_button.name = "MapButton"
	_map_button.anchor_left = 1.0
	_map_button.anchor_right = 1.0
	_map_button.offset_left = -104
	_map_button.offset_right = -16
	_map_button.offset_top = 72
	_map_button.offset_bottom = 120
	_map_button.pressed.connect(toggle_map)
	add_child(_map_button)

func _build_overlay() -> void:
	_overlay = ColorRect.new()
	_overlay.name = "MapOverlay"
	_overlay.color = Color(0.02, 0.04, 0.07, 0.74)
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_STOP # 挡住摇杆/视角拖动
	add_child(_overlay)

	_title = Label.new()
	_title.text = "校园地图 · 点击建筑 / 场地 / 校门"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_override("font", WB.system_font())
	_title.add_theme_font_size_override("font_size", 26)
	_title.add_theme_color_override("font_color", Color.WHITE)
	_title.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
	_title.add_theme_constant_override("shadow_offset_x", 1)
	_title.add_theme_constant_override("shadow_offset_y", 1)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.add_child(_title)

	_canvas = MapCanvas.new()
	_canvas.name = "MapCanvas"
	_canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	_canvas.clicked.connect(_on_canvas_clicked)
	_overlay.add_child(_canvas)

	_legend = RichTextLabel.new()
	_legend.bbcode_enabled = true
	_legend.fit_content = true
	_legend.scroll_active = false
	_legend.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_legend.add_theme_font_override("normal_font", WB.system_font())
	_legend.add_theme_font_size_override("normal_font_size", 19)
	_legend.add_theme_color_override("default_color", Color(1, 1, 1, 0.92))
	_legend.text = "[color=#4a86c8]■[/color] 教学楼  [color=#35a08a]■[/color] 实训楼  " \
		+ "[color=#d08a45]■[/color] 宿舍  [color=#c04545]■[/color] 主楼  " \
		+ "[color=#9070b8]■[/color] 艺体楼/党校  [color=#8ab84a]■[/color] 食堂  " \
		+ "[color=#f2c230]★[/color] 校门  [color=#3a9bdc]●[/color] 我的位置"
	_overlay.add_child(_legend)

	_close_button = _make_button("关闭")
	_close_button.name = "MapCloseButton"
	_close_button.pressed.connect(_close)
	_overlay.add_child(_close_button)

	_build_menu()

func _build_menu() -> void:
	_menu = PanelContainer.new()
	_menu.name = "MapMenu"
	var panel_style := _style(Color(0.05, 0.08, 0.12, 0.88), 18)
	panel_style.content_margin_left = 16
	panel_style.content_margin_right = 16
	panel_style.content_margin_top = 12
	panel_style.content_margin_bottom = 12
	_menu.add_theme_stylebox_override("panel", panel_style)
	_menu.visible = false
	_overlay.add_child(_menu)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	_menu.add_child(vbox)

	_menu_title = Label.new()
	_menu_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_menu_title.add_theme_font_override("font", WB.system_font())
	_menu_title.add_theme_font_size_override("font_size", 26)
	_menu_title.add_theme_color_override("font_color", Color.WHITE)
	vbox.add_child(_menu_title)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 10)
	vbox.add_child(hbox)
	var teleport_btn := _make_button("传送", 24)
	teleport_btn.custom_minimum_size = Vector2(84, 48)
	teleport_btn.pressed.connect(_on_teleport_pressed)
	hbox.add_child(teleport_btn)
	var nav_btn := _make_button("导航", 24)
	nav_btn.custom_minimum_size = Vector2(84, 48)
	nav_btn.pressed.connect(_on_navigate_pressed)
	hbox.add_child(nav_btn)
	var cancel_btn := _make_button("取消", 24)
	cancel_btn.custom_minimum_size = Vector2(84, 48)
	cancel_btn.pressed.connect(func() -> void:
		_selected = {}
		_canvas.selected_name = ""
		_menu.visible = false
		_canvas.queue_redraw())
	hbox.add_child(cancel_btn)

## 画布按 427:326 等比居中，上留标题、下留图例
func _layout() -> void:
	if _overlay == null or not _open:
		return
	var viewport := get_viewport()
	if viewport == null:
		return
	var vp := viewport.get_visible_rect().size
	var avail := Vector2(vp.x - 32.0, vp.y - 64.0 - 52.0)
	var scale := minf(avail.x / CAMPUS_W, avail.y / CAMPUS_D)
	var size := Vector2(CAMPUS_W * scale, CAMPUS_D * scale)
	_canvas.position = Vector2((vp.x - size.x) * 0.5, 64.0 + (avail.y - size.y) * 0.5)
	_canvas.size = size
	_title.position = Vector2(0, 12)
	_title.size = Vector2(vp.x, 40)
	_close_button.position = Vector2(vp.x - 104.0, 12)
	_close_button.size = Vector2(88, 48)
	_legend.reset_size()
	_legend.position = Vector2((vp.x - _legend.size.x) * 0.5, vp.y - 44.0)
	_canvas.queue_redraw()

# ---------------------------------------------------------------- 地图画布

class MapCanvas:
	extends Control
	signal clicked(world: Vector2, local: Vector2)

	const W := 427.0
	const D := 326.0

	var entries: Array = []
	var roads: Array = []
	var selected_name := ""
	var player_world := Vector2.ZERO
	var player_yaw_deg := 0.0
	var has_player := false

	func _scale() -> float:
		return size.x / W if size.x > 0.0 else 1.0

	func _to_map(wx: float, wz: float) -> Vector2:
		var s := _scale()
		return Vector2((wx + W * 0.5) * s, (wz + D * 0.5) * s)

	func _to_world(local: Vector2) -> Vector2:
		var s := _scale()
		return Vector2(local.x / s - W * 0.5, local.y / s - D * 0.5)

	func _rect_of(e: Dictionary) -> Rect2:
		var s := _scale()
		var c := _to_map(float(e.get("x", 0.0)), float(e.get("z", 0.0)))
		var sz := Vector2(float(e.get("w", 0.0)) * s, float(e.get("d", 0.0)) * s)
		return Rect2(c - sz * 0.5, sz)

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.device == InputEvent.DEVICE_ID_EMULATION:
				return # CR-19 触摸模拟鼠标忽略,只走触摸分支防双发
			if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
				clicked.emit(_to_world(mb.position), mb.position)
				accept_event()
		elif event is InputEventScreenTouch:
			var st := event as InputEventScreenTouch
			if st.pressed:
				clicked.emit(_to_world(st.position), st.position)
				accept_event()

	func _building_color(type: String) -> Color:
		match type:
			"teaching":
				return Color.html("#4a86c8")
			"training":
				return Color.html("#35a08a")
			"dorm":
				return Color.html("#d08a45")
			"main":
				return Color.html("#c04545")
			"hall":
				return Color.html("#9070b8")
			"canteen":
				return Color.html("#8ab84a")
			_:
				return Color.html("#7a8a99")

	func _draw_label(text: String, rect: Rect2, font_size: int, color: Color = Color.WHITE) -> void:
		if text.is_empty() or rect.size.x < 8.0:
			return
		var font := WB.system_font()
		# 名称过宽时缩字号，避免溢出矩形太多
		var fs := font_size
		while fs > 9 and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > rect.size.x - 4.0:
			fs -= 1
		var pos := Vector2(rect.position.x, rect.get_center().y + fs * 0.36)
		draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, fs, 4, Color(0, 0, 0, 0.55))
		draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, fs, color)

	func _draw_capsule(rect: Rect2, color: Color) -> void:
		# 竖向胶囊（操场）：中间矩形 + 两端半圆
		var r := rect.size.x * 0.5
		var top_c := Vector2(rect.get_center().x, rect.position.y + r)
		var bot_c := Vector2(rect.get_center().x, rect.end.y - r)
		draw_rect(Rect2(rect.position.x, top_c.y, rect.size.x, bot_c.y - top_c.y), color)
		draw_circle(top_c, r, color)
		draw_circle(bot_c, r, color)

	func _draw_area(e: Dictionary, font_size: int) -> void:
		var rect := _rect_of(e)
		var kind := str(e.get("type", ""))
		match kind:
			"track":
				_draw_capsule(rect, Color.html("#b5503c")) # 跑道红边
				var inner := rect.grow(-12.0 * _scale())
				_draw_capsule(inner, Color.html("#4c9450")) # 内场绿
				var field := Rect2(inner.get_center() - Vector2(34, 52.5) * _scale(),
					Vector2(68, 105) * _scale())
				draw_rect(field, Color(1, 1, 1, 0.85), false, 1.5)
				draw_line(Vector2(field.position.x, field.get_center().y),
					Vector2(field.end.x, field.get_center().y), Color(1, 1, 1, 0.85), 1.5)
			"basketball":
				draw_rect(rect, Color.html("#9a958a"))
				var s := _scale()
				for ix in range(6):
					for iz in range(2):
						var cx: float = rect.position.x + (7.5 + ix * 18.0) * s
						var cy: float = rect.position.y + (14.0 + iz * 32.0) * s
						var cell := Rect2(Vector2(cx, cy) - Vector2(7.5, 14) * s, Vector2(15, 28) * s)
						var c := Color.html("#c05a4a") if (ix + iz) % 2 == 0 else Color.html("#4e9a6a")
						draw_rect(cell, c)
						draw_rect(cell, Color(1, 1, 1, 0.7), false, 1.0)
			"plaza":
				draw_rect(rect, Color.html("#c6b99e"))
				var axis := Rect2(rect.get_center().x - 7.0 * _scale(), rect.position.y,
					14.0 * _scale(), rect.size.y)
				draw_rect(axis, Color.html("#ddd2b8"))
			"parking":
				draw_rect(rect, Color.html("#5a5d5f"))
				var s2 := _scale()
				for row_v in [-0.28, 0.28]:
					var row: float = row_v
					var ry: float = rect.get_center().y + row * rect.size.y
					for i in range(14):
						var lx: float = rect.position.x + (4.0 + i * 6.0) * s2
						if lx < rect.end.x - 2.0:
							draw_line(Vector2(lx, ry - 3.5 * s2), Vector2(lx, ry + 3.5 * s2),
								Color(1, 1, 1, 0.55), 1.0)
			_:
				draw_rect(rect, Color.html("#8a9a7a"))
		draw_rect(rect, Color(0, 0, 0, 0.35), false, 1.5)
		var label_color := Color(0.16, 0.14, 0.1) if kind == "plaza" else Color.WHITE
		_draw_label(str(e.get("name", "")), rect, font_size, label_color)

	func _draw() -> void:
		if size.x <= 0.0 or size.y <= 0.0:
			return
		var s := _scale()
		var font_size := clampi(int(round(s * 9.0)), 11, 24)
		var campus := Rect2(Vector2.ZERO, size)
		# 校园底（草地）+ 边框
		draw_rect(campus, Color.html("#33582f"))
		# 场地
		for e_v in entries:
			var e: Dictionary = e_v
			if str(e.get("kind", "")) == "area":
				_draw_area(e, font_size)
		# 道路（浅色线，裁剪到校园内）
		for r_v in roads:
			var r: Dictionary = r_v
			var c := _to_map(float(r.get("x", 0.0)), float(r.get("z", 0.0)))
			var sz := Vector2(float(r.get("w", 0.0)) * s, float(r.get("d", 0.0)) * s)
			var rr := Rect2(c - sz * 0.5, sz).intersection(campus)
			if rr.size.x > 0.0 and rr.size.y > 0.0:
				draw_rect(rr, Color(0.88, 0.87, 0.82, 0.5))
		# 建筑
		for e_v in entries:
			var e: Dictionary = e_v
			if str(e.get("kind", "")) != "building":
				continue
			var rect := _rect_of(e)
			draw_rect(rect, _building_color(str(e.get("type", ""))))
			draw_rect(rect, Color(0, 0, 0, 0.45), false, 1.5)
			# 入口小三角（南门朝下 / 北门朝上）
			var pos: Vector3 = e.get("teleport_pos", Vector3.ZERO)
			var door_side := 1.0 if pos.z > float(e.get("z", 0.0)) else -1.0
			var dc := Vector2(rect.get_center().x,
				rect.get_center().y + door_side * rect.size.y * 0.5)
			var tri := PackedVector2Array([
				dc + Vector2(-5, 0), dc + Vector2(5, 0),
				dc + Vector2(0, door_side * 8.0)])
			draw_colored_polygon(tri, Color(1, 1, 1, 0.9))
			_draw_label(str(e.get("name", "")), rect, font_size)
		# 校门标记
		for e_v in entries:
			var e: Dictionary = e_v
			if str(e.get("kind", "")) != "gate":
				continue
			var rect := _rect_of(e)
			draw_rect(rect, Color.html("#f2c230"))
			draw_rect(rect, Color(0, 0, 0, 0.5), false, 1.5)
			var star := rect.get_center()
			var pts := PackedVector2Array()
			for i in range(10):
				var ang := -PI * 0.5 + TAU * float(i) / 10.0
				var rad := 11.0 if i % 2 == 0 else 4.5
				pts.append(star + Vector2(cos(ang), sin(ang)) * rad)
			draw_colored_polygon(pts, Color.html("#c62f2f"))
			var label_rect := Rect2(star.x - 40.0, rect.position.y - font_size - 8.0, 80.0, font_size + 4.0)
			_draw_label("校门", label_rect, font_size, Color.html("#ffe28a"))
		# 选中高亮
		if not selected_name.is_empty():
			for e_v in entries:
				var e: Dictionary = e_v
				if str(e.get("name", "")) == selected_name:
					var rect := _rect_of(e).grow(3.0)
					draw_rect(rect, Color(1, 0.85, 0.2, 0.22))
					draw_rect(rect, Color.html("#ffd23a"), false, 3.0)
		# 玩家位置 + 朝向箭头（yaw 0=北=上，90=东=右）
		if has_player:
			var p := _to_map(player_world.x, player_world.y)
			p.x = clampf(p.x, 10.0, size.x - 10.0)
			p.y = clampf(p.y, 10.0, size.y - 10.0)
			var yaw := deg_to_rad(player_yaw_deg)
			var dir := Vector2(sin(yaw), -cos(yaw))
			var side := Vector2(-dir.y, dir.x)
			var arrow := PackedVector2Array([
				p + dir * 20.0, p + side * 8.0 - dir * 4.0, p - side * 8.0 - dir * 4.0])
			draw_colored_polygon(arrow, Color.html("#3a9bdc"))
			draw_polyline(PackedVector2Array([arrow[0], arrow[1], arrow[2], arrow[0]]),
				Color.WHITE, 2.0)
			draw_circle(p, 6.0, Color.html("#3a9bdc"))
			draw_arc(p, 6.0, 0, TAU, 24, Color.WHITE, 2.0)
		_draw_compass(font_size)
		_draw_scale_bar(font_size)
		draw_rect(campus, Color(1, 1, 1, 0.8), false, 2.5)

	func _draw_compass(font_size: int) -> void:
		var c := Vector2(size.x - 34.0, 34.0)
		draw_circle(c, 24.0, Color(0.05, 0.08, 0.12, 0.65))
		draw_arc(c, 24.0, 0, TAU, 32, Color(1, 1, 1, 0.6), 1.5)
		var tri := PackedVector2Array([c + Vector2(0, -19), c + Vector2(6, 2), c + Vector2(-6, 2)])
		draw_colored_polygon(tri, Color.html("#c62f2f"))
		_draw_label("北", Rect2(c.x - 16.0, c.y + 2.0, 32.0, font_size), font_size)

	func _draw_scale_bar(font_size: int) -> void:
		var s := _scale()
		var len50 := 50.0 * s
		var base := Vector2(14.0, size.y - 16.0)
		draw_rect(Rect2(base.x - 4.0, base.y - font_size - 8.0, len50 + 8.0, font_size + 14.0),
			Color(0.05, 0.08, 0.12, 0.55))
		draw_line(base, base + Vector2(len50, 0), Color.WHITE, 3.0)
		draw_line(base, base + Vector2(0, -6), Color.WHITE, 2.0)
		draw_line(base + Vector2(len50, 0), base + Vector2(len50, -6), Color.WHITE, 2.0)
		_draw_label("50m", Rect2(base.x, base.y - font_size - 6.0, len50, font_size), font_size - 2)

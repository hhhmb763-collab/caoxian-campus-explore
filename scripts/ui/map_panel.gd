class_name MapPanel
extends CanvasLayer
## 游戏内大地图：按真实比例 427×326m 绘制（北上：x 东向右、z 南向下），
## 数据直接读 Campus.data()。点击建筑/场地/校门弹出菜单，可传送或选为导航目的地。
## 可缩放（双指捏合/滚轮/右侧 +/- 按钮，0.5x~4x）可拖动平移；拖动与点击
## 用移动距离阈值区分，拖动不误触传送菜单。关闭：关闭按钮/Esc/M 键/点地图
## 画布外区域/外部 close_map()（安卓返回键由集成方分发到 close_map）。
## 联机队友读 group "remote_players"（meta nickname/player_id）画彩色圆点+全名，
## 每 0.25s 刷新快照；自己是蓝色箭头不重复画点，离线节点移除后自动消失。
## 集成方式：
##   var map := MapPanel.new(); add_child(map); map.bind_player(player)
##   map.teleport_requested.connect(func(name, pos, yaw): ...) # yaw_deg=0 朝北
##   map.navigate_requested.connect(func(name, pos): ...)
##   minimap.expand_requested.connect(map.open_map) # 点小地图展开大地图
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
var _zoom_in_button: Button
var _zoom_out_button: Button
var _zoom_reset_button: Button
var _menu: PanelContainer
var _menu_title: Label
var _entries: Array = [] # [{name,kind,type,x,z,w,d,teleport_pos,teleport_yaw,nav_pos}]
var _selected: Dictionary = {}
var _refresh_acc := 0.0
var _remote_acc := 0.0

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
	_refresh_remote_players() # 自己若在 remote_players 组里,换绑定后重新排除

func is_open() -> bool:
	return _open

func toggle_map() -> void:
	if _open:
		_close()
	else:
		_open_map()

## 公开打开(点小地图展开等外部入口):已打开时不重置缩放/选中。
func open_map() -> void:
	if not _open:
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
	_remote_acc += delta
	if _remote_acc >= 0.25:
		_remote_acc = 0.0
		_refresh_remote_players()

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
	_canvas.reset_view() # 每次打开回到全图 1x,缩放/平移不跨次保留
	_refresh_player_marker()
	_remote_acc = 0.0
	_refresh_remote_players()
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

## 队友快照:每 0.25s 从 group "remote_players" 读位置/meta 交给画布绘制,
## 不依赖联机模块具体类。自己(_player 本体)跳过;离线节点已出 group 自动消失。
func _refresh_remote_players() -> void:
	if _canvas == null:
		return
	var list: Array = []
	if is_inside_tree():
		for n: Node in get_tree().get_nodes_in_group("remote_players"):
			if n == _player or not (n is Node3D):
				continue
			var node := n as Node3D
			if not node.is_inside_tree():
				continue
			var nickname: String = str(node.get_meta("nickname", "玩家"))
			var pid: String = str(node.get_meta("player_id", ""))
			var key: String = pid if not pid.is_empty() else nickname
			var gp: Vector3 = node.global_position
			list.append({
				"world": Vector2(gp.x, gp.z),
				"nickname": nickname,
				"color": _remote_color(key),
			})
	_canvas.remote_players = list
	if _open:
		_canvas.queue_redraw()

## 队友配色:按 player_id(无则昵称)哈希取色,与 minimap.gd 同一调色板,
## 同一人小/大地图颜色一致;自己是蓝色箭头,天然区分。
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

## 拖动/缩放后菜单与建筑位置脱节:只藏菜单,保留选中高亮。
func _on_canvas_view_changed() -> void:
	_menu.visible = false

## 点地图画布外(标题/图例边距区,事件落到 overlay 本体)关闭大地图。
## 画布/按钮/菜单的点击已被各自 accept,不会冒泡到这里。
func _on_overlay_gui_input(event: InputEvent) -> void:
	if not _open:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.device == InputEvent.DEVICE_ID_EMULATION:
			return
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			_close()
	elif event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			_close()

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
	_overlay.gui_input.connect(_on_overlay_gui_input) # 点画布外关闭
	add_child(_overlay)

	_title = Label.new()
	_title.text = "校园地图 · 点击建筑 · 拖动/双指缩放"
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
	_canvas.clip_contents = true # 缩放/平移后地图不溢出画布盖住标题图例
	_canvas.clicked.connect(_on_canvas_clicked)
	_canvas.view_changed.connect(_on_canvas_view_changed)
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
		+ "[color=#f2c230]★[/color] 校门  [color=#3a9bdc]●[/color] 我的位置  " \
		+ "[color=#38d973]●[/color] 队友"
	_overlay.add_child(_legend)

	_close_button = _make_button("关闭")
	_close_button.name = "MapCloseButton"
	_close_button.pressed.connect(_close)
	_overlay.add_child(_close_button)

	# 右侧缩放按钮组(关闭按钮下方竖排):放大/缩小以画布中心为焦点,复位回全图
	_zoom_in_button = _make_button("+", 30)
	_zoom_in_button.name = "MapZoomInButton"
	_zoom_in_button.pressed.connect(func() -> void: _canvas.zoom_by(1.35))
	_overlay.add_child(_zoom_in_button)
	_zoom_out_button = _make_button("−", 30)
	_zoom_out_button.name = "MapZoomOutButton"
	_zoom_out_button.pressed.connect(func() -> void: _canvas.zoom_by(1.0 / 1.35))
	_overlay.add_child(_zoom_out_button)
	_zoom_reset_button = _make_button("复位", 20)
	_zoom_reset_button.name = "MapZoomResetButton"
	_zoom_reset_button.pressed.connect(func() -> void: _canvas.reset_view())
	_overlay.add_child(_zoom_reset_button)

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
	_zoom_in_button.position = Vector2(vp.x - 72.0, 72)
	_zoom_in_button.size = Vector2(56, 56)
	_zoom_out_button.position = Vector2(vp.x - 72.0, 136)
	_zoom_out_button.size = Vector2(56, 56)
	_zoom_reset_button.position = Vector2(vp.x - 72.0, 200)
	_zoom_reset_button.size = Vector2(56, 44)
	_legend.reset_size()
	_legend.position = Vector2((vp.x - _legend.size.x) * 0.5, vp.y - 44.0)
	_canvas.queue_redraw()

# ---------------------------------------------------------------- 地图画布

class MapCanvas:
	extends Control
	signal clicked(world: Vector2, local: Vector2)
	signal view_changed ## 缩放/平移后发出,外层据此藏起传送菜单

	const W := 427.0
	const D := 326.0
	const MIN_ZOOM := 0.5
	const MAX_ZOOM := 4.0
	const CLICK_MAX_MOVE_PX := 12.0 # 超过视为拖动平移,不触发点击菜单

	var entries: Array = []
	var roads: Array = []
	var selected_name := ""
	var player_world := Vector2.ZERO
	var player_yaw_deg := 0.0
	var has_player := false
	var remote_players: Array = [] # [{world:Vector2, nickname:String, color:Color}]
	var zoom := 1.0
	var pan := Vector2.ZERO # 地图左上角相对画布左上角的像素偏移

	var _touches: Dictionary = {} # 触摸 index -> 当前位置 Vector2
	var _press_id: int = -1 # -1 无 / -2 鼠标 / >=0 触摸 index / -3 捏合后单指(禁点击)
	var _press_pos := Vector2.ZERO
	var _press_moved: bool = false
	var _pinching: bool = false
	var _last_pinch_dist: float = 0.0
	var _last_pinch_mid := Vector2.ZERO

	func _notification(what: int) -> void:
		if what == NOTIFICATION_RESIZED:
			_clamp_pan() # 窗口尺寸变化后地图不许停在画布外

	## 回到全图 1x(打开地图/复位按钮)。
	func reset_view() -> void:
		zoom = 1.0
		pan = Vector2.ZERO
		_clamp_pan()
		queue_redraw()
		view_changed.emit()

	## 以 focal(画布坐标,默认中心)为焦点按倍率缩放,按钮/滚轮共用。
	func zoom_by(factor: float, focal: Vector2 = Vector2(-1.0, -1.0)) -> void:
		var f: Vector2 = focal if focal.x >= 0.0 else size * 0.5
		_zoom_at(f, zoom * factor)

	func _zoom_at(focal: Vector2, new_zoom: float) -> void:
		var clamped: float = clampf(new_zoom, MIN_ZOOM, MAX_ZOOM)
		if is_equal_approx(clamped, zoom):
			return
		# 焦点下的世界点缩放前后不动:pan 随倍率绕焦点调整
		pan = focal - (focal - pan) * (clamped / zoom)
		zoom = clamped
		_clamp_pan()
		queue_redraw()
		view_changed.emit()

	func _pan_by(delta: Vector2) -> void:
		if delta.is_zero_approx():
			return
		pan += delta
		_clamp_pan()
		queue_redraw()
		view_changed.emit()

	## 地图比画布小(zoom<1)时居中;比画布大时钳住不露大片空白。
	func _clamp_pan() -> void:
		var map_size: Vector2 = size * zoom
		if map_size.x <= size.x:
			pan.x = (size.x - map_size.x) * 0.5
		else:
			pan.x = clampf(pan.x, size.x - map_size.x, 0.0)
		if map_size.y <= size.y:
			pan.y = (size.y - map_size.y) * 0.5
		else:
			pan.y = clampf(pan.y, size.y - map_size.y, 0.0)

	func _base_scale() -> float:
		return size.x / W if size.x > 0.0 else 1.0

	## 含缩放的像素/米:世界尺寸元素(建筑/道路/比例尺)统一用它。
	func _scale() -> float:
		return _base_scale() * zoom

	func _to_map(wx: float, wz: float) -> Vector2:
		var s := _base_scale()
		return Vector2((wx + W * 0.5) * s, (wz + D * 0.5) * s) * zoom + pan

	func _to_world(local: Vector2) -> Vector2:
		var s := _base_scale()
		var base_pt: Vector2 = (local - pan) / zoom
		return Vector2(base_pt.x / s - W * 0.5, base_pt.y / s - D * 0.5)

	func _rect_of(e: Dictionary) -> Rect2:
		var s := _scale()
		var c := _to_map(float(e.get("x", 0.0)), float(e.get("z", 0.0)))
		var sz := Vector2(float(e.get("w", 0.0)) * s, float(e.get("d", 0.0)) * s)
		return Rect2(c - sz * 0.5, sz)

	## 输入:单击(抬起且移动不超阈值)->clicked 弹菜单;单指/鼠标拖动平移;
	## 双指捏合缩放+平移;滚轮/触控板捏合缩放。触摸模拟鼠标忽略防双发(CR-19)。
	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.device == InputEvent.DEVICE_ID_EMULATION:
				return
			match mb.button_index:
				MOUSE_BUTTON_WHEEL_UP:
					if mb.pressed:
						var f: float = mb.factor if mb.factor > 0.0 else 1.0
						_zoom_at(mb.position, zoom * float(pow(1.2, f)))
					accept_event()
				MOUSE_BUTTON_WHEEL_DOWN:
					if mb.pressed:
						var f2: float = mb.factor if mb.factor > 0.0 else 1.0
						_zoom_at(mb.position, zoom / float(pow(1.2, f2)))
					accept_event()
				MOUSE_BUTTON_LEFT:
					if mb.pressed:
						_begin_press(-2, mb.position)
					else:
						_end_press(-2, mb.position)
					accept_event()
		elif event is InputEventMouseMotion:
			var mm := event as InputEventMouseMotion
			if _press_id == -2:
				_drag_to(mm.position, mm.relative)
				accept_event()
		elif event is InputEventScreenTouch:
			var st := event as InputEventScreenTouch
			if st.pressed:
				_touches[st.index] = st.position
				if _touches.size() == 1:
					_begin_press(st.index, st.position)
				elif _touches.size() == 2:
					_begin_pinch()
			else:
				var was_single_click: bool = _touches.size() == 1 and not _pinching
				_touches.erase(st.index)
				if was_single_click:
					_end_press(st.index, st.position)
				elif _touches.is_empty():
					_pinching = false
					_press_id = -1
				elif _touches.size() == 1:
					# 捏合松开一指:剩下手指继续平移,但本次手势禁点击
					_pinching = false
					_press_id = -3
					_press_moved = false
					for v: Variant in _touches.values():
						_press_pos = v
			accept_event()
		elif event is InputEventScreenDrag:
			var sd := event as InputEventScreenDrag
			if _touches.has(sd.index):
				_touches[sd.index] = sd.position
				if _touches.size() >= 2:
					_update_pinch()
				elif _press_id == sd.index or _press_id == -3:
					_drag_to(sd.position, sd.relative)
			accept_event()
		elif event is InputEventMagnifyGesture:
			var mg := event as InputEventMagnifyGesture
			_zoom_at(mg.position, zoom * mg.factor)
			accept_event()

	func _begin_press(id: int, pos: Vector2) -> void:
		_press_id = id
		_press_pos = pos
		_press_moved = false

	func _end_press(id: int, pos: Vector2) -> void:
		if _press_id == id and not _press_moved \
				and pos.distance_to(_press_pos) <= CLICK_MAX_MOVE_PX:
			clicked.emit(_to_world(pos), pos)
		if _press_id == id:
			_press_id = -1

	## 拖动平移:越过点击阈值才开始动图,首帧补上从按下点起的全部位移不跳变。
	func _drag_to(pos: Vector2, relative: Vector2) -> void:
		if not _press_moved:
			if pos.distance_to(_press_pos) <= CLICK_MAX_MOVE_PX:
				return
			_press_moved = true
			_pan_by(pos - _press_pos)
		else:
			_pan_by(relative)

	func _pinch_points() -> Array[Vector2]:
		var pts: Array[Vector2] = []
		for v: Variant in _touches.values():
			var p: Vector2 = v
			pts.append(p)
			if pts.size() == 2:
				break
		return pts

	func _begin_pinch() -> void:
		_pinching = true
		_press_moved = true # 捏合手势绝不触发点击
		var pts := _pinch_points()
		if pts.size() == 2:
			_last_pinch_dist = pts[0].distance_to(pts[1])
			_last_pinch_mid = (pts[0] + pts[1]) * 0.5

	func _update_pinch() -> void:
		var pts := _pinch_points()
		if pts.size() != 2:
			return
		var dist: float = pts[0].distance_to(pts[1])
		var mid: Vector2 = (pts[0] + pts[1]) * 0.5
		if _last_pinch_dist > 0.0 and dist > 0.0:
			_pan_by(mid - _last_pinch_mid) # 双指整体移动=平移
			_zoom_at(mid, zoom * dist / _last_pinch_dist) # 指距变化=缩放
		_last_pinch_dist = dist
		_last_pinch_mid = mid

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
		var marker_scale: float = clampf(zoom, 0.75, 2.0) # 固定像素标记随缩放温和变化
		var campus := Rect2(pan, size * zoom)
		# 画布底(zoom<1 时校园外露出的边)+ 校园底（草地）
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.05, 0.08, 0.1, 0.92))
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
				dc + Vector2(-5, 0) * marker_scale, dc + Vector2(5, 0) * marker_scale,
				dc + Vector2(0, door_side * 8.0 * marker_scale)])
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
				var rad := (11.0 if i % 2 == 0 else 4.5) * marker_scale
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
		# 队友位置:彩色圆点+昵称全名常显(在自己箭头之下,重叠时自己更醒目)
		_draw_remote_players(marker_scale)
		# 玩家位置 + 朝向箭头（yaw 0=北=上，90=东=右）
		if has_player:
			var p := _to_map(player_world.x, player_world.y)
			p.x = clampf(p.x, 10.0, size.x - 10.0)
			p.y = clampf(p.y, 10.0, size.y - 10.0)
			var yaw := deg_to_rad(player_yaw_deg)
			var dir := Vector2(sin(yaw), -cos(yaw))
			var side := Vector2(-dir.y, dir.x)
			var arrow := PackedVector2Array([
				p + dir * 20.0 * marker_scale,
				p + (side * 8.0 - dir * 4.0) * marker_scale,
				p + (-side * 8.0 - dir * 4.0) * marker_scale])
			draw_colored_polygon(arrow, Color.html("#3a9bdc"))
			draw_polyline(PackedVector2Array([arrow[0], arrow[1], arrow[2], arrow[0]]),
				Color.WHITE, 2.0)
			draw_circle(p, 6.0 * marker_scale, Color.html("#3a9bdc"))
			draw_arc(p, 6.0 * marker_scale, 0, TAU, 24, Color.WHITE, 2.0)
		_draw_compass(font_size)
		_draw_scale_bar(font_size)
		draw_rect(campus, Color(1, 1, 1, 0.8), false, 2.5)

	## 队友圆点+全名:平移/缩放后不在画布内的不画(位置真实,不钳边误导);
	## 名字贴点上方,靠近画布上缘时改贴下方防裁切。
	func _draw_remote_players(marker_scale: float) -> void:
		var view := Rect2(Vector2.ZERO, size).grow(8.0)
		var name_size: int = clampi(int(round(14.0 * marker_scale)), 13, 18)
		for item: Variant in remote_players:
			var d: Dictionary = item
			var world: Vector2 = d.get("world", Vector2.ZERO)
			var color: Color = d.get("color", Color.GREEN)
			var p: Vector2 = _to_map(world.x, world.y)
			if not view.has_point(p):
				continue
			var radius: float = 7.0 * marker_scale
			draw_circle(p, radius, color)
			draw_arc(p, radius, 0.0, TAU, 24, Color.WHITE, 2.0, true)
			var nickname: String = str(d.get("nickname", ""))
			if not nickname.is_empty():
				var label_y: float = p.y - radius - name_size - 6.0
				if label_y < 2.0:
					label_y = p.y + radius + 4.0
				_draw_label(nickname,
						Rect2(p.x - 70.0, label_y, 140.0, name_size + 4.0), name_size)

	func _draw_compass(font_size: int) -> void:
		var c := Vector2(size.x - 34.0, 34.0)
		draw_circle(c, 24.0, Color(0.05, 0.08, 0.12, 0.65))
		draw_arc(c, 24.0, 0, TAU, 32, Color(1, 1, 1, 0.6), 1.5)
		var tri := PackedVector2Array([c + Vector2(0, -19), c + Vector2(6, 2), c + Vector2(-6, 2)])
		draw_colored_polygon(tri, Color.html("#c62f2f"))
		_draw_label("北", Rect2(c.x - 16.0, c.y + 2.0, 32.0, font_size), font_size)

	func _draw_scale_bar(font_size: int) -> void:
		var s := _scale()
		# 按当前缩放选整米数,使比例尺长度落在约 60~180px(zoom 4 时 50m 太长)
		var meters: float = 50.0
		for cand: float in [10.0, 20.0, 50.0, 100.0]:
			meters = cand
			if cand * s >= 60.0:
				break
		var bar_len: float = meters * s
		var base := Vector2(14.0, size.y - 16.0)
		draw_rect(Rect2(base.x - 4.0, base.y - font_size - 8.0, bar_len + 8.0, font_size + 14.0),
			Color(0.05, 0.08, 0.12, 0.55))
		draw_line(base, base + Vector2(bar_len, 0), Color.WHITE, 3.0)
		draw_line(base, base + Vector2(0, -6), Color.WHITE, 2.0)
		draw_line(base + Vector2(bar_len, 0), base + Vector2(bar_len, -6), Color.WHITE, 2.0)
		_draw_label("%dm" % int(meters),
				Rect2(base.x, base.y - font_size - 6.0, bar_len, font_size), font_size - 2)

extends Node3D
## M3 主集成：校园生成（含室内）+ 玩家（步行/飞行/触屏）+ 设置页
## （帧率五档/画质自定义/天气五档/FPS 悬浮窗）+ 小电车 + NPC 路人 + 现成模型道具。
## 坐标约定见 AGENTS.md：原点校园中心，x 东、z 南，1 单位 = 1 米。

var _settings: GameSettings
var _player: Player
var _hud: HUD
var _panel: SettingsPanel
var _perf: PerfOverlay
var _weather: WeatherSystem
var _audio: AudioManager
var _audio_vehicle: String = "" ## 当前循环音载具 ""/ebike/car/helicopter
var _is_indoor: bool = false ## 脚步声室内外判定（_update_location 维护）
var _step_accum: float = 0.0
var _was_on_floor: bool = true
var _prev_vy: float = 0.0
var _prev_hour_int: int = -1
var _bike: EBike
var _heli: Helicopter
var _cars: Array = [] ## EBike.SedanCar 列表（停车场逐辆可驾驶）
var _update_checker: UpdateChecker
var _guard: GuardEasterEgg # v0.2.0 门卫追逃学彩蛋（出校门触发，设置可关）
var _spawn_pos: Vector3 = Vector3(-50, 0.3, 152)
var _spawn_yaw_deg: float = 0.0
var _sun: DirectionalLight3D
var _env: Environment
var _sky_mat: ProceduralSkyMaterial
var _quality_env: QualityEnv # v0.2.0 G1/G3/G5：按实际渲染方法分流高画质环境
var _npcs: Array[NPC] = []
# G4 植被批处理/密度/阴影分级在 CampusVegetation（vegetation.gd）
var _btn_spawn: Button
var _btn_drive: Button
var _btn_exit: Button
var _btn_light: Button
var _loc_timer: float = 0.0
var _map: MapPanel
var _minimap: Minimap
# 昼夜：hour 0-24，auto 时 1 游戏小时 = 60 秒
var _hour: float = 10.0
var _time_auto: bool = false
var _btn_time: Button
var _flashlight: SpotLight3D
var _glass_mat: StandardMaterial3D
# 视角/校服
var _third_person: bool = true # 默认第三人称（主角模型/弹簧臂在 Player 内）
var _uniform: int = 0 # 0红白 1蓝黑
# 导航
var _nav_target: Vector3 = Vector3.INF
var _nav_name: String = ""
var _nav_arrow: MeshInstance3D
var _nav_label: Label
# 打卡
var _checkins: Dictionary = {}
# NPC 随机互动：约25%可互动（头顶!），其余纯路人
var _talkable: Array[NPC] = []
var _talk_cooldown: Dictionary = {}
var _talk_near: NPC
var _talking: NPC
var _btn_talk: Button
var _dialog_panel: PanelContainer
var _dialog_label: Label
var _dialogue: Dictionary = {}
var _toast: Label
var _toast_timer: float = 0.0
# v0.2.1 主界面/暂停/生命周期/探索任务
var _menu: MainMenu
var _menu_camera: Camera3D
var _menu_angle: float = 0.65
var _menu_mode: String = "menu" ## menu / pause / ""（游戏中）
var _in_game: bool = false
var _lifecycle: LifecycleManager
var _tasks: TaskSystem
var _task_panel: TaskPanel
var _side_layer: CanvasLayer
var _bike_layer: CanvasLayer
var _nav_from_task: bool = false
var _restore_hint: String = ""
# v0.3.0 集成：智能画质自动档控制器 + 联机面板（单机零影响，不进房不上报）
var _auto_quality: AutoQualityController
var _multiplayer: MultiplayerPanel
var _last_report_yaw: float = PI # 模型 +Z 世界 yaw，静止保持上次朝向
# [名称, x, z, 半径];CR-30 校门点移到门楼处(z=138)半径6,距出生点(z=152)14m不再出生自动打卡
const CHECKIN_POINTS := [
	["校门", -50.0, 138.0, 6.0], ["中央广场", -46.0, 58.0, 9.0], ["主楼", -46.0, 26.0, 9.0],
	["400m操场", 168.0, 47.0, 9.0], ["篮球场", 137.0, -34.0, 9.0], ["教学楼1", 33.0, 123.0, 9.0],
	["实训楼1", -133.0, 119.0, 9.0], ["食堂", -76.5, -111.0, 9.0], ["艺体楼", 33.0, -26.0, 9.0],
	["党校", -133.0, -26.0, 9.0],
]

func _ready() -> void:
	_settings = GameSettings.new()
	_settings.load_settings()
	_setup_environment()
	# 单安装包版本模式：默认标准版程序化建筑，精细版用 Blender 精细建筑
	Campus.build(self, _settings.edition == "fine")
	_setup_props()
	_setup_player()
	_setup_weather()
	_setup_audio()
	_setup_npcs()
	_setup_talkable()
	_setup_bike()
	_setup_heli()
	_setup_extras()
	_setup_ui()
	_setup_guard()
	_apply_settings()
	_setup_v021()
	# 下一帧表面就绪后再申一次帧率档：启动期 max_fps=120 请求高刷，
	# 此处落到用户档位，防安卓 Surface/Swappy 停在启动值或 60Hz
	_apply_settings.call_deferred()
	LogCenter.context_provider = func() -> Dictionary:
		return {"player_pos": str(_effective_pos()), "quality_mode": _settings.quality_mode, "weather": _weather.current, "rendering_method": _quality_env.rendering_method}
	print("[M4] campus built: buildings=", Campus.buildings().size(),
		" areas=", Campus.areas().size(), " npcs=", _npcs.size(),
		" nodes=", get_tree().get_node_count())
	_maybe_screenshot()

# ---------------------------------------------------------------- 环境
func _setup_environment() -> void:
	var we := WorldEnvironment.new()
	_env = Environment.new()
	var sky := Sky.new()
	_sky_mat = ProceduralSkyMaterial.new()
	_sky_mat.sky_top_color = Color(0.32, 0.52, 0.78)
	_sky_mat.sky_horizon_color = Color(0.78, 0.84, 0.90)
	_sky_mat.ground_bottom_color = Color(0.35, 0.42, 0.35)
	_sky_mat.ground_horizon_color = Color(0.75, 0.85, 0.95)
	sky.sky_material = _sky_mat
	_env.sky = sky
	_env.background_mode = Environment.BG_SKY
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_env.ambient_light_energy = 0.32
	_env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	_env.fog_enabled = true
	_env.fog_light_color = Color(0.78, 0.86, 0.94)
	_env.fog_density = 0.00035
	_env.tonemap_exposure = 0.92
	_env.adjustment_enabled = true
	_env.adjustment_saturation = 0.88
	_env.adjustment_contrast = 1.04
	we.environment = _env
	add_child(we)
	_sun = DirectionalLight3D.new()
	_sun.rotation_degrees = Vector3(-52, -35, 0)
	_sun.light_energy = 1.12
	_sun.light_color = Color(1.0, 0.96, 0.88)
	_sun.shadow_enabled = true
	_sun.shadow_blur = 1.6
	_sun.directional_shadow_max_distance = 700.0
	add_child(_sun)
	# v0.2.0 高画质环境：mobile 启用 Glow/FXAA/大气透视/反射探针并定版
	# 色调（探针布点广场/主楼前/操场/停车场在 QualityEnv 内，仅 mobile
	# 创建）；gl_compatibility 标准版保持上方 v0.1.2 现值原样不退步。
	# 探针 UPDATE_ONCE 在首帧后采集，此时 Campus 已生成完毕。
	_quality_env = QualityEnv.new()
	_quality_env.setup(_env, _sky_mat, _sun, self)

# ---------------------------------------------------------------- 现成模型道具（Kenney CC0，见 ATTRIBUTION.md）
func _setup_props() -> void:
	_setup_trees()
	_setup_cars()

## CR-11 点位剔除:不在建筑(留2.5m)/场地(留1.5m)/道路中央(道路 AABB 内缩1m)内。
## Campus 侧无 is_point_blocked 接口,此处用 Campus.buildings()/areas() 与
## Campus.data().roads 自查(数据驱动,改 campus.json 自动跟随)。
func _point_blocked(x: float, z: float) -> bool:
	for b in Campus.buildings():
		if absf(x - float(b["x"])) < float(b["w"]) * 0.5 + 2.5 \
				and absf(z - float(b["z"])) < float(b["d"]) * 0.5 + 2.5:
			return true
	for a in Campus.areas():
		if absf(x - float(a["x"])) < float(a["w"]) * 0.5 + 1.5 \
				and absf(z - float(a["z"])) < float(a["d"]) * 0.5 + 1.5:
			return true
	for r in Campus.data().get("roads", []):
		if absf(x - float(r["x"])) < float(r["w"]) * 0.5 - 1.0 \
				and absf(z - float(r["z"])) < float(r["d"]) * 0.5 - 1.0:
			return true
	return false

func _filter_spots(raw: Array[Vector3]) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var seen := {}
	for p in raw:
		var key := "%d_%d" % [int(round(p.x)), int(round(p.z))]
		if seen.has(key):
			continue # 列/行交叉点去重
		seen[key] = true
		if not _point_blocked(p.x, p.z):
			out.append(p)
	return out

## G4 半写实植被全校：既有树位布点/剔除不变，广场绿化带 14 树位为样板
## 新增并经用户确认保留（坐标/树种轮换见 vegetation.gd）；三树种程序化
## 不规则树冠替 Kenney 单橡树，灌木/草地/花坛登记队列一并建批。
## 密度与阴影分级在 _apply_settings 调 CampusVegetation 接口。
func _setup_trees() -> void:
	# 沿主干道/广场/操场边布树（避开建筑与道路中心）
	var spots: Array[Vector3] = []
	for z in range(-150, 151, 18):
		spots.append(Vector3(-88, 0, z))
		spots.append(Vector3(85, 0, z))
	for x in range(-200, 201, 20):
		spots.append(Vector3(x, 0, -97))
		spots.append(Vector3(x, 0, 120))
	for z in range(20, 101, 16):
		spots.append(Vector3(-80, 0, z))
		spots.append(Vector3(-12, 0, z))
	for z in range(-30, 121, 20):
		spots.append(Vector3(78, 0, z))
	spots = _filter_spots(spots) # CR-11 剔除建筑/球场/跑道/看台/道路中央的树位
	# 广场 14 树位（样板保留）：东西绿化带各 7 棵错位，绿化带顶面 y=0.24
	var plaza_spots: Array[Vector3] = []
	for z in range(24, 97, 12):
		plaza_spots.append(Vector3(-70.5, 0.24, z))
		plaza_spots.append(Vector3(-21.5, 0.24, z + 6))
	CampusVegetation.build(self, spots, plaza_spots)

func _setup_cars() -> void:
	# 停车场 4 辆 Kenney 轿车逐辆可驾驶（v0.1.2，不召唤）：每辆独立
	# SedanCar（自带碰撞/车轮转向滚动/环绕相机），开走后车位空着。
	var xs := [-70.0, -58.0, -34.0, -22.0]
	var tints := [Color.WHITE, Color(0.75, 0.85, 1.0),
		Color(1.0, 0.8, 0.78), Color(0.82, 0.84, 0.88)]
	for i in xs.size():
		var car: CharacterBody3D = EBike.SedanCar.new()
		car.name = "SedanCar%d" % i
		add_child(car)
		# z=-72 行车头朝北(yaw 180)、z=-44 行车头朝南(yaw 0)，与原停放一致
		car.setup(Vector3(xs[i], 0.0, -72.0 if i % 2 == 0 else -44.0),
				180.0 if i % 2 == 0 else 0.0, tints[i])
		car.driving_changed.connect(func(_d: bool) -> void: _refresh_vehicle_ui())
		_cars.append(car)

# ---------------------------------------------------------------- 玩家/天气/NPC/载具
func _setup_player() -> void:
	_player = Player.new()
	_player.name = "Player"
	add_child(_player)
	var spawn: Dictionary = Campus.data().get("spawn", {"x": -50, "z": 152, "yaw_deg": 0})
	_spawn_pos = Vector3(float(spawn["x"]), 0.3, float(spawn["z"]))
	_spawn_yaw_deg = float(spawn.get("yaw_deg", 0))
	_player.setup(_spawn_pos, _spawn_yaw_deg)

func _setup_weather() -> void:
	_weather = WeatherSystem.new()
	_weather.name = "Weather"
	add_child(_weather)
	_weather.setup(_sun, _env, _sky_mat)
	_weather.set_quality_env(_quality_env) # 天气/时段切换同步雾与曝光（标准版无-op）
	_weather.set_target(_player)
	if _settings.weather != "sunny":
		_weather.set_weather(_settings.weather)

## 音效管理器（v0.1.2）：环境音按位置/天气/小时/驾驶状态自动判定；
## 雷声二选一用 WeatherSystem 自带延迟雷声，此处不调 audio.thunder()
## 避免双响（见报告）。音量变量供设置页接（master/sfx/ambient/muted）。
func _setup_audio() -> void:
	_audio = AudioManager.new()
	_audio.name = "Audio"
	add_child(_audio)
	_audio.warm_up.call_deferred() # 预加载音效，避首次播放卡顿

func _npc_routes() -> Array:
	# CR-34 巡逻路线避让:广场环线内缩避长椅/宣传栏(x=-72/-20列),主干道走人行道
	# 边缘不走路中央(x=-82/79->-75.5/74),北线走宿舍前 z=-112 避篮球场/路灯行,
	# 操场走跑道内圈八边形避看台(x=79/88列),东西线 z=-26 避主楼北墙/场馆南墙。
	return [
		[Vector3(-64, 0, 94), Vector3(-28, 0, 94), Vector3(-28, 0, 30), Vector3(-64, 0, 30)],
		[Vector3(-75.5, 0, 140), Vector3(-75.5, 0, -100)],
		[Vector3(74, 0, 140), Vector3(74, 0, -100)],
		[Vector3(-190, 0, -112), Vector3(190, 0, -112)],
		[Vector3(95, 0, 80), Vector3(112, 0, 112), Vector3(146, 0, 112), Vector3(163, 0, 80),
			Vector3(163, 0, 14), Vector3(146, 0, -18), Vector3(112, 0, -18), Vector3(95, 0, 14)],
		[Vector3(-42, 0, 150), Vector3(-42, 0, 30)],
		[Vector3(-190, 0, -26), Vector3(60, 0, -26)],
		[Vector3(100, 0, -45), Vector3(174, 0, -45), Vector3(174, 0, -93), Vector3(100, 0, -93)],
	]

func _setup_npcs() -> void:
	var routes := _npc_routes()
	var total := 40
	for i in total:
		var route: Array = routes[i % routes.size()]
		# 沿路线错开起点，避免扎堆
		var seg: int = i % route.size()
		var a: Vector3 = route[seg]
		var b: Vector3 = route[(seg + 1) % route.size()]
		var start: Vector3 = a.lerp(b, float((i * 29) % 10) / 10.0)
		var shifted: Array = [start]
		for k in range(1, route.size() + 1):
			shifted.append(route[(seg + k) % route.size()])
		var npc := NPC.new()
		add_child(npc)
		npc.setup(shifted, 1.05 + float(i % 5) * 0.11, i % 2, float(i) * 0.83)
		_npcs.append(npc)

func _setup_bike() -> void:
	_bike = EBike.new()
	_bike.name = "EBike"
	_bike.visible = false
	add_child(_bike)
	_bike.driving_changed.connect(_on_driving_changed)
	_bike.spawn_failed.connect(func(reason: String) -> void: _show_toast(reason)) # CR-32 全占/飞行 toast

func _setup_heli() -> void:
	# 直升机停操场足球场中心（track 场地中心 129,47），机头朝西对校园
	_heli = Helicopter.new()
	_heli.name = "Helicopter"
	_heli.position = Vector3(129, 0, 47)
	_heli.rotation.y = PI / 2.0
	add_child(_heli)
	_heli.driving_changed.connect(func(_d: bool) -> void: _refresh_vehicle_ui())
	_heli.exit_denied.connect(func(reason: String) -> void: _show_toast(reason))

## 门卫彩蛋（v0.2.0）：开关初值读设置（默认开），面板切换即时生效；
## 复位/地图传送后 notify_teleport 取消追赶且不误触发（见两处调用）。
func _setup_guard() -> void:
	_guard = GuardEasterEgg.new()
	_guard.name = "GuardEasterEgg"
	add_child(_guard)
	_guard.setup(_player, _bike, _heli, _cars, _spawn_pos, _spawn_yaw_deg,
			_settings.guard_easter_egg)
	_panel.guard_easter_egg_toggled.connect(func(on: bool) -> void:
		_guard.set_enabled(on)
		_show_toast("门卫彩蛋" + ("开启：出校门小心门卫" if on else "关闭：可自由出校探索")))

# ---------------------------------------------------------------- v0.2.1 主界面/生命周期/任务集成
func _shot_mode() -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--shot="):
			return arg.trim_prefix("--shot=")
	return ""

## 主界面环绕镜头 + 主菜单 + 生命周期存档恢复 + 探索任务系统。
## 启动默认停在主界面（场景树暂停，世界静止、环绕镜头与菜单 ALWAYS
## 继续动，性能友好）；截图校验模式直接进游戏（菜单类截图除外），
## 且不读会话存档，保证摆拍机位确定。
func _setup_v021() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS # 暂停树时仍驱动环绕镜头/返回键
	_panel.process_mode = Node.PROCESS_MODE_ALWAYS # 主界面/暂停时设置可开
	_audio.process_mode = Node.PROCESS_MODE_ALWAYS # 菜单 UI 点击音；环境音由 suspend 控制
	_menu_camera = Camera3D.new()
	_menu_camera.name = "MenuCamera"
	_menu_camera.fov = 55.0
	_menu_camera.far = 800.0
	add_child(_menu_camera)
	_update_menu_camera(0.0)
	_setup_lifecycle()
	_setup_tasks()
	_menu = MainMenu.new()
	add_child(_menu)
	_menu.setup("") # 空文案回退 project.godot 版本 + 按渲染器判变体
	_menu.ui_clicked.connect(func() -> void: _audio.ui_click())
	_menu.start_requested.connect(_enter_game)
	_menu.resume_requested.connect(_resume_game)
	_menu.return_to_menu_requested.connect(_return_to_menu)
	_menu.settings_requested.connect(func() -> void: _panel.open_panel())
	_menu.changelog_requested.connect(func() -> void: _panel.open_panel(true))
	_setup_auto_quality()
	_setup_multiplayer()
	_sync_uniform_all()
	var shot := _shot_mode()
	if shot.is_empty():
		_restore_session()
		_show_main_menu()
	elif shot in ["main_menu", "about"]:
		_show_main_menu()
	else:
		_menu.hide_all()
		_menu_mode = ""
		_in_game = true
		get_tree().paused = false
		_set_game_ui_visible(true)
		_restore_game_camera()

## v0.3.0 G7 智能画质接线：只在用户手动选「自动」时工作（默认最高不变），
## 档位变化回调 _apply_settings 重申阴影/NPC/树木/QualityEnv 后期。
## 控制器默认 pausable：主界面/暂停树暂停时自动停采样，不算菜单帧时。
func _setup_auto_quality() -> void:
	_auto_quality = AutoQualityController.new()
	_auto_quality.name = "AutoQuality"
	add_child(_auto_quality)
	_auto_quality.setup(_settings, func() -> void: _apply_settings())

## v0.3.0 联机接线（服务器 godot.700370.xyz，协议见 docs/multiplayer-plan.md）：
## 主界面/暂停「联机」开面板（创建/输码加入/公开列表/玩家列表/聊天在面板内），
## 进房自动切进游戏；远程玩家由面板生成挂世界根（位置/朝向/动画/校服同步），
## 断线重连提示由面板浮字+状态行承担，此处 toast 转发关键事件。单机不受影响：
## 不进房时 report_local_state 内部忽略、无网络请求（打开面板才拉房间列表）。
func _setup_multiplayer() -> void:
	_multiplayer = MultiplayerPanel.new()
	add_child(_multiplayer)
	_multiplayer.set_remote_parent(self)
	_multiplayer.set_local_player(_player)
	_menu.multiplayer_requested.connect(func() -> void: _multiplayer.show_panel())
	_multiplayer.ui_clicked.connect(func() -> void: _audio.ui_click())
	_multiplayer.room_entered.connect(_on_multiplayer_room_entered)
	_multiplayer.room_left.connect(func() -> void: _show_toast("已离开联机房间"))
	_multiplayer.player_joined.connect(func(info: Dictionary) -> void:
		_show_toast(str(info.get("name", "同学")) + " 加入了房间"))
	_multiplayer.reconnecting.connect(func(attempt: int, _delay: float) -> void:
		if attempt == 1:
			_show_toast("联机连接中断，正在重连…"))
	_multiplayer.multiplayer_error.connect(func(msg: String) -> void: _show_toast(msg))

func _on_multiplayer_room_entered(code: String, _self_id: String) -> void:
	_multiplayer.hide_panel() # 收面板不断开，游戏内小条显示房间码/人数
	if _menu_mode != "":
		_menu.hide_all()
		_enter_game()
	_show_toast("已进入联机房间 " + code + "，把房间码发给同学一起逛校园")
	_report_multiplayer_state() # 立即上报出生位置，对方马上能看到

## 每帧组装本地状态上报（面板内部 10Hz 限频；不在房间自动忽略）。
## 驾驶时报载具位置/朝向+坐姿动画，远程端见坐姿（载具本体暂不同步，已知限制）。
func _report_multiplayer_state() -> void:
	if _multiplayer == null or not _multiplayer.is_in_room():
		return
	var kind := _driving_kind()
	var pos := _player.global_position
	var speed := Vector2(_player.velocity.x, _player.velocity.z).length()
	var veh_yaw := 0.0
	var veh := ""
	if not kind.is_empty():
		var vehicle: CharacterBody3D = _bike if kind == "bike" \
			else (_heli if kind == "heli" else _active_car())
		if vehicle != null:
			pos = vehicle.global_position
			speed = Vector2(vehicle.velocity.x, vehicle.velocity.z).length()
			veh_yaw = vehicle.rotation.y
		veh = {"bike": "ebike", "car": "car", "heli": "heli"}.get(kind, "")
	if speed > 0.35 and kind.is_empty():
		_last_report_yaw = atan2(_player.velocity.x, _player.velocity.z)
	var anim := "idle"
	if _player.flying or not _player.is_on_floor():
		anim = "fly"
	elif speed > 6.2:
		anim = "sprint"
	elif speed > 2.4:
		anim = "run"
	elif speed > 0.35:
		anim = "walk"
	_multiplayer.report_local_state({
		"pos": pos, "yaw": _last_report_yaw, "anim": anim,
		"speed": speed, "veh": veh, "veh_yaw": veh_yaw,
		"flying": _player.flying,
	})

func _update_menu_camera(delta: float) -> void:
	_menu_angle += delta * 0.035 # 约 3 分钟一圈，缓慢环绕
	var center := Vector3(-46, 9, 34) # 中央广场/主楼
	_menu_camera.global_position = center + Vector3(
			sin(_menu_angle) * 96.0, 34.0, cos(_menu_angle) * 96.0)
	_menu_camera.look_at(center, Vector3.UP)

func _set_game_ui_visible(on: bool) -> void:
	if _hud != null:
		_hud.visible = on
	if _minimap != null:
		_minimap.set_enabled(on)
	if _side_layer != null:
		_side_layer.visible = on
	if _bike_layer != null:
		_bike_layer.visible = on
	if _map != null:
		_map.visible = on
	if _perf != null:
		_perf.visible = on and _settings.perf_overlay
	var settings_btn := _panel.get_node_or_null("SettingsButton") as Button
	if settings_btn != null:
		settings_btn.visible = on

func _show_main_menu() -> void:
	_menu_mode = "menu"
	_in_game = false
	_menu.show_menu()
	_set_game_ui_visible(false)
	_menu_camera.make_current()
	_audio.suspend_for_background()
	get_tree().paused = true

func _enter_game() -> void:
	_menu_mode = ""
	_in_game = true
	get_tree().paused = false
	_set_game_ui_visible(true)
	_restore_game_camera()
	_audio.resume_from_background()
	_refresh_vehicle_ui()
	if not _restore_hint.is_empty():
		_show_toast(_restore_hint)
		_restore_hint = ""

func _open_pause() -> void:
	if not _in_game or _menu_mode == "pause":
		return
	_map.close_map()
	_panel.close_panel()
	if _task_panel != null:
		_task_panel.hide_panel()
	_menu_mode = "pause"
	_menu.show_pause()
	_audio.suspend_for_background()
	get_tree().paused = true

func _resume_game() -> void:
	_menu_mode = ""
	get_tree().paused = false
	_audio.resume_from_background()
	_restore_game_camera()

func _return_to_menu() -> void:
	if _lifecycle != null:
		_lifecycle.save_now("return_to_menu")
	_show_main_menu() # MainMenu 已先 show_menu，此处统一镜头/UI/暂停状态

## 回到游戏相机：驾驶中用载具相机（私有字段鸭子取），否则玩家相机。
func _restore_game_camera() -> void:
	var kind := _driving_kind()
	var vehicle: Node = null
	match kind:
		"bike":
			vehicle = _bike
		"car":
			vehicle = _active_car()
		"heli":
			vehicle = _heli
	if vehicle != null:
		var cam := vehicle.get("_camera") as Camera3D
		if cam != null:
			cam.make_current()
			return
	_player.camera.make_current()

func _sync_uniform_all() -> void:
	_player.set_uniform(_uniform)
	_bike.set_uniform(_uniform)
	for car in _cars:
		car.set_uniform(_uniform)
	_heli.set_uniform(_uniform)

# ---- 生命周期：切后台存档/暂停音频物理，回前台重申相机/帧率/环境 ----
func _setup_lifecycle() -> void:
	_lifecycle = LifecycleManager.new()
	_lifecycle.name = "Lifecycle"
	add_child(_lifecycle)
	_lifecycle.set_audio_manager(_audio)
	_lifecycle.state_provider = _collect_session_state
	_lifecycle.render_refresher = func(_reason: String) -> void:
		_apply_settings()
		if _menu_mode == "menu":
			_menu_camera.make_current()
	_lifecycle.camera_provider = func() -> Camera3D:
		if _menu_mode == "menu":
			return _menu_camera
		var kind := _driving_kind()
		var vehicle: Node = _bike if kind == "bike" else \
				(_active_car() if kind == "car" else (_heli if kind == "heli" else null))
		if vehicle != null:
			var cam := vehicle.get("_camera") as Camera3D
			if cam != null:
				return cam
		return _player.camera
	_lifecycle.resumed.connect(func(_reason: String, _sec: float) -> void:
		# 回前台生命周期会解音频；仍停在主界面/暂停时重新冻结环境音
		if _menu_mode != "":
			_audio.suspend_for_background())

func _collect_session_state() -> Dictionary:
	var kind := _driving_kind()
	var vehicle_pos := Vector3.ZERO
	var vehicle_yaw := 0.0
	var car_index := -1
	match kind:
		"bike":
			vehicle_pos = _bike.global_position
			vehicle_yaw = rad_to_deg(_bike.rotation.y)
		"car":
			var car := _active_car()
			vehicle_pos = car.global_position
			vehicle_yaw = rad_to_deg(car.rotation.y)
			car_index = _cars.find(car)
		"heli":
			vehicle_pos = _heli.global_position
			vehicle_yaw = rad_to_deg(_heli.rotation.y)
	return {
		"player_pos": _effective_pos(), # 驾驶中为载具坐标
		"player_yaw_deg": _player.yaw_deg(),
		"third_person": _third_person,
		"uniform": _uniform,
		"weather": _weather.current,
		"hour": _hour,
		"time_auto": _time_auto,
		"flying": _player.flying,
		"driving_kind": kind,
		"vehicle_pos": vehicle_pos,
		"vehicle_yaw_deg": vehicle_yaw,
		"car_index": car_index,
	}

## 进程重启/正常重进恢复上次位置；驾驶/飞行落回地面不自动上车。
func _restore_session() -> void:
	var result := _lifecycle.load_session_state()
	if not bool(result.get("ok", false)):
		var hint := str(result.get("hint", ""))
		if not hint.is_empty():
			_restore_hint = hint # 坏档/过期提示，开始游戏后 toast
		return
	var state: Dictionary = result["state"]
	_third_person = bool(state.get("third_person", true))
	_settings.third_person = _third_person
	_uniform = clampi(int(state.get("uniform", 0)), 0, 1)
	_sync_uniform_all()
	_apply_view()
	var weather_name := str(state.get("weather", "sunny"))
	_settings.weather = weather_name
	_settings.save_settings()
	_weather.set_weather(weather_name)
	_panel.bind(_settings)
	_hour = clampf(float(state.get("hour", 10.0)), 0.0, 24.0)
	_time_auto = bool(state.get("time_auto", false))
	_apply_time()
	_update_time_button()
	var pos: Vector3 = state.get("player_pos", _spawn_pos)
	var kind := str(state.get("driving_kind", ""))
	if kind != "" or bool(state.get("flying", false)):
		pos.y = 0.4 # 空中/驾驶存档落回地面，避免坠落
	_player.teleport(pos, float(state.get("player_yaw_deg", 0.0)))
	var vehicle_pos: Vector3 = state.get("vehicle_pos", pos)
	vehicle_pos.y = 0.0
	var vehicle_yaw := deg_to_rad(float(state.get("vehicle_yaw_deg", 0.0)))
	match kind:
		"bike":
			_bike.spawn_beside(_player) # 电车在身旁，点驾驶重新上车
		"car":
			var idx := clampi(int(state.get("car_index", 0)), 0, _cars.size() - 1)
			var car: CharacterBody3D = _cars[idx]
			car.global_position = vehicle_pos
			car.rotation.y = vehicle_yaw
			car.velocity = Vector3.ZERO
			car.reset_physics_interpolation()
			_player.teleport(vehicle_pos + Vector3(3.0, 0.4, 0.0),
					float(state.get("player_yaw_deg", 0.0)))
		"heli":
			_heli.global_position = vehicle_pos
			_heli.rotation.y = vehicle_yaw
			_heli.velocity = Vector3.ZERO
			_heli.reset_physics_interpolation()
			_player.teleport(vehicle_pos + Vector3(4.0, 0.4, 0.0),
					float(state.get("player_yaw_deg", 0.0)))
	_refresh_vehicle_ui()
	_restore_hint = str(result.get("hint", ""))
	_lifecycle.mark_session_restored(result)

# ---- 探索任务系统 ----
func _setup_tasks() -> void:
	_tasks = TaskSystem.new()
	_tasks.name = "TaskSystem"
	add_child(_tasks)
	_tasks.setup({
		"player_pos_provider": func() -> Vector3: return _effective_pos(),
		"weather_provider": func() -> String: return _weather.current,
		"hour_provider": func() -> float: return _hour,
		"cat_positions_provider": func() -> Array: return _cat_positions(),
		"checkin_provider": func() -> Dictionary:
			return {"count": _checkin_count(), "total": CHECKIN_POINTS.size()},
	})
	_tasks.nav_requested.connect(func(pos: Vector3, target_name: String) -> void:
		_nav_target = pos
		_nav_name = target_name
		_nav_from_task = true
		_show_toast("任务导航「%s」，跟随箭头" % target_name))
	_tasks.nav_cleared.connect(func() -> void:
		if _nav_from_task:
			_nav_target = Vector3.INF
			_nav_from_task = false)
	_tasks.toast_requested.connect(_show_toast)
	_tasks.task_completed.connect(func(task: Dictionary) -> void:
		_audio.checkin()
		_show_toast("任务完成「%s」+%d 分（共 %d 分 · %s）" % [
			str(task.get("title", "")), int(task.get("reward", 0)),
			_tasks.points, _tasks.current_title()]))
	_tasks.checkin_link_requested.connect(func(checkin_name: String) -> void:
		if not _checkins.get(checkin_name, false):
			_checkins[checkin_name] = true
			_save_checkins())
	_task_panel = TaskPanel.new()
	add_child(_task_panel)
	_task_panel.setup(_tasks)
	_task_panel.ui_clicked.connect(func() -> void: _audio.ui_click())
	# 持久化导航任务恢复箭头
	var nav := _tasks.get_nav_target()
	if not nav.is_empty():
		_nav_target = nav["pos"]
		_nav_name = str(nav["name"])
		_nav_from_task = true

## 猫位置：NPC 内部 AnimalManager 节点（NPCAnimalsWeather）鸭子读取，
## 只取可见猫；管理器未生成时返回空（找猫任务导航先指活动区）。
func _cat_positions() -> Array:
	var out: Array = []
	var manager := get_node_or_null("NPCAnimalsWeather")
	if manager == null:
		return out
	var animals: Variant = manager.get("_animals")
	if animals is Array:
		for a in animals:
			if a is Dictionary and str(a.get("kind", "")) == "cat":
				var node := a.get("node") as Node3D
				if node != null and node.visible:
					out.append(node.global_position)
	return out

# ---------------------------------------------------------------- UI
func _setup_ui() -> void:
	_hud = HUD.new()
	add_child(_hud)
	_hud.bind_player(_player)
	_bike.set_joystick(_hud.joystick)
	_heli.set_joystick(_hud.joystick)
	for car in _cars:
		car.set_joystick(_hud.joystick)
	_hud.reset_requested.connect(_reset_to_spawn)
	_hud.horn_requested.connect(_honk)
	_hud.ui_clicked.connect(func() -> void: _audio.ui_click())
	_hud.lift_changed.connect(func(dir: float, pressed: bool) -> void:
		_heli.set_vertical(dir, pressed))
	_perf = PerfOverlay.new()
	add_child(_perf)
	_perf.bind(_player, _settings)
	_panel = SettingsPanel.new()
	add_child(_panel)
	_panel.bind(_settings)
	_panel.fps_changed.connect(func(v: int) -> void:
		_settings.set_fps(v)
		_panel.bind(_settings))
	_panel.quality_mode_changed.connect(func(m: int) -> void:
		_settings.set_quality_mode(m, get_viewport())
		_apply_settings()
		_panel.bind(_settings))
	_panel.custom_param_changed.connect(func(key: String, value: Variant) -> void:
		_settings.set_custom_param(key, value, get_viewport())
		_apply_settings()
		_panel.bind(_settings))
	_panel.perf_overlay_toggled.connect(func(on: bool) -> void:
		_settings.perf_overlay = on
		_settings.save_settings()
		_perf.visible = on
		_panel.bind(_settings))
	_panel.weather_changed.connect(func(name: String) -> void:
		_settings.weather = name
		_settings.save_settings()
		_weather.set_weather(name)
		_panel.bind(_settings))
	_map = MapPanel.new()
	add_child(_map)
	_map.bind_player(_player)
	# CR-05 模态互斥:开地图关设置,开设置关地图,不再叠层
	_map.opened.connect(func() -> void:
		_panel.close_panel()
		if _task_panel != null:
			_task_panel.hide_panel())
	_panel.opened.connect(func() -> void:
		_map.close_map()
		if _task_panel != null:
			_task_panel.hide_panel())
	_map.teleport_requested.connect(_on_teleport)
	_map.navigate_requested.connect(func(n: String, pos: Vector3) -> void:
		_nav_name = n
		_nav_target = pos
		_nav_from_task = false
		_show_toast("导航到「%s」，跟随箭头" % n))
	_minimap = Minimap.new()
	add_child(_minimap)
	_minimap.bind_player(_player)
	_setup_bike_buttons()
	_setup_side_buttons()
	_setup_update_checker()

func _setup_update_checker() -> void:
	_update_checker = UpdateChecker.new()
	_update_checker.process_mode = Node.PROCESS_MODE_ALWAYS # 主界面暂停树时仍可检测/下载更新
	add_child(_update_checker)
	# 启动自动检查（无网静默）；截图校验模式不联网
	var shot := false
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--shot="):
			shot = true
	if not shot:
		_update_checker.start_auto_check(2.5)

func _bike_button(text: String, right: float, bottom: float) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.focus_mode = Control.FOCUS_NONE
	btn.anchor_left = 1.0
	btn.anchor_top = 1.0
	btn.anchor_right = 1.0
	btn.anchor_bottom = 1.0
	btn.offset_left = right - 88
	btn.offset_top = bottom - 64
	btn.offset_right = right
	btn.offset_bottom = bottom
	btn.add_theme_font_override("font", WB.system_font())
	btn.add_theme_font_size_override("font_size", 22)
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.add_theme_color_override("font_pressed_color", Color.WHITE)
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.05, 0.08, 0.12, 0.55)
	s.corner_radius_top_left = 18
	s.corner_radius_top_right = 18
	s.corner_radius_bottom_left = 18
	s.corner_radius_bottom_right = 18
	s.border_color = Color(1, 1, 1, 0.35)
	s.border_width_left = 2
	s.border_width_top = 2
	s.border_width_right = 2
	s.border_width_bottom = 2
	btn.add_theme_stylebox_override("normal", s)
	btn.add_theme_stylebox_override("hover", s)
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	btn.pressed.connect(func() -> void: _audio.ui_click())
	return btn

func _setup_bike_buttons() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 11
	_bike_layer = layer
	add_child(layer)
	_btn_spawn = _bike_button("电车", -124, -316)
	_btn_spawn.pressed.connect(func() -> void:
		if _bike.driving:
			return
		if _player.flying:
			_show_toast("飞行中不能生成电车,请先落地") # CR-32
			return
		_bike.spawn_beside(_player))
	layer.add_child(_btn_spawn)
	_btn_drive = _bike_button("驾驶", -228, -316)
	_btn_drive.visible = false
	_btn_drive.pressed.connect(_try_drive_nearest)
	layer.add_child(_btn_drive)
	_btn_exit = _bike_button("下车", -228, -316)
	_btn_exit.visible = false
	_btn_exit.pressed.connect(_try_exit_vehicle)
	layer.add_child(_btn_exit)
	_btn_light = _bike_button("车灯", -124, -316)
	_btn_light.visible = false
	_btn_light.pressed.connect(func() -> void: _bike.toggle_light())
	layer.add_child(_btn_light)

func _on_driving_changed(_driving: bool) -> void:
	_refresh_vehicle_ui()

## 当前驾驶的载具种类："" / bike / car / heli（互斥，至多一种）
func _driving_kind() -> String:
	if _heli != null and _heli.driving:
		return "heli"
	for car in _cars:
		if car.driving:
			return "car"
	if _bike != null and _bike.driving:
		return "bike"
	return ""

func _active_car() -> CharacterBody3D:
	for car in _cars:
		if car.driving:
			return car
	return null

## 载具 UI 总刷新：下车/下机按钮、车灯、电车生成、HUD 驾驶模式、天气跟随。
func _refresh_vehicle_ui() -> void:
	var kind := _driving_kind()
	var driving := not kind.is_empty()
	if _btn_exit == null:
		return
	if driving and _player.flying:
		_player.toggle_fly(true)
	_btn_exit.visible = driving
	_btn_exit.text = "下机" if kind == "heli" else "下车"
	_btn_light.visible = kind == "bike"
	_btn_spawn.visible = not driving
	if _hud != null:
		_hud.set_vehicle_ui(kind)
	# 人称继承：上车保持上车前人称（一人称上车即第一人称驾驶），
	# 驾驶中视角钮切换同步 _third_person，下车步行恢复当前人称。
	_apply_vehicle_view()
	_sync_vehicle_audio(kind)
	if _weather != null:
		var target: Node3D = _player
		if kind == "heli":
			target = _heli
		elif kind == "car":
			target = _active_car()
		elif kind == "bike":
			target = _bike
		_weather.set_target(target)

## 当前驾驶载具套用全局人称状态（步行/驾驶共用 _third_person）。
func _apply_vehicle_view() -> void:
	var fp := not _third_person
	match _driving_kind():
		"bike":
			_bike.set_first_person(fp)
		"car":
			_active_car().set_first_person(fp)
		"heli":
			_heli.set_first_person(fp)

## 载具循环音开关同步（种类变化时旧停新启，速度音高在 _process 喂）。
func _sync_vehicle_audio(kind: String) -> void:
	var mapped: String = {"bike": "ebike", "car": "car", "heli": "helicopter"}.get(kind, "")
	if mapped == _audio_vehicle:
		return
	if not _audio_vehicle.is_empty():
		_audio.vehicle_loop(_audio_vehicle, false)
	_audio_vehicle = mapped
	if not mapped.is_empty():
		_audio.vehicle_loop(mapped, true)

## 鸣笛（HUD 喇叭钮 / H 键，驾驶电车/汽车时）。
func _honk() -> void:
	if _driving_kind() in ["bike", "car"]:
		_audio.horn()

## 靠近的载具入口：电车 2.5m / 汽车 3.8m / 直升机 5.5m，取最近者驾驶。
func _nearest_vehicle() -> String:
	if _player.flying or not _driving_kind().is_empty():
		return ""
	var best := ""
	var best_dist := INF
	if _bike.is_spawned() and _bike.distance_to_player(_player) < 2.5:
		best = "bike"
		best_dist = _bike.distance_to_player(_player)
	for car in _cars:
		var d: float = car.distance_to_player(_player)
		if d < 3.8 and d < best_dist:
			best = "car"
			best_dist = d
	var hd: float = _heli.distance_to_player(_player)
	if hd < 5.5 and hd < best_dist:
		best = "heli"
	return best

func _try_drive_nearest() -> void:
	match _nearest_vehicle():
		"bike":
			_bike.start_driving(_player)
		"car":
			for car in _cars:
				if car.distance_to_player(_player) < 3.8:
					car.start_driving(_player)
					break
		"heli":
			_heli.start_driving(_player)
			_show_toast("旋翼加速中，升降按钮/空格上升")
		_:
			_show_toast("靠近电车/汽车/直升机再驾驶")

func _try_exit_vehicle() -> void:
	match _driving_kind():
		"bike":
			_bike.stop_driving()
		"car":
			_active_car().stop_driving()
		"heli":
			_heli.stop_driving() # 未落地停稳会 exit_denied toast

## 复位（HUD 快捷区）：退出驾驶/飞行，载具留原地（直升机空中自动缓降），
## 传送回出生点并重置朝向/速度（Player.teleport 含速度清零+插值重置）。
func _reset_to_spawn() -> void:
	if _bike.driving:
		_bike.detach_for_teleport()
	if _heli.driving:
		_heli.detach_for_teleport()
	for car in _cars:
		if car.driving:
			car.detach_for_teleport()
	if _talking != null:
		_end_talk()
	if _player.flying:
		_player.toggle_fly(true)
	_player.teleport(_spawn_pos, _spawn_yaw_deg)
	if _guard != null:
		_guard.notify_teleport() # 复位不误触发彩蛋，追赶中复位取消追赶
	_nav_target = Vector3.INF
	_nav_from_task = false
	_restore_task_nav()
	_refresh_vehicle_ui()
	_show_toast("已复位到出生点")

## CR-09 有效位置:驾驶中用电车坐标,其余用玩家坐标(天气/打卡/地点/对话共用)
func _effective_pos() -> Vector3:
	match _driving_kind():
		"heli":
			return _heli.global_position
		"car":
			return _active_car().global_position
		"bike":
			return _bike.global_position
	return _player.global_position

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var key := (event as InputEventKey).physical_keycode
		if _menu_mode != "":
			return # 主界面/暂停时 V/H 不生效（Esc 由 MainMenu 处理）
		if key == KEY_V:
			_toggle_view()
		elif key == KEY_H:
			_honk()
		elif key == KEY_ESCAPE and _in_game and not _panel.is_open() \
				and not _map.is_open() and not _task_panel.is_open() \
				and not _update_checker.is_dialog_open():
			_open_pause()
			get_viewport().set_input_as_handled()

## CR-06 安卓返回键(project.godot quit_on_go_back=false)。
## 切后台/回前台由 LifecycleManager 统一处理（存档/暂停/相机与帧率重申），
## 此处只分发返回键：更新弹窗→任务→地图→设置→对话→菜单内部→
## 游戏中调暂停→主界面退出（先标记干净退出，下次恢复不误报被杀）。
func _notification(what: int) -> void:
	if what != NOTIFICATION_WM_GO_BACK_REQUEST:
		return
	if _multiplayer != null and _multiplayer.handle_back():
		pass # 联机面板打开时先收面板（不断开房间）
	elif _update_checker != null and _update_checker.is_dialog_open():
		_update_checker.close_dialog()
	elif _task_panel != null and _task_panel.is_open():
		_task_panel.handle_back()
	elif _map != null and _map.is_open():
		_map.close_map()
	elif _panel != null and _panel.is_open():
		_panel.close_panel()
	elif _talking != null:
		_end_talk()
	elif _menu != null and _menu.handle_back():
		pass # 关于页退回 / 暂停继续游戏（resume 信号已恢复状态）
	elif _in_game:
		_open_pause()
	else:
		if _lifecycle != null:
			_lifecycle.prepare_clean_shutdown()
		get_tree().quit()

# ---------------------------------------------------------------- 设置应用
func _apply_settings() -> void:
	_settings.apply(get_viewport())
	_sun.shadow_enabled = _settings.shadows_enabled()
	_sun.directional_shadow_max_distance = [0.0, 320.0, 700.0][_settings.shadow_level]
	_player.camera.far = _settings.view_distance # CR-33 far 统一读设置,不设200下限
	_bike.set_camera_far(_settings.view_distance) # CR-33 电车相机同数值
	_heli.set_camera_far(_settings.view_distance)
	for car in _cars:
		car.set_camera_far(_settings.view_distance)
	var show: int = mini(_settings.npc_count(), _npcs.size())
	for i in _npcs.size():
		_npcs[i].set_active(i < show) # CR-34 隐藏停动画,不只关脚本
	if _talking != null and not _talking.visible:
		_end_talk() # CR-29 对话中降画质隐藏该 NPC 立即结束对话
	# G4 植被：密度均匀抽稀（广场树位优先保留）+ 阴影分级（远景树恒不投）
	CampusVegetation.set_density(_settings.tree_density())
	CampusVegetation.set_shadow_level(_settings.shadow_level)
	_weather.set_quality(clampi(_settings.shadow_level, 0, 2))
	# 高画质后期随实际档联动（自动档传 effective_tier 动态档，非 quality_mode=3）；必须在
	# _settings.apply() 之后：settings 按 Compatibility 假设恒关 FXAA，
	# 此处 mobile 高档重新打开。帧率五档/自定义逐项不受影响。
	_quality_env.apply_quality(_settings.effective_tier(), _settings.shadow_level,
		_settings.aa_mode, get_viewport())

# ---------------------------------------------------------------- 每帧
func _process(delta: float) -> void:
	if _bike == null or _player == null:
		return
	if get_tree().paused:
		# 主界面暂停树时只转环绕镜头；后台暂停/暂停菜单不跑游戏逻辑
		if _menu_mode == "menu":
			_update_menu_camera(delta)
		_report_multiplayer_state() # 在房时菜单/暂停也上报静止位置（心跳在客户端内）
		return
	# CR-05 模态打开时 HUD/玩家键盘/电车键盘全禁用(触屏+键盘双路隔离)
	var modal_open: bool = _panel.is_open() or _map.is_open() \
		or (_task_panel != null and _task_panel.is_open()) \
		or (_multiplayer != null and (_multiplayer.is_open() or _multiplayer.is_typing())) \
		or _menu_mode != "" \
		or (_update_checker != null and _update_checker.is_dialog_open())
	# 门卫抓回黑屏期冻结全部输入（彩蛋流程约 4 秒自完成）
	var guard_freeze: bool = _guard != null and _guard.is_freezing()
	_hud.set_input_enabled(not modal_open and not guard_freeze)
	# 驾驶中玩家输入全关：右半屏拖动归载具环绕相机，不再暗中转玩家朝向
	var kind := _driving_kind()
	_player.set_input_enabled(not modal_open and not guard_freeze and kind.is_empty())
	_bike.set_input_enabled(not modal_open and not guard_freeze)
	_heli.set_input_enabled(not modal_open and not guard_freeze)
	for car in _cars:
		car.set_input_enabled(not modal_open and not guard_freeze)
	# 驾驶与飞行互斥
	if not kind.is_empty() and _player.flying:
		_player.toggle_fly(true)
	_btn_drive.visible = not modal_open and not _nearest_vehicle().is_empty()
	_btn_drive.text = "上机" if _nearest_vehicle() == "heli" else "驾驶"
	# 载具状态条：速度（直升机另加高度/旋翼）
	match kind:
		"heli":
			_hud.set_vehicle_status("直升机 高度 %.0fm · 速度 %.0fkm/h · 旋翼 %d%%" % [
				_heli.altitude_m(), _heli.speed_kmh(), int(_heli.rotor_ratio() * 100.0)])
		"car":
			_hud.set_vehicle_status("汽车 %.0f km/h" % _active_car().speed_kmh())
		"bike":
			_hud.set_vehicle_status("电车 %.0f km/h" % _bike.speed_kmh())
	if _nav_from_task and _tasks != null:
		var nav := _tasks.get_nav_target() # 找猫导航目标随猫移动
		if not nav.is_empty():
			_nav_target = nav["pos"]
	_update_audio(delta, kind)
	_update_talk()
	_update_extras(delta)
	_report_multiplayer_state() # 联机 10Hz 限频在面板内，单机零开销
	_loc_timer += delta
	if _loc_timer > 0.4:
		_loc_timer = 0.0
		_update_location()

## 每帧音频：环境状态喂入（位置/天气/小时/驾驶）+ 载具速度音高 +
## 脚步（移动距离计时，室内外判定）+ 跳跃/落地（地面状态边沿）。
func _update_audio(delta: float, kind: String) -> void:
	var mapped: String = {"bike": "ebike", "car": "car", "heli": "helicopter"}.get(kind, "")
	_audio.set_environment(_effective_pos(), _weather.current, _hour, mapped)
	match kind:
		"bike":
			_audio.set_vehicle_speed("ebike", _bike.speed_kmh() / 40.0)
		"car":
			_audio.set_vehicle_speed("car", _active_car().speed_kmh() / 60.0)
		"heli": # 旋翼转速为主、空速为辅
			_audio.set_vehicle_speed("helicopter",
					_heli.rotor_ratio() * 0.75 + _heli.speed_kmh() / 94.0 * 0.25)
	if not kind.is_empty() or _player.flying:
		_was_on_floor = true
		_prev_vy = 0.0
		return
	var on_floor := _player.is_on_floor()
	var vy := _player.velocity.y
	if _was_on_floor and not on_floor and vy > 2.0:
		_audio.jump()
	elif not _was_on_floor and on_floor and _prev_vy < -2.5:
		_audio.land(clampf(-_prev_vy / 9.0, 0.2, 1.3))
	_was_on_floor = on_floor
	_prev_vy = vy
	# 脚步：按移动距离触发（步幅随速度略增），室内/室外两种音色
	var h_speed := Vector2(_player.velocity.x, _player.velocity.z).length()
	if on_floor and h_speed > 0.8:
		_step_accum += h_speed * delta
		if _step_accum >= clampf(1.9 + h_speed * 0.12, 2.0, 2.9):
			_step_accum = 0.0
			_audio.footstep("indoor" if _is_indoor else "outdoor")
	else:
		_step_accum = minf(_step_accum, 1.2) # 停步后起步不久即有脚步声

func _update_location() -> void:
	var p := _effective_pos() # CR-09 驾驶中地点名跟随电车
	var best := ""
	for b in Campus.buildings():
		if absf(p.x - float(b["x"])) < float(b["w"]) * 0.5 + 8.0 \
				and absf(p.z - float(b["z"])) < float(b["d"]) * 0.5 + 8.0:
			best = str(b["name"])
			break
	if best.is_empty():
		for a in Campus.areas():
			if absf(p.x - float(a["x"])) < float(a["w"]) * 0.5 \
					and absf(p.z - float(a["z"])) < float(a["d"]) * 0.5:
				best = str(a["name"])
				break
	_hud.set_location(best)
	# CR-27 室内判定:在建筑 AABB 内且高度低于楼高 -> 关雨雪粒子
	var indoor := false
	for b in Campus.buildings():
		var height: float = float(b.get("floors", 1)) * float(b.get("floor_height", 3.6))
		if absf(p.x - float(b["x"])) < float(b["w"]) * 0.5 \
				and absf(p.z - float(b["z"])) < float(b["d"]) * 0.5 \
				and p.y < height:
			indoor = true
			break
	_is_indoor = indoor
	_weather.set_indoor(indoor)
	_player.set_indoor(indoor) # 室内缩弹簧臂，楼梯间相机不顶墙穿板

# ---------------------------------------------------------------- 校验截图
func _maybe_screenshot() -> void:
	var mode := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--shot="):
			mode = arg.trim_prefix("--shot=")
	if mode.is_empty():
		return
	if not mode.begins_with("guard") and _guard != null:
		_guard.set_enabled(false) # 校验截图（如 overview 校外飞行）不触发彩蛋
	match mode:
		"main_menu":
			pass # _setup_v021 已进主界面环绕镜头
		"about":
			_menu.show_about()
		"pause_menu":
			_player.teleport(Vector3(-46, 0.4, 92), 0)
			_open_pause()
		"task_panel":
			_player.teleport(Vector3(-46, 0.4, 92), 0)
			_task_panel.show_panel()
		"settings_diagnostics":
			_panel.open_panel(false, true)
		"driver_bike":
			# 电驴第三人称驾驶（真实比例骑手手握车把）
			_player.teleport(Vector3(-46, 0.4, 72), 0)
			_bike.spawn_beside(_player)
			await get_tree().create_timer(0.4, true).timeout
			_player.teleport(_bike.global_position + Vector3(1.6, 0.2, 0), 0)
			_bike.start_driving(_player)
			_refresh_vehicle_ui()
		"driver_car":
			_player.teleport(Vector3(-55.5, 0.4, -44), 0)
			_cars[1].start_driving(_player)
			_refresh_vehicle_ui()
		"driver_heli":
			_player.teleport(Vector3(124, 0.4, 47), 90)
			_heli.start_driving(_player)
			_refresh_vehicle_ui()
		"interior":
			# 教学楼1走廊内朝东看教室
			_player.teleport(Vector3(8, 0.4, 106), 90)
		"classroom":
			_player.teleport(Vector3(20, 0.4, 112), 0)
		"settings":
			_panel.toggle_panel()
		"map":
			_map.toggle_map()
		"night":
			_hour = 21.5
			_apply_time()
			_flashlight.visible = true
		"teaching":
			_player.teleport(Vector3(33, 0.4, 140), 0)
		"dorm":
			_player.teleport(Vector3(33, 0.4, -105), 180)
		"canteen":
			_player.teleport(Vector3(-46, 0.4, -100), 180)
		"playground":
			_player.teleport(Vector3(82, 0.4, 47), 90)
		"basketball":
			_player.teleport(Vector3(137, 0.4, -28), 180)
		"training":
			_player.teleport(Vector3(-133, 0.4, 136), 0)
		"heli":
			# 直升机驾驶视角（足球场中心，机头朝西，旋翼加速中）
			_player.teleport(Vector3(124, 0.4, 47), 90)
			_heli.start_driving(_player)
			_refresh_vehicle_ui()
		"car":
			# 停车场轿车驾驶视角（南排车，车头朝南）
			_player.teleport(Vector3(-55.5, 0.4, -44), 0)
			_cars[1].start_driving(_player)
			_refresh_vehicle_ui()
		"fp_ebike":
			# 电车第一人称：中央广场生成上车，仪表显示速度
			_third_person = false
			_player.teleport(Vector3(-46, 0.4, 72), 0)
			_bike.spawn_beside(_player)
			await get_tree().create_timer(0.4, true).timeout
			_player.teleport(_bike.global_position + Vector3(1.6, 0.2, 0), 0)
			_bike.start_driving(_player)
			_refresh_vehicle_ui()
		"fp_car":
			# 汽车第一人称车内（南排车，车头朝南）
			_third_person = false
			_player.teleport(Vector3(-55.5, 0.4, -44), 0)
			_cars[1].start_driving(_player)
			_refresh_vehicle_ui()
		"fp_heli":
			# 直升机第一人称座舱（足球场中心，机头朝西）
			_third_person = false
			_player.teleport(Vector3(124, 0.4, 47), 90)
			_heli.start_driving(_player)
			_refresh_vehicle_ui()
		"overview":
			_player.teleport(Vector3(-50, 150, 300), 0)
			_player.toggle_fly(true)
		"hq_plaza":
			# v0.2.0 G1 同机位对照：中央广场南端朝北看主楼（正午晴天）
			_hour = 12.0
			_apply_time()
			_player.teleport(Vector3(-46, 0.4, 92), 0)
		"guard", "guard_bike", "guard_car", "guard_air", "guard_text":
			# v0.2.0 门卫彩蛋摆拍：追赶帧（步行/电车/汽车/飞行地面追）与大字帧
			_guard.stage_screenshot(mode)
		"semi_main", "semi_road", "semi_teaching", "semi_tree", "semi_playground", "semi_character", "semi_day", "semi_night":
			# v0.3.0 半写实 8 机位升级后对比（与 G0 基线 docs/semi_baseline_*.png
			# 同参数：标准版/默认高档/1280x720/晴/正午12:00 夜21.5/UI隐藏/第三人称；
			# 机位表见 docs/semi-realistic-audit.md §5，产出 docs/semi_after_*.png）
			_hour = 21.5 if mode == "semi_night" else 12.0
			_apply_time()
			_weather.set_weather("sunny")
			match mode:
				"semi_main", "semi_character", "semi_night":
					_player.teleport(Vector3(-46, 0.4, 92), 0)
				"semi_road":
					_player.teleport(Vector3(-82, 0.4, 125), 0)
				"semi_teaching":
					_player.teleport(Vector3(33, 0.4, 140), 0)
				"semi_tree":
					_player.teleport(Vector3(-68, 0.4, 94), -32)
				"semi_playground":
					_player.teleport(Vector3(82, 0.4, 47), 90)
				"semi_day":
					_player.teleport(Vector3(-46, 16, 152), 0)
					_player.toggle_fly(true)
			if mode == "semi_character":
				_player.set_spring_length(2.1) # 基线人物近景臂长 2.1m
			if mode == "semi_night":
				_quality_env.refresh_probes()
			for c in get_children():
				if c is CanvasLayer:
					(c as CanvasLayer).visible = false # 基线同口径 UI 隐藏
		"gate_compare":
			# Blender 校门精细版同机位对比（docs/blender_preview_gate.png：
			# 相机 Godot 约 (-9,19,215) 朝西北看校门，正午晴天 UI 隐藏）
			_hour = 12.0
			_apply_time()
			_weather.set_weather("sunny")
			_player.teleport(Vector3(-9, 17, 215), 38)
			_player.toggle_fly(true)
			_player.set("_pitch", -0.16)
			for c in get_children():
				if c is CanvasLayer:
					(c as CanvasLayer).visible = false
		"blender_main", "blender_teaching", "blender_stand", "blender_gate", "blender_overview":
			# Blender 精细版同机位对比（正午晴天 UI 隐藏；机位复用既有基线：
			# main=semi_main 广场朝北、teaching=semi_teaching 教学楼1南、
			# overview=overview 高空；stand 操场内朝东看台全宽、gate 校门正南
			# 轴线（gate_compare 机位框不住校门，实测后改此机位）。
			# 标准版跑同 mode 即程序化对照图，精细版跑即 GLB 图）
			_hour = 12.0
			_apply_time()
			_weather.set_weather("sunny")
			match mode:
				"blender_main":
					_player.teleport(Vector3(-46, 0.4, 92), 0)
				"blender_teaching":
					_player.teleport(Vector3(33, 0.4, 140), 0)
				"blender_stand":
					_player.teleport(Vector3(132, 8, 47), 90)
					_player.toggle_fly(true)
					_player.set("_pitch", -0.08)
				"blender_gate":
					_player.teleport(Vector3(-50, 10, 205), 0)
					_player.toggle_fly(true)
					_player.set("_pitch", -0.08)
				"blender_overview":
					_player.teleport(Vector3(-50, 150, 300), 0)
					_player.toggle_fly(true)
			for c in get_children():
				if c is CanvasLayer:
					(c as CanvasLayer).visible = false
		"hq_night":
			# 与 hq_plaza 同机位夜景（路灯 Glow/窗户亮灯，不开手电）
			_hour = 21.5
			_apply_time()
			_quality_env.refresh_probes()
			_player.teleport(Vector3(-46, 0.4, 92), 0)
	await get_tree().create_timer(1.6, true).timeout # process_always：主界面暂停树也能截图
	if mode.begins_with("fp_"):
		# 截图前注入速度/转角，让仪表/方向盘/操纵杆处于工作状态
		match mode:
			"fp_ebike":
				_bike.set("_speed", 7.5)
			"fp_car":
				_cars[1].set("_speed", 9.0)
				_cars[1].set("_steer", 0.32)
			"fp_heli":
				_heli.set("_rotor_speed", 1.0)
		await get_tree().process_frame
		await get_tree().process_frame
	var img := get_viewport().get_texture().get_image()
	img.save_png("/tmp/campus_m4_" + mode + ".png")
	print("[M4] screenshot saved: ", mode)
	get_tree().quit()

# ---------------------------------------------------------------- M3 功能包：昼夜/手电/路灯/视角校服/打卡/导航/拍照
func _setup_extras() -> void:
	# 路灯由 weather.gd 新系统统一布设（81盏，昼夜自动），旧主干道灯已移除避免重叠
	# 夜晚窗户亮灯：玻璃批次材质夜间开自发光
	var glass_node := get_node_or_null("Batch_glass") as MultiMeshInstance3D
	if glass_node != null:
		_glass_mat = glass_node.material_override as StandardMaterial3D
	# 第三人称弹簧臂+主角模型在 Player 内（枢轴眼高 1.62m，见 player.gd）
	# 手电筒（挂玩家相机）
	_flashlight = SpotLight3D.new()
	_flashlight.spot_range = 45.0
	_flashlight.spot_angle = 32.0
	_flashlight.light_energy = 2.2
	_flashlight.visible = false
	_player.camera.add_child(_flashlight)
	# 导航箭头（玩家头顶上方浮动指向目标）
	_nav_arrow = MeshInstance3D.new()
	var prism := PrismMesh.new()
	prism.size = Vector3(0.5, 0.5, 1.1)
	_nav_arrow.mesh = prism
	var am := StandardMaterial3D.new()
	am.albedo_color = Color(1.0, 0.75, 0.1)
	am.emission_enabled = true
	am.emission = Color(1.0, 0.6, 0.05)
	am.emission_energy_multiplier = 0.8
	am.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_nav_arrow.material_override = am
	_nav_arrow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_nav_arrow.visible = false
	add_child(_nav_arrow)
	_load_checkins()
	_apply_time()
	_third_person = _settings.third_person
	_apply_view()

func _side_button(text: String, y: float) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.focus_mode = Control.FOCUS_NONE
	btn.position = Vector2(16, y)
	btn.size = Vector2(88, 48)
	btn.add_theme_font_override("font", WB.system_font())
	btn.add_theme_font_size_override("font_size", 20)
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.add_theme_color_override("font_pressed_color", Color.WHITE)
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.05, 0.08, 0.12, 0.55)
	s.corner_radius_top_left = 14
	s.corner_radius_top_right = 14
	s.corner_radius_bottom_left = 14
	s.corner_radius_bottom_right = 14
	s.border_color = Color(1, 1, 1, 0.35)
	s.border_width_left = 2
	s.border_width_top = 2
	s.border_width_right = 2
	s.border_width_bottom = 2
	btn.add_theme_stylebox_override("normal", s)
	btn.add_theme_stylebox_override("hover", s)
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	btn.pressed.connect(func() -> void: _audio.ui_click())
	return btn

func _setup_side_buttons() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 11
	_side_layer = layer
	add_child(layer)
	# CR-07 左侧纵列上移压缩(252起步距52,末钮底456<摇杆顶464,720高不压摇杆):
	# 时间/手电/拍照/视角;校服移右上地图钮下方,彻底避开摇杆
	_btn_time = _side_button("时间", 252)
	_btn_time.pressed.connect(_cycle_time)
	layer.add_child(_btn_time)
	var b_flash := _side_button("手电", 304)
	b_flash.pressed.connect(func() -> void:
		_flashlight.visible = not _flashlight.visible
		_show_toast("手电筒" + ("开" if _flashlight.visible else "关")))
	layer.add_child(b_flash)
	var b_photo := _side_button("拍照", 356)
	b_photo.pressed.connect(_take_photo)
	layer.add_child(b_photo)
	var b_view := _side_button("视角", 408)
	b_view.pressed.connect(_toggle_view)
	layer.add_child(b_view)
	var b_uniform := _side_button("校服", 128)
	b_uniform.position = Vector2(-104, 128) # 右上:设置(16..72)/地图(72..120)下方
	b_uniform.anchor_left = 1.0
	b_uniform.anchor_right = 1.0
	b_uniform.offset_left = -104
	b_uniform.offset_right = -16
	b_uniform.offset_top = 128
	b_uniform.offset_bottom = 176
	b_uniform.pressed.connect(_toggle_uniform)
	layer.add_child(b_uniform)
	# v0.2.1 右上纵列续：暂停菜单 / 探索任务面板（校服钮下方）
	var b_pause := _side_button("暂停", 184)
	b_pause.anchor_left = 1.0
	b_pause.anchor_right = 1.0
	b_pause.offset_left = -104
	b_pause.offset_right = -16
	b_pause.offset_top = 184
	b_pause.offset_bottom = 232
	b_pause.pressed.connect(_open_pause)
	layer.add_child(b_pause)
	var b_task := _side_button("任务", 240)
	b_task.anchor_left = 1.0
	b_task.anchor_right = 1.0
	b_task.offset_left = -104
	b_task.offset_right = -16
	b_task.offset_top = 240
	b_task.offset_bottom = 288
	b_task.pressed.connect(func() -> void:
		if _task_panel != null:
			_panel.close_panel()
			_map.close_map()
			_task_panel.show_panel())
	layer.add_child(b_task)
	# 导航距离 + 打卡提示
	_nav_label = Label.new()
	_nav_label.add_theme_font_override("font", WB.system_font())
	_nav_label.add_theme_font_size_override("font_size", 20)
	_nav_label.add_theme_color_override("font_color", Color(1, 0.85, 0.3))
	_nav_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
	_nav_label.add_theme_constant_override("shadow_offset_x", 2)
	_nav_label.add_theme_constant_override("shadow_offset_y", 2)
	_nav_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_nav_label.position = Vector2(-160, 70)
	_nav_label.size = Vector2(320, 30)
	_nav_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_nav_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_nav_label)
	_toast = Label.new()
	_toast.add_theme_font_override("font", WB.system_font())
	_toast.add_theme_font_size_override("font_size", 24)
	_toast.add_theme_color_override("font_color", Color.WHITE)
	_toast.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.75))
	_toast.add_theme_constant_override("shadow_offset_x", 2)
	_toast.add_theme_constant_override("shadow_offset_y", 2)
	_toast.set_anchors_preset(Control.PRESET_CENTER)
	_toast.position = Vector2(-300, -140)
	_toast.size = Vector2(600, 36)
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_toast)
	_setup_talk_ui(layer)
	_update_time_button()

func _show_toast(text: String) -> void:
	if _toast != null:
		_toast.text = text
		_toast_timer = 3.0

# CR-28 昼夜预设 清晨7.5/正午12/黄昏17.5/夜晚21.5/自动(原6.5近夜/18.5全夜)
func _cycle_time() -> void:
	var presets := [7.5, 12.0, 17.5, 21.5]
	if _time_auto:
		_time_auto = false
		_hour = presets[0]
	else:
		# CR-28 初始10时首次按跳到下一个预设(12)而非回退清晨
		var next_hour := -1.0
		for preset in presets:
			if preset > _hour + 0.01:
				next_hour = preset
				break
		if next_hour < 0.0:
			_time_auto = true
		else:
			_hour = next_hour
	_apply_time()
	_quality_env.refresh_probes() # 时段切换后探针重采（昼/昏/夜反射跟随）
	_update_time_button()
	_show_toast("时间：" + ("自动流逝" if _time_auto else _hour_text()))

func _hour_text() -> String:
	var h := int(_hour)
	var mnt := int((_hour - h) * 60.0)
	return "%02d:%02d" % [h, mnt]

func _update_time_button() -> void:
	if _btn_time != null:
		_btn_time.text = "自动" if _time_auto else _hour_text()

func _apply_time() -> void:
	# 太阳高度：6时日出 18时日落，正午最高
	var day_t: float = clampf((_hour - 6.0) / 12.0, 0.0, 1.0)
	# CR-28 elev 曲线 pow0.6 抬升低太阳:7.5时清晨微亮/17.5时黄昏未全黑
	var elev: float = pow(maxf(sin(day_t * PI), 0.0), 0.6)
	var is_day: bool = _hour > 5.5 and _hour < 18.5
	_sun.rotation_degrees = Vector3(-8.0 - elev * 55.0, -90.0 + day_t * 180.0, 0)
	_weather.time_sun_scale = clampf(elev * 1.15, 0.0, 1.0) if is_day else 0.0
	_weather.time_ambient_scale = lerpf(0.32, 1.0, clampf(elev * 1.4, 0.0, 1.0))
	_weather.time_sky_dark = 1.0 - clampf(elev * 1.6, 0.0, 1.0)
	var night: float = _weather.time_sky_dark
	_sky_mat.sky_energy_multiplier = lerpf(1.0, 0.12, night)
	_sky_mat.ground_energy_multiplier = lerpf(1.0, 0.15, night)
	# 路灯发光由 weather.gd 路灯系统统一驱动（旧 _lamp_mat 从未赋值，v0.3.0 清死代码）
	if _glass_mat != null:
		_glass_mat.emission_enabled = night > 0.45
		_glass_mat.emission = Color(1.0, 0.82, 0.5)
		_glass_mat.emission_energy_multiplier = (night - 0.45) * 1.1
	# Blender 精细版亮窗（glass_lit 材质）同口径驱动；标准版无此材质为空操作
	BlenderBuildings.set_night_glow(clampf((night - 0.45) / 0.55, 0.0, 1.0))

func _toggle_view() -> void:
	_third_person = not _third_person
	_settings.third_person = _third_person
	_settings.save_settings()
	_apply_view()
	_audio.ui_click()
	var suffix := "驾驶" if not _driving_kind().is_empty() else ""
	_show_toast(("第三人称" if _third_person else "第一人称") + suffix)

func _apply_view() -> void:
	_player.set_third_person(_third_person)
	if _multiplayer != null:
		_multiplayer.set_self_nameplate_visible(_third_person) # 第一人称藏自己名牌
	_apply_vehicle_view() # 驾驶中同步载具，下车恢复当前人称

func _toggle_uniform() -> void:
	_uniform = 1 - _uniform
	_sync_uniform_all() # 主角+电驴/汽车/直升机驾驶员同套校服
	_show_toast("校服：" + ("红白" if _uniform == 0 else "蓝黑") + "（切第三人称可见）")

func _take_photo() -> void:
	# 隐藏全部 UI 后截图；安卓写入系统相册 Pictures/曹县校园探索
	# （MediaStore 分区存储免权限），失败/桌面回退 user://photos/。
	var layers: Array[CanvasLayer] = []
	for c in get_children():
		if c is CanvasLayer and (c as CanvasLayer).visible:
			layers.append(c)
			(c as CanvasLayer).visible = false
	await get_tree().process_frame
	await get_tree().process_frame
	var img := get_viewport().get_texture().get_image()
	for l in layers:
		l.visible = true
	var filename := "campus_%d.png" % int(Time.get_unix_time_from_system())
	if _save_photo_to_gallery(img, filename):
		_show_toast("照片已存入相册（Pictures/曹县校园探索）")
		if _tasks != null:
			_tasks.notify_photo_taken(_effective_pos(), _cat_positions())
		return
	DirAccess.make_dir_recursive_absolute("user://photos")
	var path := "user://photos/" + filename
	var err := img.save_png(path)
	if err == OK:
		_show_toast("照片已保存到 " + path
				+ ("（相册写入失败）" if OS.has_feature("android") else ""))
		if _tasks != null:
			_tasks.notify_photo_taken(_effective_pos(), _cat_positions())
	else:
		_show_toast("拍照失败")

## 安卓 MediaStore 插入图片到 Pictures/曹县校园探索（分区存储，
## minSdk31 无需存储权限）。JavaClassWrapper/AndroidRuntime 只在
## 安卓构建存在，故全程 Engine.get_singleton 取，桌面直接返回 false。
## 任一步 Java 异常或返回空都判失败，由调用方回退 user://photos。
func _save_photo_to_gallery(img: Image, filename: String) -> bool:
	if not OS.has_feature("android"):
		return false
	var runtime: Variant = Engine.get_singleton("AndroidRuntime")
	var wrapper: Variant = Engine.get_singleton("JavaClassWrapper")
	if runtime == null or wrapper == null:
		return false
	var context: Variant = runtime.getApplicationContext()
	if context == null or wrapper.get_exception() != null:
		return false
	var resolver: Variant = context.getContentResolver()
	var values_class: Variant = wrapper.wrap("android.content.ContentValues")
	var media_class: Variant = wrapper.wrap("android.provider.MediaStore$Images$Media")
	if resolver == null or wrapper.get_exception() != null:
		return false
	var values: Variant = values_class.ContentValues()
	values.put("_display_name", filename)
	values.put("mime_type", "image/png")
	values.put("relative_path", "Pictures/曹县校园探索")
	var uri: Variant = resolver.insert(media_class.EXTERNAL_CONTENT_URI, values)
	if uri == null or wrapper.get_exception() != null:
		return false
	var stream: Variant = resolver.openOutputStream(uri)
	if stream == null or wrapper.get_exception() != null:
		resolver.delete(uri, null, null) # 清掉空条目，不留坏图
		return false
	stream.write(img.save_png_to_buffer())
	stream.flush()
	stream.close()
	if wrapper.get_exception() != null:
		resolver.delete(uri, null, null)
		return false
	return true

func _on_teleport(target_name: String, pos: Vector3, yaw_deg: float) -> void:
	# CR-31 驾驶中显式 detach(取消 pending 下车)防竞态,电车一并到身旁;飞行落回地面
	var was_driving := _bike.driving
	if was_driving:
		_bike.detach_for_teleport()
	if _heli.driving:
		_heli.detach_for_teleport() # 飞机留原地，空中自动缓降
	for car in _cars:
		if car.driving:
			car.detach_for_teleport() # 汽车留原地
	if _talking != null:
		_end_talk()
	if _player.flying:
		_player.toggle_fly(true)
	_player.teleport(pos, yaw_deg) # CR-22 传送不改重生点
	if was_driving:
		_bike.spawn_beside(_player)
	if _guard != null:
		_guard.notify_teleport() # 地图传送不误触发彩蛋，追赶中传送取消追赶
	_nav_target = Vector3.INF
	_nav_from_task = false
	_restore_task_nav()
	_show_toast("已传送到「%s」" % target_name)

## 传送/复位清掉普通导航后，若有任务导航则恢复箭头指引。
func _restore_task_nav() -> void:
	if _tasks == null:
		return
	var nav := _tasks.get_nav_target()
	if not nav.is_empty():
		_nav_target = nav["pos"]
		_nav_name = str(nav["name"])
		_nav_from_task = true

func _load_checkins() -> void:
	var cfg := ConfigFile.new()
	if cfg.load("user://checkins.cfg") == OK:
		for p in CHECKIN_POINTS:
			_checkins[p[0]] = bool(cfg.get_value("checkin", p[0], false))

func _save_checkins() -> void:
	var cfg := ConfigFile.new()
	for k in _checkins.keys():
		cfg.set_value("checkin", k, _checkins[k])
	cfg.save("user://checkins.cfg")

func _checkin_count() -> int:
	var n := 0
	for k in _checkins.keys():
		if _checkins[k]:
			n += 1
	return n

func _update_extras(delta: float) -> void:
	if _time_auto:
		_hour = fmod(_hour + delta / 60.0, 24.0)
		_apply_time()
		_update_time_button()
		var hour_int := int(_hour)
		if _prev_hour_int >= 0 and hour_int != _prev_hour_int \
				and hour_int >= 7 and hour_int <= 21:
			_audio.bell() # 上下课铃（整点，教学时段）
		_prev_hour_int = hour_int
	if _toast_timer > 0.0:
		_toast_timer -= delta
		if _toast_timer <= 0.0 and _toast != null:
			_toast.text = ""
	# 导航箭头+距离
	if _nav_target != Vector3.INF:
		var p := _effective_pos() # CR-09 驾驶中导航跟随电车
		var dist: float = Vector2(p.x - _nav_target.x, p.z - _nav_target.z).length()
		_nav_arrow.visible = true
		_nav_arrow.global_position = p + Vector3(0, 2.6 + sin(Time.get_ticks_msec() * 0.004) * 0.12, 0)
		var dir := (_nav_target - p)
		dir.y = 0.0
		if dir.length() > 0.5:
			_nav_arrow.rotation.y = atan2(dir.x, dir.z) + PI
		_nav_label.text = "导航「%s」 %.0fm" % [_nav_name, dist]
		if dist < 4.0:
			var arrived_name := _nav_name
			_nav_target = Vector3.INF
			_nav_arrow.visible = false
			_nav_label.text = ""
			if _nav_from_task and _tasks != null:
				_nav_from_task = false
				_tasks.clear_nav() # 任务完成 toast 由 task_completed 发
			else:
				_show_toast("已到达「%s」" % arrived_name)
	else:
		_nav_arrow.visible = false
	# 打卡检测(CR-09 驾驶坐标/CR-30 每点半径+高度判定,飞行/屋顶路过不打卡)
	var pp := _effective_pos()
	for pt in CHECKIN_POINTS:
		var nm: String = pt[0]
		if not _checkins.get(nm, false) and absf(pp.y) < 3.0 \
				and Vector2(pp.x - float(pt[1]), pp.z - float(pt[2])).length() < float(pt[3]):
			_checkins[nm] = true
			_save_checkins()
			_audio.checkin()
			_show_toast("打卡成功「%s」 %d/%d" % [nm, _checkin_count(), CHECKIN_POINTS.size()])
			if _tasks != null:
				_tasks.notify_checkin(nm) # 同名到达任务直接完成（奖励 toast 覆盖）

func _setup_talkable() -> void:
	var text := FileAccess.get_file_as_string("res://data/dialogue.json")
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		_dialogue = parsed
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var shuffled := _npcs.duplicate()
	shuffled.shuffle()
	var count: int = clampi(int(round(_npcs.size() * rng.randf_range(0.2, 0.3))), 1, _npcs.size())
	for i in count:
		var npc: NPC = shuffled[i]
		_talkable.append(npc)
		var mark := Label3D.new()
		mark.text = "!"
		mark.font = WB.system_font()
		mark.font_size = 128
		mark.pixel_size = 0.006
		mark.modulate = Color(1.0, 0.8, 0.15)
		mark.outline_size = 18
		mark.outline_modulate = Color(0.1, 0.08, 0.02, 0.9)
		mark.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		mark.position = Vector3(0, 2.05, 0)
		npc.add_child(mark)
	# CR-29 可互动 NPC 排到可见名单前:低画质只显示前 N 个时可互动优先可见
	var reordered: Array[NPC] = []
	reordered.append_array(_talkable)
	for npc in _npcs:
		if not _talkable.has(npc):
			reordered.append(npc)
	_npcs = reordered
	print("[M3] talkable npcs: ", _talkable.size(), "/", _npcs.size())

func _setup_talk_ui(layer: CanvasLayer) -> void:
	_btn_talk = _bike_button("对话", -228, -420)
	_btn_talk.visible = false
	_btn_talk.pressed.connect(_start_talk)
	layer.add_child(_btn_talk)
	_dialog_panel = PanelContainer.new()
	_dialog_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_dialog_panel.position = Vector2(-330, -210)
	_dialog_panel.size = Vector2(660, 120)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.06, 0.10, 0.88)
	style.corner_radius_top_left = 18
	style.corner_radius_top_right = 18
	style.corner_radius_bottom_left = 18
	style.corner_radius_bottom_right = 18
	style.border_color = Color(1, 1, 1, 0.4)
	style.border_width_left = 2
	style.border_width_top = 2
	style.border_width_right = 2
	style.border_width_bottom = 2
	style.content_margin_left = 24
	style.content_margin_right = 24
	style.content_margin_top = 16
	style.content_margin_bottom = 16
	_dialog_panel.add_theme_stylebox_override("panel", style)
	_dialog_panel.visible = false
	_dialog_label = Label.new()
	_dialog_label.add_theme_font_override("font", WB.system_font())
	_dialog_label.add_theme_font_size_override("font_size", 26)
	_dialog_label.add_theme_color_override("font_color", Color.WHITE)
	_dialog_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dialog_panel.add_child(_dialog_label)
	layer.add_child(_dialog_panel)
	_dialog_panel.gui_input.connect(func(event: InputEvent) -> void:
		if (event is InputEventScreenTouch and event.pressed) or \
				(event is InputEventMouseButton and event.pressed):
			_end_talk())

func _pick_line(npc_pos: Vector3) -> String:
	var pool: Array = []
	pool.append_array(_dialogue.get("general", []))
	var wpool: Dictionary = _dialogue.get("weather", {})
	pool.append_array(wpool.get(_settings.weather, []))
	var ppool: Dictionary = _dialogue.get("place", {})
	# CR-29 地点按 NPC 位置查(原按玩家位置),且查 areas/校门使操场/广场/校门三池可命中
	var loc := _place_name_at(npc_pos)
	for key in ppool.keys():
		if loc.contains(key):
			pool.append_array(ppool[key])
	if pool.is_empty():
		return "你好呀！"
	return str(pool[randi() % pool.size()])

func _place_name_at(p: Vector3) -> String:
	for a in Campus.areas():
		if absf(p.x - float(a["x"])) < float(a["w"]) * 0.5 \
				and absf(p.z - float(a["z"])) < float(a["d"]) * 0.5:
			return str(a["name"]) # 中央广场/400m操场/篮球场/停车场
	var gate: Dictionary = Campus.data().get("gate", {})
	if Vector2(p.x - float(gate.get("x", -50.0)), p.z - float(gate.get("z", 136.0))).length() < 18.0:
		return "校门"
	for b in Campus.buildings():
		if absf(p.x - float(b["x"])) < float(b["w"]) * 0.5 + 12.0 \
				and absf(p.z - float(b["z"])) < float(b["d"]) * 0.5 + 12.0:
			return str(b["name"])
	return ""

func _start_talk() -> void:
	if _talk_near == null or _talking != null:
		return
	_talking = _talk_near
	_talking.pause_and_face(_effective_pos())
	_dialog_label.text = "同学：" + _pick_line(_talking.global_position) + "\n（点对话框关闭）"
	_dialog_panel.visible = true
	_btn_talk.visible = false
	_audio.dialog()

func _end_talk() -> void:
	if _talking != null:
		_talk_cooldown[_talking] = Time.get_ticks_msec() + 60000
		_talking.resume_walk()
		_talking = null
	if _dialog_panel != null:
		_dialog_panel.visible = false

func _update_talk() -> void:
	if _talking != null:
		# CR-29 隐藏(降画质)或远离(驾驶坐标 CR-09)都结束对话
		if not _talking.visible \
				or _effective_pos().distance_to(_talking.global_position) > 6.0:
			_end_talk()
		return
	_talk_near = null
	var now := Time.get_ticks_msec()
	for npc in _talkable:
		if not npc.visible:
			continue
		if int(_talk_cooldown.get(npc, 0)) > now:
			continue
		if _effective_pos().distance_to(npc.global_position) < 3.0:
			_talk_near = npc
			break
	if _btn_talk != null:
		_btn_talk.visible = _talk_near != null and _driving_kind().is_empty()

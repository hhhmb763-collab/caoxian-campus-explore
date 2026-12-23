class_name RemotePlayer
extends Node3D
## 远程玩家表现层（只负责一个远端玩家的模型/名牌/气泡/插值，不碰网络）。
## 外观与 NPC 同源：Quaternius 真实人物 GLB（按 sex 选男女）+ 512 校服贴图
## （uniform 0=红白 1=蓝黑）+ UAL1 共享动画库（从 quaternius_animations.glb
## 抽取，静态缓存全体共用一份，手法同 npc.gd _shared_anim_library 独立实现）。
## 路径常量复制自 npc.gd 头部（不改 npc.gd、不依赖 NPC 类，避免联机层耦合路人系统）。
## 模型/动画加载失败回退程序化胶囊 + 校服色 + 头部球，保证联机不因资产问题崩。
## 接口：setup(info) 建模（info 含 id/name/uniform/sex，可带初始 p/yaw）；
## apply_state(state) 喂 10Hz 状态包（p/yaw/anim/speed/veh/veh_yaw），
## 内部快照插值缓冲（渲染时刻落后实时 0.15 秒，在两快照间插值吸收
## 弱网抖动）+ 断包时按最近速度外推（上限 0.5 秒后停住等包）；
## 目标跳变 >8 米且短时不可能走完才瞬移校正（传送/重生），
## 长间隔大位移按快照时间插值滑行不瞬移。show_chat(text) 头顶气泡 4 秒。
## 朝向约定：yaw 为模型 +Z 朝向的世界 yaw（与 Player._avatar_yaw 一致），
## 本节点 rotation.y = yaw；veh 非空时播坐姿/驾驶动画并用 veh_yaw 朝向。
## 头顶名牌/气泡 Label3D billboard 始终朝向相机；距相机 45m 起淡出、
## 60m 外隐藏（控性能也防满屏名字），距离检测 0.2s 节流。
## 地图点位约定：节点加入 group "remote_players"，meta "nickname"=最终昵称、
## "player_id"=id，昵称变更同步更新 meta；地图模块据此绘制队友点位与昵称，
## 节点离线移除即自动不显示（无需地图侧额外清理）。

const MODEL_PATHS: Array[String] = [
	"res://assets/models/quaternius_character_male.glb",
	"res://assets/models/quaternius_character_female.glb",
]
const ANIM_PATH := "res://assets/models/quaternius_animations.glb"
# 校服贴图：[性别][0红白 1蓝黑]（值复制自 npc.gd UNIFORM_TEXTURES 前两列）
const UNIFORM_TEXTURES: Array = [
	["res://assets/textures/character_male_redwhite_512.jpg",
		"res://assets/textures/character_male_blueblack_512.jpg"],
	["res://assets/textures/character_female_redwhite_512.jpg",
		"res://assets/textures/character_female_blueblack_512.jpg"],
]
const CHAT_BUBBLE_SECONDS := 4.0
const SNAP_DISTANCE := 8.0 ## 目标跳变超过此值且短时走不完才瞬移（地图传送/重生），不滑行穿墙
const INTERP_DELAY := 0.15 ## 插值缓冲延迟（秒）：10Hz 包下渲染落后 1.5 个包，吸收弱网抖动
const EXTRAPOLATE_MAX := 0.5 ## 断包外推上限（秒），超限停住等下一包，防一直往前冲/漂移
const BUFFER_MAX := 32 ## 快照缓冲上限（10Hz 约 3.2 秒），防异常堆积
const NAMEPLATE_FADE_START := 45.0 ## 名牌开始淡出距离（米）
const NAMEPLATE_HIDE_DISTANCE := 60.0 ## 名牌完全隐藏距离（米）

static var _model_scenes: Dictionary = {} # 路径 -> PackedScene 或 null（加载失败也缓存）
static var _anim_library: AnimationLibrary
static var _anim_tried: bool = false
static var _tex_mat_cache: Dictionary = {} # 贴图路径 -> StandardMaterial3D

var player_id: String = ""
var player_name: String = "玩家"

var _sex: int = 0
var _uniform: int = 0
var _built: bool = false
var _anim_player: AnimationPlayer
var _cur_anim: String = ""
var _name_label: Label3D
var _chat_label: Label3D
var _chat_left: float = 0.0
var _nameplate_alpha: float = 1.0
var _fade_check_left: float = 0.0

var _has_target: bool = false
var _target_pos: Vector3 = Vector3.ZERO # 最近一包位置（跳变判定/外推基准）
var _target_yaw: float = 0.0
var _target_speed: float = 0.0
var _last_state_msec: int = 0 # 最近一包到达时刻（真实时钟）
var _buffer: Array[Dictionary] = [] # 快照 {t:int毫秒,pos:Vector3,yaw:float}，按到达顺序
var _prev_pos: Vector3 = Vector3.ZERO # 上一包位置（外推速度估计，缓冲修剪后仍保留）
var _prev_msec: int = 0
var _has_prev: bool = false

## 建模/更新身份。重复调用时若 sex/uniform 变化则重建模型，名字只刷新名牌。
## info 可带初始状态字段 p:[x,y,z] / yaw（welcome 的 players 若带位置直接落位）。
func _ready() -> void:
	add_to_group("remote_players")
	set_meta("nickname", player_name)
	set_meta("player_id", player_id)

func setup(info: Dictionary) -> void:
	player_id = str(info.get("id", player_id))
	player_name = str(info.get("name", info.get("player_name", "玩家")))
	# setup 可能在入树前调用，group/meta 两处都写保证地图随时能读到
	add_to_group("remote_players")
	set_meta("nickname", player_name)
	set_meta("player_id", player_id)
	var sex := clampi(int(info.get("sex", 0)), 0, 1)
	var uniform := clampi(int(info.get("uniform", 0)), 0, 1)
	if not _built or sex != _sex or uniform != _uniform:
		_sex = sex
		_uniform = uniform
		_rebuild()
	if _name_label != null:
		_name_label.text = player_name
	if info.get("p") is Array or info.get("pos") is Vector3:
		apply_state(info)

## 喂一帧远端状态（10Hz）。首包直接落位；跳变 >8 米且按间隔/速度
## 不可能走完（传送/重生）瞬移校正并清缓冲；其余进快照缓冲插值，
## 长间隔（弱网断包）的大位移按真实时间跨度插值滑行，不瞬移。
func apply_state(state: Dictionary) -> void:
	var pos: Variant = _parse_pos(state)
	if pos == null:
		return
	var veh := str(state.get("veh", ""))
	var yaw := float(state.get("veh_yaw", 0.0)) if not veh.is_empty() \
		else float(state.get("yaw", _target_yaw))
	var now := Time.get_ticks_msec()
	var new_pos := pos as Vector3
	var new_speed := float(state.get("speed", 0.0))
	if not _has_target:
		global_position = new_pos
		rotation.y = yaw
		_buffer.clear()
		_has_prev = false
	else:
		var elapsed := float(now - _last_state_msec) / 1000.0
		var jump := _target_pos.distance_to(new_pos)
		# 容许位移 = 速度×间隔 + 余量；飞行 22m/s、驾驶更快，取两包速度大者
		var reachable := maxf(_target_speed, new_speed) * elapsed + 2.0
		if jump > SNAP_DISTANCE and jump > reachable:
			global_position = new_pos
			rotation.y = yaw
			_buffer.clear()
			_has_prev = false
		else:
			_prev_pos = _target_pos
			_prev_msec = _last_state_msec
			_has_prev = true
	_target_pos = new_pos
	_target_yaw = yaw
	_target_speed = new_speed
	_last_state_msec = now
	_has_target = true
	_buffer.append({"t": now, "pos": new_pos, "yaw": yaw})
	while _buffer.size() > BUFFER_MAX:
		_buffer.pop_front()
	_update_anim(str(state.get("anim", "")), veh)

## 更新昵称（服务器重名加后缀后以服务器下发为准）：同步名牌文本。
func set_player_name(new_name: String) -> void:
	if new_name.strip_edges().is_empty():
		return
	player_name = new_name
	set_meta("nickname", player_name)
	if _name_label != null:
		_name_label.text = player_name

## 头顶聊天气泡，显示 4 秒后自动隐藏（新消息重置计时）。
func show_chat(text: String) -> void:
	if _chat_label == null:
		return
	_chat_label.text = text
	_chat_label.visible = not text.is_empty()
	_chat_left = CHAT_BUBBLE_SECONDS

func _process(delta: float) -> void:
	_fade_check_left -= delta
	if _fade_check_left <= 0.0:
		_fade_check_left = 0.2
		_update_nameplate_fade()
	if _chat_left > 0.0:
		_chat_left -= delta
		if _chat_left <= 0.0 and _chat_label != null:
			_chat_label.visible = false
	if not _has_target or _buffer.is_empty():
		return
	# 快照插值：渲染时刻 = 现在 - INTERP_DELAY，在包围它的两快照间插值；
	# 弱网抖动（包忽快忽慢）被缓冲吸收，不走走停停也不瞬移。
	var render_msec := Time.get_ticks_msec() - int(INTERP_DELAY * 1000.0)
	# 丢弃已被渲染时刻越过的旧快照（保留最后一个越过的作插值起点）
	while _buffer.size() >= 2 and int(_buffer[1]["t"]) <= render_msec:
		_buffer.pop_front()
	var first := _buffer[0]
	if render_msec <= int(first["t"]):
		# 渲染时刻还没到第一快照（刚生成/刚瞬移）：停在快照处
		global_position = first["pos"]
		rotation.y = float(first["yaw"])
		return
	if _buffer.size() >= 2:
		var second := _buffer[1]
		var span := float(int(second["t"]) - int(first["t"]))
		var weight := 1.0 if span <= 0.0 \
			else clampf(float(render_msec - int(first["t"])) / span, 0.0, 1.0)
		global_position = (first["pos"] as Vector3).lerp(second["pos"], weight)
		rotation.y = lerp_angle(float(first["yaw"]), float(second["yaw"]), weight)
		return
	# 只剩最新快照且渲染时刻已越过它：断包外推，按最近速度续走，
	# 上限 EXTRAPOLATE_MAX 秒后停住等下一包（防冲过头/漂移）。
	var newest := _buffer[0]
	var beyond := float(render_msec - int(newest["t"])) / 1000.0
	global_position = (newest["pos"] as Vector3) \
		+ _estimate_velocity() * minf(beyond, EXTRAPOLATE_MAX)
	rotation.y = float(newest["yaw"])

## 外推速度估计：优先用最后两包的实际位移（方向/竖直都准，飞行/
## 驾驶/横移都适用）；无上一包时退回朝向×上报速度。
func _estimate_velocity() -> Vector3:
	if _has_prev and _last_state_msec > _prev_msec:
		var dt := float(_last_state_msec - _prev_msec) / 1000.0
		var vel := (_target_pos - _prev_pos) / dt
		if vel.length() <= 45.0: # 异常大速度（跳变残留）不采信
			return vel
	if _target_speed > 0.35:
		return Vector3(sin(_target_yaw), 0.0, cos(_target_yaw)) * _target_speed
	return Vector3.ZERO

## 名牌/气泡按相机距离淡出：45m 内全显，45-60m 线性淡出，60m 外隐藏。
## 气泡隐藏只改 alpha 不动 visible，避免与 4 秒计时互相打架。
func _update_nameplate_fade() -> void:
	if _name_label == null:
		return
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null:
		_nameplate_alpha = 1.0
	else:
		var dist := global_position.distance_to(camera.global_position)
		_nameplate_alpha = clampf(
			(NAMEPLATE_HIDE_DISTANCE - dist)
			/ (NAMEPLATE_HIDE_DISTANCE - NAMEPLATE_FADE_START), 0.0, 1.0)
	_name_label.visible = _nameplate_alpha > 0.01
	_name_label.modulate.a = _nameplate_alpha
	_name_label.outline_modulate.a = 0.85 * _nameplate_alpha
	if _chat_label != null:
		_chat_label.modulate.a = _nameplate_alpha
		_chat_label.outline_modulate.a = 0.95 * _nameplate_alpha

func _parse_pos(state: Dictionary) -> Variant:
	if state.get("p") is Array and (state["p"] as Array).size() >= 3:
		var arr := state["p"] as Array
		return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
	if state.get("pos") is Vector3:
		return state["pos"]
	if state.get("position") is Vector3:
		return state["position"]
	return null

# ---------- 动画 ----------

## anim 字段归一化到 UAL1 动画名；anim 为空时按 speed 推导（与 Player 阈值一致）。
## veh 非空优先坐姿：有 Driving 用 Driving，否则 Sitting_Idle。
func _update_anim(anim: String, veh: String) -> void:
	if _anim_player == null:
		return
	var target := ""
	if not veh.is_empty():
		target = "Driving" if _anim_player.has_animation("Driving") else "Sitting_Idle"
	else:
		match anim.strip_edges().to_lower():
			"idle", "":
				if _target_speed > 6.2:
					target = "Sprint"
				elif _target_speed > 2.4:
					target = "Jog_Fwd"
				elif _target_speed > 0.35:
					target = "Walk"
				else:
					target = "Idle"
			"walk":
				target = "Walk"
			"run", "jog", "jog_fwd":
				target = "Jog_Fwd"
			"sprint":
				target = "Sprint"
			"jump", "fly", "fall", "air":
				target = "Jump"
			"sit", "sitting":
				target = "Sitting_Idle"
			"drive", "driving":
				target = "Driving"
			_:
				target = anim # 服务器/集成方直传 UAL1 原名（如 Walk_Formal）也认
	if not _anim_player.has_animation(target):
		target = "Idle" if _anim_player.has_animation("Idle") else ""
	if target.is_empty():
		return
	if _cur_anim != target:
		_cur_anim = target
		_anim_player.play(target, 0.18)
	# 步频随速度缩放防滑步（系数同 npc.gd _pose / player.gd）
	match target:
		"Walk":
			_anim_player.speed_scale = clampf(_target_speed / 1.35, 0.6, 1.6)
		"Jog_Fwd":
			_anim_player.speed_scale = clampf(_target_speed / 3.2, 0.85, 1.5)
		"Sprint":
			_anim_player.speed_scale = clampf(_target_speed / 5.5, 0.9, 1.5)
		_:
			_anim_player.speed_scale = 1.0

# ---------- 建模 ----------

func _rebuild() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_anim_player = null
	_cur_anim = ""
	if not _build_realistic():
		_build_fallback()
	_name_label = _make_label(Vector3(0, 2.02, 0), 0.0042,
		Color.WHITE, Color(0.02, 0.05, 0.10, 0.85))
	_name_label.text = player_name
	add_child(_name_label)
	_chat_label = _make_label(Vector3(0, 2.42, 0), 0.0040,
		Color(0.07, 0.09, 0.15), Color(1, 1, 1, 0.95))
	_chat_label.visible = false
	add_child(_chat_label)
	_built = true

func _make_label(pos: Vector3, pixel: float, color: Color, outline: Color) -> Label3D:
	var l := Label3D.new()
	l.font = WB.system_font()
	l.font_size = 72
	l.pixel_size = pixel
	l.modulate = color
	l.outline_size = 26
	l.outline_modulate = outline
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.double_sided = true
	l.no_depth_test = true # 名牌/气泡隔墙可见，方便找队友
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.width = 900.0
	l.position = pos
	return l

## 真实人物：GLB + 校服贴图（只贴 Super* 身体网格，同 npc.gd）+ 共享动画库 + 发盖。
func _build_realistic() -> bool:
	var scene := _load_scene(MODEL_PATHS[_sex])
	var lib := _shared_anim_library()
	if scene == null or lib == null:
		return false
	var inst := scene.instantiate() as Node3D
	if inst == null:
		return false
	inst.name = "Model"
	# 与 NPC 学生同缩放/脚底校准：男 1.82m×0.94、女 1.78m×0.95，鞋底下沉抬升贴地
	var model_scale := 0.94 if _sex == 0 else 0.95
	inst.scale = Vector3.ONE * model_scale
	inst.position.y = (0.056 if _sex == 0 else 0.046) * model_scale
	add_child(inst)
	var skeleton: Skeleton3D = null
	var stack: Array = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Skeleton3D:
			skeleton = n as Skeleton3D
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			mi.visibility_range_end = 140.0
			mi.visibility_range_end_margin = 15.0
			if n.name.begins_with("Super"):
				mi.material_override = _uniform_material(_sex, _uniform)
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			else:
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for c in n.get_children():
			stack.append(c)
	_anim_player = AnimationPlayer.new()
	_anim_player.name = "AnimPlayer"
	inst.add_child(_anim_player)
	_anim_player.add_animation_library("", lib)
	if skeleton != null:
		_build_hair(skeleton)
	_cur_anim = ""
	_update_anim("idle", "")
	return true

## 程序化发盖（基础包无头发网格，同 npc.gd 手法简化版）：头顶球盖 + 女生后片。
func _build_hair(skeleton: Skeleton3D) -> void:
	var attach := BoneAttachment3D.new()
	attach.bone_name = "Head"
	attach.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	skeleton.add_child(attach)
	var hair_color := Color.html("#1c1a18")
	var cap := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.5
	sphere.height = 1.0
	sphere.radial_segments = 14
	sphere.rings = 8
	cap.mesh = sphere
	cap.position = Vector3(0, 0.13, -0.002)
	cap.scale = Vector3(0.21, 0.19, 0.24)
	cap.material_override = _plain_material(hair_color, 0.48)
	cap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	attach.add_child(cap)
	if _sex == 1:
		var back := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3.ONE
		back.mesh = box
		back.position = Vector3(0, -0.10, -0.105)
		back.scale = Vector3(0.175, 0.40, 0.055)
		back.material_override = _plain_material(hair_color, 0.48)
		back.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		attach.add_child(back)

## 回退外观：校服色胶囊身体 + 肤色头球（红白=白身红点缀感、蓝黑=深蓝身）。
func _build_fallback() -> void:
	var body_color := Color.html("#e8e4dc") if _uniform == 0 else Color.html("#22304a")
	var trim_color := Color.html("#c62f2f") if _uniform == 0 else Color.html("#10151f")
	var body := MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.32
	capsule.height = 1.45
	body.mesh = capsule
	body.position = Vector3(0, 0.78, 0)
	body.material_override = _plain_material(body_color, 0.88)
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(body)
	var stripe := MeshInstance3D.new()
	var stripe_mesh := BoxMesh.new()
	stripe_mesh.size = Vector3(0.5, 0.12, 0.5)
	stripe.mesh = stripe_mesh
	stripe.position = Vector3(0, 1.18, 0)
	stripe.material_override = _plain_material(trim_color, 0.88)
	stripe.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(stripe)
	var head := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.16
	sphere.height = 0.32
	head.mesh = sphere
	head.position = Vector3(0, 1.68, 0)
	head.material_override = _plain_material(Color.html("#e8b88a"), 0.6)
	head.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(head)

func _plain_material(color: Color, roughness: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.metallic_specular = 0.45
	return m

static func _uniform_material(sex: int, uniform: int) -> StandardMaterial3D:
	var path: String = UNIFORM_TEXTURES[sex][clampi(uniform, 0, 1)]
	if _tex_mat_cache.has(path):
		return _tex_mat_cache[path]
	var m := StandardMaterial3D.new()
	var texture := load(path) as Texture2D
	if texture != null:
		m.albedo_texture = texture
	else:
		m.albedo_color = Color.html("#e8e4dc") if uniform == 0 else Color.html("#22304a")
	m.metallic = 0.0
	m.metallic_specular = 0.42
	m.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
	m.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	m.roughness = 0.85
	_tex_mat_cache[path] = m
	return m

static func _load_scene(path: String) -> PackedScene:
	if _model_scenes.has(path):
		return _model_scenes[path]
	var scene := load(path) as PackedScene
	if scene == null:
		push_warning("RemotePlayer: 角色模型加载失败，回退程序化外观: " + path)
	_model_scenes[path] = scene
	return scene

## UAL1 共享动画库：从动画 GLB 的 AnimationPlayer 抽出，全体远程玩家共用一份。
## 与 npc.gd 各持一份缓存（同资源 load 本身有引擎缓存，重复抽取成本可忽略），
## 换取联机层不依赖 NPC 类。Jump 类不设循环，其余循环播放。
static func _shared_anim_library() -> AnimationLibrary:
	if _anim_tried:
		return _anim_library
	_anim_tried = true
	var scene := _load_scene(ANIM_PATH)
	if scene == null:
		return null
	var inst: Node = scene.instantiate()
	var stack: Array = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is AnimationPlayer:
			var ap := n as AnimationPlayer
			if ap.has_animation_library(""):
				_anim_library = ap.get_animation_library("")
				for anim_name in _anim_library.get_animation_list():
					var a := _anim_library.get_animation(anim_name)
					if not anim_name.begins_with("Jump"):
						a.loop_mode = Animation.LOOP_LINEAR
				break
		for c in n.get_children():
			stack.append(c)
	inst.free()
	return _anim_library

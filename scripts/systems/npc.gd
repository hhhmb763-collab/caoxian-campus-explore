class_name NPC
extends Node3D
## 路人系统 v0.1.2：真实比例人物（Quaternius Universal Base Characters + UAL1，
## CC0，见 assets/models/LICENSE-quaternius.txt）替换 Q 版；ProjectSettings
## "characters/model" = "q" 时回滚旧 Kenney Mini Characters 模型（重启生效，
## 设置侧持久化），模型加载失败回退程序化低模学生。
## 集成接口不变：main 仍只调 setup(route, speed, uniform, phase) 生成 40 人并按
## npc_count 档位 set_active 显隐；本类按 phase 还原序号（phase = i*0.83）自组织：
##   - 学生为主，3 对情侣（一男一女并肩、偶尔停下气泡对话、雨天共撑大伞）、
##     4 名老师（成年装扮+书本，教学楼/主楼附近，老师口吻台词）；
##   - 2~4 人团体（同学组/情侣组/老师带学生）保持队形间距行走，头顶中文
##     聊天气泡轮流一问一答（Label3D billboard，>25m 隐藏），单人保留 12 名；
##   - 小动物由内部 AnimalManager 生成（猫宿舍/食堂、狗操场边、鸟广场树梢），
##     数量随当前可见 NPC 数（即 npc_count 档位）缩放，靠近猫狗有互动气泡；
##   - 雨/雷天 88% NPC 撑伞（程序化伞、颜色随机、随步态晃动），没伞的加快
##     步速小跑；晴天收伞，下雪约 25% 撑伞。天气读 Weather 节点的 current
##     变量 + weather_changed 信号（weather.gd 接口，不改它）；
##   - 更新分帧：近处全速，>45m 每 4 帧、>90m 每 8 帧累积 dt 更新（移速不变），
##     远处动画切 MANUAL 手动 advance，不降画质。
## 模型：NPC 减面版（男 7220 面 / 女 6795 面含眉眼，原 14.3k/15.1k）+ 512 校服
## 贴图（红白/蓝黑/老师装，UV 按骨骼分区重绘）；动画为 UAL1 瘦身共享库
## （Walk/Walk_Formal/Jog_Fwd/Sprint/Idle/Idle_Talking/Sitting_Idle/
## Sitting_Talking/Driving/Jump*，去手指骨、15fps），全体 NPC 共享一份。
## route 点 y 应为 0（地面），行走时 y 固定 0。无碰撞体（不挡玩家）。

const REALISTIC_PATHS: Array[String] = [
	"res://assets/models/quaternius_character_male.glb",
	"res://assets/models/quaternius_character_female.glb",
]
const ANIM_PATH := "res://assets/models/quaternius_animations.glb"
const Q_PATHS: Array[String] = [
	"res://assets/models/kenney-character-male-f.glb",
	"res://assets/models/kenney-character-female-e.glb",
]
const Q_SCALE := 2.40
# 校服贴图：[性别][0红白 1蓝黑 2老师装]
const UNIFORM_TEXTURES: Array = [
	["res://assets/textures/character_male_redwhite_512.jpg",
		"res://assets/textures/character_male_blueblack_512.jpg",
		"res://assets/textures/character_male_teacher_512.jpg"],
	["res://assets/textures/character_female_redwhite_512.jpg",
		"res://assets/textures/character_female_blueblack_512.jpg",
		"res://assets/textures/character_female_teacher_512.jpg"],
]

const ROLE_STUDENT := 0
const ROLE_TEACHER := 1
const KIND_SINGLE := 0
const KIND_STUDENTS := 1
const KIND_COUPLE := 2
const KIND_TEACHER_GROUP := 3

# 巡逻路线（与 main._npc_routes 同坐标系，避建筑；老师/团体专用线在此定义）
const ROUTES := {
	"plaza": [Vector3(-64, 0, 94), Vector3(-28, 0, 94), Vector3(-28, 0, 30), Vector3(-64, 0, 30)],
	"west": [Vector3(-75.5, 0, 140), Vector3(-75.5, 0, -100)],
	"east": [Vector3(74, 0, 140), Vector3(74, 0, -100)],
	"north": [Vector3(-150, 0, -112), Vector3(190, 0, -112)],
	"track": [Vector3(95, 0, 80), Vector3(112, 0, 112), Vector3(146, 0, 112), Vector3(163, 0, 80),
		Vector3(163, 0, 14), Vector3(146, 0, -18), Vector3(112, 0, -18), Vector3(95, 0, 14)],
	"main_loop": [Vector3(-80, 0, 26), Vector3(-12, 0, 26), Vector3(-12, 0, -26), Vector3(-80, 0, -26)],
	"teaching_loop": [Vector3(-12, 0, 80), Vector3(74, 0, 80), Vector3(74, 0, 30), Vector3(-12, 0, 30)],
	"south": [Vector3(-42, 0, 150), Vector3(-42, 0, 30)],
}
# 团体表：[组长序号, 类型, 路线, 速度, 起点比例, 成员[[序号, 性别0男1女, 横向偏移, 后方偏移], ...]]
# 序号即 main 生成顺序（0..39）；未列入者为单人（36/37 为单人老师，见 setup）。
const GROUPS: Array = [
	[0, KIND_COUPLE, "plaza", 0.95, 0.12, [[0, 0, 0.0, 0.0], [1, 1, 0.58, 0.06]]],
	[2, KIND_COUPLE, "west", 0.95, 0.55, [[2, 0, 0.0, 0.0], [3, 1, 0.58, 0.06]]],
	[4, KIND_COUPLE, "east", 0.95, 0.30, [[4, 0, 0.0, 0.0], [5, 1, 0.58, 0.06]]],
	[6, KIND_STUDENTS, "plaza", 1.18, 0.62,
		[[6, 0, 0.0, 0.0], [7, 1, 0.62, 0.10], [8, 1, -0.18, 0.78], [9, 0, 0.55, 0.88]]],
	[10, KIND_STUDENTS, "north", 1.22, 0.35,
		[[10, 1, 0.0, 0.0], [11, 0, 0.62, 0.08], [12, 0, -0.10, 0.80]]],
	[13, KIND_STUDENTS, "track", 1.25, 0.20,
		[[13, 0, 0.0, 0.0], [14, 1, 0.62, 0.10], [15, 1, 0.25, 0.82]]],
	[16, KIND_TEACHER_GROUP, "main_loop", 1.05, 0.15,
		[[16, 0, 0.0, 0.0], [17, 1, 0.68, 0.42], [18, 0, -0.68, 0.42]]],
	[19, KIND_TEACHER_GROUP, "teaching_loop", 1.05, 0.45,
		[[19, 1, 0.0, 0.0], [20, 0, 0.68, 0.42], [21, 1, -0.68, 0.42]]],
	[22, KIND_STUDENTS, "west", 1.15, 0.08,
		[[22, 1, 0.0, 0.0], [23, 0, 0.62, 0.10], [24, 0, -0.18, 0.78], [25, 1, 0.55, 0.88]]],
]
const SINGLE_TEACHERS := {36: [0, "main_loop"], 37: [1, "teaching_loop"]} # 序号->[性别, 路线]

# 气泡台词池（一问一答成对，短句适配头顶气泡）
const CHAT_COUPLE: Array = [
	["中午去食堂二楼？", "好呀，我请你喝奶茶"],
	["这节课你听懂了吗", "没懂，晚上陪我复习"],
	["周末去操场跑步吗", "跑完去吃麻辣烫"],
	["你校服拉链没拉好", "嘿嘿，帮我看看"],
	["技能大赛你报名没", "报了，咱俩一组"],
	["今天风好大呀", "站我这边，挡风"],
]
const CHAT_STUDENTS: Array = [
	["实训课作业写完没", "还差最后一道题"],
	["食堂今天有红烧肉", "那得跑快点排队"],
	["运动会你报啥项目", "我报了四百米"],
	["宿舍充电桩又满了", "早点去占位吧"],
	["下周就要技能大赛了", "晚上一起去练习"],
	["这节课在几楼上", "三楼，靠窗的位置"],
	["操场跑道翻新了", "晚自习后去跑两圈"],
	["你校服是红白的", "我是蓝黑的，不同专业"],
]
const CHAT_TEACHER: Array = [
	["同学们，实训服带齐了吗", "带齐了，老师"],
	["这道电路题谁来答一下", "老师，我试试"],
	["技能大赛要抓紧练习", "好的，我们晚上加练"],
	["上课不要迟到，记住了吗", "记住了，老师"],
	["作业明天交到办公室", "好的，老师"],
	["操作机床注意安全", "放心吧，老师"],
]

static var _registry: Dictionary = {} # 序号 -> NPC
static var _model_scenes: Dictionary = {} # 路径 -> PackedScene 或 null
static var _anim_library: AnimationLibrary
static var _anim_tried: bool = false
static var _mat_cache: Dictionary = {} # Color -> StandardMaterial3D
static var _tex_mat_cache: Dictionary = {} # 贴图路径 -> StandardMaterial3D
static var _box_mesh: BoxMesh
static var _sphere_mesh: SphereMesh
static var _uniform_meshes: Dictionary = {} # Q 版换色缓存 "模型_校服" -> ArrayMesh
static var _weather_name: String = "sunny"
static var _manager: Node3D # AnimalManager（兼天气监听）
static var _frame: int = 0

var _idx: int = -1
var _role: int = ROLE_STUDENT
var _sex: int = 0
var _kind: int = KIND_SINGLE
var _leader_idx: int = -1
var _offset := Vector2.ZERO # 横向/后方队形偏移（米）
var _uniform: int = 0
var _route: Array[Vector3] = []
var _speed: float = 1.2
var _phase: float = 0.0
var _target_idx: int = 0
var _anim_phase: float = 0.0
var _built: bool = false
var _realistic: bool = true
var _paused: bool = false # 与玩家对话中暂停
var _face_target: Vector3 = Vector3.INF
var _anim_player: AnimationPlayer
var _cur_anim: String = ""
var _anim_manual: bool = false
# 程序化回退肢体
var _body: Node3D
var _arm_l: Node3D
var _arm_r: Node3D
var _leg_l: Node3D
var _leg_r: Node3D
# 气泡/团体聊天（组长驱动）
var _bubble: Label3D
var _bubble_left: float = 0.0
var _is_speaker: bool = false
var _chat_timer: float = 0.0
var _speech_count: int = 0
var _group_stop_left: float = 0.0
var _next_stop_in: float = 30.0
# 伞
var _umbrella: Node3D
var _umbrella_canopy: MeshInstance3D
var _has_umbrella: bool = true
var _covered_by_partner: bool = false
var _umbrella_up: bool = false
# 分帧
var _accum: float = 0.0
var _dist_cam: float = 0.0

static func character_model() -> String:
	var v := str(ProjectSettings.get_setting("characters/model", "realistic")).strip_edges().to_lower()
	return "q" if v == "q" else "realistic"

static func _shared_box() -> BoxMesh:
	if _box_mesh == null:
		_box_mesh = BoxMesh.new()
		_box_mesh.size = Vector3.ONE
	return _box_mesh

static func _shared_sphere() -> SphereMesh:
	if _sphere_mesh == null:
		_sphere_mesh = SphereMesh.new()
		_sphere_mesh.radius = 0.5
		_sphere_mesh.height = 1.0
		_sphere_mesh.radial_segments = 14
		_sphere_mesh.rings = 8
	return _sphere_mesh

static func _mat(color: Color) -> StandardMaterial3D:
	if _mat_cache.has(color):
		return _mat_cache[color]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.88
	_mat_cache[color] = m
	return m

static func _uniform_material(sex: int, uniform: int) -> StandardMaterial3D:
	var path: String = UNIFORM_TEXTURES[sex][clampi(uniform, 0, 2)]
	if _tex_mat_cache.has(path):
		return _tex_mat_cache[path]
	var m := StandardMaterial3D.new()
	m.albedo_texture = load(path)
	m.roughness = 0.85
	_tex_mat_cache[path] = m
	return m

static func _load_scene(path: String) -> PackedScene:
	if _model_scenes.has(path):
		return _model_scenes[path]
	var scene: PackedScene = load(path)
	if scene == null:
		push_warning("NPC: 角色模型加载失败，回退程序化外观: " + path)
	_model_scenes[path] = scene
	return scene

## UAL1 瘦身动画共享库：从动画 GLB 的 AnimationPlayer 抽出，全体共用一份。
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

## route: Array[Vector3] 巡逻点（y=0）；uniform: 0=红白 1=蓝黑 2=白上衣；
## phase: 步态相位，main 按 i*0.83 传入，本类据此还原序号分配类型/团体。
func setup(route: Array, speed: float, uniform: int, phase: float) -> void:
	_phase = phase
	_uniform = clampi(uniform, 0, 1)
	_speed = maxf(speed, 0.0)
	# 清理已释放的旧注册（场景重载），再定序号
	for k in _registry.keys():
		if not is_instance_valid(_registry[k]):
			_registry.erase(k)
	_idx = int(round(phase / 0.83))
	if _registry.has(_idx) and _registry[_idx] != self:
		_idx = _registry.size()
	_registry[_idx] = self
	_assign_role(route)
	_build()
	_place_initial()
	_ensure_manager()
	_refresh_umbrella()

## 按序号分配类型/团体/路线/性别；单人保留 main 给的路线与速度。
func _assign_role(given_route: Array) -> void:
	_role = ROLE_STUDENT
	_kind = KIND_SINGLE
	_leader_idx = -1
	_sex = _idx % 2
	_has_umbrella = (_idx * 7 + 3) % 25 < 22 # 88% 有伞（确定性哈希）
	_route.clear()
	for p in given_route:
		var pt: Vector3 = p
		_route.append(Vector3(pt.x, 0.0, pt.z))
	for g in GROUPS:
		for member in g[5]:
			if int(member[0]) == _idx:
				_kind = int(g[1])
				_leader_idx = int(g[0])
				_sex = int(member[1])
				_offset = Vector2(float(member[2]), float(member[3]))
				_speed = float(g[3])
				_set_route(str(g[2]))
				if _kind == KIND_TEACHER_GROUP and _idx == _leader_idx:
					_role = ROLE_TEACHER
				if _kind == KIND_COUPLE:
					_uniform = 0 if _leader_idx % 4 == 0 else 1 # 情侣同套校服
					_covered_by_partner = _idx != _leader_idx # 雨天共撑组长大伞
				_next_stop_in = 20.0 + float((_idx * 37) % 25)
				return
	if SINGLE_TEACHERS.has(_idx):
		var t: Array = SINGLE_TEACHERS[_idx]
		_role = ROLE_TEACHER
		_sex = int(t[0])
		_speed = 1.05
		_set_route(str(t[1]))

func _set_route(route_name: String) -> void:
	_route.clear()
	for p in ROUTES[route_name]:
		_route.append(p)

func _is_leader() -> bool:
	return _kind != KIND_SINGLE and _leader_idx == _idx

func _leader() -> NPC:
	if _leader_idx < 0 or _leader_idx == _idx:
		return null
	var n: Variant = _registry.get(_leader_idx)
	return n if is_instance_valid(n) else null

## 组长/单人按路线比例错开起点；成员贴到组长队形位置。
func _place_initial() -> void:
	if _route.is_empty():
		return
	var leader := _leader()
	if leader != null:
		position = leader.position + _formation_offset(leader.rotation.y)
		rotation.y = leader.rotation.y
		_target_idx = 1 % _route.size()
		return
	var frac := 0.0
	for g in GROUPS:
		if int(g[0]) == _idx:
			frac = float(g[4])
	if _kind == KIND_SINGLE and _role == ROLE_TEACHER:
		frac = 0.3 + 0.4 * float(_idx % 2)
	if frac > 0.0 and _route.size() >= 2:
		var placed := _point_at_fraction(frac)
		position = placed[0]
		_target_idx = int(placed[1])
	else:
		position = _route[0]
		_target_idx = 1 % _route.size()
	if _route.size() >= 2:
		var dir: Vector3 = _route[_target_idx] - position
		if dir.length_squared() > 0.0001:
			rotation.y = atan2(dir.x, dir.z)

func _point_at_fraction(frac: float) -> Array:
	var total := 0.0
	for i in _route.size():
		total += _route[i].distance_to(_route[(i + 1) % _route.size()])
	var want := total * frac
	for i in _route.size():
		var a := _route[i]
		var b := _route[(i + 1) % _route.size()]
		var seg := a.distance_to(b)
		if want <= seg and seg > 0.001:
			return [a.lerp(b, want / seg), (i + 1) % _route.size()]
		want -= seg
	return [_route[0], 1 % _route.size()]

func _formation_offset(yaw: float) -> Vector3:
	# 模型面朝 +Z：右手边为 (cos yaw, 0, -sin yaw)，后方为 -(sin yaw, 0, cos yaw)
	var right := Vector3(cos(yaw), 0, -sin(yaw))
	var forward := Vector3(sin(yaw), 0, cos(yaw))
	return right * _offset.x - forward * _offset.y

# ---------------------------------------------------------------- 外观构建

func _build() -> void:
	if _built:
		for child in get_children():
			remove_child(child)
			child.queue_free()
	_built = true
	_anim_player = null
	_cur_anim = ""
	_umbrella = null
	_umbrella_up = false
	_bubble = null
	_realistic = character_model() != "q"
	var variant: int = absi(_idx * 5 + 2) % 12
	if _realistic and _build_realistic(variant):
		pass
	elif not _realistic and _build_q(variant):
		pass
	else:
		_realistic = false
		_build_procedural(variant)
	if _kind != KIND_SINGLE:
		_bubble = _make_bubble(Vector3(0, 2.05, 0), 0.0040)
		add_child(_bubble)

static func _make_bubble(pos: Vector3, pixel: float) -> Label3D:
	var l := Label3D.new()
	l.font = WB.system_font()
	l.font_size = 72
	l.pixel_size = pixel
	l.modulate = Color(0.07, 0.09, 0.15)
	l.outline_size = 26
	l.outline_modulate = Color(1, 1, 1, 0.95)
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.double_sided = true
	l.position = pos
	l.visible = false
	return l

func _part(parent: Node3D, mesh: Mesh, pos: Vector3, size: Vector3, color: Color,
		shadow: bool = false) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.scale = size
	mi.material_override = _mat(color)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow \
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi

## 真实人物：减面模型 + 校服/老师贴图 + 共享 UAL1 动画 + 头发/书包/书本。
func _build_realistic(variant: int) -> bool:
	var scene := _load_scene(REALISTIC_PATHS[_sex])
	var lib := _shared_anim_library()
	if scene == null or lib == null:
		return false
	var inst: Node3D = scene.instantiate()
	inst.name = "Model"
	# 男 1.82m / 女 1.78m 原高；学生约 1.66~1.72m，老师略高，个体 ±2% 差异
	var base_scale := 0.94 if _sex == 0 else 0.95
	if _role == ROLE_TEACHER:
		base_scale += 0.035
	inst.scale = Vector3.ONE * base_scale * (0.98 + float(variant % 5) * 0.01)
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
				mi.material_override = _uniform_material(_sex,
					2 if _role == ROLE_TEACHER else _uniform)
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
		_build_hair(skeleton, variant)
	_build_accessories(variant)
	_play_anim(_idle_anim())
	if _anim_player.has_animation("Walk"):
		_anim_player.seek(fmod(absf(_phase) * 0.37, 1.33), true) # 步态相位错开
	return true

## 头发：基础包无头发网格，程序化发盖挂 Head 骨（女生长发后片/老师发髻）。
func _build_hair(skeleton: Skeleton3D, variant: int) -> void:
	var hairs: Array[Color] = [Color.html("#17130f"), Color.html("#241a12"),
		Color.html("#2e2118"), Color.html("#100e0c")]
	var hair: Color = hairs[variant % hairs.size()]
	var attach := BoneAttachment3D.new()
	attach.bone_name = "Head"
	attach.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	skeleton.add_child(attach)
	var sph := _shared_sphere()
	# Head 骨原点约在下巴上方，头顶约 +0.21；发盖罩住头顶/后脑，露出脸
	_part(attach, sph, Vector3(0, 0.13, -0.002), Vector3(0.21, 0.19, 0.24), hair)
	if _sex == 1:
		if _role == ROLE_TEACHER:
			_part(attach, sph, Vector3(0, 0.17, -0.10), Vector3(0.11, 0.11, 0.11), hair) # 发髻
		else:
			_part(attach, _shared_box(), Vector3(0, -0.10, -0.105),
				Vector3(0.175, 0.40, 0.055), hair) # 长发后片

## 书包（约 60% 学生）/ 老师书本，与模型根同层（躯干摆动幅度小，不穿帮）。
func _build_accessories(variant: int) -> void:
	if _role == ROLE_TEACHER:
		var book_colors: Array[Color] = [Color.html("#7a2020"), Color.html("#274b73"),
			Color.html("#2e4f43")]
		var book := _part(self, _shared_box(), Vector3(0.30, 1.00, 0.05),
			Vector3(0.05, 0.32, 0.24), book_colors[variant % book_colors.size()])
		book.rotation.z = 0.12
		_part(self, _shared_box(), Vector3(0.30, 1.00, 0.05),
			Vector3(0.056, 0.29, 0.21), Color.html("#f2efe6")).rotation.z = 0.12
	elif variant % 5 < 3:
		var pack_colors: Array[Color] = [Color.html("#274b73"), Color.html("#7a2020"),
			Color.html("#2e4f43"), Color.html("#4a4a52"), Color.html("#8a5a1e")]
		_part(self, _shared_box(), Vector3(0, 1.15, -0.20), Vector3(0.30, 0.40, 0.13),
			pack_colors[variant % pack_colors.size()], true)
		_part(self, _shared_box(), Vector3(0, 1.02, -0.275), Vector3(0.20, 0.17, 0.035),
			pack_colors[(variant + 2) % pack_colors.size()])

## Q 版回滚：旧 Kenney 模型 + 骨骼分区换色（原 v0.1.1 逻辑）。
func _build_q(variant: int) -> bool:
	var scene := _load_scene(Q_PATHS[_sex])
	if scene == null:
		return false
	var inst: Node3D = scene.instantiate()
	inst.name = "Model"
	inst.scale = Vector3.ONE * Q_SCALE
	add_child(inst)
	var stack: Array = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			mi.visibility_range_end = 120.0
			mi.visibility_range_end_margin = 15.0
			if n.name == "body-mesh":
				var recolored := _uniform_body_mesh(_sex,
					2 if _role == ROLE_TEACHER else _uniform, mi.mesh)
				if recolored != null:
					mi.mesh = recolored
		if n is AnimationPlayer:
			_anim_player = n as AnimationPlayer
			for anim_name in ["walk", "idle"]:
				if _anim_player.has_animation(anim_name):
					_anim_player.get_animation(anim_name).loop_mode = Animation.LOOP_LINEAR
		for c in n.get_children():
			stack.append(c)
	if _anim_player == null:
		remove_child(inst)
		inst.queue_free()
		return false
	_play_anim("idle")
	return true

## 程序化回退学生（摆臂摆腿）。
func _build_procedural(variant: int) -> void:
	var skins: Array[Color] = [Color.html("#f2c9a0"), Color.html("#e8b88a"), Color.html("#d9a06b")]
	var hairs: Array[Color] = [Color.html("#1c1a18"), Color.html("#2e2118"), Color.html("#17130f")]
	var skin: Color = skins[variant % skins.size()]
	var hair: Color = hairs[(variant / 3) % hairs.size()]
	var top: Color
	var sleeve: Color
	var accent: Color
	var pants: Color
	var shoes: Color
	if _role == ROLE_TEACHER:
		top = Color.html("#343a48"); sleeve = top; accent = Color.WHITE
		pants = Color.html("#23262d"); shoes = Color.html("#1e1c1a")
	elif _uniform == 0:
		top = Color.html("#f4f2ee"); sleeve = Color.html("#c62f2f"); accent = sleeve
		pants = Color.html("#2b3350"); shoes = Color.html("#f0f0f0")
	else:
		top = Color.html("#2b5ea7"); sleeve = Color.html("#22497f")
		accent = Color.html("#dfe9f5"); pants = Color.html("#1e2126"); shoes = Color.html("#2a2d33")
	_body = Node3D.new()
	_body.name = "Body"
	add_child(_body)
	var box := _shared_box()
	var sph := _shared_sphere()
	_part(_body, box, Vector3(0, 1.08, 0), Vector3(0.44, 0.56, 0.27), top, true)
	_part(_body, box, Vector3(0, 1.24, 0), Vector3(0.455, 0.09, 0.285), accent)
	_part(_body, box, Vector3(0, 1.39, 0), Vector3(0.11, 0.09, 0.11), skin)
	_part(_body, sph, Vector3(0, 1.52, 0), Vector3(0.28, 0.30, 0.29), skin, true)
	_part(_body, sph, Vector3(0, 1.60, -0.025), Vector3(0.305, 0.20, 0.315), hair)
	if _sex == 1:
		_part(_body, box, Vector3(0, 1.38, -0.145), Vector3(0.24, 0.42, 0.06), hair)
	_arm_l = _limb(Vector3(-0.285, 1.30, 0), Vector3(0.13, 0.52, 0.15), sleeve, skin, true)
	_arm_r = _limb(Vector3(0.285, 1.30, 0), Vector3(0.13, 0.52, 0.15), sleeve, skin, true)
	_leg_l = _limb(Vector3(-0.115, 0.82, 0), Vector3(0.16, 0.70, 0.19), pants, shoes, false)
	_leg_r = _limb(Vector3(0.115, 0.82, 0), Vector3(0.16, 0.70, 0.19), pants, shoes, false)

func _limb(pivot: Vector3, size: Vector3, color: Color, end_color: Color, is_arm: bool) -> Node3D:
	var node := Node3D.new()
	node.position = pivot
	_body.add_child(node)
	_part(node, _shared_box(), Vector3(0, -size.y * 0.5, 0), size, color, not is_arm)
	if is_arm:
		_part(node, _shared_box(), Vector3(0, -size.y - 0.045, 0), Vector3(0.10, 0.11, 0.11), end_color)
	else:
		_part(node, _shared_box(), Vector3(0, -0.775, 0.045), Vector3(0.16, 0.09, 0.27), end_color)
	return node

# ---------------------------------------------------------------- 互动接口

## 对话互动：停下并转身面对目标点；resume 恢复行走（团体成员会追回队形）。
func pause_and_face(target: Vector3) -> void:
	_paused = true
	_face_target = target

func resume_walk() -> void:
	_paused = false
	_face_target = Vector3.INF

## CR-34 显隐统一入口：隐藏停 AnimationPlayer，显示恢复。
func set_active(active: bool) -> void:
	visible = active
	set_process(active)
	if _anim_player != null:
		if active:
			_anim_player.process_mode = Node.PROCESS_MODE_INHERIT
			var anim := _cur_anim if not _cur_anim.is_empty() else _idle_anim()
			_cur_anim = ""
			_play_anim(anim)
		else:
			_anim_player.stop()
			_anim_player.process_mode = Node.PROCESS_MODE_DISABLED
	if not active and _bubble != null:
		_bubble.visible = false

func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and _anim_player != null:
		if visible:
			_anim_player.process_mode = Node.PROCESS_MODE_INHERIT
		else:
			_anim_player.stop()
			_anim_player.process_mode = Node.PROCESS_MODE_DISABLED

## 当前动画名（诊断/截图校验用）。
func current_anim() -> String:
	return _cur_anim

## 类型名（诊断用）：student/teacher/couple 等。
func role_name() -> String:
	if _role == ROLE_TEACHER:
		return "teacher"
	match _kind:
		KIND_COUPLE: return "couple"
		KIND_STUDENTS: return "students"
		KIND_TEACHER_GROUP: return "teacher_group_student"
		_: return "student"

# ---------------------------------------------------------------- 每帧更新

func _process(delta: float) -> void:
	if not _built or not visible:
		return
	_frame += 1
	_accum += delta
	# 分帧：近处全速，远处降频累积 dt（移速与动画推进量不变，不降画质）
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		_dist_cam = global_position.distance_to(cam.global_position)
	var stride := 1
	if _dist_cam > 90.0:
		stride = 8
	elif _dist_cam > 45.0:
		stride = 4
	if stride > 1 and (_frame + _idx) % stride != 0:
		return
	var dt := _accum
	_accum = 0.0
	_update(dt)

func _update(dt: float) -> void:
	# 远处动画手动推进，与分帧同频
	var manual := _dist_cam > 45.0
	if _anim_player != null and manual != _anim_manual:
		_anim_manual = manual
		_anim_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL \
			if manual else AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE
	if _anim_player != null and manual:
		_anim_player.advance(dt)
	if _bubble_left > 0.0:
		_bubble_left -= dt
		if _bubble != null:
			_bubble.visible = _bubble_left > 0.0 and _dist_cam <= 25.0
			# 近距离气泡等比缩小，避免贴脸时占满屏幕
			var bs := clampf(_dist_cam / 10.0, 0.45, 1.0)
			_bubble.scale = Vector3.ONE * bs
	if _paused:
		if _face_target != Vector3.INF:
			var d := _face_target - position
			d.y = 0.0
			if d.length() > 0.05:
				rotation.y = lerp_angle(rotation.y, atan2(d.x, d.z), minf(1.0, dt * 8.0))
		_pose(dt, false, 0.0)
		return
	if _is_leader():
		_update_group_chat(dt)
	var leader := _leader()
	var moving := false
	var eff_speed := _eff_speed()
	if leader != null and leader.visible: # 组长与玩家对话时成员也靠拢等待，不散开
		moving = _follow_leader(leader, dt)
		eff_speed = leader._eff_speed()
		if leader._group_stop_left > 0.0:
			moving = false
			if _kind == KIND_COUPLE:
				var d := leader.position - position
				d.y = 0.0
				if d.length() > 0.05:
					rotation.y = lerp_angle(rotation.y, atan2(d.x, d.z), minf(1.0, dt * 6.0))
	elif _group_stop_left > 0.0:
		_group_stop_left -= dt
		if _kind == KIND_COUPLE:
			var partner := _group_member(1)
			if partner != null:
				var d := partner.position - position
				d.y = 0.0
				if d.length() > 0.05:
					rotation.y = lerp_angle(rotation.y, atan2(d.x, d.z), minf(1.0, dt * 6.0))
	else:
		moving = _walk_route(dt, eff_speed)
	_pose(dt, moving, eff_speed)
	_update_umbrella_sway(dt, moving)

func _group_member(slot: int) -> NPC:
	for g in GROUPS:
		if int(g[0]) == _leader_idx or int(g[0]) == _idx:
			var members: Array = g[5]
			if slot < members.size():
				var n: Variant = _registry.get(int(members[slot][0]))
				return n if is_instance_valid(n) else null
	return null

func _group_members() -> Array:
	var out: Array = []
	for g in GROUPS:
		if int(g[0]) == _idx:
			for member in g[5]:
				var n: Variant = _registry.get(int(member[0]))
				if is_instance_valid(n) and (n as NPC).visible:
					out.append(n)
	return out

## 有效移速：雨/雷没伞（且无人共撑）加快 50% 小跑躲雨。
func _eff_speed() -> float:
	if (_weather_name == "rain" or _weather_name == "storm") \
			and not _has_umbrella and not _covered_by_partner:
		return _speed * 1.5
	return _speed

func _walk_route(dt: float, eff_speed: float) -> bool:
	if _route.size() < 2 or eff_speed <= 0.01:
		return false
	var guard := 0
	while guard < _route.size():
		var to: Vector3 = _route[_target_idx] - position
		to.y = 0.0
		if to.length() > 0.02:
			break
		_target_idx = (_target_idx + 1) % _route.size()
		guard += 1
	if guard >= _route.size():
		return false
	var target: Vector3 = _route[_target_idx]
	var delta_pos: Vector3 = target - position
	delta_pos.y = 0.0
	var dist := delta_pos.length()
	var dir := delta_pos / dist
	rotation.y = lerp_angle(rotation.y, atan2(dir.x, dir.z), minf(1.0, dt * 7.0))
	var step := eff_speed * dt
	if step >= dist:
		position = Vector3(target.x, 0.0, target.z)
		_target_idx = (_target_idx + 1) % _route.size()
		_anim_phase += dist * 3.4
	else:
		position += dir * step
		position.y = 0.0
		_anim_phase += step * 3.4
	return true

## 跟随组长保持队形；落队（对话/转弯）时加速追回。
func _follow_leader(leader: NPC, dt: float) -> bool:
	var desired := leader.position + _formation_offset(leader.rotation.y)
	var to := desired - position
	to.y = 0.0
	var dist := to.length()
	if leader._group_stop_left <= 0.0:
		rotation.y = lerp_angle(rotation.y, leader.rotation.y, minf(1.0, dt * 7.0))
	if dist < 0.03:
		return false
	var max_speed := leader._eff_speed() * 1.7 + 0.6
	var step := minf(dist, max_speed * dt)
	position += to / dist * step
	position.y = 0.0
	_anim_phase += step * 3.4
	return dist > 0.08

# ---------------------------------------------------------------- 团体聊天

func _update_group_chat(dt: float) -> void:
	# 情侣偶尔停下聊天；同学组不停步
	if _kind == KIND_COUPLE:
		if _group_stop_left <= 0.0:
			_next_stop_in -= dt
			if _next_stop_in <= 0.0:
				_group_stop_left = 5.0
				_next_stop_in = 24.0 + float((_speech_count * 13 + _idx * 7) % 20)
	if _dist_cam > 32.0:
		return # 远处不聊，省气泡更新
	_chat_timer -= dt
	if _chat_timer > 0.0:
		return
	_chat_timer = 2.3 if _group_stop_left > 0.0 else 3.4
	var members := _group_members()
	if members.size() < 2:
		return
	var pool: Array = CHAT_COUPLE if _kind == KIND_COUPLE else \
		(CHAT_TEACHER if _kind == KIND_TEACHER_GROUP else CHAT_STUDENTS)
	# 说话顺序：老师组老师与学生交替，其余轮流
	var order: Array = [0, 1, 0, 2] if _kind == KIND_TEACHER_GROUP else range(members.size())
	var speaker: NPC = members[int(order[_speech_count % order.size()]) % members.size()]
	var pair: Array = pool[(_speech_count / 2 + _idx) % pool.size()]
	var line: String = str(pair[_speech_count % 2])
	_speech_count += 1
	for m in members:
		(m as NPC)._is_speaker = m == speaker
	speaker._show_bubble(line, 3.0)

func _show_bubble(text: String, seconds: float) -> void:
	if _bubble == null:
		_bubble = _make_bubble(Vector3(0, 2.05, 0), 0.0040)
		add_child(_bubble)
	_bubble.text = text
	_bubble_left = seconds
	_bubble.visible = _dist_cam <= 25.0

# ---------------------------------------------------------------- 姿态/动画

func _idle_anim() -> String:
	if not _realistic:
		return "idle"
	var stopped := _group_stop_left > 0.0
	var leader := _leader()
	if leader != null and leader._group_stop_left > 0.0:
		stopped = true
	return "Idle_Talking" if _is_speaker and stopped else "Idle"

func _pose(dt: float, moving: bool, eff_speed: float) -> void:
	if _anim_player != null:
		if _realistic:
			if moving:
				if eff_speed > 1.9:
					_play_anim("Jog_Fwd")
					_anim_player.speed_scale = clampf(eff_speed / 2.6, 0.8, 1.4)
				elif _role == ROLE_TEACHER:
					_play_anim("Walk_Formal")
					_anim_player.speed_scale = clampf(eff_speed / 1.3, 0.75, 1.35)
				else:
					_play_anim("Walk")
					_anim_player.speed_scale = clampf(eff_speed / 1.35, 0.75, 1.5)
			else:
				_play_anim(_idle_anim())
				_anim_player.speed_scale = 1.0
		else:
			_play_anim("walk" if moving else "idle")
			_anim_player.speed_scale = clampf(eff_speed / 1.25, 0.7, 1.4) if moving else 1.0
		return
	# 程序化摆臂摆腿
	if _body == null:
		return
	if moving:
		var swing := sin(_anim_phase + _phase)
		_leg_l.rotation.x = swing * 0.58
		_leg_r.rotation.x = -swing * 0.58
		_arm_l.rotation.x = -swing * 0.48
		_arm_r.rotation.x = swing * 0.48
		_body.position.y = absf(cos(_anim_phase + _phase)) * 0.035
		_body.rotation.x = 0.045
	else:
		var k := minf(1.0, dt * 6.0)
		for limb in [_leg_l, _leg_r, _arm_l, _arm_r]:
			(limb as Node3D).rotation.x = lerpf((limb as Node3D).rotation.x, 0.0, k)
		_body.position.y = sin(Time.get_ticks_msec() * 0.0016 + _phase) * 0.006
		_body.rotation.x = 0.0

func _play_anim(anim_name: String) -> void:
	if _anim_player == null or _cur_anim == anim_name:
		return
	if not _anim_player.has_animation(anim_name):
		return
	_cur_anim = anim_name
	_anim_player.play(anim_name, 0.18)

# ---------------------------------------------------------------- 雨伞/天气

func _ensure_manager() -> void:
	if is_instance_valid(_manager):
		return
	var parent := get_parent()
	if parent == null:
		return
	_manager = AnimalManager.new()
	_manager.name = "NPCAnimalsWeather"
	parent.call_deferred("add_child", _manager)

## 天气变化时由 AnimalManager 调用全体刷新（也可单独调）。
func _refresh_umbrella() -> void:
	var want := false
	if (_weather_name == "rain" or _weather_name == "storm") and _has_umbrella \
			and not _covered_by_partner:
		want = true
	elif _weather_name == "snow" and _has_umbrella and _idx % 4 == 0:
		want = true # 下雪少量撑伞
	_umbrella_up = want
	if want and _umbrella == null:
		_build_umbrella()
	if _umbrella != null:
		_umbrella.visible = want

func _build_umbrella() -> void:
	_umbrella = Node3D.new()
	_umbrella.name = "Umbrella"
	var big := _kind == KIND_COUPLE and _is_leader() # 情侣共撑大伞，罩住两人
	var radius := 0.88 if big else 0.62
	var colors: Array[Color] = [Color.html("#c62f2f"), Color.html("#2b5ea7"),
		Color.html("#e0a824"), Color.html("#2e7d5b"), Color.html("#7a4a9e"),
		Color.html("#e07b24"), Color.html("#22262e"), Color.html("#d96a9e")]
	var color: Color = colors[absi(_idx * 3 + 1) % colors.size()]
	# 伞柄偏右手侧；情侣大伞向伴侣侧（+X 横向）偏移居中
	_umbrella.position = Vector3(0.30 if big else 0.27, 0.0, 0.04)
	var canopy_mesh := CylinderMesh.new()
	canopy_mesh.top_radius = 0.03
	canopy_mesh.bottom_radius = radius
	canopy_mesh.height = 0.30
	canopy_mesh.radial_segments = 12
	_umbrella_canopy = MeshInstance3D.new()
	_umbrella_canopy.mesh = canopy_mesh
	_umbrella_canopy.material_override = _mat(color)
	_umbrella_canopy.position.y = 2.07
	_umbrella_canopy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_umbrella.add_child(_umbrella_canopy)
	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.014
	pole_mesh.bottom_radius = 0.014
	pole_mesh.height = 1.12
	pole_mesh.radial_segments = 6
	var pole := MeshInstance3D.new()
	pole.mesh = pole_mesh
	pole.material_override = _mat(Color.html("#3a3f47"))
	pole.position.y = 1.52
	_umbrella.add_child(pole)
	_part(_umbrella, _shared_box(), Vector3(0, 0.94, 0.035), Vector3(0.03, 0.03, 0.10),
		Color.html("#3a3f47")) # 弯柄
	_umbrella.rotation.x = 0.06 # 微微前倾挡雨
	add_child(_umbrella)

func _update_umbrella_sway(_dt: float, moving: bool) -> void:
	if _umbrella == null or not _umbrella_up:
		return
	var sway := sin(_anim_phase + _phase) * (0.055 if moving else 0.015)
	_umbrella.rotation.z = sway
	_umbrella.position.y = absf(cos(_anim_phase + _phase)) * (0.03 if moving else 0.0)

# ---------------------------------------------------------------- Q 版换色

static func _palette_uv(cell_x: int, cell_y: int) -> Vector2:
	return Vector2((float(cell_x) + 0.5) / 16.0, (float(cell_y) + 0.5) / 16.0)

## Kenney body 网格按骨骼分区重映射 UV 到校服色板格（uniform 2=老师装）。
static func _uniform_body_mesh(model_idx: int, uniform: int, src: Mesh) -> ArrayMesh:
	var cache_key := "%d_%d" % [model_idx, uniform]
	if _uniform_meshes.has(cache_key):
		return _uniform_meshes[cache_key]
	if src.get_surface_count() < 1:
		return null
	var arrays := src.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	if verts.is_empty() or uvs.size() != verts.size() or bones.size() < verts.size() * 4:
		return null
	var white := _palette_uv(14, 12)
	var red := _palette_uv(14, 8)
	var blue := _palette_uv(0, 4)
	var navy := _palette_uv(2, 12)
	var black := _palette_uv(6, 12)
	var scheme: Array = []
	match uniform:
		0:
			scheme = [white, red, red, navy, white]
		1:
			scheme = [blue, blue, white, black, black]
		_:
			scheme = [navy, navy, white, black, black] # 老师深色外套
	var new_uvs := PackedVector2Array()
	new_uvs.resize(uvs.size())
	for i in verts.size():
		var bone: int = bones[i * 4]
		var best_w: float = weights[i * 4]
		for k in range(1, 4):
			if weights[i * 4 + k] > best_w:
				best_w = weights[i * 4 + k]
				bone = bones[i * 4 + k]
		var p: Vector3 = verts[i]
		var uv: Vector2 = uvs[i]
		match bone:
			3:
				if p.y <= 0.315:
					uv = scheme[2] if (p.z > 0.09 and p.y > 0.255 and p.y < 0.295) else scheme[0]
			4, 5:
				if absf(p.x) <= 0.325:
					uv = scheme[1]
			1, 2:
				uv = scheme[4] if p.y < 0.05 else scheme[3]
		new_uvs[i] = uv
	arrays[Mesh.ARRAY_TEX_UV] = new_uvs
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	am.surface_set_material(0, src.surface_get_material(0))
	_uniform_meshes[cache_key] = am
	return am

# ---------------------------------------------------------------- 小动物/天气监听

## 内部管理器：首个 NPC 生成时挂到 main 下。负责天气监听（读 Weather.current
## + weather_changed 信号，通知全体 NPC 撑/收伞）与小动物（猫/狗/鸟程序化低模，
## 数量随可见 NPC 数即 npc_count 档位缩放）。
class AnimalManager:
	extends Node3D
	var _animals: Array = [] # Dictionary 列表
	var _poll: float = 0.0
	var _weather_node: Node

	func _ready() -> void:
		_build_animals()
		_find_weather()
		_apply_counts()

	func _find_weather() -> void:
		var parent := get_parent()
		if parent != null:
			_weather_node = parent.get_node_or_null("Weather")
		if _weather_node == null and get_tree().current_scene != null:
			_weather_node = get_tree().current_scene.get_node_or_null("Weather")
		if _weather_node != null:
			NPC._weather_name = str(_weather_node.get("current"))
			if _weather_node.has_signal("weather_changed") \
					and not _weather_node.weather_changed.is_connected(_on_weather):
				_weather_node.weather_changed.connect(_on_weather)
			_notify_weather()

	func _on_weather(weather_name: String) -> void:
		NPC._weather_name = weather_name
		_notify_weather()

	func _notify_weather() -> void:
		for k in NPC._registry:
			var n: Variant = NPC._registry[k]
			if is_instance_valid(n):
				(n as NPC)._refresh_umbrella()

	func _visible_npc_count() -> int:
		var count := 0
		for k in NPC._registry:
			var n: Variant = NPC._registry[k]
			if is_instance_valid(n) and (n as NPC).visible:
				count += 1
		return count

	## 数量随 npc_count 档位：低(≤12) 猫2狗1鸟3 / 中(≤25) 猫3狗2鸟4 / 高 猫3狗2鸟6。
	func _apply_counts() -> void:
		var visible_count := _visible_npc_count()
		var want := {"cat": 0, "dog": 0, "bird": 0}
		if visible_count > 25:
			want = {"cat": 3, "dog": 2, "bird": 6}
		elif visible_count > 12:
			want = {"cat": 3, "dog": 2, "bird": 4}
		elif visible_count > 0:
			want = {"cat": 2, "dog": 1, "bird": 3}
		var seen := {"cat": 0, "dog": 0, "bird": 0}
		for a in _animals:
			var kind: String = a["kind"]
			seen[kind] += 1
			(a["node"] as Node3D).visible = seen[kind] <= int(want[kind])

	func _process(delta: float) -> void:
		_poll -= delta
		if _poll <= 0.0:
			_poll = 0.7
			if _weather_node == null or not is_instance_valid(_weather_node):
				_find_weather()
			elif str(_weather_node.get("current")) != NPC._weather_name:
				_on_weather(str(_weather_node.get("current")))
			_apply_counts()
		var cam := get_viewport().get_camera_3d()
		var cam_pos := cam.global_position if cam != null else Vector3(0, 0, 9999)
		for a in _animals:
			var node := a["node"] as Node3D
			if not node.visible:
				continue
			if node.global_position.distance_to(cam_pos) > 130.0:
				continue # 远处动物不更新（不可见）
			match str(a["kind"]):
				"cat", "dog":
					_update_ground_animal(a, delta, cam_pos)
				"bird":
					_update_bird(a, delta)

	# ---- 构建 ----
	func _build_animals() -> void:
		# 猫：食堂南 / 女生宿舍前 / 男生宿舍前小范围溜达
		_add_ground("cat", [Vector3(-70, 0, -112), Vector3(-24, 0, -112),
			Vector3(-24, 0, -104), Vector3(-70, 0, -104)], 0.75, Color.html("#c98a4b"))
		_add_ground("cat", [Vector3(8, 0, -112), Vector3(56, 0, -112),
			Vector3(56, 0, -105), Vector3(8, 0, -105)], 0.7, Color.html("#4a4a52"))
		_add_ground("cat", [Vector3(76, 0, -112), Vector3(124, 0, -112),
			Vector3(124, 0, -105), Vector3(76, 0, -105)], 0.8, Color.html("#e8e2d6"))
		# 狗：操场边跑圈（跑道内侧）
		_add_ground("dog", [Vector3(98, 0, 76), Vector3(114, 0, 106), Vector3(144, 0, 106),
			Vector3(160, 0, 76), Vector3(160, 0, 18), Vector3(144, 0, -12),
			Vector3(114, 0, -12), Vector3(98, 0, 18)], 3.1, Color.html("#a8743c"))
		_add_ground("dog", [Vector3(160, 0, 18), Vector3(144, 0, -12), Vector3(114, 0, -12),
			Vector3(98, 0, 18), Vector3(98, 0, 76), Vector3(114, 0, 106),
			Vector3(144, 0, 106), Vector3(160, 0, 76)], 2.8, Color.html("#e2ddd2"))
		# 鸟：中央广场树梢栖点间飞落
		var perches: Array[Vector3] = [Vector3(-64, 4.6, 30), Vector3(-28, 5.2, 44),
			Vector3(-64, 4.3, 70), Vector3(-28, 4.9, 86), Vector3(-46, 5.6, 58),
			Vector3(-70, 4.6, 94), Vector3(-22, 4.4, 24), Vector3(-58, 5.0, 100)]
		for i in 6:
			_add_bird(perches, i)

	func _animal_part(parent: Node3D, pos: Vector3, size: Vector3, color: Color,
			sphere: bool = false) -> MeshInstance3D:
		var mi := MeshInstance3D.new()
		mi.mesh = NPC._shared_sphere() if sphere else NPC._shared_box()
		mi.position = pos
		mi.scale = size
		mi.material_override = NPC._mat(color)
		parent.add_child(mi)
		return mi

	func _add_ground(kind: String, route: Array, speed: float, color: Color) -> void:
		var node := Node3D.new()
		node.name = kind.capitalize()
		add_child(node)
		var is_cat := kind == "cat"
		var body_y := 0.30 if is_cat else 0.46
		var body := Node3D.new()
		node.add_child(body)
		_animal_part(body, Vector3(0, body_y, 0),
			Vector3(0.20, 0.22, 0.46) if is_cat else Vector3(0.30, 0.34, 0.68), color, true)
		var head_z := 0.30 if is_cat else 0.44
		_animal_part(body, Vector3(0, body_y + 0.10, head_z),
			Vector3(0.19, 0.18, 0.19) if is_cat else Vector3(0.26, 0.25, 0.28), color, true)
		_animal_part(body, Vector3(0, body_y + 0.04, head_z + 0.13),
			Vector3(0.10, 0.08, 0.12) if is_cat else Vector3(0.15, 0.12, 0.20),
			color.lightened(0.25), true) # 口鼻
		if is_cat: # 尖耳
			for side in [-1.0, 1.0]:
				var ear := _animal_part(body, Vector3(side * 0.065, body_y + 0.22, head_z - 0.02),
					Vector3(0.055, 0.11, 0.03), color)
				ear.rotation.z = -side * 0.25
		else: # 垂耳
			for side in [-1.0, 1.0]:
				_animal_part(body, Vector3(side * 0.15, body_y + 0.12, head_z - 0.03),
					Vector3(0.05, 0.20, 0.11), color.darkened(0.25), true)
		var legs: Array = []
		var leg_y := body_y - 0.16
		for lx in [-0.07, 0.07] if is_cat else [-0.10, 0.10]:
			for lz in [-0.16, 0.16] if is_cat else [-0.24, 0.24]:
				var leg := Node3D.new()
				leg.position = Vector3(lx, leg_y + 0.10, lz)
				body.add_child(leg)
				_animal_part(leg, Vector3(0, -0.10, 0),
					Vector3(0.045, 0.24, 0.045) if is_cat else Vector3(0.06, 0.36, 0.06), color)
				legs.append(leg)
		var tail := Node3D.new()
		tail.position = Vector3(0, body_y + 0.06, -0.24 if is_cat else -0.36)
		body.add_child(tail)
		_animal_part(tail, Vector3(0, 0.10, -0.08),
			Vector3(0.04, 0.30, 0.04) if is_cat else Vector3(0.05, 0.34, 0.05), color)
		tail.rotation.x = -0.7 if is_cat else -0.9
		var bubble := NPC._make_bubble(Vector3(0, 0.85 if is_cat else 1.05, 0), 0.0026)
		node.add_child(bubble)
		node.position = route[0]
		_animals.append({"kind": kind, "node": node, "body": body, "legs": legs,
			"tail": tail, "route": route, "target": 1, "speed": speed,
			"phase": randf() * 6.28, "rest": 0.0, "bubble": bubble,
			"bubble_left": 0.0, "cool": 0.0})

	func _add_bird(perches: Array, slot: int) -> void:
		var node := Node3D.new()
		node.name = "Bird"
		add_child(node)
		var colors: Array[Color] = [Color.html("#5a4632"), Color.html("#3d4a5c"),
			Color.html("#7a6a52")]
		var color: Color = colors[slot % colors.size()]
		_animal_part(node, Vector3.ZERO, Vector3(0.13, 0.12, 0.24), color, true)
		_animal_part(node, Vector3(0, 0.045, 0.14), Vector3(0.10, 0.10, 0.10), color, true)
		_animal_part(node, Vector3(0, 0.03, 0.22), Vector3(0.035, 0.03, 0.08),
			Color.html("#e0a824")) # 喙
		_animal_part(node, Vector3(0, 0.01, -0.17), Vector3(0.09, 0.02, 0.14),
			color.darkened(0.2)) # 尾羽
		var wings: Array = []
		for side in [-1.0, 1.0]:
			var wing := Node3D.new()
			wing.position = Vector3(side * 0.05, 0.04, 0)
			node.add_child(wing)
			_animal_part(wing, Vector3(side * 0.16, 0, -0.01), Vector3(0.32, 0.015, 0.15),
				color.lightened(0.12))
			wing.rotation.z = side * 0.55 # 栖息收翅
			wings.append(wing)
		var start: Vector3 = perches[slot % perches.size()]
		node.position = start
		_animals.append({"kind": "bird", "node": node, "wings": wings,
			"perches": perches, "at": slot % perches.size(), "to": -1,
			"t": 0.0, "wait": 2.0 + float(slot) * 1.7, "from": start,
			"phase": randf() * 6.28})

	# ---- 更新 ----
	func _update_ground_animal(a: Dictionary, delta: float, cam_pos: Vector3) -> void:
		var node := a["node"] as Node3D
		var bubble := a["bubble"] as Label3D
		a["cool"] = maxf(0.0, float(a["cool"]) - delta)
		if float(a["bubble_left"]) > 0.0:
			a["bubble_left"] = float(a["bubble_left"]) - delta
			bubble.visible = float(a["bubble_left"]) > 0.0 \
				and node.global_position.distance_to(cam_pos) <= 18.0
		# 靠近互动气泡
		if float(a["cool"]) <= 0.0 and node.global_position.distance_to(cam_pos) < 4.0:
			bubble.text = "喵~ 摸摸我" if a["kind"] == "cat" else "汪！一起跑吗"
			a["bubble_left"] = 2.6
			a["cool"] = 14.0
			bubble.visible = true
			if a["kind"] == "cat":
				a["rest"] = 2.6 # 猫停下蹭人
		var moving := false
		if float(a["rest"]) > 0.0:
			a["rest"] = float(a["rest"]) - delta
		else:
			var route: Array = a["route"]
			var target: Vector3 = route[int(a["target"]) % route.size()]
			var to := target - node.position
			to.y = 0.0
			var dist := to.length()
			if dist < 0.15:
				a["target"] = (int(a["target"]) + 1) % route.size()
				if a["kind"] == "cat" and randf() < 0.35:
					a["rest"] = randf_range(2.0, 5.0) # 猫走走停停
			else:
				var dir := to / dist
				node.rotation.y = lerp_angle(node.rotation.y, atan2(dir.x, dir.z),
					minf(1.0, delta * 6.0))
				node.position += dir * minf(dist, float(a["speed"]) * delta)
				node.position.y = 0.0
				moving = true
		a["phase"] = float(a["phase"]) + delta * (9.0 if a["kind"] == "dog" else 7.0) \
			* (1.0 if moving else 0.25)
		var phase := float(a["phase"])
		var legs: Array = a["legs"]
		for i in legs.size():
			(legs[i] as Node3D).rotation.x = sin(phase + (PI if i % 2 == 0 else 0.0)) \
				* (0.55 if moving else 0.0)
		(a["body"] as Node3D).position.y = absf(sin(phase)) * (0.03 if moving else 0.004)
		(a["tail"] as Node3D).rotation.z = sin(phase * 1.6) * (0.5 if a["kind"] == "dog" else 0.25)

	func _update_bird(a: Dictionary, delta: float) -> void:
		var node := a["node"] as Node3D
		var wings: Array = a["wings"]
		a["phase"] = float(a["phase"]) + delta * 16.0
		if int(a["to"]) < 0: # 栖息
			a["wait"] = float(a["wait"]) - delta
			for i in wings.size():
				(wings[i] as Node3D).rotation.z = (-1.0 if i == 0 else 1.0) * 0.55
			node.rotation.y += sin(float(a["phase"]) * 0.14) * delta * 0.6
			if float(a["wait"]) <= 0.0:
				var perches: Array = a["perches"]
				var nxt := randi() % perches.size()
				if nxt == int(a["at"]):
					nxt = (nxt + 1) % perches.size()
				a["to"] = nxt
				a["t"] = 0.0
				a["from"] = node.position
			return
		# 飞行：弧线飞向目标栖点，扇翅
		var perches: Array = a["perches"]
		var dest: Vector3 = perches[int(a["to"])]
		var from: Vector3 = a["from"]
		var dist := from.distance_to(dest)
		a["t"] = float(a["t"]) + delta * 5.5 / maxf(dist, 1.0)
		var t := clampf(float(a["t"]), 0.0, 1.0)
		var pos := from.lerp(dest, t)
		pos.y += sin(t * PI) * 2.2
		var dir := dest - from
		dir.y = 0.0
		if dir.length() > 0.1:
			node.rotation.y = lerp_angle(node.rotation.y, atan2(dir.x, dir.z),
				minf(1.0, delta * 5.0))
		node.position = pos
		var flap := sin(float(a["phase"])) * 0.85
		(wings[0] as Node3D).rotation.z = -flap
		(wings[1] as Node3D).rotation.z = flap
		if t >= 1.0:
			a["at"] = a["to"]
			a["to"] = -1
			a["wait"] = randf_range(3.5, 9.0)
			node.position = dest

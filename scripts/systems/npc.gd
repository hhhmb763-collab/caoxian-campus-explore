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
## 脚陷地修复（v0.2.1，与主角同因）：地面视觉薄板顶面高出碰撞面
## 6~30cm（广场 0.18~0.24/跑道 0.20/道路 0.14），NPC 整节点 y 按
## Campus.ground_visual_offset() 平滑抬升贴视觉面，路线 x/z 不变；
## 猫狗同法。接触暗角随节点一并抬到视觉面之上（原在薄板下被遮）。
## G5 半写实（v0.2.1）：人物材质 PBR 分区——由校服贴图颜色分类运行时生成
## 粗糙度贴图（皮肤 0.58 不油光 / 布料 0.86~0.93 / 深色鞋裤 0.80，头发独立
## 材质 0.52），雨天整体乘 0.78 变湿润；脚下接触暗角圆盘（径向渐变贴图，
## Decal 在 Compatibility 不支持故用双渲染器通用圆盘，官方 using_decals.rst
## blob shadow 替代法），>38m 隐藏、28~38m 渐隐，雨/夜降低强度。
## 智能行为（v0.2.1 NPC 智能组）：组长/单人由目的地状态机驱动——按时段
## 作息权重选食堂/教学楼/宿舍/操场/广场等目的地，经 NPCNav 路网 A* 沿
## 人行道/廊道行走（右行偏移、不穿楼不抄草坪），可进楼经门厅走廊楼梯
## 上下层停留再出楼；老师按主楼→教学楼→艺体楼→广场巡查路线；团体途中
## 停下成圈聊天再出发，情侣并肩。分离转向避让玩家与其他 NPC（空间哈希
## 邻居查询，同组队形豁免），雨天无伞加快+遮蔽边绕行+门廊躲雨、雪天
## 慢行。寻路每帧限额、远处降频沿用分帧，不掉帧。猫晒太阳/躲雨、狗
## 巡游嗅闻、鸟飞落啄食/檐下避雨见 AnimalManager。
## 书包（v0.2.0 修复）：真实比例程序化建模（包体/前袋/侧袋/肩带/拉链/
## 提手/水壶，合并单网格顶点色，配色随校服），BoneAttachment3D 绑
## spine_02（胸部）随走跑动画运动，弹簧延迟次级晃动（≤~4°）；旧版单盒
## 挂模型根固定不动已废弃。Q 版回滚同样绑 torso 骨且保持真实尺寸。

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
static var _contact_mesh: QuadMesh
static var _contact_tex: Texture2D
static var _contact_base_alpha: float = 0.30 # 由天气/夜晚刷新（AnimalManager）
static var _wet_factor: float = 1.0
static var _manager: Node3D # AnimalManager（兼天气监听）
static var _frame: int = 0
static var _pack_mat: StandardMaterial3D # 书包顶点色材质（全体共享）
static var _hour: float = 10.0 # 游戏时段 0~24（AnimalManager 轮询 main._hour）
static var _player_pos: Vector3 = Vector3.INF # 玩家位置（避让用，INF=未知）
static var _spatial: Dictionary = {} # 空间哈希 Vector2i -> Array[NPC]（4Hz 重建）
static var _paths_this_frame: int = 0 # 寻路分帧限额计数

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
var _ground_offset: float = -1.0 # 地面视觉薄板抬升（-1=未吸附，首帧直接对齐）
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
var _contact: MeshInstance3D # 脚下接触暗角圆盘
var _contact_mat: StandardMaterial3D
# 书包次级晃动（弹簧延迟）：_pack_sway 为肩高枢轴，角度/角速度为弹簧状态
var _pack_base: Node3D
var _pack_sway: Node3D
var _pack_angle := Vector2.ZERO # x=前后倾 z=左右倾（弧度）
var _pack_ang_vel := Vector2.ZERO
var _pack_y: float = 0.0
var _pack_y_vel: float = 0.0
var _pack_prev_pos := Vector3.ZERO
var _pack_prev_vel := Vector3.ZERO
var _pack_prev_valid: bool = false
# 目的地状态机（组长/单人决策，成员跟随队形）
var _path: Array[Vector3] = [] # 当前路径路点（室外 y=0，室内为真实层高）
var _path_i: int = 0
var _indoor_from: int = -1 # 路径中室内段起始下标（门前点），-1=纯室外
var _exit_path: Array[Vector3] = [] # 室内停留后出楼路径（室内路径逆序）
var _dwell_left: float = 0.0 # 目的地停留倒计时
var _dwell_indoor: bool = false
var _next_decision: float = 6.0 # 首次/再次选目的地倒计时（期间走旧巡逻线）
var _dest_kind: String = ""
var _dest_name: String = ""
var _indoor: bool = false # 当前是否在建筑内（伞/地面偏移/分离强度据此）
var _lane_offset: float = 0.8 # 右行横向偏移（米，人行道内错开对向人流）
var _move_speed: float = 0.0 # 实际移动速度（动画同步）
var _arrivals: int = 0 # 到达目的地次数（诊断）
var _patrol_step: int = 0 # 老师巡查路线步进
var _rng := RandomNumberGenerator.new()
var _pending_dwell: float = 12.0 # 到达后停留时长（选目的地时定）
var _exiting: bool = false # 正在走出楼路径
var _pending_force: String = "" # 室内时强制目的地：出楼后再执行
var _yield_factor: float = 1.0 # 正前方有人时减速让行（分离计算时刷新）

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

## G5 配件材质分区：默认布料/毛发哑光电介质；金属件（伞杆等）
## 传 metallic>0，湿润伞面传更高 specular。缓存键含全参数防串材质。
static func _mat(color: Color, roughness: float = 0.88,
		metallic: float = 0.0, specular: float = 0.38) -> StandardMaterial3D:
	var key := "%s_%.2f_%.2f_%.2f" % [color.to_html(), roughness, metallic, specular]
	if _mat_cache.has(key):
		return _mat_cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.metallic = metallic
	m.metallic_specular = specular # 布料/配件电介质高光克制
	m.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
	m.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
	_mat_cache[key] = m
	return m

## G6 PBR 校服材质：单贴图含皮肤+校服，按颜色分类生成粗糙度贴图分区
## （皮肤低粗糙有光泽、布料高粗糙、深色鞋裤居中），双渲染器通用参数。
static func _uniform_material(sex: int, uniform: int) -> StandardMaterial3D:
	var path: String = UNIFORM_TEXTURES[sex][clampi(uniform, 0, 2)]
	if _tex_mat_cache.has(path):
		return _tex_mat_cache[path]
	var m := StandardMaterial3D.new()
	m.albedo_texture = load(path)
	m.metallic = 0.0
	m.metallic_specular = 0.42 # 皮肤/布料电介质高光，避免塑料感
	m.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
	m.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var rough := _roughness_texture(m.albedo_texture, 128)
	if rough != null:
		m.roughness = _wet_factor # 贴图值为绝对粗糙度，roughness 作乘数（雨天调湿）
		m.roughness_texture = rough
		m.set_meta("base_roughness", 1.0)
	else: # 贴图不可读（压缩格式异常）回退旧参数，不退步不报错
		m.roughness = 0.85 * _wet_factor
		m.set_meta("base_roughness", 0.85)
	_tex_mat_cache[path] = m
	return m

## 由 albedo 颜色近似分区生成粗糙度贴图（128² 低频足够，全体共享缓存）。
## 皮肤色簇约 (0.63,0.38,0.25)：g/r 0.5~0.88 且 r>g>b；红校服 g/r≈0.17 不误判。
static func _roughness_texture(albedo: Texture2D, size: int) -> Texture2D:
	if albedo == null:
		return null
	var img := albedo.get_image()
	if img == null or img.is_empty():
		return null
	img = img.duplicate() as Image
	if img.is_compressed() and img.decompress() != OK:
		return null
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	img.resize(size, size, Image.INTERPOLATE_BILINEAR)
	var out := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var c := img.get_pixel(x, y)
			var lum := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
			var sat := maxf(c.r, maxf(c.g, c.b)) - minf(c.r, minf(c.g, c.b))
			var rough := 0.90 # 布料默认哑光（与 player.gd 同分区）
			if lum > 0.80:
				rough = 0.82 # 白校服/白鞋
			elif sat > 0.28:
				rough = 0.86 # 红/蓝校服
			elif lum < 0.18:
				rough = 0.80 # 深色鞋裤
			elif lum < 0.32 and sat < 0.10:
				rough = 0.93 # 灰黑长裤最哑光
			if c.r > 0.35 and c.r > c.g and c.g > c.b:
				var gr := c.g / c.r
				var br := c.b / c.r
				var skin := smoothstep(0.44, 0.58, gr) * (1.0 - smoothstep(0.86, 0.96, gr)) \
						* smoothstep(0.20, 0.34, br) * (1.0 - smoothstep(0.72, 0.86, br))
				rough = lerpf(rough, 0.58, skin) # 皮肤自然不油光
			out.set_pixel(x, y, Color(rough, rough, rough, 1.0))
	out.generate_mipmaps()
	return ImageTexture.create_from_image(out)

## 雨天衣物变湿：粗糙度乘数整体降低（皮肤/布料同步），晴天恢复。
static func _apply_wet(weather_name: String) -> void:
	var factor := 1.0
	if weather_name == "rain" or weather_name == "storm":
		factor = 0.78
	elif weather_name == "snow":
		factor = 0.92
	_wet_factor = factor
	for path in _tex_mat_cache:
		var m := _tex_mat_cache[path] as StandardMaterial3D
		m.roughness = float(m.get_meta("base_roughness", 1.0)) * factor

## 接触暗角强度：晴天最实，雨天地面已暗、夜晚光照弱，均降低避免黑斑。
static func _refresh_contact_alpha(weather_name: String, night: float) -> void:
	var base := 0.30
	match weather_name:
		"cloudy": base = 0.30
		"rain": base = 0.22
		"storm": base = 0.20
		"snow": base = 0.26
	_contact_base_alpha = lerpf(base, 0.13, clampf(night, 0.0, 1.0))

## 脚下接触暗角圆盘：共享径向渐变贴图+QuadMesh（FACE_Y 贴地），每人一份
## 材质以便按距离渐隐；无光照黑 alpha 叠加，不投射/不接收阴影。
func _make_contact_disc() -> MeshInstance3D:
	if _contact_mesh == null:
		_contact_mesh = QuadMesh.new()
		_contact_mesh.orientation = QuadMesh.FACE_Y
		_contact_mesh.size = Vector2(0.80, 1.00) # 椭圆，前后略长于左右
		var img := Image.create(128, 128, false, Image.FORMAT_RGBA8)
		for y in 128:
			for x in 128:
				var d := Vector2(float(x) - 63.5, float(y) - 63.5).length() / 63.5
				var a := pow(clampf(1.0 - d, 0.0, 1.0), 1.7)
				img.set_pixel(x, y, Color(0.030, 0.028, 0.025, a)) # 暖中性灰，防偏蓝
		img.generate_mipmaps()
		_contact_tex = ImageTexture.create_from_image(img)
	_contact_mat = StandardMaterial3D.new()
	_contact_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_contact_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_contact_mat.albedo_texture = _contact_tex
	_contact_mat.albedo_color = Color(1, 1, 1, _contact_base_alpha)
	_contact_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_contact_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_contact_mat.render_priority = 1
	var mi := MeshInstance3D.new()
	mi.name = "ContactShadow"
	mi.mesh = _contact_mesh
	mi.material_override = _contact_mat
	mi.position.y = 0.035 # 略高于地面防 z-fighting
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	return mi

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
	_rng.seed = 12345 + _idx * 7919
	_lane_offset = 0.55 + float((_idx * 37) % 50) / 100.0 # 0.55~1.04m
	_next_decision = 3.0 + float((_idx * 53) % 17) # 错开首次决策，防同帧扎堆寻路
	_patrol_step = _idx % 6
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
	_pack_base = null
	_pack_sway = null
	_pack_prev_valid = false
	_contact = null
	_contact_mat = null
	_realistic = character_model() != "q"
	var variant: int = absi(_idx * 5 + 2) % 12
	if _realistic and _build_realistic(variant):
		pass
	elif not _realistic and _build_q(variant):
		pass
	else:
		_realistic = false
		_build_procedural(variant)
	_contact = _make_contact_disc() # G6 脚下接触暗角（真实/Q版/回退全有）
	add_child(_contact)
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
		shadow: bool = false, roughness: float = 0.88, vis_end: float = 130.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.scale = size
	mi.material_override = _mat(color, roughness)
	# v0.3.1 性能：细节件（头发/书本等）70m 外剔除，本体件 130m（原无剔除，
	# 室内时全校 NPC 附件仍逐个 draw call）
	mi.visibility_range_end = vis_end
	mi.visibility_range_end_margin = 10.0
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
	# 脚底校准（v0.2.0，与主角同因）：实测蒙皮鞋底 Idle/Walk/Jog 低于原点
	# 男约 0.056×缩放、女约 0.046×缩放（动画根下沉），抬升模型贴地；
	# NPC 无 Sprint，Jog 下沉与 Walk 相当，无需附加抬升。
	inst.position.y = (0.056 if _sex == 0 else 0.046) * inst.scale.x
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
	_build_accessories(variant, skeleton, inst.scale.x)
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
	_part(attach, sph, Vector3(0, 0.13, -0.002), Vector3(0.21, 0.19, 0.24), hair, false, 0.52, 70.0)
	if _sex == 1:
		if _role == ROLE_TEACHER:
			_part(attach, sph, Vector3(0, 0.17, -0.10), Vector3(0.11, 0.11, 0.11), hair, false, 0.52, 70.0) # 发髻
		else:
			_part(attach, _shared_box(), Vector3(0, -0.10, -0.105),
				Vector3(0.175, 0.40, 0.055), hair, false, 0.52) # 长发后片

## 书包（约 60% 学生）/ 老师书本：绑脊柱骨骼随动画运动（v0.2.0）。
## 旧版挂模型根（self）固定不动、单盒 Q 版感，已改为真实比例建模 +
## BoneAttachment3D(spine_02) + 弹簧次级晃动，见 _spine_base/_update_pack_sway。
func _build_accessories(variant: int, skeleton: Skeleton3D, model_scale: float) -> void:
	if _role == ROLE_TEACHER:
		var book_colors: Array[Color] = [Color.html("#7a2020"), Color.html("#274b73"),
			Color.html("#2e4f43")]
		var base := _spine_base(skeleton, model_scale, Vector3(0.30, 1.16, 0.05))
		var book := _part(base, _shared_box(), Vector3(0, -0.16, 0),
			Vector3(0.05, 0.32, 0.24), book_colors[variant % book_colors.size()], false, 0.60, 70.0)
		book.rotation.z = 0.12
		_part(base, _shared_box(), Vector3(0, -0.16, 0),
			Vector3(0.056, 0.29, 0.21), Color.html("#f2efe6"), false, 0.88, 70.0).rotation.z = 0.12
	elif variant % 5 < 3:
		_build_backpack(skeleton, model_scale, variant, Vector3(0, 1.36, -0.13), 0.245)

## 在脊柱/胸部骨上建书包基座：BoneAttachment3D 动态拷贝骨骼变换
## （官方 class_boneattachment3d：override_pose=false 时节点恒等于骨骼
## 变换，子节点保留本地偏移）。基座变换按骨骼 rest 逆变换补偿，使静止
## 时书包轴向与模型一致、枢轴落在 top_root（模型根空间，肩高背部），
## 并除以模型缩放保持真实米制尺寸（Q 版大缩放下也不放大书包）。
## 无骨骼（程序化回退）时挂 _body/自身，仍随躯干起伏。
## G5 实测：UAL1 动画 spine_03 相对 rest 前倾约 27°（spine_02/neck
## 近直立，胸部网格多骨权重摊平），书包绑 spine_03 会整包前栽、
## 肩带悬空成框；改绑 spine_02 后贴背（主角/驾驶员同改）。
func _spine_base(skeleton: Skeleton3D, model_scale: float, top_root: Vector3) -> Node3D:
	var base := Node3D.new()
	base.name = "BackpackBase"
	if skeleton != null:
		var bone := -1
		for bone_name in ["spine_02", "spine_03", "Chest", "chest", "Spine",
				"spine_01", "torso"]:
			bone = skeleton.find_bone(bone_name)
			if bone >= 0:
				break
		if bone >= 0:
			var attach := BoneAttachment3D.new()
			attach.name = "BackpackAttach"
			attach.bone_name = skeleton.get_bone_name(bone)
			attach.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
			skeleton.add_child(attach)
			var rest := skeleton.get_bone_global_rest(bone)
			var offset: Vector3 = rest.affine_inverse() * (top_root / model_scale)
			base.transform = Transform3D(
				rest.basis.inverse().orthonormalized().scaled(
					Vector3.ONE / model_scale), offset)
			attach.add_child(base)
			return base
	base.position = top_root
	if _body != null and is_instance_valid(_body):
		_body.add_child(base)
	else:
		add_child(base)
	return base

## 真实比例书包：约 0.29×0.42×0.13m（中学生双肩包），合并单网格。
## 配色随校服：红白套深红/藏青+白红点缀，蓝黑套藏青/黑+蓝点缀。
func _build_backpack(skeleton: Skeleton3D, model_scale: float, variant: int,
		top_root: Vector3, strap_depth: float) -> void:
	var palettes: Array = []
	if _uniform == 0: # 红白校服
		palettes = [["#8c2434", "#f0ece4", "#274b73"], ["#274b73", "#c62f2f", "#f0ece4"],
			["#4a4a52", "#c62f2f", "#f0ece4"], ["#7a4a1e", "#f0ece4", "#8c2434"],
			["#2e4f43", "#e8e2d4", "#c62f2f"]]
	else: # 蓝黑校服
		palettes = [["#21395e", "#15181d", "#7fb2d9"], ["#15181d", "#2b5ea7", "#7fb2d9"],
			["#2e4f43", "#15181d", "#7fb2d9"], ["#4a4a52", "#2b5ea7", "#dfe9f5"],
			["#5e2430", "#15181d", "#7fb2d9"]]
	var pal: Array = palettes[variant % palettes.size()]
	var colors: Array = [Color.html(str(pal[0])), Color.html(str(pal[1])), Color.html("#23262b"),
		Color.html(str(pal[2])), Color.html("#3a7ca5"), Color.html("#c8ccd2")]
	_pack_base = _spine_base(skeleton, model_scale, top_root)
	_pack_sway = Node3D.new()
	_pack_sway.name = "BackpackSway"
	_pack_base.add_child(_pack_sway)
	# 精细版 GLB 书包挂同一绑骨基座+弹簧晃动层，配色同 palette
	var glb_pack := blender_backpack(colors, strap_depth)
	if not glb_pack.is_empty():
		_pack_sway.add_child(glb_pack[0])
		_pack_prev_valid = false
		return
	var mi := MeshInstance3D.new()
	mi.name = "Backpack"
	mi.mesh = _backpack_mesh(_backpack_parts(strap_depth, variant % 2 == 0), colors)
	if _pack_mat == null:
		_pack_mat = StandardMaterial3D.new()
		_pack_mat.vertex_color_use_as_albedo = true
		_pack_mat.roughness = 0.88 # 书包尼龙布面
		_pack_mat.metallic_specular = 0.35
	mi.material_override = _pack_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mi.visibility_range_end = 60.0 # 细节远处不可见，省绘制（人物本体 140m）
	mi.visibility_range_end_margin = 10.0
	_pack_sway.add_child(mi)
	_pack_prev_valid = false

## 精细版 backpack GLB（原点包顶背部枢轴/背板贴合面 z≈0/肩带过肩
## 至 z=0.245，与真实人物程序化书包同口径）：colors 同部件表配色
## [主色,点缀,深色,对比,水壶,反光]，按材质 main/trim/accent/dark
## 逐实例复制换色。仅真实人物肩带深度（<=0.4）适用，Q 版厚躯干
## 肩带会穿模故回退程序化。返回 [实例, {材质后缀: 复制材质}]，
## 不可用返回空数组。主角/驾驶员复用（换装时改材质色）。
static func blender_backpack(colors: Array, strap_depth: float) -> Array:
	if strap_depth > 0.4 or not BlenderProps.usable("backpack"):
		return []
	var inst := BlenderProps.instantiate("backpack", true, 60.0)
	if inst == null:
		return []
	var mats := BlenderProps.recolor(inst, {
		"main": colors[0], "trim": colors[1],
		"dark": colors[2], "accent": colors[3]})
	return [inst, mats]


## 书包部件表：[中心, 尺寸, 颜色类(0主色1点缀2深色3对比4水壶5反光), 欧拉角]
## 枢轴在包顶背部（肩高），包体向下、肩带向 +Z 过肩到胸前；
## strap_depth 为背到胸前距离（真实人物 0.245，Q 版躯干厚需更大）。
static func _backpack_parts(strap_depth: float, with_bottle: bool) -> Array:
	var parts: Array = [
		[Vector3(0, -0.235, -0.065), Vector3(0.29, 0.33, 0.125), 0, Vector3.ZERO], # 主包体
		[Vector3(0, -0.055, -0.060), Vector3(0.255, 0.11, 0.11), 0, Vector3(-0.06, 0, 0)], # 上部收分
		[Vector3(0, -0.005, -0.060), Vector3(0.24, 0.05, 0.10), 0, Vector3.ZERO], # 包顶
		[Vector3(0, -0.22, 0.004), Vector3(0.235, 0.32, 0.018), 2, Vector3.ZERO], # 背板垫
		[Vector3(0, -0.275, -0.145), Vector3(0.19, 0.20, 0.04), 0, Vector3.ZERO], # 前袋
		[Vector3(0, -0.185, -0.150), Vector3(0.19, 0.035, 0.045), 1, Vector3.ZERO], # 前袋盖
		[Vector3(0, -0.205, -0.168), Vector3(0.16, 0.012, 0.008), 2, Vector3.ZERO], # 前袋拉链
		[Vector3(0, -0.29, -0.167), Vector3(0.075, 0.05, 0.006), 3, Vector3.ZERO], # 标牌
		[Vector3(0, -0.355, -0.167), Vector3(0.17, 0.016, 0.006), 5, Vector3.ZERO], # 反光条
		[Vector3(-0.118, -0.20, -0.130), Vector3(0.012, 0.28, 0.008), 2, Vector3.ZERO], # 主拉链左
		[Vector3(0.118, -0.20, -0.130), Vector3(0.012, 0.28, 0.008), 2, Vector3.ZERO], # 主拉链右
		[Vector3(0, -0.065, -0.128), Vector3(0.248, 0.012, 0.008), 2, Vector3.ZERO], # 主拉链顶
		[Vector3(-0.118, -0.09, -0.140), Vector3(0.016, 0.045, 0.006), 3, Vector3(0, 0, 0.2)], # 拉链头
		[Vector3(0.118, -0.09, -0.140), Vector3(0.016, 0.045, 0.006), 3, Vector3(0, 0, -0.2)],
		[Vector3(-0.158, -0.315, -0.060), Vector3(0.035, 0.13, 0.09), 0, Vector3.ZERO], # 侧袋
		[Vector3(0.158, -0.315, -0.060), Vector3(0.035, 0.13, 0.09), 0, Vector3.ZERO],
		[Vector3(-0.158, -0.255, -0.060), Vector3(0.037, 0.02, 0.092), 1, Vector3.ZERO], # 侧袋松紧口
		[Vector3(0.158, -0.255, -0.060), Vector3(0.037, 0.02, 0.092), 1, Vector3.ZERO],
		[Vector3(0, -0.405, -0.065), Vector3(0.285, 0.045, 0.125), 2, Vector3.ZERO], # 包底加固
		[Vector3(0, -0.378, -0.130), Vector3(0.26, 0.014, 0.008), 1, Vector3.ZERO], # 底部饰条
		[Vector3(0, 0.045, -0.060), Vector3(0.11, 0.018, 0.03), 2, Vector3.ZERO], # 提手横杆
		[Vector3(-0.045, 0.02, -0.060), Vector3(0.018, 0.04, 0.03), 2, Vector3.ZERO], # 提手柱
		[Vector3(0.045, 0.02, -0.060), Vector3(0.018, 0.04, 0.03), 2, Vector3.ZERO],
	]
	if with_bottle:
		parts.append([Vector3(0.165, -0.27, -0.060), Vector3(0.055, 0.17, 0.055), 4, Vector3.ZERO])
		parts.append([Vector3(0.165, -0.175, -0.060), Vector3(0.03, 0.03, 0.03), 2, Vector3.ZERO])
	for side in [-1.0, 1.0]: # 双肩带：背段→过肩段→胸前段+饰条+调节扣
		var x: float = side * 0.105
		parts.append([Vector3(x, -0.07, 0.018), Vector3(0.055, 0.17, 0.016), 2, Vector3(0.05, 0, 0)])
		# 过肩段贴肩下斜到胸前段顶（旧 y=+0.032 水平悬空成框，G5 截图实测）
		parts.append([Vector3(x, 0.0, (0.02 + strap_depth) * 0.5),
			Vector3(0.055, 0.016, strap_depth + 0.02), 2, Vector3(0.12, 0, 0)])
		parts.append([Vector3(x, -0.145, strap_depth), Vector3(0.055, 0.25, 0.016), 2, Vector3(0.06, 0, 0)])
		parts.append([Vector3(x, -0.145, strap_depth + 0.010), Vector3(0.014, 0.25, 0.006), 1, Vector3(0.06, 0, 0)])
		parts.append([Vector3(x, -0.20, strap_depth + 0.012), Vector3(0.06, 0.045, 0.014), 2, Vector3.ZERO])
	return parts

## 部件表合并为单 ArrayMesh（顶点色），colors 按颜色类取色，null 类跳过
## （主角用此拆主色/点缀两网格以便换装改色）。
static func _backpack_mesh(parts: Array, colors: Array) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for part in parts:
		var kind: int = part[2]
		if kind >= colors.size() or colors[kind] == null:
			continue
		_pack_box(st, part[0], part[1], colors[kind], part[3])
	return st.commit()

static func _pack_box(st: SurfaceTool, center: Vector3, size: Vector3,
		color: Color, rot: Vector3) -> void:
	var basis := Basis.from_euler(rot)
	var h := size * 0.5
	var corners: Array[Vector3] = []
	for sgn in [Vector3(-1, -1, -1), Vector3(1, -1, -1), Vector3(1, 1, -1),
			Vector3(-1, 1, -1), Vector3(-1, -1, 1), Vector3(1, -1, 1),
			Vector3(1, 1, 1), Vector3(-1, 1, 1)]:
		corners.append(center + basis * (sgn * h))
	var faces: Array = [[0, 3, 2, 1, Vector3(0, 0, -1)], [4, 5, 6, 7, Vector3(0, 0, 1)],
		[0, 4, 7, 3, Vector3(-1, 0, 0)], [1, 2, 6, 5, Vector3(1, 0, 0)],
		[0, 1, 5, 4, Vector3(0, -1, 0)], [3, 7, 6, 2, Vector3(0, 1, 0)]]
	for face in faces:
		var normal: Vector3 = basis * face[4]
		for idx in [face[0], face[1], face[2], face[0], face[2], face[3]]:
			st.set_normal(normal)
			st.set_color(color)
			st.add_vertex(corners[idx])

## 书包次级晃动：以枢轴世界加速度驱动弹簧-阻尼（延迟跟随、不夸张，
## 倾角钳制约 ±4°、上下沉浮 ±1.2cm）。骨骼动画本身已带躯干摆动，
## 这里只补惯性滞后；传送/显隐跳变时重置防甩动。远处分帧 dt 较大，
## 弹簧分子步积分、加速度钳制，移速与观感不变。
func _update_pack_sway(dt: float) -> void:
	if _pack_sway == null or dt <= 0.0:
		return
	var pos := _pack_base.global_position
	if not _pack_prev_valid or pos.distance_to(_pack_prev_pos) > 0.8:
		_pack_prev_pos = pos
		_pack_prev_vel = Vector3.ZERO
		_pack_prev_valid = true
		return
	var vel := (pos - _pack_prev_pos) / dt
	var accel := ((vel - _pack_prev_vel) / dt).limit_length(14.0)
	_pack_prev_pos = pos
	_pack_prev_vel = vel
	# 世界加速度转人物本地：前进加速包底后甩（+x 倾）、侧向加速反向侧倾
	var local: Vector3 = _pack_base.global_transform.basis.orthonormalized().inverse() * accel
	var target := Vector2(clampf(local.z * 0.011, -0.06, 0.06),
		clampf(-local.x * 0.011, -0.06, 0.06))
	var target_y := clampf(-local.y * 0.0025, -0.012, 0.012)
	var steps := maxi(1, int(ceil(dt / 0.033)))
	var h := dt / float(steps)
	for i in steps:
		_pack_ang_vel += ((target - _pack_angle) * 62.0 - _pack_ang_vel * 10.5) * h
		_pack_angle = (_pack_angle + _pack_ang_vel * h).clamp(
			Vector2(-0.07, -0.07), Vector2(0.07, 0.07))
		_pack_y_vel += ((target_y - _pack_y) * 72.0 - _pack_y_vel * 11.0) * h
		_pack_y = clampf(_pack_y + _pack_y_vel * h, -0.014, 0.014)
	_pack_sway.rotation = Vector3(_pack_angle.x, 0.0, _pack_angle.y)
	_pack_sway.position.y = _pack_y

## Q 版回滚：旧 Kenney 模型 + 骨骼分区换色（原 v0.1.1 逻辑）。
func _build_q(variant: int) -> bool:
	var scene := _load_scene(Q_PATHS[_sex])
	if scene == null:
		return false
	var inst: Node3D = scene.instantiate()
	inst.name = "Model"
	inst.scale = Vector3.ONE * Q_SCALE
	inst.position.y = 0.025 # Q 版鞋底补偿（与主角 MODEL_FOOT_Y_Q 一致）
	add_child(inst)
	var skeleton: Skeleton3D = null
	var stack: Array = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Skeleton3D:
			skeleton = n as Skeleton3D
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
	# Q 版回滚也背真实尺寸书包（绑 torso 骨，肩带加长绕过厚躯干），不再放大
	if _role != ROLE_TEACHER and variant % 5 < 3:
		_build_backpack(skeleton, Q_SCALE, variant, Vector3(0, 1.36, -0.32), 0.62)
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
	_part(_body, sph, Vector3(0, 1.52, 0), Vector3(0.28, 0.30, 0.29), skin, true, 0.55)
	_part(_body, sph, Vector3(0, 1.60, -0.025), Vector3(0.305, 0.20, 0.315), hair, false, 0.52)
	if _sex == 1:
		_part(_body, box, Vector3(0, 1.38, -0.145), Vector3(0.24, 0.42, 0.06), hair)
	_arm_l = _limb(Vector3(-0.285, 1.30, 0), Vector3(0.13, 0.52, 0.15), sleeve, skin, true)
	_arm_r = _limb(Vector3(0.285, 1.30, 0), Vector3(0.13, 0.52, 0.15), sleeve, skin, true)
	_leg_l = _limb(Vector3(-0.115, 0.82, 0), Vector3(0.16, 0.70, 0.19), pants, shoes, false)
	_leg_r = _limb(Vector3(0.115, 0.82, 0), Vector3(0.16, 0.70, 0.19), pants, shoes, false)
	if _role != ROLE_TEACHER and variant % 5 < 3:
		_build_backpack(null, 1.0, variant, Vector3(0, 1.36, -0.14), 0.275)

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
	_pack_prev_valid = false # 重新显示时书包弹簧不按隐藏期位移甩动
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
	# G6 接触暗角不走分帧：28m 内全强度，28~38m 渐隐，>38m 隐藏控性能
	if _contact != null:
		var fade := 1.0 - smoothstep(28.0, 38.0, _dist_cam)
		_contact.visible = fade > 0.01
		if _contact.visible:
			_contact_mat.albedo_color.a = _contact_base_alpha * fade
	# v0.3.1：分帧加密（35m 起隔帧，移速与动画推进量由累积 dt 保证不变；
	# 35m 外人物约 30px 高，30Hz 步态更新不可分辨）
	var stride := 1
	if _dist_cam > 90.0:
		stride = 8
	elif _dist_cam > 60.0:
		stride = 4
	elif _dist_cam > 35.0:
		stride = 2
	if stride > 1 and (_frame + _idx) % stride != 0:
		return
	var dt := _accum
	_accum = 0.0
	_update(dt)

func _update(dt: float) -> void:
	# 远处动画手动推进，与分帧同频
	var manual := _dist_cam > 35.0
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
		_update_pack_sway(dt)
		_apply_ground_offset(dt)
		return
	if _is_leader():
		_update_group_chat(dt)
	_refresh_indoor()
	var leader := _leader()
	var moving := false
	var eff_speed := _eff_speed()
	_move_speed = 0.0
	if leader != null and leader.visible: # 组长与玩家对话时成员也靠拢等待，不散开
		moving = _follow_leader(leader, dt)
		eff_speed = maxf(leader._move_speed, leader._eff_speed() * 0.8)
		if leader._group_stop_left > 0.0 or leader._dwell_left > 0.0:
			# 团体停留聊天：成员靠拢后转身面朝组长成圈，不再原地朝前
			if position.distance_to(leader.position) < 1.6:
				moving = false
				var d := leader.position - position
				d.y = 0.0
				if d.length() > 0.05:
					rotation.y = lerp_angle(rotation.y, atan2(d.x, d.z), minf(1.0, dt * 6.0))
	else:
		# 组长/单人（或组长被画质档隐藏的成员）走目的地状态机
		moving = _update_brain(dt, eff_speed)
		eff_speed = maxf(_move_speed, 0.01)
	_refresh_indoor() # 移动后刷新，进门当帧收伞/切地面偏移
	_pose(dt, moving, eff_speed)
	_update_pack_sway(dt)
	_update_umbrella_sway(dt, moving)
	_apply_ground_offset(dt)

## 整节点 y 贴视觉地面（路线逻辑仍按 y=0 推进，本函数最后覆写 y；
## 跨薄板边缘平滑过渡，首帧吸附避免出生下陷动画）。
func _apply_ground_offset(dt: float) -> void:
	if _indoor:
		_ground_offset = position.y # 室内 y 为楼层真实高度，不贴室外薄板
		return
	var target := Campus.ground_visual_offset(position.x, position.z)
	if _ground_offset < 0.0 or absf(target - _ground_offset) < 0.0005:
		_ground_offset = target
	else:
		_ground_offset = lerpf(_ground_offset, target, 1.0 - exp(-14.0 * dt))
	position.y = _ground_offset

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

## 有效移速：雨/雷没伞小跑躲雨（+50%/+65%），有伞也加快赶路；
## 雪天慢行防滑（-18%）；室内/楼梯放慢；去操场学生小跑热身。
func _eff_speed() -> float:
	var v := _speed
	match _weather_name:
		"rain":
			v *= 1.5 if (not _has_umbrella and not _covered_by_partner) else 1.12
		"storm":
			v *= 1.65 if (not _has_umbrella and not _covered_by_partner) else 1.20
		"snow":
			v *= 0.82
	if _indoor:
		v *= 0.88
	elif _dest_kind == "track" and _role == ROLE_STUDENT and _kind != KIND_COUPLE:
		v *= 1.55 # 去操场跑步热身（Jog 动画）
	return v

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
	var sep := _separation_velocity(false)
	var vel := dir * eff_speed * _yield_factor + sep
	rotation.y = lerp_angle(rotation.y, atan2(vel.x, vel.z), minf(1.0, dt * 7.0))
	var step_vec := vel * dt
	if step_vec.length() >= dist and sep.length() < 0.05:
		position = Vector3(target.x, 0.0, target.z)
		_target_idx = (_target_idx + 1) % _route.size()
		_anim_phase += dist * 3.4
		_move_speed = eff_speed
	else:
		_apply_move(step_vec, false)
		position.y = 0.0
		_anim_phase += step_vec.length() * 3.4
		_move_speed = step_vec.length() / maxf(dt, 0.001)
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
	var vel := to / dist * minf(max_speed, dist / maxf(dt, 0.001))
	vel += _separation_velocity(true) # 避让玩家/其他团体，不穿人
	var step_vec := vel * dt
	if step_vec.length() > dist + 0.25:
		step_vec = step_vec.normalized() * (dist + 0.25)
	_apply_move(step_vec, leader._indoor or _indoor)
	# 室内/楼梯跟随组长高度（队形纵深小，高度差可忽略），室外贴地面
	if leader._indoor or _indoor:
		position.y = lerpf(position.y, leader.position.y, minf(1.0, dt * 10.0))
	else:
		position.y = 0.0
	_move_speed = step_vec.length() / maxf(dt, 0.001)
	_anim_phase += step_vec.length() * 3.4
	return dist > 0.08


# ---------------------------------------------------------------- 目的地状态机

## 室内判定（建筑占地内缩 0.2m）：驱动收伞、地面偏移、分离强度。
func _refresh_indoor() -> void:
	NPCNav.ensure_built()
	var inside := NPCNav.point_in_building(Vector2(position.x, position.z), -0.2)
	if inside != _indoor:
		_indoor = inside
		_refresh_umbrella()

## 组长/单人决策更新：停留聊天 -> 出楼 -> 沿路径前往 -> 到达停留 -> 再选。
## 首次决策前（及寻路失败重试间隙）沿用旧巡逻线，不站桩。
func _update_brain(dt: float, eff_speed: float) -> bool:
	if _group_stop_left > 0.0:
		_group_stop_left -= dt
		var partner := _group_member(1)
		if partner != null:
			var d := partner.position - position
			d.y = 0.0
			if d.length() > 0.05:
				rotation.y = lerp_angle(rotation.y, atan2(d.x, d.z), minf(1.0, dt * 6.0))
		return false
	if _dwell_left > 0.0:
		_dwell_left -= dt
		var sep := _separation_velocity(false)
		if sep.length() > 0.30:
			# 停留时有人贴近则小步让开，不堵路/门洞
			_apply_move(sep.normalized() * minf(0.55, sep.length()) * dt, _indoor)
		if _kind == KIND_COUPLE:
			var partner := _group_member(1)
			if partner != null:
				var d := partner.position - position
				d.y = 0.0
				if d.length() > 0.05:
					rotation.y = lerp_angle(rotation.y, atan2(d.x, d.z), minf(1.0, dt * 5.0))
		if _dwell_left <= 0.0:
			if not _exit_path.is_empty():
				_path = _exit_path
				_exit_path = []
				_path_i = 0
				_indoor_from = 0
				_exiting = true
				_dwell_indoor = false
			else:
				_next_decision = minf(_next_decision, 0.1)
		return false
	if not _path.is_empty():
		var moving := _follow_path(dt, eff_speed)
		if _path_i >= _path.size():
			_path.clear()
			_indoor_from = -1
			_arrivals += 1
			if _exiting:
				_exiting = false
				_dest_kind = ""
				if not _pending_force.is_empty():
					var fk := _pending_force
					_pending_force = ""
					_pick_destination(fk)
				else:
					_next_decision = 0.05
			else:
				_dwell_left = _pending_dwell
		return moving
	_next_decision -= dt
	if _next_decision <= 0.0:
		if _paths_this_frame >= 2:
			_next_decision = 0.12 + float(_idx % 5) * 0.03 # 寻路分帧限额
		else:
			_pick_destination()
	if _path.is_empty():
		return _walk_route(dt, eff_speed)
	return false

## 按时段作息/角色/天气选目的地并寻路（force_kind 供诊断/测试直达）。
func _pick_destination(force_kind: String = "") -> void:
	_paths_this_frame += 1
	var kind := force_kind
	if kind.is_empty():
		if _role == ROLE_TEACHER:
			var patrol: Array[String] = ["main", "teaching", "hall", "plaza", "teaching", "main"]
			kind = patrol[_patrol_step % patrol.size()]
			_patrol_step += 1
		else:
			kind = _weighted_kind()
	var dests := NPCNav.destinations(kind)
	if dests.is_empty():
		_next_decision = 4.0
		return
	var dest: Dictionary = dests[_rng.randi() % dests.size()]
	if dests.size() > 1 and str(dest["name"]) == _dest_name:
		dest = dests[_rng.randi() % dests.size()] # 尽量不连去同一栋
	var point: Vector3 = dest["point"]
	var building: Dictionary = dest["building"]
	var raining := _weather_name == "rain" or _weather_name == "storm"
	# 雨天无伞且目的地在户外：改去最近建筑门廊下躲雨停留
	if raining and building.is_empty() and not _has_umbrella and not _covered_by_partner:
		var best: Dictionary = {}
		var best_d := INF
		for b_v in Campus.buildings():
			var b: Dictionary = b_v
			var dd := position.distance_squared_to(NPCNav.door_point(b))
			if dd < best_d:
				best_d = dd
				best = b
		if not best.is_empty():
			point = NPCNav.porch_point(best, _rng.randf_range(-6.0, 6.0))
			kind = "shelter"
			dest = {"kind": kind, "name": str(best["name"]) + "门廊", "point": point,
				"building": {}, "indoor": false}
			building = {}
	var shelter_pref := 1.0 if (raining and not _has_umbrella
			and not _covered_by_partner) else 0.0
	var outdoor := NPCNav.find_path(position, point, shelter_pref)
	if outdoor.is_empty():
		_next_decision = 5.0
		return
	_dest_kind = kind
	_dest_name = str(dest["name"])
	_path = outdoor
	_path_i = 0
	_indoor_from = -1
	_dwell_indoor = false
	# 建筑目的地：按概率进楼（雨雪/夜间更高），室内人数封顶防全员消失
	if not building.is_empty():
		var enter_p := 0.55
		if raining:
			enter_p = 0.82
		elif _weather_name == "snow":
			enter_p = 0.68
		if _hour >= 21.5 or _hour < 6.0:
			enter_p = 0.85
		if _rng.randf() < enter_p and _indoor_count() + _group_members().size() < 15:
			var floors := int(building.get("floors", 1))
			var max_floor := mini(floors - 1, 1 if kind == "canteen" or kind == "hall" else 3)
			var floor_idx := _rng.randi_range(0, maxi(0, max_floor))
			var indoor := NPCNav.indoor_path(building, floor_idx, _rng.randf_range(-8.0, 8.0))
			_indoor_from = _path.size() - 1 # 门前点为室内段起点
			for i in range(1, indoor.size()):
				_path.append(indoor[i])
			_exit_path = []
			for i in range(indoor.size() - 1, -1, -1):
				_exit_path.append(indoor[i])
			_dwell_indoor = true
	if not _dwell_indoor and not building.is_empty():
		# 户外停留在门侧空地，不堵门洞（进出人流从门前点通过）
		var side := _rng.randf_range(2.5, 6.0) * (1.0 if _rng.randf() < 0.5 else -1.0)
		_path.append(point + Vector3(side, 0, 1.6))
	elif not _dwell_indoor and kind in ["plaza", "track", "basketball", "gate"]:
		_path.append(point + Vector3(_rng.randf_range(-2.5, 2.5), 0,
				_rng.randf_range(-2.5, 2.5))) # 场地停留点错开，不叠人
	_pending_dwell = _dwell_duration(kind, raining)

func _dwell_duration(kind: String, raining: bool) -> float:
	var base := _rng.randf_range(12.0, 28.0)
	match kind:
		"canteen":
			base = _rng.randf_range(25.0, 50.0)
		"teaching", "training", "main", "hall":
			base = _rng.randf_range(30.0, 75.0)
		"dorm":
			base = _rng.randf_range(35.0, 80.0)
		"plaza":
			base = _rng.randf_range(18.0, 42.0) if _kind == KIND_COUPLE else _rng.randf_range(10.0, 26.0)
		"track":
			base = _rng.randf_range(14.0, 32.0)
		"shelter":
			base = _rng.randf_range(14.0, 26.0)
	if not _dwell_indoor and raining:
		base *= 0.55 # 雨天户外不停久
	if not _dwell_indoor and _weather_name == "snow":
		base *= 0.7
	return base

## 时段作息权重（学生）：早餐/上课/午餐/下午课/晚餐运动/晚自习/夜间宿舍。
func _weighted_kind() -> String:
	var w: Dictionary = {}
	if _hour >= 6.0 and _hour < 7.5:
		w = {"canteen": 35, "teaching": 30, "dorm": 10, "plaza": 10, "track": 15}
	elif _hour >= 7.5 and _hour < 11.5:
		w = {"teaching": 42, "training": 20, "hall": 10, "plaza": 10, "track": 10, "canteen": 8}
	elif _hour >= 11.5 and _hour < 13.5:
		w = {"canteen": 45, "dorm": 15, "plaza": 20, "track": 10, "teaching": 10}
	elif _hour >= 13.5 and _hour < 17.0:
		w = {"teaching": 40, "training": 20, "track": 15, "hall": 10, "plaza": 10, "canteen": 5}
	elif _hour >= 17.0 and _hour < 19.0:
		w = {"canteen": 35, "track": 25, "plaza": 20, "dorm": 15, "hall": 5}
	elif _hour >= 19.0 and _hour < 21.5:
		w = {"teaching": 35, "plaza": 25, "dorm": 20, "track": 10, "canteen": 10}
	else:
		w = {"dorm": 55, "plaza": 20, "teaching": 10, "canteen": 5, "track": 10}
	if _kind == KIND_COUPLE: # 情侣偏广场/操场/食堂，少回宿舍
		for k in ["plaza", "track", "canteen"]:
			if w.has(k):
				w[k] = float(w[k]) * 1.8
		if w.has("dorm"):
			w["dorm"] = float(w["dorm"]) * 0.3
	match _weather_name: # 雨雪户外目的地降权、室内升权
		"rain", "storm":
			for k in w.keys():
				w[k] = float(w[k]) * (0.25 if k in ["plaza", "track"] else 1.5)
		"snow":
			for k in w.keys():
				w[k] = float(w[k]) * (0.6 if k in ["plaza", "track"] else 1.25)
	var total := 0.0
	for k in w:
		total += float(w[k])
	var roll := _rng.randf() * total
	for k in w:
		roll -= float(w[k])
		if roll <= 0.0:
			return str(k)
	return "plaza"

## 室内人数（含在途进楼团体全员）：按决策者统计，团体以整组计，
## 防多组同时进楼时成员未到而低估、峰值超封顶。
func _indoor_count() -> int:
	var count := 0
	for k in _registry:
		var n: Variant = _registry[k]
		if not is_instance_valid(n) or not (n as NPC).visible:
			continue
		var npc := n as NPC
		var leader := npc._leader()
		if leader != null and leader.visible:
			continue # 成员由组长代表计数
		if npc._indoor or npc._dwell_indoor or npc._exiting:
			count += maxi(1, npc._group_members().size())
	return count

## 沿路径转向跟随：右行偏移 + 分离避让 + 楼梯高度插值 + 到点推进。
func _follow_path(dt: float, eff_speed: float) -> bool:
	while _path_i < _path.size():
		var target: Vector3 = _path[_path_i]
		var to := target - position
		to.y = 0.0
		var dist := to.length()
		var is_final := _path_i == _path.size() - 1
		var seg_indoor := _indoor or _exiting or (_indoor_from >= 0 and _path_i > _indoor_from)
		var reach := 0.35 if is_final else (0.30 if seg_indoor else _lane_offset + 0.30)
		if dist > reach:
			var dir := to / dist
			var aim := target
			if not seg_indoor and not is_final:
				# 右行规则：对向人流自然错开（人行道/路边内）
				var right := Vector3(-dir.z, 0, dir.x)
				aim += right * _lane_offset * clampf(dist / 4.0, 0.35, 1.0)
			var vel_dir := aim - position
			vel_dir.y = 0.0
			vel_dir = vel_dir.normalized()
			var speed := eff_speed
			if seg_indoor and absf(target.y - position.y) > 0.12:
				speed *= 0.72 # 上下楼梯放慢
			if is_final and dist < 1.2:
				speed *= clampf(dist / 1.2, 0.35, 1.0) # 到达减速
			var sep := _separation_velocity(false)
			var vel := vel_dir * speed * _yield_factor + sep
			var step := vel * dt
			var max_step := eff_speed * 1.7 * dt
			if step.length() > max_step:
				step = step.normalized() * max_step
			_apply_move(step, seg_indoor)
			if seg_indoor:
				var frac := clampf(step.length() / maxf(dist, 0.01), 0.0, 1.0)
				position.y = lerpf(position.y, target.y, frac)
			else:
				position.y = 0.0
			if vel.length() > 0.12:
				rotation.y = lerp_angle(rotation.y, atan2(vel.x, vel.z), minf(1.0, dt * 7.0))
			_move_speed = step.length() / maxf(dt, 0.001)
			_anim_phase += step.length() * 3.4
			return step.length() > 0.001
		_path_i += 1
	return false

## 分离转向：空间哈希邻居（同组队形豁免）+ 玩家，半径内线性推开，
## 防重叠穿人；室内强度减半防推穿墙。远处（>80m）跳过省性能。
func _separation_velocity(_is_member: bool) -> Vector3:
	if _dist_cam > 80.0:
		return Vector3.ZERO
	var radius := 1.55 if _weather_name == "snow" else 1.35
	var push := Vector3.ZERO
	_yield_factor = 1.0
	var facing := Vector3(sin(rotation.y), 0, cos(rotation.y))
	var cell := Vector2i(int(floor(position.x / 4.0)), int(floor(position.z / 4.0)))
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var bucket: Array = _spatial.get(Vector2i(cell.x + dx, cell.y + dz), [])
			for n_v in bucket:
				var n := n_v as NPC
				if n == null or n == self or not is_instance_valid(n) or not n.visible:
					continue
				if _kind != KIND_SINGLE and n._leader_idx == _leader_idx:
					continue # 同团体保持队形间距，不互相推
				var diff := position - n.position
				diff.y = 0.0
				var d := diff.length()
				if d > 0.001 and d < radius:
					push += diff / d * (radius - d) * 2.4
					if d < 1.05 and facing.dot(-diff / d) > 0.72:
						_yield_factor = minf(_yield_factor, 0.35) # 对向来人减速让行
				elif d <= 0.001:
					push += Vector3(sin(float(_idx)), 0, cos(float(_idx))) * 1.1
	if _player_pos != Vector3.INF:
		var diff := position - _player_pos
		diff.y = 0.0
		var d := diff.length()
		if d > 0.001 and d < 1.75:
			push += diff / d * (1.75 - d) * 3.2 # 避让玩家更强
			if d < 1.25 and facing.dot(-diff / d) > 0.72:
				_yield_factor = minf(_yield_factor, 0.25)
	if push.length() > 1.6:
		push = push.normalized() * 1.6
	return push * (0.25 if _indoor else 1.0)

## 移动落点防穿楼：室外新位置比当前位置更深入楼体（外扩 0.3m）时
## 沿轴滑动或停住（贴墙巡逻线被分离推挤也不进楼）；室内段钳制在
## 所在建筑内缩 0.35m 范围内，防分离推穿外墙。
func _apply_move(step: Vector3, indoor_seg: bool) -> void:
	if indoor_seg:
		position += step
		for b_v in Campus.buildings():
			var b: Dictionary = b_v
			var hw := float(b["w"]) * 0.5
			var hd := float(b["d"]) * 0.5
			if absf(position.x - float(b["x"])) < hw \
					and absf(position.z - float(b["z"])) < hd \
					and position.y > 0.05:
				position.x = clampf(position.x, float(b["x"]) - hw + 0.35,
						float(b["x"]) + hw - 0.35)
				position.z = clampf(position.z, float(b["z"]) - hd + 0.35,
						float(b["z"]) + hd - 0.35)
				break
		return
	var cur := Vector2(position.x, position.z)
	var nxt := Vector2(position.x + step.x, position.z + step.z)
	if _penetration(nxt) > maxf(_penetration(cur), 0.0) + 0.001:
		if _penetration(Vector2(nxt.x, cur.y)) <= maxf(_penetration(cur), 0.0) + 0.001:
			position.x = nxt.x
			return
		if _penetration(Vector2(cur.x, nxt.y)) <= maxf(_penetration(cur), 0.0) + 0.001:
			position.z = nxt.y
			return
		return
	position.x = nxt.x
	position.z = nxt.y

## 点深入建筑外扩盒的深度（>0 在内，越大越深）。
func _penetration(p: Vector2) -> float:
	var best := -999.0
	for b_v in Campus.buildings():
		var b: Dictionary = b_v
		var dx := float(b["w"]) * 0.5 + 0.30 - absf(p.x - float(b["x"]))
		var dz := float(b["d"]) * 0.5 + 0.30 - absf(p.y - float(b["z"]))
		if dx > 0.0 and dz > 0.0:
			best = maxf(best, minf(dx, dz))
	return best

## 诊断：当前行为状态（headless 校验/截图脚本用）。
func brain_state() -> Dictionary:
	var state := "patrol"
	if _dwell_left > 0.0:
		state = "dwell_indoor" if _dwell_indoor else "dwell"
	elif _exiting:
		state = "exiting"
	elif not _path.is_empty():
		state = "to_dest"
	elif _group_stop_left > 0.0:
		state = "chat_stop"
	return {"idx": _idx, "state": state, "dest_kind": _dest_kind, "dest_name": _dest_name,
		"indoor": _indoor, "arrivals": _arrivals, "path_points": maxi(0, _path.size() - _path_i),
		"pos": position}

## 强制前往某类目的地（诊断/测试；成员转发组长）。
func force_destination(kind: String) -> void:
	var leader := _leader()
	if leader != null and leader.visible:
		leader.force_destination(kind)
		return
	if _exiting:
		_pending_force = kind
		return
	if _indoor and not _exit_path.is_empty():
		_pending_force = kind # 先走出楼路径，出门后再前往
		_dwell_left = 0.0
		return
	_path.clear()
	_exit_path.clear()
	_dwell_left = 0.0
	_dwell_indoor = false
	_exiting = false
	_group_stop_left = 0.0
	_pick_destination(kind)

static func nav_audit() -> Dictionary:
	return NPCNav.audit()

# ---------------------------------------------------------------- 团体聊天

func _update_group_chat(dt: float) -> void:
	# 团体途中偶尔停下成圈聊天再出发（情侣/同学/老师组皆然）；
	# 室内、楼梯、雨天无伞赶路时不停，目的地停留期间聊得更勤。
	var can_stop := not _indoor and _dwell_left <= 0.0 and not _paused \
			and not ((_weather_name == "rain" or _weather_name == "storm") \
			and not _has_umbrella and not _covered_by_partner)
	if can_stop and _group_stop_left <= 0.0:
		_next_stop_in -= dt
		if _next_stop_in <= 0.0:
			_group_stop_left = 5.0 if _kind == KIND_COUPLE else 7.0
			_next_stop_in = 26.0 + float((_speech_count * 13 + _idx * 7) % 24)
	if _dist_cam > 32.0:
		return # 远处不聊，省气泡更新
	_chat_timer -= dt
	if _chat_timer > 0.0:
		return
	_chat_timer = 2.3 if (_group_stop_left > 0.0 or _dwell_left > 0.0) else 3.4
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
					_anim_player.speed_scale = clampf(eff_speed / 3.06, 0.7, 1.4) # Jog 自然速度
				elif _role == ROLE_TEACHER:
					_play_anim("Walk_Formal")
					_anim_player.speed_scale = clampf(eff_speed / 1.19, 0.7, 1.5) # Walk_Formal 自然速度
				else:
					_play_anim("Walk")
					_anim_player.speed_scale = clampf(eff_speed / 1.19, 0.7, 1.6) # Walk 自然速度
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
	if _indoor:
		_umbrella_up = false
		if _umbrella != null:
			_umbrella.visible = false
		return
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
	# 精细版 umbrella GLB（原点 NPC 地面/伞面半径 0.62/中心高 2.07
	# 同程序化，红白相间扇面）：canopy 材质逐人换 8 色之一（alt 白
	# 保留），情侣大伞横向放大到半径 0.88；倾斜/摆动/显隐逻辑不变。
	if BlenderProps.usable("umbrella"):
		var inst := BlenderProps.instantiate("umbrella", true, 100.0)
		if inst != null:
			BlenderProps.recolor(inst, {"canopy": color})
			if big:
				inst.scale = Vector3(1.42, 1.0, 1.42)
			_umbrella.add_child(inst)
			_umbrella.rotation.x = 0.06
			add_child(_umbrella)
			return
	var canopy_mesh := CylinderMesh.new()
	canopy_mesh.top_radius = 0.03
	canopy_mesh.bottom_radius = radius
	canopy_mesh.height = 0.30
	canopy_mesh.radial_segments = 12
	_umbrella_canopy = MeshInstance3D.new()
	_umbrella_canopy.mesh = canopy_mesh
	_umbrella_canopy.material_override = _mat(color, 0.55, 0.0, 0.55) # 伞面湿润微光泽
	_umbrella_canopy.position.y = 2.07
	_umbrella_canopy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_umbrella_canopy.visibility_range_end = 100.0
	_umbrella_canopy.visibility_range_end_margin = 12.0
	_umbrella.add_child(_umbrella_canopy)
	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.014
	pole_mesh.bottom_radius = 0.014
	pole_mesh.height = 1.12
	pole_mesh.radial_segments = 6
	var pole := MeshInstance3D.new()
	pole.mesh = pole_mesh
	pole.material_override = _mat(Color.html("#3a3f47"), 0.42, 0.75, 0.65) # 金属伞杆
	pole.position.y = 1.52
	pole.visibility_range_end = 70.0
	pole.visibility_range_end_margin = 10.0
	_umbrella.add_child(pole)
	_part(_umbrella, _shared_box(), Vector3(0, 0.94, 0.035), Vector3(0.03, 0.03, 0.10),
		Color.html("#26282c"), false, 0.90) # 弯柄橡胶握把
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
	var _player_node: Node3D
	var _spatial_timer: float = 0.0

	func _ready() -> void:
		NPCNav.ensure_built() # 路网在加载期构建，首个 NPC 决策不卡帧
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
		NPC._apply_wet(NPC._weather_name) # G6 雨天衣物变湿
		_refresh_contact()
		for k in NPC._registry:
			var n: Variant = NPC._registry[k]
			if is_instance_valid(n):
				(n as NPC)._refresh_umbrella()

	## G6 接触暗角强度随天气+夜晚（time_sky_dark）刷新。
	func _refresh_contact() -> void:
		var night := 0.0
		if _weather_node != null and is_instance_valid(_weather_node):
			night = float(_weather_node.get("time_sky_dark"))
		NPC._refresh_contact_alpha(NPC._weather_name, night)

	## 时段/玩家位置轮询（只读 main._hour 与 Player 节点，不改其接口）。
	func _poll_context() -> void:
		var parent := get_parent()
		if parent == null:
			return
		var h: Variant = parent.get("_hour")
		if h != null:
			NPC._hour = float(h)
		if _player_node == null or not is_instance_valid(_player_node):
			_player_node = parent.get_node_or_null("Player") as Node3D
		NPC._player_pos = _player_node.global_position if _player_node != null else Vector3.INF

	## 分离避让空间哈希（4m 格，4Hz 重建；邻居位置读实时值）。
	func _rebuild_spatial() -> void:
		var grid: Dictionary = {}
		for k in NPC._registry:
			var n: Variant = NPC._registry[k]
			if not is_instance_valid(n) or not (n as NPC).visible:
				continue
			var npc := n as NPC
			var key := Vector2i(int(floor(npc.position.x / 4.0)),
					int(floor(npc.position.z / 4.0)))
			if not grid.has(key):
				grid[key] = []
			(grid[key] as Array).append(npc)
		NPC._spatial = grid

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
		NPC._paths_this_frame = 0 # 寻路分帧限额每帧重置（上限 2 次/帧）
		_spatial_timer -= delta
		if _spatial_timer <= 0.0:
			_spatial_timer = 0.25
			_rebuild_spatial()
			_poll_context()
		_poll -= delta
		if _poll <= 0.0:
			_poll = 0.7
			if _weather_node == null or not is_instance_valid(_weather_node):
				_find_weather()
			elif str(_weather_node.get("current")) != NPC._weather_name:
				_on_weather(str(_weather_node.get("current")))
			_refresh_contact() # 夜晚渐变中强度跟随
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
		# 躲雨点：猫去食堂/宿舍门廊下，狗去看台边；晒太阳点为路线起点空地
		var shelters: Array[Vector3] = [Vector3(-76, 0, -116.6), Vector3(6, 0, -123.6),
			Vector3(84, 0, -123.6), Vector3(168, 0, 47), Vector3(168, 0, 60)]
		for i in mini(shelters.size(), _animals.size()):
			_animals[i]["shelter"] = shelters[i]
		# 鸟：中央广场树梢栖点间飞落
		var perches: Array[Vector3] = [Vector3(-64, 4.6, 30), Vector3(-28, 5.2, 44),
			Vector3(-64, 4.3, 70), Vector3(-28, 4.9, 86), Vector3(-46, 5.6, 58),
			Vector3(-70, 4.6, 94), Vector3(-22, 4.4, 24), Vector3(-58, 5.0, 100)]
		for i in 6:
			_add_bird(perches, i)

	## G5 动物材质分区：毛发/羽毛哑光（rough 0.95），喙等角质件传低值。
	func _animal_part(parent: Node3D, pos: Vector3, size: Vector3, color: Color,
			sphere: bool = false, roughness: float = 0.95) -> MeshInstance3D:
		var mi := MeshInstance3D.new()
		mi.mesh = NPC._shared_sphere() if sphere else NPC._shared_box()
		mi.position = pos
		mi.scale = size
		mi.material_override = NPC._mat(color, roughness, 0.0, 0.30)
		mi.visibility_range_end = 80.0 # v0.3.1：动物小件远距剔除（原无剔除）
		mi.visibility_range_end_margin = 10.0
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
		# 精细版 cat/dog GLB（朝 +z/原点地面中心/体高体长同程序化）：
		# 挂同一 body 姿态层，活动组四腿/tail/head 接原步态/摆尾动画
		# （腿序 [rr,fr,rl,fl] 对齐程序化对角相位），毛色逐只换色；
		# 路线/躲雨/晒太阳/嗅闻/气泡/接触暗角全保留。缺失回退程序化。
		var legs: Array = []
		var tail: Node3D = null
		var head: Node3D = null
		if BlenderProps.usable(kind):
			var inst := BlenderProps.instantiate(kind, true, 80.0)
			if inst != null:
				body.add_child(inst)
				BlenderProps.recolor(inst, {"fur": color,
					"fur_dark": color.darkened(0.28),
					"cream": color.lightened(0.32)})
				for gname in ["leg_rr", "leg_fr", "leg_rl", "leg_fl"]:
					var leg := BlenderProps.wrap_group(inst, gname)
					legs.append(leg if leg != null else Node3D.new())
				tail = BlenderProps.wrap_group(inst, "tail")
				if tail == null:
					tail = Node3D.new()
				head = BlenderProps.wrap_group(inst, "head")
		if legs.is_empty():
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
			legs = []
			var leg_y := body_y - 0.16
			for lx in [-0.07, 0.07] if is_cat else [-0.10, 0.10]:
				for lz in [-0.16, 0.16] if is_cat else [-0.24, 0.24]:
					var leg := Node3D.new()
					leg.position = Vector3(lx, leg_y + 0.10, lz)
					body.add_child(leg)
					_animal_part(leg, Vector3(0, -0.10, 0),
						Vector3(0.045, 0.24, 0.045) if is_cat else Vector3(0.06, 0.36, 0.06), color)
					legs.append(leg)
			tail = Node3D.new()
			tail.position = Vector3(0, body_y + 0.06, -0.24 if is_cat else -0.36)
			body.add_child(tail)
			_animal_part(tail, Vector3(0, 0.10, -0.08),
				Vector3(0.04, 0.30, 0.04) if is_cat else Vector3(0.05, 0.34, 0.05), color)
			tail.rotation.x = -0.7 if is_cat else -0.9
		# G5 猫狗接触暗角（与人物/载具同法），强度随天气/夜晚刷新
		var contact := EBike._make_contact(
				Vector2(0.45, 0.78) if is_cat else Vector2(0.68, 1.08), 0.26)
		(contact[0] as MeshInstance3D).position.y = 0.03
		node.add_child(contact[0])
		var bubble := NPC._make_bubble(Vector3(0, 0.85 if is_cat else 1.05, 0), 0.0026)
		node.add_child(bubble)
		node.position = route[0]
		_animals.append({"kind": kind, "node": node, "body": body, "legs": legs,
			"tail": tail, "head": head, "route": route, "target": 1, "speed": speed,
			"phase": randf() * 6.28, "rest": 0.0, "bubble": bubble,
			"bubble_left": 0.0, "cool": 0.0, "contact_mat": contact[1],
			"leg_len": 0.24 if is_cat else 0.36,
			"leg_amp": 0.55 if is_cat else 0.50,
			"mode": "wander", "shelter": Vector3.INF, "sun": route[0],
			"sniff": 0.0})

	func _add_bird(perches: Array, slot: int) -> void:
		var node := Node3D.new()
		node.name = "Bird"
		add_child(node)
		var colors: Array[Color] = [Color.html("#5a4632"), Color.html("#3d4a5c"),
			Color.html("#7a6a52")]
		var color: Color = colors[slot % colors.size()]
		# 精细版 bird GLB（朝 +z/原点身体中心/双翼枢轴 ±0.05 同程序化）：
		# wing_r/wing_l 按程序化 wings[0]=-x 侧顺序接收翅/扇翅动画，
		# 羽色逐只换色；栖息/飞行/啄食逻辑全保留。缺失回退程序化。
		var wings: Array = []
		var head: Node3D = null
		if BlenderProps.usable("bird"):
			var inst := BlenderProps.instantiate("bird", true, 80.0)
			if inst != null:
				node.add_child(inst)
				BlenderProps.recolor(inst, {"feather": color,
					"feather_dark": color.darkened(0.25),
					"breast": color.lightened(0.35)})
				for gname in ["wing_r", "wing_l"]:
					var wing := BlenderProps.wrap_group(inst, gname)
					wings.append(wing if wing != null else Node3D.new())
				head = BlenderProps.wrap_group(inst, "head")
		if wings.is_empty():
			_animal_part(node, Vector3.ZERO, Vector3(0.13, 0.12, 0.24), color, true)
			_animal_part(node, Vector3(0, 0.045, 0.14), Vector3(0.10, 0.10, 0.10), color, true)
			_animal_part(node, Vector3(0, 0.03, 0.22), Vector3(0.035, 0.03, 0.08),
				Color.html("#e0a824"), false, 0.50) # 喙角质微光泽
			_animal_part(node, Vector3(0, 0.01, -0.17), Vector3(0.09, 0.02, 0.14),
				color.darkened(0.2)) # 尾羽
			wings = []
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
		_animals.append({"kind": "bird", "node": node, "wings": wings, "head": head,
			"perches": perches, "at": slot % perches.size(), "to": -1,
			"t": 0.0, "wait": 2.0 + float(slot) * 1.7, "from": start,
			"phase": randf() * 6.28, "state": "perch", "dest": start,
			"peck": 0.0})

	# ---- 更新 ----
	func _update_ground_animal(a: Dictionary, delta: float, cam_pos: Vector3) -> void:
		var node := a["node"] as Node3D
		var bubble := a["bubble"] as Label3D
		var is_cat: bool = a["kind"] == "cat"
		var raining := NPC._weather_name == "rain" or NPC._weather_name == "storm"
		a["cool"] = maxf(0.0, float(a["cool"]) - delta)
		if float(a["bubble_left"]) > 0.0:
			a["bubble_left"] = float(a["bubble_left"]) - delta
			bubble.visible = float(a["bubble_left"]) > 0.0 \
				and node.global_position.distance_to(cam_pos) <= 18.0
		# 靠近互动气泡
		if float(a["cool"]) <= 0.0 and node.global_position.distance_to(cam_pos) < 4.0:
			bubble.text = "喵~ 摸摸我" if is_cat else "汪！一起跑吗"
			a["bubble_left"] = 2.6
			a["cool"] = 14.0
			bubble.visible = true
			if is_cat:
				a["rest"] = 2.6 # 猫停下蹭人
		# 天气行为：雨天去门廊/看台下躲雨，晴天猫去空地晒太阳侧躺
		var mode := str(a["mode"])
		if raining and mode != "shelter":
			a["mode"] = "shelter"
			a["rest"] = 0.0
			mode = "shelter"
		elif not raining and mode == "shelter":
			a["mode"] = "wander"
			mode = "wander"
		var moving := false
		var speed := float(a["speed"])
		if mode == "shelter":
			var shelter: Vector3 = a["shelter"]
			var to_s := shelter - node.position
			to_s.y = 0.0
			if to_s.length() > 0.4:
				var dir_s := to_s.normalized()
				node.rotation.y = lerp_angle(node.rotation.y, atan2(dir_s.x, dir_s.z),
						minf(1.0, delta * 6.0))
				node.position += dir_s * minf(to_s.length(), speed * 1.6 * delta)
				moving = true
			else:
				a["rest"] = maxf(float(a["rest"]), 1.0) # 门廊下舔毛躲雨
		elif float(a["rest"]) > 0.0:
			a["rest"] = float(a["rest"]) - delta
		else:
			var route: Array = a["route"]
			var target: Vector3 = route[int(a["target"]) % route.size()]
			var to := target - node.position
			to.y = 0.0
			var dist := to.length()
			if dist < 0.15:
				a["target"] = (int(a["target"]) + 1) % route.size()
				if is_cat and NPC._weather_name == "sunny" and randf() < 0.45:
					a["rest"] = randf_range(6.0, 12.0) # 晴天晒太阳久躺
					a["mode"] = "sunbathe"
				elif is_cat and randf() < 0.35:
					a["rest"] = randf_range(2.0, 5.0) # 猫走走停停
				elif not is_cat and randf() < 0.4:
					a["rest"] = randf_range(2.0, 4.0) # 狗停下嗅闻
					a["sniff"] = float(a["rest"])
			else:
				var dir := to / dist
				node.rotation.y = lerp_angle(node.rotation.y, atan2(dir.x, dir.z),
						minf(1.0, delta * 6.0))
				var sp := speed * (0.85 if NPC._weather_name == "snow" else 1.0)
				node.position += dir * minf(dist, sp * delta)
				moving = true
				a["mode"] = "wander"
		# 晒太阳侧躺/嗅闻低头姿态（身体节点旋转插值）
		var body := a["body"] as Node3D
		var want_roll := 0.85 if (is_cat and str(a["mode"]) == "sunbathe"
				and float(a["rest"]) > 0.0) else 0.0
		body.rotation.z = lerpf(body.rotation.z, want_roll, minf(1.0, delta * 3.0))
		var want_pitch := 0.38 if (not is_cat and float(a["rest"]) > 0.0
				and mode != "shelter") else 0.0
		body.rotation.x = lerpf(body.rotation.x, want_pitch, minf(1.0, delta * 4.0))
		if float(a["rest"]) <= 0.0 and str(a["mode"]) == "sunbathe":
			a["mode"] = "wander"
		# v0.2.1 猫狗贴视觉地面（跑道 0.20/广场 0.21 等薄板顶面）
		node.position.y = Campus.ground_visual_offset(node.position.x, node.position.z)
		# G5 步频与地面速度同步：支撑相脚平均后扫速度=地面速度，
		# omega = v*pi/(2*L*sin(amp))；狗跑封顶 14rad/s 防视觉糊成一团
		# （封顶时仍有残余滑步，程序化小动物取舍，如实标注）。
		var omega := clampf(speed * PI
				/ (2.0 * float(a["leg_len"]) * sin(float(a["leg_amp"]))), 2.0, 14.0)
		a["phase"] = float(a["phase"]) + delta * omega * (1.0 if moving else 0.25)
		var phase := float(a["phase"])
		var legs: Array = a["legs"]
		for i in legs.size():
			(legs[i] as Node3D).rotation.x = sin(phase + (PI if i % 2 == 0 else 0.0)) \
				* (float(a["leg_amp"]) if moving else 0.0)
		(a["contact_mat"] as StandardMaterial3D).albedo_color.a = \
				NPC._contact_base_alpha * 0.85
		body.position.y = absf(sin(phase)) * (0.03 if moving else 0.004)
		(a["tail"] as Node3D).rotation.z = sin(phase * 1.6) * (0.5 if not is_cat else 0.25)
		if a.get("head") != null: # GLB 头组：嗅闻/停下时低头，行走微点头
			(a["head"] as Node3D).rotation.x = want_pitch * 0.7 \
				+ (sin(phase * 0.5) * 0.06 if moving else 0.0)

	## 鸟：树梢栖息 <-> 飞落广场地面啄食/跳步；雨天飞到建筑檐下栖点
	## 久等、飞行加快，雪天少飞。飞行弧线+扇翅，落地收翅啄食点头。
	func _update_bird(a: Dictionary, delta: float) -> void:
		var node := a["node"] as Node3D
		var wings: Array = a["wings"]
		var raining := NPC._weather_name == "rain" or NPC._weather_name == "storm"
		a["phase"] = float(a["phase"]) + delta * 16.0
		var state := str(a["state"])
		if state == "perch" or state == "ground":
			for i in wings.size():
				(wings[i] as Node3D).rotation.z = (-1.0 if i == 0 else 1.0) * 0.55
			if state == "ground":
				# 地面啄食：低头点头 + 小跳步换位（GLB 头组叠加点头）
				a["peck"] = float(a["peck"]) + delta * 7.0
				node.rotation.x = maxf(0.0, sin(float(a["peck"]))) * 0.55
				if a.get("head") != null:
					(a["head"] as Node3D).rotation.x = node.rotation.x * 0.6
				if randf() < delta * 0.35:
					var hop := Vector3(randf_range(-1.2, 1.2), 0, randf_range(-1.2, 1.2))
					node.position += hop
					node.position.y = Campus.ground_visual_offset(
							node.position.x, node.position.z) + 0.06
					node.rotation.y = atan2(hop.x, hop.z)
			else:
				node.rotation.x = 0.0
				if a.get("head") != null: # 栖息转头张望
					(a["head"] as Node3D).rotation.y = \
						sin(float(a["phase"]) * 0.11) * 0.7
					(a["head"] as Node3D).rotation.x = 0.0
				node.rotation.y += sin(float(a["phase"]) * 0.14) * delta * 0.6
			a["wait"] = float(a["wait"]) - delta
			if float(a["wait"]) > 0.0:
				return
			# 选下一个落点：雨天檐下、晴天三成落地面啄食、其余换树梢
			var perches: Array = a["perches"]
			if raining:
				var eaves: Array[Vector3] = [Vector3(-46, 3.6, 20.2), Vector3(33, 3.6, 18.8),
					Vector3(-76, 3.6, -116.8), Vector3(6, 3.6, -123.8)]
				a["dest"] = eaves[randi() % eaves.size()]
				a["state"] = "fly"
			elif state == "perch" and randf() < 0.35:
				a["dest"] = Vector3(randf_range(-62.0, -30.0),
						Campus.ground_visual_offset(-46.0, 58.0) + 0.06,
						randf_range(30.0, 92.0))
				a["state"] = "fly_ground"
			else:
				var nxt := randi() % perches.size()
				if nxt == int(a["at"]):
					nxt = (nxt + 1) % perches.size()
				a["at"] = nxt
				a["dest"] = perches[nxt]
				a["state"] = "fly"
			a["t"] = 0.0
			a["from"] = node.position
			return
		# 飞行：弧线飞向落点，扇翅；雨天加快
		var dest: Vector3 = a["dest"]
		var from: Vector3 = a["from"]
		var dist := from.distance_to(dest)
		var fly_speed := 7.5 if raining else 5.5
		a["t"] = float(a["t"]) + delta * fly_speed / maxf(dist, 1.0)
		var t := clampf(float(a["t"]), 0.0, 1.0)
		var pos := from.lerp(dest, t)
		pos.y += sin(t * PI) * 2.2
		var dir := dest - from
		dir.y = 0.0
		if dir.length() > 0.1:
			node.rotation.y = lerp_angle(node.rotation.y, atan2(dir.x, dir.z),
					minf(1.0, delta * 5.0))
		node.rotation.x = lerpf(node.rotation.x, 0.0, minf(1.0, delta * 6.0))
		node.position = pos
		var flap := sin(float(a["phase"])) * 0.85
		(wings[0] as Node3D).rotation.z = -flap
		(wings[1] as Node3D).rotation.z = flap
		if t >= 1.0:
			node.position = dest
			if state == "fly_ground":
				a["state"] = "ground"
				a["wait"] = randf_range(5.0, 10.0)
			else:
				a["state"] = "perch"
				a["wait"] = randf_range(10.0, 20.0) if raining else \
						(randf_range(8.0, 16.0) if NPC._weather_name == "snow"
						else randf_range(3.5, 9.0))

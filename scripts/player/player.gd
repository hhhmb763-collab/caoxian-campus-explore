class_name Player
extends CharacterBody3D
## 玩家：步行 / 疾跑 / 跳跃 / 飞行，键盘 + 鼠标 + 触屏 + 虚拟摇杆。
## 坐标约定与校园一致：x 东、z 南、y 上，1 单位 = 1 米。
## 节点原点在脚底，胶囊高 1.7m、半径 0.35m，相机眼高 1.62m。
## 第三人称：SpringArm 枢轴在眼高 1.62m、pitch 作用于枢轴（相机本地零偏移），
## 主角 v0.1.2 起为真实比例人物（Quaternius Universal Base Characters 男版
## 高清网格 14.3k 面 + 1024 校服贴图 + UAL1 共享动画库 Walk/Jog/Sprint/Idle/
## Jump，CC0 见 assets/models/LICENSE-quaternius.txt；头发+真实比例书包
## 与 NPC 同建模/同绑 spine_02 骨骼+弹簧次级晃动，配色随校服区分主角）；
## ProjectSettings "characters/model"="q" 时回滚 Kenney Q 版（重启
## 生效）。第一人称隐藏主角。模型加载失败回退程序化摆臂摆腿盒子人。
## G5 半写实（v0.2.1）：校服材质 PBR 分区（由 1024 贴图颜色分类生成
## 256² 粗糙度贴图：皮肤 0.58 不油光/布料 0.86~0.93/深色 0.80，头发 0.52，
## 雨天乘 0.78 变湿）；脚下接触暗角圆盘（径向渐变，双渲染器通用，补无
## SSAO），第一人称/驾驶（整节点隐藏）不显示，跳跃/飞行按离地高渐隐且
## 圆盘留在地面，雨/夜降低强度（读 Weather 节点 current/time_sky_dark）。
## 脚底校准（v0.2.0）：实测蒙皮顶点鞋底在 Idle/Walk/Jog 时低于模型原点
## 约 0.05m、Sprint 蹬地约 0.10m（动画根骨骼下沉），胶囊底部与原点齐平
## 本身无误，故模型整体抬升 MODEL_FOOT_Y、疾跑再平滑附加抬升，脚底贴地
## 且不改已校准的楼梯/门洞碰撞。NPC 同法（npc.gd 按性别/缩放）。
## 脚陷地修复（v0.2.1）：真机 (-39,129) 路面鞋底仍陷约 14cm，根因不在
## 模型校准（骨骼量测 ball 骨最低点 Idle/Walk/Jog 约 +0.015~+0.025m，
## 鞋底约齐原点 ±1cm），而在地面视觉薄板顶面高出碰撞面：铺装 0.06/
## 道路 0.14/人行道 0.17/广场 0.18~0.24/停车场 0.16/跑道 0.20/
## 足球场 0.30/篮球场 0.24，碰撞恒在基底 0。修法：campus.gd 登记
## 薄板视觉偏移，_avatar 层按 Campus.ground_visual_offset() 平滑抬升
## 贴视觉面，胶囊物理不动（楼梯/门洞/载具/打卡零影响）；室内地面
## 饰面/地毯高出楼板碰撞 2~4.7cm（interior.gd），按 _indoor 另加
## 小偏移补偿（首层 0.03/上层 0.012，房间与走廊取中，误差 ≤1.7cm）。
## set_third_person/set_uniform/set_indoor/set_backpack_suppressed 供集成方调。
## 集成方式：var p := Player.new(); add_child(p); p.setup(spawn, yaw_deg)
##           p.set_joystick(hud.joystick)（或 hud.bind_player(p) 自动接好）

signal fly_changed(enabled: bool)

const WALK_SPEED := 4.6
const SPRINT_SPEED := 8.0
const FLY_SPEED := 22.0
const FLY_SPRINT_SPEED := 40.0
const FLY_VERTICAL_RATIO := 0.65 ## 飞行升降速度 = 飞行速度 × 此比例
const GRAVITY := 20.0
const JUMP_VELOCITY := 6.6 ## 跳高约 1.1m
const MAX_FALL_SPEED := 32.0
const EYE_HEIGHT := 1.62
const CAPSULE_RADIUS := 0.35
const CAPSULE_HEIGHT := 1.7
const WORLD_LIMIT := 340.0 ## 水平位置钳制范围（±340m）
const MAX_HEIGHT := 220.0
const PITCH_LIMIT := deg_to_rad(80.0)
const MOUSE_SENSITIVITY := 0.0042 ## 弧度/像素
const TOUCH_SENSITIVITY := 0.005
# 第三人称相机：枢轴眼高、臂长（室外/室内）、俯仰限（防钻地/翻顶）
const SPRING_LENGTH_OUT := 4.6
const SPRING_LENGTH_IN := 2.3
const PITCH_LIMIT_THIRD_MIN := deg_to_rad(-55.0) ## 低头看脚下/楼梯
const PITCH_LIMIT_THIRD_MAX := deg_to_rad(65.0) ## 抬头，相机压到枢轴下方
# 主角模型：Kenney male-f 原高约 0.67m，×2.54 ≈ 1.70m（NPC 用 ×2.40）。
# AVATAR_MODEL/AVATAR_SCALE 保留给 vehicle.gd 骑手与 Q 版回滚，勿改名。
const AVATAR_MODEL := "res://assets/models/kenney-character-male-f.glb"
const AVATAR_SCALE := 2.54
# 真实人物：Quaternius 男版原高 1.82m，×0.945 ≈ 1.72m；动画与 NPC 共用瘦身库
const REALISTIC_MODEL := "res://assets/models/quaternius_player_male.glb"
const REALISTIC_SCALE := 0.945
const MODEL_FOOT_Y := 0.052 ## 真实人物鞋底下沉补偿（实测 Idle/Walk/Jog 约 -0.05m）
const MODEL_FOOT_Y_Q := 0.025 ## Q 版回滚鞋底补偿（idle 贴地、walk 下沉约 0.08m 取中）
const ANIM_PATH := "res://assets/models/quaternius_animations.glb"
const UNIFORM_TEXTURES: Array[String] = [
	"res://assets/textures/character_player_male_redwhite_1024.jpg",
	"res://assets/textures/character_player_male_blueblack_1024.jpg",
]

var flying: bool = false
var camera: Camera3D
var input_enabled: bool = true ## CR-05 模态(设置/地图)打开时由集成方关,键盘/触屏/摇杆全查此开关

var _joystick: VirtualJoystick
var _spawn_pos: Vector3 = Vector3.ZERO
var _spawn_yaw_deg: float = 0.0
var _yaw: float = 0.0 ## 弧度，0 朝北(-Z)，增大向东转（顺时针俯视）
var _pitch: float = 0.0 ## 弧度，正值抬头
var _btn_up: bool = false ## HUD 上升按钮按住中
var _btn_down: bool = false ## HUD 下降按钮按住中
var _mouse_looking: bool = false
var _look_touch: int = -1 ## 正在转视角的触摸点 index
var _jump_buffer: float = 0.0
var _coyote: float = 0.0
# 第三人称相机 + 主角外观
var _spring: SpringArm3D
var _spring_override: float = 0.0 # >0 时臂长固定（校验截图人物近景用，正常游戏恒 0）
var _third_person: bool = true
var _indoor: bool = false
var _uniform: int = 0 # 0红白 1蓝黑
var _avatar: Node3D # 主角根（朝向层，世界 yaw 平滑转向移动方向）
var _avatar_tilt: Node3D # 前倾层（飞行/疾跑姿态）
var _anim_player: AnimationPlayer
var _cur_anim: String = ""
var _body_mesh: MeshInstance3D # 校服换色目标（body-mesh）
var _body_src_mesh: Mesh # 原始网格（换色重映射的源）
var _backpack_mat: StandardMaterial3D # 书包主色（随校服换色）
var _backpack_trim_mi: MeshInstance3D # 书包点缀网格（换装时重建顶点色）
var _pack_glb_mats: Dictionary = {} # 精细版 GLB 书包复制材质（换装改色）
var _backpack_strap_depth: float = 0.245
var _skeleton: Skeleton3D
var _model_inst: Node3D
var _model_scale: float = 1.0
var _model_base_y: float = 0.0
var _model_extra_y: float = 0.0 # 疾跑蹬地附加抬升（平滑）
var _ground_offset: float = 0.0 # 地面视觉薄板抬升（_avatar 层，见文件头 v0.2.1）
var _pack_base: Node3D
var _pack_sway: Node3D
var _pack_angle := Vector2.ZERO
var _pack_ang_vel := Vector2.ZERO
var _pack_y: float = 0.0
var _pack_y_vel: float = 0.0
var _pack_prev_pos := Vector3.ZERO
var _pack_prev_vel := Vector3.ZERO
var _pack_prev_valid: bool = false
var _backpack_suppressed: bool = false # 驾驶等坐姿时集成方抑制书包防穿模
var _avatar_yaw: float = PI # 模型 +Z 朝向的世界 yaw（初始朝玩家前方 -Z）
var _fallback_limbs: Dictionary = {} # 程序化回退：arm_l/arm_r/leg_l/leg_r 枢轴
var _fallback_phase: float = 0.0
var _realistic: bool = true # 当前主角是否为真实人物（false=Q版/程序化回退）
static var _uniform_meshes: Dictionary = {} # uniform -> 换色后 ArrayMesh（Q版，与 NPC 同法）
static var _uniform_mats: Dictionary = {} # uniform -> 真实人物校服材质（1024 贴图）
static var _contact_mesh: QuadMesh
static var _contact_tex: Texture2D
static var _wet_factor: float = 1.0
var _contact: MeshInstance3D # 脚下接触暗角圆盘
var _contact_mat: StandardMaterial3D
var _contact_ground_y: float = 0.0 # 最近落地地面高（跳跃时圆盘留地面）
var _contact_poll: float = 0.0
var _weather_node: Node
var _contact_base_alpha: float = 0.32
static var _anim_library: AnimationLibrary # UAL1 瘦身共享库（与 NPC 同一份文件）
static var _anim_tried: bool = false

func _init() -> void:
	floor_snap_length = 0.35
	floor_max_angle = deg_to_rad(50.0)
	safe_margin = 0.04
	var shape := CapsuleShape3D.new()
	shape.radius = CAPSULE_RADIUS
	shape.height = CAPSULE_HEIGHT
	var cs := CollisionShape3D.new()
	cs.name = "Collision"
	cs.shape = shape
	cs.position = Vector3(0, CAPSULE_HEIGHT * 0.5, 0)
	add_child(cs)
	# 第三人称弹簧臂：枢轴在眼高 1.62m（旧版 2.15m + 相机本地 +0.25 偏移，
	# pitch 只转相机不转臂，上下楼梯时相机横切楼板）；现在 pitch 转枢轴、
	# 相机本地零偏移，臂沿视线反方向伸缩，楼梯间自动收臂不穿板。
	_spring = SpringArm3D.new()
	_spring.name = "CameraSpring"
	_spring.position = Vector3(0, EYE_HEIGHT, 0)
	_spring.spring_length = SPRING_LENGTH_OUT
	_spring.margin = 0.3
	add_child(_spring)
	camera = Camera3D.new()
	camera.name = "Camera"
	camera.position = Vector3.ZERO
	camera.fov = 68.0
	camera.near = 0.08
	camera.far = 1500.0
	_spring.add_child(camera)
	_avatar = Node3D.new()
	_avatar.name = "Avatar"
	add_child(_avatar)
	_avatar_tilt = Node3D.new()
	_avatar.add_child(_avatar_tilt)

func _ready() -> void:
	_spring.add_excluded_object(get_rid()) # 弹簧臂不撞自己胶囊
	_build_avatar()
	_contact = _make_contact_disc()
	add_child(_contact)
	_contact_ground_y = global_position.y
	_apply_view()
	camera.make_current()

## 设置出生点与初始朝向(仅开局调用;CR-22 传送走 teleport 不改重生点)。
## spawn_pos 为脚底位置（地面 y≈0）；yaw_deg：0 朝北(-Z)，90 朝东，180 朝南。
func setup(spawn_pos: Vector3, yaw_deg: float) -> void:
	_spawn_pos = spawn_pos
	_spawn_yaw_deg = yaw_deg
	_respawn()
	if is_inside_tree():
		camera.make_current()

## CR-22 传送:只移位置/朝向,不改出生点(掉出世界仍回开局出生点)。
## 固定第三人称臂长（校验截图人物近景 2.1m）；传 0 恢复室内/室外自动臂长。
func set_spring_length(length: float) -> void:
	_spring_override = maxf(length, 0.0)
	if _spring_override > 0.0 and _spring != null:
		_spring.spring_length = _spring_override

func teleport(pos: Vector3, yaw_deg: float) -> void:
	global_position = pos
	_snap_ground_offset()
	_pack_prev_valid = false # 传送后书包弹簧不按跳变位移甩动
	_contact_ground_y = pos.y
	velocity = Vector3.ZERO
	_clear_input_state()
	set_yaw_deg(yaw_deg)
	_pitch = 0.0
	_apply_rotation()
	if is_inside_tree():
		reset_physics_interpolation()

## CR-08 统一朝向入口:同步内部 _yaw 与节点旋转,禁止外部直写 rotation.y。
func set_yaw_deg(yaw_deg: float) -> void:
	_yaw = deg_to_rad(yaw_deg)
	_avatar_yaw = PI - _yaw # 主角朝向同步玩家前方，不慢慢转过来
	_apply_rotation()

func yaw_deg() -> float:
	return rad_to_deg(_yaw)

## CR-05 模态开关:关时释放全部按住状态,键盘轮询/事件/摇杆一并失效。
func set_input_enabled(enabled: bool) -> void:
	input_enabled = enabled
	if not enabled:
		release_input_state()

func set_joystick(j: VirtualJoystick) -> void:
	_joystick = j

## 第三/第一人称切换：第三人称相机挂弹簧臂（本地零偏移）+ 显示主角；
## 第一人称相机回眼高 + 隐藏主角（防遮挡/穿头）。
func set_third_person(enabled: bool) -> void:
	_third_person = enabled
	if is_inside_tree():
		_apply_view()

func is_third_person() -> bool:
	return _third_person

## 驾驶坐姿抑制书包（防穿座椅/靠背）：集成方上车 true、下车 false。
## 现有载具流程整节点隐藏玩家（player.visible=false）时书包亦随之隐藏，
## 本开关供坐姿仍显示主角的场景（如直升机/汽车第三人称骑手复用）调用。
func set_backpack_suppressed(suppressed: bool) -> void:
	_backpack_suppressed = suppressed
	if _pack_base != null:
		_pack_base.visible = not suppressed and _third_person
	_pack_prev_valid = false

## 室内判定（集成方按建筑 AABB 算）：室内缩短臂长，楼梯/走廊不顶墙。
func set_indoor(indoor: bool) -> void:
	_indoor = indoor

## 校服换装：0红白 1蓝黑。真实人物换 1024 校服贴图材质；Q 版重映射 body
## 网格 UV 到色板格；书包色随之区分；回退模式换躯干/袖子材质色。
func set_uniform(uniform: int) -> void:
	_uniform = clampi(uniform, 0, 1)
	if _realistic and _body_mesh != null:
		_body_mesh.material_override = _uniform_material(_uniform)
	elif _body_mesh != null and _body_src_mesh != null:
		var recolored := uniform_body_mesh(_uniform, _body_src_mesh)
		if recolored != null:
			_body_mesh.mesh = recolored
	if _backpack_mat != null: # 书包配色与校服搭：红白→深红+白点缀，蓝黑→藏青+蓝点缀
		_backpack_mat.albedo_color = Color.html("#8c2434") if _uniform == 0 \
				else Color.html("#21395e")
	if _backpack_trim_mi != null:
		_backpack_trim_mi.mesh = NPC._backpack_mesh(
			NPC._backpack_parts(_backpack_strap_depth, true), _backpack_colors(true))
	if not _pack_glb_mats.is_empty(): # GLB 书包换装改色
		var cols := _backpack_colors(false)
		for pair in [["main", cols[0]], ["trim", cols[1]], ["accent", cols[3]]]:
			if _pack_glb_mats.has(pair[0]):
				(_pack_glb_mats[pair[0]] as BaseMaterial3D).albedo_color = pair[1]
	for key in ["torso", "arm_l_mesh", "arm_r_mesh"]:
		if _fallback_limbs.has(key):
			var mi := _fallback_limbs[key] as MeshInstance3D
			(mi.material_override as StandardMaterial3D).albedo_color = \
					Color.html("#c62f2f") if _uniform == 0 else Color.html("#2b5ea7")

## 当前主角动画名（自测/诊断用；回退模式返回程序化状态名）。
func current_anim() -> String:
	return _cur_anim

func _apply_view() -> void:
	if _third_person:
		if camera.get_parent() != _spring:
			camera.reparent(_spring)
		camera.position = Vector3.ZERO # 本地零偏移，位置全由弹簧臂决定
		camera.rotation = Vector3.ZERO
		_avatar.visible = true
		if _pack_base != null:
			_pack_base.visible = not _backpack_suppressed
		if _contact != null:
			_contact.visible = true
	else:
		if camera.get_parent() != self:
			camera.reparent(self)
		camera.position = Vector3(0, EYE_HEIGHT, 0)
		_avatar.visible = false # 第一人称隐藏主角与书包（书包在骨骼下同隐）
		_pack_prev_valid = false
		if _contact != null:
			_contact.visible = false # 第一人称不留无主暗角
	_apply_rotation()

## G6 PBR 校服材质：与 npc.gd 同法，单贴图颜色分类生成粗糙度分区贴图。
static func _uniform_material(uniform: int) -> StandardMaterial3D:
	if _uniform_mats.has(uniform):
		return _uniform_mats[uniform]
	var m := StandardMaterial3D.new()
	m.albedo_texture = load(UNIFORM_TEXTURES[clampi(uniform, 0, 1)])
	m.metallic = 0.0
	m.metallic_specular = 0.42
	m.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
	m.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var rough := _roughness_texture(m.albedo_texture, 256)
	if rough != null:
		m.roughness = _wet_factor
		m.roughness_texture = rough
		m.set_meta("base_roughness", 1.0)
	else:
		m.roughness = 0.85 * _wet_factor
		m.set_meta("base_roughness", 0.85)
	_uniform_mats[uniform] = m
	return m

## 由 albedo 颜色近似分区生成粗糙度贴图（皮肤 0.52/布料 0.84~0.92/深色 0.78）。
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
			var rough := 0.90 # 布料默认哑光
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

## 脚下接触暗角圆盘（与 npc.gd 同法：共享渐变贴图+QuadMesh FACE_Y）。
func _make_contact_disc() -> MeshInstance3D:
	if _contact_mesh == null:
		_contact_mesh = QuadMesh.new()
		_contact_mesh.orientation = QuadMesh.FACE_Y
		_contact_mesh.size = Vector2(0.82, 1.02)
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
	mi.position.y = 0.035
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	return mi

## 当前位置地面视觉偏移目标值：室外查 campus 薄板注册表，入口斜坡/
## 建筑基座（碰撞面升至 0.35）随高度淡出防双抬；室内为饰面补偿。
func _ground_offset_target() -> float:
	if _indoor:
		return 0.03 if global_position.y < 1.0 else 0.012
	var off := Campus.ground_visual_offset(global_position.x, global_position.z)
	return off * (1.0 - smoothstep(0.2, 0.4, global_position.y))

func _snap_ground_offset() -> void:
	_ground_offset = _ground_offset_target()
	if _avatar != null:
		_avatar.position.y = _ground_offset

## 每帧平滑跟随目标偏移（跨薄板边缘约 0.1s 过渡，不跳变）；
## 起跳/飞行上升期保持起跳时偏移，模型不相对胶囊下沉；下落近地
## 提前对齐落点薄板，落地即贴面。
func _update_ground_offset(delta: float) -> void:
	var target := _ground_offset
	if _indoor or is_on_floor() or (velocity.y <= 0.5 and global_position.y < 0.6):
		target = _ground_offset_target()
	if absf(target - _ground_offset) < 0.0005:
		_ground_offset = target
	else:
		_ground_offset = lerpf(_ground_offset, target, 1.0 - exp(-14.0 * delta))
	_avatar.position.y = _ground_offset

## 接触暗角每帧更新：第三人称才显示；落地记地面高，跳跃/飞行圆盘留地面
## 并按离地高渐隐（>2.5m 隐藏）；0.5s 轮询天气调强度与衣物湿润度。
func _update_contact(delta: float) -> void:
	if _contact == null:
		return
	if is_on_floor():
		_contact_ground_y = global_position.y + _ground_offset
	_contact_poll -= delta
	if _contact_poll <= 0.0:
		_contact_poll = 0.5
		if _weather_node == null or not is_instance_valid(_weather_node):
			var scene := get_tree().current_scene
			_weather_node = scene.get_node_or_null("Weather") if scene != null else null
		if _weather_node != null:
			var wname := str(_weather_node.get("current"))
			var night := clampf(float(_weather_node.get("time_sky_dark")), 0.0, 1.0)
			var base := 0.32
			match wname:
				"cloudy": base = 0.32
				"rain": base = 0.24
				"storm": base = 0.22
				"snow": base = 0.28
			_contact_base_alpha = lerpf(base, 0.14, night)
			var factor := 1.0
			if wname == "rain" or wname == "storm":
				factor = 0.78
			elif wname == "snow":
				factor = 0.92
			if factor != _wet_factor:
				_wet_factor = factor
				for key in _uniform_mats:
					var m := _uniform_mats[key] as StandardMaterial3D
					m.roughness = float(m.get_meta("base_roughness", 1.0)) * factor
	var height := global_position.y - _contact_ground_y
	var fade := 1.0 - smoothstep(0.4, 2.5, height)
	_contact.visible = _third_person and fade > 0.01
	if _contact.visible:
		_contact.position.y = _contact_ground_y - global_position.y + 0.035
		_contact_mat.albedo_color.a = _contact_base_alpha * fade

## UAL1 瘦身动画共享库（与 npc.gd 同法：抽动画 GLB 的 AnimationPlayer 库）。
static func _shared_anim_library() -> AnimationLibrary:
	if _anim_tried:
		return _anim_library
	_anim_tried = true
	var scene: PackedScene = load(ANIM_PATH)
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
					if not anim_name.begins_with("Jump"):
						_anim_library.get_animation(anim_name).loop_mode = \
								Animation.LOOP_LINEAR
			break
		for c in n.get_children():
			stack.append(c)
	inst.free()
	return _anim_library

func _build_avatar() -> void:
	_realistic = str(ProjectSettings.get_setting("characters/model", "realistic")) \
			.strip_edges().to_lower() != "q"
	if _realistic and _build_avatar_realistic():
		set_uniform(_uniform)
		_play_anim("Idle")
		_build_accessories()
		return
	_realistic = false
	_build_avatar_q()

## 真实人物主角：高清网格 + 校服贴图 + 共享动画 + 程序化头发（基础包无发网格）。
func _build_avatar_realistic() -> bool:
	var scene: PackedScene = load(REALISTIC_MODEL)
	var lib := _shared_anim_library()
	if scene == null or lib == null:
		push_warning("Player: 真实人物模型/动画加载失败，回退 Q 版")
		return false
	var inst: Node3D = scene.instantiate()
	inst.name = "Model"
	inst.scale = Vector3.ONE * REALISTIC_SCALE
	inst.position.y = MODEL_FOOT_Y # 鞋底贴地（见文件头脚底校准）
	_avatar_tilt.add_child(inst)
	_model_inst = inst
	_model_scale = REALISTIC_SCALE
	_model_base_y = MODEL_FOOT_Y
	var skeleton: Skeleton3D = null
	var stack: Array = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Skeleton3D:
			skeleton = n as Skeleton3D
		if n is MeshInstance3D and n.name.begins_with("Super"):
			_body_mesh = n as MeshInstance3D
			_body_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		for c in n.get_children():
			stack.append(c)
	_skeleton = skeleton
	_anim_player = AnimationPlayer.new()
	_anim_player.name = "AnimPlayer"
	inst.add_child(_anim_player)
	_anim_player.add_animation_library("", lib)
	if skeleton != null:
		var attach := BoneAttachment3D.new()
		attach.bone_name = "Head"
		attach.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		skeleton.add_child(attach)
		var hair := MeshInstance3D.new()
		var hair_mesh := SphereMesh.new()
		hair_mesh.radius = 0.5
		hair_mesh.height = 1.0
		hair_mesh.radial_segments = 16
		hair_mesh.rings = 10
		hair.mesh = hair_mesh
		hair.scale = Vector3(0.21, 0.19, 0.24)
		hair.position = Vector3(0, 0.13, -0.002)
		var hair_mat := StandardMaterial3D.new()
		hair_mat.albedo_color = Color.html("#1c150f")
		hair_mat.roughness = 0.52 # G5 头发分区：比布料光滑但不塑料反光
		hair_mat.metallic_specular = 0.45
		hair.material_override = hair_mat
		attach.add_child(hair)
	return true

func _build_avatar_q() -> void:
	var scene: PackedScene = load(AVATAR_MODEL)
	if scene != null:
		var inst: Node3D = scene.instantiate()
		inst.name = "Model"
		inst.scale = Vector3.ONE * AVATAR_SCALE
		inst.position.y = MODEL_FOOT_Y_Q
		_model_inst = inst
		_model_scale = AVATAR_SCALE
		_model_base_y = MODEL_FOOT_Y_Q
		# 模型面朝 +Z，朝向层 _avatar_yaw 已把 +Z 对准移动方向，此处不再旋转
		_avatar_tilt.add_child(inst)
		var stack: Array = [inst]
		while not stack.is_empty():
			var n: Node = stack.pop_back()
			if n is Skeleton3D:
				_skeleton = n as Skeleton3D
			if n is MeshInstance3D and n.name == "body-mesh":
				_body_mesh = n as MeshInstance3D
				_body_src_mesh = _body_mesh.mesh
			if n is AnimationPlayer:
				_anim_player = n as AnimationPlayer
				for anim_name in ["idle", "walk", "sprint", "fall"]:
					if _anim_player.has_animation(anim_name):
						_anim_player.get_animation(anim_name).loop_mode = \
								Animation.LOOP_LINEAR
			for c in n.get_children():
				stack.append(c)
		if _anim_player == null:
			_avatar_tilt.remove_child(inst)
			inst.queue_free()
			_body_mesh = null
			_body_src_mesh = null
	if _anim_player == null:
		_build_avatar_fallback()
	else:
		set_uniform(_uniform)
		_play_anim("idle")
	_build_accessories()

## 书包配色（随校服）：trim_only=true 时主色类为 null（主色走材质单独网格）。
func _backpack_colors(trim_only: bool) -> Array:
	if _uniform == 0: # 红白校服：深红包+白点缀+藏青标牌
		return [null if trim_only else Color.html("#8c2434"), Color.html("#f0ece4"),
			Color.html("#23262b"), Color.html("#274b73"), Color.html("#3a7ca5"),
			Color.html("#c8ccd2")]
	# 蓝黑校服：藏青包+黑点缀+浅蓝标牌
	return [null if trim_only else Color.html("#21395e"), Color.html("#15181d"),
		Color.html("#23262b"), Color.html("#7fb2d9"), Color.html("#c0c8d0"),
		Color.html("#c8ccd2")]

## 与 NPC 同建模真实比例书包（部件表/合并网格复用 NPC 静态函数保证一致），
## BoneAttachment3D 绑 spine_02 随走跑动画 + 弹簧次级晃动；主色独立网格
## 供换装改色，点缀网格换装时重建。Q 版绑 torso 骨且保持真实尺寸
## （旧版 0.62m 大盒已废弃），程序化回退挂前倾层。第一人称随主角隐藏，
## 驾驶坐姿由 set_backpack_suppressed/整节点隐藏防穿模。
func _build_accessories() -> void:
	_backpack_mat = StandardMaterial3D.new()
	_backpack_mat.albedo_color = Color.html("#8c2434") if _uniform == 0 \
			else Color.html("#21395e")
	_backpack_mat.roughness = 0.88 # 书包尼龙布面
	_backpack_mat.metallic_specular = 0.35
	_backpack_mat.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
	var top_root := Vector3(0, 1.36, -0.13)
	_backpack_strap_depth = 0.245
	if not _realistic and _skeleton != null: # Q 版厚躯干：包后移、肩带加长
		top_root = Vector3(0, 1.36, -0.34)
		_backpack_strap_depth = 0.66
	elif not _realistic: # 程序化回退
		top_root = Vector3(0, 1.36, -0.14)
		_backpack_strap_depth = 0.275
	_pack_base = _spine_base(top_root)
	_pack_sway = Node3D.new()
	_pack_sway.name = "BackpackSway"
	_pack_base.add_child(_pack_sway)
	# 精细版 GLB 书包（真实人物肩带深度才适用，Q 版回退程序化）：
	# 挂同一绑骨基座+弹簧层，换装改复制材质色（见 set_uniform）。
	var glb_pack := NPC.blender_backpack(_backpack_colors(false),
		_backpack_strap_depth)
	if not glb_pack.is_empty():
		_pack_sway.add_child(glb_pack[0])
		_pack_glb_mats = glb_pack[1]
		_pack_base.visible = _third_person and not _backpack_suppressed
		_pack_prev_valid = false
		if _realistic:
			return
		# Q 版不会走到这里（strap_depth>0.4 已回退），防御性继续帽子段
	else:
		var parts := NPC._backpack_parts(_backpack_strap_depth, true)
		var main_mi := MeshInstance3D.new()
		main_mi.name = "BackpackMain"
		main_mi.mesh = NPC._backpack_mesh(parts,
			[_backpack_colors(false)[0], null, null, null, null, null])
		main_mi.material_override = _backpack_mat
		main_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_pack_sway.add_child(main_mi)
		_backpack_trim_mi = MeshInstance3D.new()
		_backpack_trim_mi.name = "BackpackTrim"
		_backpack_trim_mi.mesh = NPC._backpack_mesh(parts, _backpack_colors(true))
		var trim_mat := StandardMaterial3D.new()
		trim_mat.vertex_color_use_as_albedo = true
		trim_mat.roughness = 0.88
		trim_mat.metallic_specular = 0.35
		_backpack_trim_mi.material_override = trim_mat
		_pack_sway.add_child(_backpack_trim_mi)
	_pack_base.visible = _third_person and not _backpack_suppressed
	_pack_prev_valid = false
	if _realistic:
		return # 真实人物已有头发，不戴 Q 版大帽
	var cap_mat := StandardMaterial3D.new()
	cap_mat.albedo_color = Color.html("#173a6e")
	cap_mat.roughness = 0.88 # G5 帽布哑光
	cap_mat.metallic_specular = 0.35
	cap_mat.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
	var cap := MeshInstance3D.new()
	var cap_mesh := CylinderMesh.new()
	cap_mesh.top_radius = 0.52 # Q版头宽约1.15m，帽子须盖住头顶
	cap_mesh.bottom_radius = 0.58
	cap_mesh.height = 0.14
	cap_mesh.radial_segments = 14
	cap.mesh = cap_mesh
	cap.material_override = cap_mat
	cap.position = Vector3(0, 1.70, 0)
	_avatar_tilt.add_child(cap)
	var brim := MeshInstance3D.new()
	var brim_mesh := BoxMesh.new()
	brim_mesh.size = Vector3(0.62, 0.04, 0.34)
	brim.mesh = brim_mesh
	brim.material_override = cap_mat
	brim.position = Vector3(0, 1.64, 0.58) # 帽檐朝本地前方 +Z
	_avatar_tilt.add_child(brim)

## 脊柱骨基座（与 npc.gd _spine_base 同法）：BoneAttachment3D 拷贝骨骼
## 变换，基座按 rest 逆变换补偿轴向/枢轴并除以模型缩放保持真实尺寸；
## 无骨骼时挂前倾层。枢轴 top_root 为模型根空间肩高背部点。
func _spine_base(top_root: Vector3) -> Node3D:
	var base := Node3D.new()
	base.name = "BackpackBase"
	if _skeleton != null:
		var bone := -1
		for bone_name in ["spine_02", "spine_03", "Chest", "chest", "Spine",
				"spine_01", "torso"]:
			bone = _skeleton.find_bone(bone_name)
			if bone >= 0:
				break
		if bone >= 0:
			var attach := BoneAttachment3D.new()
			attach.name = "BackpackAttach"
			attach.bone_name = _skeleton.get_bone_name(bone)
			attach.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
			_skeleton.add_child(attach)
			var rest := _skeleton.get_bone_global_rest(bone)
			# 枢轴随模型脚底抬升一并上移（相对肩部位置不变）
			var desired := top_root / _model_scale
			var offset: Vector3 = rest.affine_inverse() * desired
			base.transform = Transform3D(
				rest.basis.inverse().orthonormalized().scaled(
					Vector3.ONE / _model_scale), offset)
			attach.add_child(base)
			return base
	base.position = top_root
	_avatar_tilt.add_child(base)
	return base

## 书包次级晃动（与 NPC 同参数）：枢轴世界加速度驱动弹簧-阻尼，
## 倾角钳制约 ±4°、沉浮 ±1.4cm；传送/显隐/第一人称切换时重置。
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

## 模型不可用时的程序化回退：盒子身体 + 肩/髋枢轴摆臂摆腿（姿态在 _process）。
func _build_avatar_fallback() -> void:
	var top := Color.html("#c62f2f") if _uniform == 0 else Color.html("#2b5ea7")
	var skin := Color.html("#f0c8a0")
	var dark := Color.html("#23262b")
	_fallback_limbs["torso"] = _fallback_part(_avatar_tilt,
			Vector3(0, 1.08, 0), Vector3(0.44, 0.58, 0.26), top)
	var head := _fallback_part(_avatar_tilt, Vector3(0, 1.55, 0),
			Vector3(0.3, 0.32, 0.3), skin)
	(head.material_override as StandardMaterial3D).roughness = 0.58 # G5 皮肤不油光
	for side in [-1.0, 1.0]:
		var tag := "l" if side < 0.0 else "r"
		var arm := Node3D.new()
		arm.position = Vector3(side * 0.29, 1.32, 0)
		_avatar_tilt.add_child(arm)
		_fallback_limbs["arm_" + tag] = arm
		_fallback_limbs["arm_" + tag + "_mesh"] = _fallback_part(arm,
				Vector3(0, -0.27, 0), Vector3(0.13, 0.54, 0.15), top)
		_fallback_part(arm, Vector3(0, -0.59, 0),
				Vector3(0.1, 0.11, 0.11), skin)
		var leg := Node3D.new()
		leg.position = Vector3(side * 0.12, 0.82, 0)
		_avatar_tilt.add_child(leg)
		_fallback_limbs["leg_" + tag] = leg
		_fallback_part(leg, Vector3(0, -0.36, 0),
				Vector3(0.16, 0.72, 0.19), dark)
		_fallback_part(leg, Vector3(0, -0.77, -0.04),
				Vector3(0.16, 0.09, 0.27), Color.WHITE)

func _fallback_part(parent: Node3D, pos: Vector3, size: Vector3,
		color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.88 # G5 回退布料哑光
	mat.metallic_specular = 0.35
	mat.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
	mat.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi

func _play_anim(anim_name: String) -> void:
	if _anim_player == null or _cur_anim == anim_name:
		return
	if not _anim_player.has_animation(anim_name):
		return
	_cur_anim = anim_name
	_anim_player.play(anim_name, 0.16) # 0.16s 交叉淡化，切换不跳变

## 主角动画/朝向/弹簧臂每帧更新（渲染帧，120 档下同样平滑）。
func _process(delta: float) -> void:
	_update_ground_offset(delta) # v0.2.1 脚贴视觉地面（第一人称也更新，切回即准）
	_update_contact(delta) # G6 接触暗角（第一人称内部隐藏）
	# 臂长平滑：室内目标更短；被墙/楼板顶住时按 hit length 收臂，
	# 避免 SpringArm 每帧硬缩的抖动（楼梯间穿板配合修复）。
	var base_len := _spring_override if _spring_override > 0.0 \
		else (SPRING_LENGTH_IN if _indoor else SPRING_LENGTH_OUT)
	var hit_len := _spring.get_hit_length()
	var target_len := base_len
	if hit_len < _spring.spring_length - 0.3:
		target_len = clampf(hit_len + 0.45, 1.3, base_len)
	_spring.spring_length = lerpf(_spring.spring_length, target_len,
			1.0 - exp(-7.0 * delta))
	if not _third_person:
		return
	# 臂被压到极短（贴墙/楼梯转角）时藏主角，防相机钻进身体
	_avatar.visible = _spring.get_hit_length() > 0.75
	var h_speed := Vector2(velocity.x, velocity.z).length()
	# 朝向平滑转向移动方向（模型 +Z 世界 yaw）；静止保持上次朝向
	if h_speed > 0.35:
		var desired := atan2(velocity.x, velocity.z)
		_avatar_yaw = lerp_angle(_avatar_yaw, desired,
				1.0 - exp(-10.0 * delta))
	_avatar.rotation.y = _avatar_yaw - rotation.y
	# 飞行/疾跑前倾（顶朝前方 -Z 为负角），空中更明显
	var lean := 0.0
	if flying:
		lean = clampf(h_speed * 0.016, 0.12, 0.55)
	elif not is_on_floor():
		lean = 0.14
	elif h_speed > 6.2:
		lean = 0.16
	_avatar_tilt.rotation.x = lerpf(_avatar_tilt.rotation.x, -lean,
			1.0 - exp(-6.0 * delta))
	# 脚底附加抬升：Sprint 蹬地鞋底下沉约 0.10m（比站立多约 0.05），
	# 疾跑平滑多抬 0.035（余下为蹬地脚尖自然压地感，不悬空）；Jog 多 0.005
	if _model_inst != null and _realistic:
		var extra_target := 0.0
		if _cur_anim == "Sprint":
			extra_target = 0.035
		elif _cur_anim == "Jog_Fwd":
			extra_target = 0.005
		_model_extra_y = lerpf(_model_extra_y, extra_target, 1.0 - exp(-8.0 * delta))
		_model_inst.position.y = _model_base_y + _model_extra_y
	if visible and not _backpack_suppressed:
		_update_pack_sway(delta)
	if _anim_player != null:
		var anim := "Idle" if _realistic else "idle"
		var speed_scale := 1.0
		if _realistic:
			# UAL1：步行 4.6m/s 已是慢跑速度，用 Jog_Fwd 防滑步
			if flying or not is_on_floor():
				anim = "Jump"
			elif h_speed > 6.2:
				anim = "Sprint"
				# G5 速度同步：Sprint 自然速度约 3.99m/s（脚骨极差量测），
				# 8m/s 需约 2.0 倍速才不滑步（旧除数 5.5 滑步约 27%）
				speed_scale = clampf(h_speed / 3.99, 0.9, 2.05)
			elif h_speed > 1.9:
				anim = "Jog_Fwd"
				speed_scale = clampf(h_speed / 3.06, 0.7, 1.6)
			elif h_speed > 0.35:
				anim = "Walk"
				speed_scale = clampf(h_speed / 1.19, 0.55, 1.65)
		else:
			if flying:
				anim = "fall" if velocity.y < -1.0 else "jump"
			elif not is_on_floor():
				anim = "jump" if velocity.y > 1.2 else "fall"
			elif h_speed > 6.2:
				anim = "sprint"
				speed_scale = clampf(h_speed / SPRINT_SPEED, 0.8, 1.25)
			elif h_speed > 0.35:
				anim = "walk"
				speed_scale = clampf(h_speed / 3.0, 0.55, 1.55)
		_play_anim(anim)
		_anim_player.speed_scale = speed_scale
	else:
		# 程序化回退摆臂摆腿：相位由距离驱动
		# G5 相位按距离驱动且与 NPC 程序化同系数 3.4rad/m（腿长约
		# 0.82m/摆幅 0.6rad 时支撑脚后扫速度≈地面速度，防滑步）
		_fallback_phase += h_speed * delta * 3.4
		var swing := sin(_fallback_phase) * clampf(h_speed / WALK_SPEED, 0.0, 1.0) * 0.6
		var air := not is_on_floor() or flying
		(_fallback_limbs["leg_l"] as Node3D).rotation.x = 0.5 if air else swing
		(_fallback_limbs["leg_r"] as Node3D).rotation.x = -0.35 if air else -swing
		(_fallback_limbs["arm_l"] as Node3D).rotation.x = -2.6 if flying else -swing * 0.85
		(_fallback_limbs["arm_r"] as Node3D).rotation.x = -2.6 if flying else swing * 0.85
		_cur_anim = "fly" if flying else ("air" if air else \
				("walk" if h_speed > 0.35 else "idle"))

## 校服换色：按骨骼分区重映射 body 网格 UV 到 colormap 色板格。
## 与 npc.gd _uniform_body_mesh 同法（骨骼序 1/2 腿 3 躯干 4/5 臂，
## 手 |x|>0.325 与脖子保留肤色）；主角只用 male-f，缓存按校服档。
static func uniform_body_mesh(uniform: int, src: Mesh) -> ArrayMesh:
	if _uniform_meshes.has(uniform):
		return _uniform_meshes[uniform]
	if src == null or src.get_surface_count() < 1:
		return null
	var arrays := src.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	if verts.is_empty() or uvs.size() != verts.size() \
			or bones.size() < verts.size() * 4:
		return null
	var white := Vector2(14.5 / 16.0, 12.5 / 16.0)
	var red := Vector2(14.5 / 16.0, 8.5 / 16.0)
	var blue := Vector2(0.5 / 16.0, 4.5 / 16.0)
	var navy := Vector2(2.5 / 16.0, 12.5 / 16.0)
	var black := Vector2(6.5 / 16.0, 12.5 / 16.0)
	var scheme: Array = [white, red, red, navy, white] if uniform == 0 \
			else [blue, blue, white, black, black]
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
					uv = scheme[2] if (p.z > 0.09 and p.y > 0.255 \
							and p.y < 0.295) else scheme[0]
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
	_uniform_meshes[uniform] = am
	return am

## 切换飞行/步行，返回切换后的状态。飞行时无重力，可升降；
## 切回步行时从当前高度自然下落。
## force=true 供集成方内部强制切换(驾驶互斥/传送落地),绕过模态开关。
func toggle_fly(force: bool = false) -> bool:
	if not input_enabled and not force:
		return flying
	flying = not flying
	if flying:
		motion_mode = MOTION_MODE_FLOATING
		velocity.y = 0.0
	else:
		motion_mode = MOTION_MODE_GROUNDED
		velocity.y = minf(velocity.y, 0.0)
	_btn_up = false
	_btn_down = false
	fly_changed.emit(flying)
	return flying

## 跳跃按钮：步行时跳跃（带 0.15s 输入缓冲）；飞行时向上窜升一下。
func press_jump() -> void:
	if not input_enabled:
		return
	if flying:
		velocity.y = maxf(velocity.y, FLY_SPEED * 0.4)
	else:
		_jump_buffer = 0.15

## 飞行升降按钮：dir=+1 上升、-1 下降，pressed 为按下/松开。
func set_vertical(dir: float, pressed: bool) -> void:
	if not input_enabled and pressed:
		return # 松开(pressed=false)永远放行,防升降卡住
	if dir > 0.0:
		_btn_up = pressed
	elif dir < 0.0:
		_btn_down = pressed

func _clear_input_state() -> void:
	_btn_up = false
	_btn_down = false
	_jump_buffer = 0.0
	_coyote = 0.0
	release_input_state()

func _respawn() -> void:
	# CR-22 重生清全部输入/运动状态:升降/跳跃缓冲/coyote/飞行
	if flying:
		flying = false
		motion_mode = MOTION_MODE_GROUNDED
		fly_changed.emit(false)
	_clear_input_state()
	global_position = _spawn_pos
	_snap_ground_offset()
	_contact_ground_y = _spawn_pos.y
	velocity = Vector3.ZERO
	# 传送/重生是瞬移：重置物理插值，避免一帧拉丝（官方 Node 文档建议）
	if is_inside_tree():
		reset_physics_interpolation()
	_yaw = deg_to_rad(_spawn_yaw_deg)
	_avatar_yaw = PI - _yaw
	_pitch = 0.0
	_apply_rotation()

func _apply_rotation() -> void:
	# Godot 前方为 -Z；rotation.y 取负使 _yaw 增大时朝东转（与罗盘方位一致）
	rotation.y = -_yaw
	if _third_person:
		# pitch 作用于弹簧臂枢轴：相机沿视线反方向升降环绕，不再原地俯仰穿板
		_spring.rotation.x = _pitch
		camera.rotation = Vector3.ZERO
	else:
		camera.rotation.x = _pitch

func _rotate_view(delta_px: Vector2, sensitivity: float) -> void:
	_yaw += delta_px.x * sensitivity
	var lo := PITCH_LIMIT_THIRD_MIN if _third_person else -PITCH_LIMIT
	var hi := PITCH_LIMIT_THIRD_MAX if _third_person else PITCH_LIMIT
	_pitch = clampf(_pitch - delta_px.y * sensitivity, lo, hi)
	_apply_rotation()

## 释放全部按住状态（模态打开/驾驶/失焦时由 HUD 或系统调用，防卡住）
func release_input_state() -> void:
	_look_touch = -1
	_mouse_looking = false
	_btn_up = false
	_btn_down = false

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		release_input_state()

func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled:
		return # CR-05 模态打开时 F/空格/鼠标/触摸转视角全挡
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and not key.echo:
			match key.physical_keycode:
				KEY_F:
					toggle_fly()
				KEY_SPACE:
					press_jump()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.device == InputEvent.DEVICE_ID_EMULATION:
			return # 触摸模拟的鼠标事件交给触摸分支，避免重复转视角
		if mb.button_index == MOUSE_BUTTON_LEFT and _look_touch == -1:
			_mouse_looking = mb.pressed
	elif event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		# 触摸模拟鼠标 device 恒为官方常量 DEVICE_ID_EMULATION(-1)，忽略之；
		# 触摸转视角进行中时也忽略真实鼠标移动，避免重复转视角
		if _mouse_looking and _look_touch == -1 \
				and motion.device != InputEvent.DEVICE_ID_EMULATION:
			_rotate_view(motion.relative, MOUSE_SENSITIVITY)
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			# 左半屏留给摇杆，右半屏拖动转视角；按钮区由 GUI 先消费，不会到这里
			var vp_w: float = get_viewport().get_visible_rect().size.x
			if _look_touch == -1 and touch.position.x > vp_w * 0.5:
				_look_touch = touch.index
				_mouse_looking = false # 清掉触摸模拟鼠标刚置的状态
		elif touch.index == _look_touch:
			_look_touch = -1 # 含 touch.canceled（pressed=false）：取消也释放
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _look_touch:
			_rotate_view(drag.relative, TOUCH_SENSITIVITY)

func _physics_process(delta: float) -> void:
	# ---- 输入方向：x 右正、y 前正，长度 ≤1（保留摇杆模拟量） ----
	var move := Vector2.ZERO
	# CR-05 模态打开时键盘+摇杆都不产生移动(重力/贴地仍照常结算)
	if input_enabled:
		if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
			move.y += 1.0
		if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
			move.y -= 1.0
		if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
			move.x += 1.0
		if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
			move.x -= 1.0
		if _joystick != null:
			move.x += _joystick.value.x
			move.y += -_joystick.value.y # 摇杆 y 向下为正，前推为负
	if move.length() > 1.0:
		move = move.normalized()
	# CR-18 疾跑:Shift 或触屏摇杆推满(>0.92)自动疾跑
	var sprint: bool = input_enabled and (Input.is_physical_key_pressed(KEY_SHIFT) \
			or (_joystick != null and _joystick.value.length() > 0.92))

	# 朝向的水平前后/左右（飞行也保持水平移动，高度由升降控制）
	var forward := Vector3(sin(_yaw), 0, -cos(_yaw))
	var right := Vector3(cos(_yaw), 0, sin(_yaw))
	var wish: Vector3 = right * move.x + forward * move.y

	var speed: float
	if flying:
		speed = FLY_SPRINT_SPEED if sprint else FLY_SPEED
	else:
		speed = SPRINT_SPEED if sprint else WALK_SPEED
	var target_h: Vector3 = wish * speed
	var rate: float = 10.0 if (flying or is_on_floor()) else 2.5
	var blend: float = 1.0 - exp(-rate * delta)
	velocity.x = lerpf(velocity.x, target_h.x, blend)
	velocity.z = lerpf(velocity.z, target_h.z, blend)

	if flying:
		var v_in: float = 0.0
		if input_enabled and (_btn_up or Input.is_physical_key_pressed(KEY_SPACE) \
				or Input.is_physical_key_pressed(KEY_E)):
			v_in += 1.0
		if input_enabled and (_btn_down or Input.is_physical_key_pressed(KEY_CTRL) \
				or Input.is_physical_key_pressed(KEY_C) \
				or Input.is_physical_key_pressed(KEY_Q)):
			v_in -= 1.0
		var target_y: float = v_in * speed * FLY_VERTICAL_RATIO
		velocity.y = lerpf(velocity.y, target_y, 1.0 - exp(-8.0 * delta))
	else:
		_jump_buffer = maxf(_jump_buffer - delta, 0.0)
		if is_on_floor():
			_coyote = 0.12
		else:
			_coyote = maxf(_coyote - delta, 0.0)
		if _jump_buffer > 0.0 and (is_on_floor() or _coyote > 0.0):
			velocity.y = JUMP_VELOCITY
			_jump_buffer = 0.0
			_coyote = 0.0
		elif is_on_floor():
			if velocity.y < 0.0:
				velocity.y = -1.5 # 贴地，保证下坡/台阶不飘
		else:
			velocity.y = maxf(velocity.y - GRAVITY * delta, -MAX_FALL_SPEED)

	move_and_slide()

	# ---- 世界边界与掉出保护 ----
	var pos: Vector3 = global_position
	pos.x = clampf(pos.x, -WORLD_LIMIT, WORLD_LIMIT)
	pos.z = clampf(pos.z, -WORLD_LIMIT, WORLD_LIMIT)
	if pos.y > MAX_HEIGHT:
		pos.y = MAX_HEIGHT
		velocity.y = minf(velocity.y, 0.0)
	global_position = pos
	if pos.y < -15.0:
		_respawn()

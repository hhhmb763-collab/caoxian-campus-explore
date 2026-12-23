class_name VehicleDriver
extends Node3D
## 载具驾驶人物（真实比例，统一三载具）：高清主角模型
## （quaternius_player_male，14.3k 面）+ 1024 校服贴图 + 程序化头发 +
## 真实比例书包（绑 spine_02，与主角/NPC 同建模），UAL1 共享动画
## Driving（电驴/汽车）/ Sitting_Idle（直升机）。模型加载失败回退
## 真实比例程序化坐姿人（非 Q 版大头）。
##
## 本地坐标 = 主角模型空间：面朝 +Z、原点在脚底地面、坐姿 pelvis 约
## (0, 0.51, -0.29)、头约 (0, 1.13, -0.33)、手默认 (±0.19, 0.87, 0)
## （0.945 缩放实测骨骼位）。载具负责把本节点摆到座位并旋转朝向
## （车头 -Z 的载具 rotation.y = PI，车头 +Z 的汽车 rotation.y = 0）。
##
## 接口：
##   setup(uniform, pose_kind)   pose_kind: "ebike"/"car"/"heli"
##   set_uniform(uniform)        0 红白（红身白袖）/ 1 蓝黑（蓝身黑袖）
##   set_pose(pose_kind)         切姿态动画与默认前倾角
##   set_backpack_visible(bool)  电驴显示；汽车/直升机隐藏防穿靠背
##   set_lean_deg(deg)           躯干前倾（脊柱骨 override，头随躯干）
##   set_hand_targets(l, r)      双手目标（本节点本地坐标），双臂两骨 IK
##   set_hand_targets_vehicle(l, r)  双手目标（父节点/载具本地坐标）
##   build_fp_arms(parent)       第一人称手臂组（挂载具内饰/车把组）
##   update_fp_arms(ls, le, lh, rs, re, rh)  FP 肩/肘/手点（fp 父节点坐标）
##   set_fp_arms_visible(bool)
## 显隐由载具管理：驾驶第三人称 visible=true，第一人称隐藏本节点、
## 只显示 FP 手臂，下车全隐藏。校服默认红白，集成方 set_uniform 同步。

const MODEL_PATH := "res://assets/models/quaternius_player_male.glb"
const ANIM_PATH := "res://assets/models/quaternius_animations.glb"
const MODEL_SCALE := 0.945 ## 与主角一致：1.82m 原高 -> 约 1.72m
const UNIFORM_TEXTURES: Array[String] = [
	"res://assets/textures/character_player_male_redwhite_1024.jpg",
	"res://assets/textures/character_player_male_blueblack_1024.jpg",
]
const POSE_ANIM := {"ebike": "Driving", "car": "Driving", "heli": "Sitting_Idle"}
const POSE_LEAN := {"ebike": 30.0, "car": 6.0, "heli": 10.0} ## 度；电驴 30°+座位前移才够把（25° 右手差 6cm，量测）

var _uniform: int = 0
var _pose_kind: String = "car"
var _lean_deg: float = 6.0
var _backpack_visible: bool = true
var _built: bool = false
var _realistic: bool = false

var _skeleton: Skeleton3D
var _anim: AnimationPlayer
var _body_mesh: MeshInstance3D
var _pack_base: Node3D
var _pack_mat: StandardMaterial3D
var _pack_trim_mi: MeshInstance3D
var _pack_glb_mats: Dictionary = {} # 精细版 GLB 书包复制材质（换装改色）
var _hand_target_l := Vector3(0.19, 0.87, 0.0)
var _hand_target_r := Vector3(-0.19, 0.87, 0.0)
var _has_hand_targets: bool = false

# 回退程序化人
var _fallback_root: Node3D
var _fallback_upper: Node3D
var _fallback_pack: Node3D
var _fallback_torso_mi: MeshInstance3D
var _fallback_arm_segs: Array[MeshInstance3D] = []

# FP 手臂（真实比例：上臂/前臂/袖口/手，袖色随校服）
var _fp_root: Node3D
var _fp_segs: Dictionary = {} ## 名字 -> MeshInstance3D
var _sleeve_mat: StandardMaterial3D
var _cuff_mat: StandardMaterial3D
var _skin_mat: StandardMaterial3D

static var _anim_library: AnimationLibrary
static var _anim_tried: bool = false
static var _seg_meshes: Dictionary = {} ## 半径键 -> CylinderMesh（高 1，轴 Y）
static var _sphere_mesh: SphereMesh
static var _box_mesh: BoxMesh

func setup(uniform: int, pose_kind: String) -> void:
	_uniform = clampi(uniform, 0, 1)
	_pose_kind = pose_kind if POSE_ANIM.has(pose_kind) else "car"
	_lean_deg = float(POSE_LEAN[_pose_kind])
	if is_inside_tree():
		_ensure_built()
		_apply_uniform()
		_play_pose()

func _ready() -> void:
	process_priority = 100 # 在 AnimationPlayer（默认 0）之后套前倾/IK override
	_ensure_built()
	_apply_uniform()
	_play_pose()
	visibility_changed.connect(_on_visibility_changed)
	_on_visibility_changed()

func _on_visibility_changed() -> void:
	if _anim != null:
		_anim.active = is_visible_in_tree()

func set_uniform(uniform: int) -> void:
	_uniform = clampi(uniform, 0, 1)
	if _built:
		_apply_uniform()

func set_pose(pose_kind: String) -> void:
	_pose_kind = pose_kind if POSE_ANIM.has(pose_kind) else "car"
	_lean_deg = float(POSE_LEAN[_pose_kind])
	if _built:
		_play_pose()
		_refresh_fallback_pose()

func set_backpack_visible(on: bool) -> void:
	_backpack_visible = on
	if _pack_base != null:
		_pack_base.visible = on
	if _fallback_pack != null:
		_fallback_pack.visible = on

func set_lean_deg(deg: float) -> void:
	_lean_deg = clampf(deg, -5.0, 40.0)
	_refresh_fallback_pose()

## 双手目标（本节点本地坐标，面朝 +Z，左手 x 为正）。
func set_hand_targets(left: Vector3, right: Vector3) -> void:
	_hand_target_l = left
	_hand_target_r = right
	_has_hand_targets = true
	_refresh_fallback_pose()

## 双手目标（父节点坐标，如载具本地）：按本节点在父节点中的
## 位置/朝向换算，载具只管给握把/方向盘/操纵杆的实际位置。
func set_hand_targets_vehicle(left: Vector3, right: Vector3) -> void:
	var inv := Transform3D(Basis(Vector3.UP, rotation.y), position).affine_inverse()
	set_hand_targets(inv * left, inv * right)

func _ensure_built() -> void:
	if _built:
		return
	_built = true
	# G5 分区：校服布料哑光、皮肤自然不油光（与主角粗糙度分区一致）
	_sleeve_mat = StandardMaterial3D.new()
	_sleeve_mat.roughness = 0.88
	_sleeve_mat.metallic_specular = 0.35
	_sleeve_mat.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
	_cuff_mat = StandardMaterial3D.new()
	_cuff_mat.roughness = 0.88
	_cuff_mat.metallic_specular = 0.35
	_cuff_mat.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
	_skin_mat = StandardMaterial3D.new()
	_skin_mat.albedo_color = Color.html("#e8b48c")
	_skin_mat.roughness = 0.58
	_skin_mat.metallic_specular = 0.38
	_skin_mat.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
	if not _build_realistic():
		_build_fallback()
	set_backpack_visible(_backpack_visible)

## 高清主角模型 + 共享动画 + 头发 + 绑骨书包（与 player.gd 同法）。
func _build_realistic() -> bool:
	var scene: PackedScene = load(MODEL_PATH)
	var lib := _shared_anim_library()
	if scene == null or lib == null:
		push_warning("VehicleDriver: 真实人物模型/动画加载失败，回退程序化坐姿人")
		return false
	var inst: Node3D = scene.instantiate()
	inst.name = "DriverModel"
	inst.scale = Vector3.ONE * MODEL_SCALE
	add_child(inst)
	var stack: Array = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Skeleton3D:
			_skeleton = n as Skeleton3D
		if n is MeshInstance3D and n.name.begins_with("Super"):
			_body_mesh = n as MeshInstance3D
			_body_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		for c in n.get_children():
			stack.append(c)
	if _skeleton == null or _body_mesh == null:
		inst.queue_free()
		_skeleton = null
		_body_mesh = null
		return false
	_anim = AnimationPlayer.new()
	_anim.name = "DriverAnim"
	inst.add_child(_anim)
	_anim.add_animation_library("", lib)
	# 头发（基础包无发网格，与主角同款发盖挂 Head 骨）
	var attach := BoneAttachment3D.new()
	attach.bone_name = "Head"
	attach.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_skeleton.add_child(attach)
	var hair := MeshInstance3D.new()
	hair.mesh = _shared_sphere()
	hair.scale = Vector3(0.21, 0.19, 0.24)
	hair.position = Vector3(0, 0.13, -0.002)
	var hair_mat := StandardMaterial3D.new()
	hair_mat.albedo_color = Color.html("#1c150f")
	hair_mat.roughness = 0.52
	hair_mat.metallic_specular = 0.45
	hair.material_override = hair_mat
	attach.add_child(hair)
	_build_backpack()
	_realistic = true
	return true

## 真实比例书包绑 spine_02（部件表/合并网格复用 NPC 静态函数，
## 配色与主角一致随校服区分），坐姿随躯干前倾运动。
func _build_backpack() -> void:
	_pack_mat = StandardMaterial3D.new()
	_pack_mat.roughness = 0.88
	_pack_mat.metallic_specular = 0.35
	_pack_base = _spine_base(Vector3(0, 1.36, -0.13))
	# 精细版 GLB 书包挂同一绑骨基座，换装改复制材质色
	var glb_pack := NPC.blender_backpack(_backpack_colors(false), 0.245)
	if not glb_pack.is_empty():
		_pack_base.add_child(glb_pack[0])
		_pack_glb_mats = glb_pack[1]
		return
	var parts := NPC._backpack_parts(0.245, true)
	var main_mi := MeshInstance3D.new()
	main_mi.name = "BackpackMain"
	main_mi.mesh = NPC._backpack_mesh(parts,
			[_backpack_colors(false)[0], null, null, null, null, null])
	main_mi.material_override = _pack_mat
	main_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_pack_base.add_child(main_mi)
	_pack_trim_mi = MeshInstance3D.new()
	_pack_trim_mi.name = "BackpackTrim"
	_pack_trim_mi.mesh = NPC._backpack_mesh(parts, _backpack_colors(true))
	var trim_mat := StandardMaterial3D.new()
	trim_mat.vertex_color_use_as_albedo = true
	trim_mat.roughness = 0.88
	trim_mat.metallic_specular = 0.35
	_pack_trim_mi.material_override = trim_mat
	_pack_base.add_child(_pack_trim_mi)

func _backpack_colors(trim_only: bool) -> Array:
	if _uniform == 0: # 红白校服：深红包+白点缀+藏青标牌（与主角一致）
		return [null if trim_only else Color.html("#8c2434"), Color.html("#f0ece4"),
			Color.html("#23262b"), Color.html("#274b73"), Color.html("#3a7ca5"),
			Color.html("#c8ccd2")]
	return [null if trim_only else Color.html("#21395e"), Color.html("#15181d"),
		Color.html("#23262b"), Color.html("#7fb2d9"), Color.html("#c0c8d0"),
		Color.html("#c8ccd2")]

## 脊柱骨基座（与 player.gd/npc.gd 同法）：rest 逆变换补偿，
## 静止时枢轴落在 top_root（本地肩高背部点），尺寸保持真实米制。
func _spine_base(top_root: Vector3) -> Node3D:
	var base := Node3D.new()
	base.name = "BackpackBase"
	var bone := -1
	for bone_name in ["spine_02", "spine_03", "spine_01"]:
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
		var offset: Vector3 = rest.affine_inverse() * (top_root / MODEL_SCALE)
		base.transform = Transform3D(
				rest.basis.inverse().orthonormalized().scaled(
					Vector3.ONE / MODEL_SCALE), offset)
		attach.add_child(base)
		return base
	base.position = top_root
	add_child(base)
	return base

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

func _play_pose() -> void:
	if _anim == null:
		return
	var anim_name: String = POSE_ANIM[_pose_kind]
	if not _anim.has_animation(anim_name):
		anim_name = "Sitting_Idle" if _anim.has_animation("Sitting_Idle") else ""
	if anim_name != "" and _anim.current_animation != anim_name:
		_anim.play(anim_name, 0.15)

func _apply_uniform() -> void:
	# 袖色随校服贴图：红白=白身红袖，蓝黑=黑身蓝袖（袖口反色点缀）
	if _sleeve_mat != null:
		_sleeve_mat.albedo_color = Color.html("#c62f2f") if _uniform == 0 \
				else Color.html("#2b5ea7")
	if _cuff_mat != null:
		_cuff_mat.albedo_color = Color.html("#f0ece4") if _uniform == 0 \
				else Color.html("#23262b")
	if _body_mesh != null:
		_body_mesh.material_override = _uniform_material(_uniform)
	if _pack_mat != null:
		_pack_mat.albedo_color = _backpack_colors(false)[0]
	if _pack_trim_mi != null:
		_pack_trim_mi.mesh = NPC._backpack_mesh(
				NPC._backpack_parts(0.245, true), _backpack_colors(true))
	if not _pack_glb_mats.is_empty():
		var cols := _backpack_colors(false)
		for pair in [["main", cols[0]], ["trim", cols[1]], ["accent", cols[3]]]:
			if _pack_glb_mats.has(pair[0]):
				(_pack_glb_mats[pair[0]] as BaseMaterial3D).albedo_color = pair[1]
	if _fallback_torso_mi != null:
		(_fallback_torso_mi.material_override as StandardMaterial3D).albedo_color = \
				Color.html("#f0ece4") if _uniform == 0 else Color.html("#23262b")
	if _fallback_pack != null:
		for child in _fallback_pack.get_children():
			if child is MeshInstance3D and child.name == "PackMain":
				((child as MeshInstance3D).material_override as StandardMaterial3D) \
						.albedo_color = _backpack_colors(false)[0]

## 与主角同一共享校服材质：皮肤/布料粗糙度分区贴图 + 雨天湿润
## 乘数由 player.gd 统一维护，驾驶员不再是平粗糙度 0.84。
static func _uniform_material(uniform: int) -> StandardMaterial3D:
	return Player._uniform_material(clampi(uniform, 0, 1))

## 每帧在动画之后套躯干前倾 + 双臂 IK（骨骼 global pose override，
## 同帧读位即时生效已实测）。隐藏时不跑，动画亦暂停省性能。
func _process(_delta: float) -> void:
	if not _realistic or _skeleton == null or not is_visible_in_tree():
		return
	_skeleton.clear_bones_global_pose_override()
	if absf(_lean_deg) > 0.1:
		var spine := _skeleton.find_bone("spine_01")
		if spine >= 0:
			var gt := _skeleton.get_bone_global_pose(spine)
			_skeleton.set_bone_global_pose_override(spine, Transform3D(
					Basis(Vector3.RIGHT, deg_to_rad(_lean_deg)) * gt.basis,
					gt.origin), 1.0, true)
	if _has_hand_targets:
		_ik_arm("l", _hand_target_l / MODEL_SCALE)
		_ik_arm("r", _hand_target_r / MODEL_SCALE)

## 两骨 IK：肩固定，肘按原弯曲平面解算，手精确落到目标（超距钳制伸直）。
## target 为骨骼空间坐标（未缩放）。override 旋转上臂/前臂 global basis，
## 子骨骼（手/手指）随之跟随。
func _ik_arm(side: String, target: Vector3) -> void:
	var upper := _skeleton.find_bone("upperarm_" + side)
	var lower := _skeleton.find_bone("lowerarm_" + side)
	var hand := _skeleton.find_bone("hand_" + side)
	if upper < 0 or lower < 0 or hand < 0:
		return
	var s_pos: Vector3 = _skeleton.get_bone_global_pose(upper).origin
	var e_pos: Vector3 = _skeleton.get_bone_global_pose(lower).origin
	var h_pos: Vector3 = _skeleton.get_bone_global_pose(hand).origin
	var l1 := s_pos.distance_to(e_pos)
	var l2 := e_pos.distance_to(h_pos)
	if l1 < 0.001 or l2 < 0.001:
		return
	var to_target := target - s_pos
	var dist := clampf(to_target.length(), 0.05, (l1 + l2) * 0.999)
	var dir := to_target.normalized()
	var a := (l1 * l1 - l2 * l2 + dist * dist) / (2.0 * dist)
	var h := sqrt(maxf(l1 * l1 - a * a, 0.0))
	var bend: Vector3 = (e_pos - s_pos) - dir * (e_pos - s_pos).dot(dir)
	if bend.length() < 0.001:
		bend = Vector3.DOWN - dir * Vector3.DOWN.dot(dir)
	bend = bend.normalized()
	var e_new := s_pos + dir * a + bend * h
	var t_clamped := s_pos + dir * dist
	var q1 := Quaternion((e_pos - s_pos).normalized(), (e_new - s_pos).normalized())
	var ug := _skeleton.get_bone_global_pose(upper)
	_skeleton.set_bone_global_pose_override(upper,
			Transform3D(Basis(q1) * ug.basis, ug.origin), 1.0, true)
	var e2: Vector3 = _skeleton.get_bone_global_pose(lower).origin
	var h2: Vector3 = _skeleton.get_bone_global_pose(hand).origin
	if h2.distance_to(e2) < 0.001 or t_clamped.distance_to(e2) < 0.001:
		return
	var q2 := Quaternion((h2 - e2).normalized(), (t_clamped - e2).normalized())
	var lg := _skeleton.get_bone_global_pose(lower)
	_skeleton.set_bone_global_pose_override(lower,
			Transform3D(Basis(q2) * lg.basis, lg.origin), 1.0, true)

# ---------------------------------------------------------------- FP 手臂
## 第一人称手臂组：上臂+前臂（校服袖）+袖口+手，挂到载具内饰/车把组，
## 坐标用父节点本地系。真实比例（上臂约 0.24m、前臂约 0.23m、手约 0.17m）。
func build_fp_arms(parent: Node3D) -> Node3D:
	_ensure_built()
	if _fp_root != null and is_instance_valid(_fp_root):
		_fp_root.reparent(parent)
		return _fp_root
	_fp_root = Node3D.new()
	_fp_root.name = "FpArms"
	_fp_root.visible = false
	parent.add_child(_fp_root)
	for side in ["l", "r"]:
		_fp_segs[side + "_upper"] = _segment(_fp_root, 0.052, 0.045, _sleeve_mat)
		_fp_segs[side + "_fore"] = _segment(_fp_root, 0.042, 0.035, _sleeve_mat)
		_fp_segs[side + "_cuff"] = _segment(_fp_root, 0.044, 0.044, _cuff_mat)
		var hand := MeshInstance3D.new()
		hand.mesh = _shared_sphere()
		hand.material_override = _skin_mat
		hand.scale = Vector3(0.08, 0.045, 0.16)
		_fp_root.add_child(hand)
		_fp_segs[side + "_hand"] = hand
	return _fp_root

func set_fp_arms_visible(on: bool) -> void:
	if _fp_root != null:
		_fp_root.visible = on

## 肩/肘/手三点定一臂（父节点本地坐标），载具每帧或转向时调用。
func update_fp_arms(l_shoulder: Vector3, l_elbow: Vector3, l_hand: Vector3,
		r_shoulder: Vector3, r_elbow: Vector3, r_hand: Vector3) -> void:
	if _fp_root == null:
		return
	_pose_fp_arm("l", l_shoulder, l_elbow, l_hand)
	_pose_fp_arm("r", r_shoulder, r_elbow, r_hand)

func _pose_fp_arm(side: String, shoulder: Vector3, elbow: Vector3,
		hand: Vector3) -> void:
	_place_segment(_fp_segs[side + "_upper"], shoulder, elbow)
	_place_segment(_fp_segs[side + "_fore"], elbow, hand)
	_place_segment(_fp_segs[side + "_cuff"],
			elbow.lerp(hand, 0.84), elbow.lerp(hand, 0.96))
	var hand_mi := _fp_segs[side + "_hand"] as MeshInstance3D
	hand_mi.position = hand
	var dir := (hand - elbow).normalized()
	if dir.length() > 0.5:
		# 手长轴（本地 Z）对齐前臂方向，握姿自然延伸
		hand_mi.basis = Basis.looking_at(dir, Vector3.UP) \
				* Basis.from_scale(Vector3(0.08, 0.045, 0.16))

# ---------------------------------------------------------------- 回退人
## 真实比例程序化坐姿人（模型/动画缺失时）：头身比约 1:7，
## 躯干前倾、手臂伸向手目标、双腿前伸屈膝、书包在背。
func _build_fallback() -> void:
	_fallback_root = Node3D.new()
	_fallback_root.name = "FallbackDriver"
	add_child(_fallback_root)
	var pants := _flat_mat(Color.html("#23262b"), 0.93, 0.30)
	var shoe := _flat_mat(Color.html("#1c1e22"), 0.80, 0.38)
	var hair_mat := _flat_mat(Color.html("#1c150f"), 0.52, 0.45)
	# 双腿：大腿前伸、小腿下垂、鞋朝前（与 Driving 骨骼位一致量级）
	for side in [-1.0, 1.0]:
		var hip := Vector3(side * 0.11, 0.53, -0.29)
		var knee := Vector3(side * 0.20, 0.50, 0.09)
		var ankle := Vector3(side * 0.19, 0.07, 0.10)
		_place_segment(_segment(_fallback_root, 0.078, 0.062, pants), hip, knee)
		_place_segment(_segment(_fallback_root, 0.056, 0.042, pants), knee, ankle)
		var shoe_mi := MeshInstance3D.new()
		shoe_mi.mesh = _shared_box()
		shoe_mi.material_override = shoe
		shoe_mi.scale = Vector3(0.10, 0.07, 0.26)
		shoe_mi.position = Vector3(side * 0.19, 0.035, 0.17)
		_fallback_root.add_child(shoe_mi)
	# 上身组（枢轴 pelvis，前倾旋转）：躯干/头/头发/书包
	_fallback_upper = Node3D.new()
	_fallback_upper.position = Vector3(0, 0.51, -0.29)
	_fallback_root.add_child(_fallback_upper)
	_fallback_torso_mi = MeshInstance3D.new()
	_fallback_torso_mi.mesh = _shared_box()
	_fallback_torso_mi.material_override = _flat_mat(Color.html("#f0ece4"))
	_fallback_torso_mi.scale = Vector3(0.40, 0.58, 0.24)
	_fallback_torso_mi.position = Vector3(0, 0.31, -0.03)
	_fallback_torso_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_fallback_upper.add_child(_fallback_torso_mi)
	var neck := _segment(_fallback_upper, 0.05, 0.05, _skin_mat)
	_place_segment(neck, Vector3(0, 0.56, -0.03), Vector3(0, 0.68, -0.02))
	var head := MeshInstance3D.new()
	head.mesh = _shared_sphere()
	head.material_override = _skin_mat
	head.scale = Vector3(0.20, 0.24, 0.22)
	head.position = Vector3(0, 0.79, -0.01)
	_fallback_upper.add_child(head)
	var hair := MeshInstance3D.new()
	hair.mesh = _shared_sphere()
	hair.material_override = hair_mat
	hair.scale = Vector3(0.215, 0.17, 0.235)
	hair.position = Vector3(0, 0.87, -0.035)
	_fallback_upper.add_child(hair)
	_fallback_pack = Node3D.new()
	_fallback_upper.add_child(_fallback_pack)
	var pack_main := MeshInstance3D.new()
	pack_main.name = "PackMain"
	pack_main.mesh = _shared_box()
	pack_main.material_override = _flat_mat(Color.html("#8c2434"))
	pack_main.scale = Vector3(0.29, 0.42, 0.13)
	pack_main.position = Vector3(0, 0.34, -0.22)
	_fallback_pack.add_child(pack_main)
	var pack_pocket := MeshInstance3D.new()
	pack_pocket.mesh = _shared_box()
	pack_pocket.material_override = _flat_mat(Color.html("#23262b"))
	pack_pocket.scale = Vector3(0.19, 0.20, 0.04)
	pack_pocket.position = Vector3(0, 0.26, -0.30)
	_fallback_pack.add_child(pack_pocket)
	# 双臂（根空间，伸向手目标，肘部下沉外张）
	for i in 4:
		_fallback_arm_segs.append(_segment(_fallback_root,
				0.058 if i % 2 == 0 else 0.047,
				0.050 if i % 2 == 0 else 0.039, _sleeve_mat))
	_refresh_fallback_pose()
	_apply_uniform()

func _refresh_fallback_pose() -> void:
	if _fallback_root == null:
		return
	_fallback_upper.rotation.x = deg_to_rad(_lean_deg)
	# 肩点随前倾（枢轴 pelvis 处旋转肩偏移）
	var lean_basis := Basis(Vector3.RIGHT, deg_to_rad(_lean_deg))
	var pivot := Vector3(0, 0.51, -0.29)
	var targets := [_hand_target_l, _hand_target_r]
	for i in 2:
		var side := 1.0 if i == 0 else -1.0
		var shoulder: Vector3 = pivot + lean_basis * Vector3(side * 0.21, 0.48, -0.05)
		var hand: Vector3 = targets[i]
		var elbow: Vector3 = shoulder.lerp(hand, 0.5) \
				+ Vector3(side * 0.07, -0.13, -0.03)
		_place_segment(_fallback_arm_segs[i * 2], shoulder, elbow)
		_place_segment(_fallback_arm_segs[i * 2 + 1], elbow, hand)

# ---------------------------------------------------------------- 共享件
static func _flat_mat(c: Color, roughness: float = 0.88,
		specular: float = 0.35) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = roughness
	m.metallic_specular = specular
	m.diffuse_mode = BaseMaterial3D.DIFFUSE_BURLEY
	return m

static func _shared_sphere() -> SphereMesh:
	if _sphere_mesh == null:
		_sphere_mesh = SphereMesh.new()
		_sphere_mesh.radius = 0.5
		_sphere_mesh.height = 1.0
		_sphere_mesh.radial_segments = 16
		_sphere_mesh.rings = 10
	return _sphere_mesh

static func _shared_box() -> BoxMesh:
	if _box_mesh == null:
		_box_mesh = BoxMesh.new()
		_box_mesh.size = Vector3.ONE
	return _box_mesh

## 两点间圆柱段（半径烘焙进网格、长度靠 scale.y），手臂/腿共用。
func _segment(parent: Node3D, r_top: float, r_bottom: float,
		mat: Material) -> MeshInstance3D:
	var key := "%.3f_%.3f" % [r_top, r_bottom]
	if not _seg_meshes.has(key):
		var cyl := CylinderMesh.new()
		cyl.top_radius = r_top
		cyl.bottom_radius = r_bottom
		cyl.height = 1.0
		cyl.radial_segments = 12
		_seg_meshes[key] = cyl
	var mi := MeshInstance3D.new()
	mi.mesh = _seg_meshes[key]
	mi.material_override = mat
	parent.add_child(mi)
	return mi

func _place_segment(mi: MeshInstance3D, a: Vector3, b: Vector3) -> void:
	var dir := b - a
	var len := dir.length()
	if len < 0.001:
		mi.visible = false
		return
	mi.visible = true
	mi.position = (a + b) * 0.5
	mi.basis = Basis(Quaternion(Vector3.UP, dir / len)) \
			* Basis.from_scale(Vector3(1.0, len, 1.0))

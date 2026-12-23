class_name BlenderProps
extends RefCounted
## Blender 精细版载具/道具/家具/动物 GLB 接入层（v0.3.1 单安装包：
## 默认标准版程序化，用户切精细版重启生效，见 settings.gd edition）。
## GLB 由云端 Blender 脚本生成到 assets/models/blender/<slug>.glb，
## 朝向/原点/枢轴与程序化版逐件对齐（tools/blender/build_prop.py 头注释），
## 活动件节点名 joined_<组>_<材质>、组原点在枢轴（静态件组名 body）。
## 本模块只管加载与通用拼装，布点/动画/碰撞仍归各系统原有逻辑：
## - usable(slug)：精细版且 GLB 可用（标准版恒 false，行为原样）；
## - instantiate(slug)：单件实例（载具/动物/书包/雨伞/雪人）；
## - wrap_group(inst, group)：活动组多材质节点收进枢轴 Node3D 供动画；
## - merged_mesh(slug)：按材质烘焙合并为多 surface ArrayMesh，
##   供 MultiMesh 批处理（树木/灌木/花簇/路灯/静态道具/室内家具），
##   不逐件建节点爆 draw call；
## - queue_static/flush_static：校园静态道具（长椅/垃圾桶/宣传栏/
##   篮球架/足球门/旗杆/车棚/消防栓）登记变换，Campus.build 末尾
##   按 slug×象限建 MultiMesh 批（视锥剔除+距离裁剪）。
## 缺失回退：available() 先行检查并缓存（含失败），GLB 不存在或加载
## 失败时 usable()=false，调用方逐项回退程序化，绝不崩/不留空件；
## 精细版下每 slug 缺失只 push_warning 一次汇总日志。

const DIR := "res://assets/models/blender/"
## 静态道具距离裁剪（米，象限中心计距，含中心到道具的偏移余量）
const STATIC_VIS_END := {
	"bench": 320.0, "trash_bin": 320.0, "bulletin_board": 340.0,
	"basketball_hoop": 360.0, "soccer_goal": 480.0, "flagpole": 820.0,
	"bike_rack": 340.0, "fire_hydrant": 300.0,
}
## 静态道具单实例包围扩张（custom_aabb 用，米）
const STATIC_EXPAND := {
	"bench": Vector3(1.2, 1.2, 1.2), "trash_bin": Vector3(0.6, 1.0, 0.6),
	"bulletin_board": Vector3(0.6, 2.6, 2.6),
	"basketball_hoop": Vector3(1.2, 4.2, 2.0),
	"soccer_goal": Vector3(4.0, 2.8, 2.0), "flagpole": Vector3(2.6, 19.5, 2.6),
	"bike_rack": Vector3(3.2, 2.8, 1.4), "fire_hydrant": Vector3(0.5, 1.0, 0.5),
}

static var _scene_cache: Dictionary = {} # slug -> PackedScene
static var _checked: Dictionary = {} # slug -> bool（available 结果含失败）
static var _warned: Dictionary = {} # slug -> bool（缺失警告只发一次）
static var _mesh_cache: Dictionary = {} # 变体键 -> ArrayMesh
static var _static_queue: Dictionary = {} # slug -> Array[Transform3D]


## 当前是否精细版（settings.load_settings 启动即发布 ProjectSettings
## game/edition，世界/载具/NPC 生成前读到的就是存档值）。
static func is_fine() -> bool:
	return str(ProjectSettings.get_setting("game/edition", "standard")) == "fine"


static func path_for(slug: String) -> String:
	return DIR + slug + ".glb"


## GLB 是否可用（存在且能加载为 PackedScene），结果缓存。
## 不查版本模式：Campus/Landmarks 以 build(use_blender) 参数为准调用。
static func available(slug: String) -> bool:
	if slug.is_empty():
		return false
	if _checked.has(slug):
		return bool(_checked[slug])
	var ok := false
	var path := path_for(slug)
	if ResourceLoader.exists(path, "PackedScene"):
		var res := ResourceLoader.load(path, "PackedScene")
		if res is PackedScene:
			_scene_cache[slug] = res
			ok = true
	_checked[slug] = ok
	if not ok and is_fine() and not _warned.has(slug):
		_warned[slug] = true
		push_warning("[BlenderProps] 精细版 GLB 缺失/加载失败，回退程序化: " + slug)
	return ok


## 精细版且 GLB 可用。标准版恒 false（不触发加载，行为与旧版逐项一致）。
static func usable(slug: String) -> bool:
	return is_fine() and available(slug)


## 单件实例化（调用方负责挂父节点/摆位）。shadow=false 时全件不投阴影
## （书包/雨伞等小件按原程序化口径传）；透明材质件恒不投阴影。
## vis_end>0 时设距离裁剪（与原程序化件同口径）。
static func instantiate(slug: String, shadow: bool = true,
		vis_end: float = 0.0) -> Node3D:
	if not available(slug):
		return null
	var inst := (_scene_cache[slug] as PackedScene).instantiate() as Node3D
	if inst == null:
		return null
	inst.name = "Blender_" + slug
	_configure(inst, shadow, vis_end)
	return inst


static func _configure(node: Node, shadow: bool, vis_end: float) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		var transparent := false
		for i in mi.mesh.get_surface_count() if mi.mesh != null else 0:
			var m := mi.get_surface_override_material(i)
			if m == null and mi.mesh != null:
				m = mi.mesh.surface_get_material(i)
			if m is BaseMaterial3D and (m as BaseMaterial3D).albedo_color.a < 0.99:
				transparent = true
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON \
			if shadow and not transparent \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if vis_end > 0.0:
			mi.visibility_range_end = vis_end
			mi.visibility_range_end_margin = minf(15.0, vis_end * 0.15)
	for child in node.get_children():
		_configure(child, shadow, vis_end)


## 活动组节点（joined_<group>_*，递归查找，组名精确匹配防 wheel_f 误吞
## wheel_fl 一类前缀：节点名须为 joined_<group>_<材质> 且材质段不含
## 下划线续接的组名歧义——建模侧组名本身带下划线，故按已知组名集合
## 由调用方传全名，这里只做前缀+材质段非空匹配）。
static func group_nodes(inst: Node, group: String) -> Array[Node3D]:
	var out: Array[Node3D] = []
	var prefix := "joined_" + group + "_"
	var stack: Array[Node] = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Node3D and str(n.name).begins_with(prefix):
			out.append(n as Node3D)
		for c in n.get_children():
			stack.append(c)
	return out


## 把活动组多材质节点收进一个枢轴 Node3D（原点=组枢轴，即各节点
## 自身 position），调用方旋转该节点即整组绕枢轴动（轮子滚动/旋翼/
## 方向盘/腿尾头翼）。组不存在返回 null（调用方回退或跳过动画）。
static func wrap_group(inst: Node3D, group: String) -> Node3D:
	var nodes := group_nodes(inst, group)
	if nodes.is_empty():
		return null
	var parent := nodes[0].get_parent() as Node3D
	if parent == null:
		return null
	var pivot := Node3D.new()
	pivot.name = "Group_" + group
	pivot.position = nodes[0].position
	parent.add_child(pivot)
	for n in nodes:
		var pos := n.position
		n.reparent(pivot)
		n.position = pos - pivot.position
	return pivot


## 材质名以 _<suffix> 结尾（或恰为 <slug>_<suffix>）的网格节点，
## 供玻璃显隐/灯罩驱动等按材质定位。
static func nodes_with_material(inst: Node, suffix: String) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	var stack: Array[Node] = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh != null:
				for i in mi.mesh.get_surface_count():
					var m := mi.get_surface_override_material(i)
					if m == null:
						m = mi.mesh.surface_get_material(i)
					if m != null and _mat_matches(m.resource_name, suffix):
						out.append(mi)
						break
		for c in n.get_children():
			stack.append(c)
	return out


static func _mat_matches(mat_name: String, suffix: String) -> bool:
	return mat_name == suffix or mat_name.ends_with("_" + suffix)


## 按材质后缀换色：复制材质后改 albedo（不污染共享导入材质，
## 多实例不同色互不干扰），返回 {suffix: 复制材质} 供后续动态改色
## （校服换装/开关灯）。未命中的后缀不入表。
static func recolor(inst: Node, colors: Dictionary) -> Dictionary:
	var mats: Dictionary = {}
	var stack: Array[Node] = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh != null:
				for i in mi.mesh.get_surface_count():
					var m := mi.get_surface_override_material(i)
					if m == null:
						m = mi.mesh.surface_get_material(i)
					if not (m is BaseMaterial3D):
						continue
					for suffix_v in colors.keys():
						var suffix := str(suffix_v)
						if _mat_matches(m.resource_name, suffix):
							if not mats.has(suffix):
								var dup := (m as BaseMaterial3D).duplicate() \
									as BaseMaterial3D
								dup.albedo_color = colors[suffix]
								mats[suffix] = dup
							mi.set_surface_override_material(i, mats[suffix])
							break
		for c in n.get_children():
			stack.append(c)
	return mats


## 按材质烘焙合并为多 surface ArrayMesh（MultiMesh 用）：GLB 内全部
## MeshInstance3D 子网格按材质分组、相对变换烘进顶点，材质原样保留
## （含透明/自发光）。recolor_suffix 非空时该材质复制并换色
## （花簇花瓣逐簇配色）；override_mat 非空时该材质替换为调用方材质
## （路灯灯头由昼夜系统驱动 emission）。变体结果缓存。
static func merged_mesh(slug: String, recolor_suffix: String = "",
		recolor_color: Color = Color.WHITE,
		override_mat: Material = null) -> ArrayMesh:
	if not available(slug):
		return null
	var key := slug + "|" + recolor_suffix + "|" + recolor_color.to_html() \
		+ "|" + str(override_mat.get_instance_id() if override_mat != null else 0)
	if _mesh_cache.has(key):
		return _mesh_cache[key]
	var inst := (_scene_cache[slug] as PackedScene).instantiate()
	var by_mat: Dictionary = {} # Material -> Array[[Mesh, surface, Transform3D]]
	var stack: Array[Node] = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh != null:
				var rel := _rel_transform(mi, inst)
				for si in mi.mesh.get_surface_count():
					var mat: Material = mi.mesh.surface_get_material(si)
					if not by_mat.has(mat):
						by_mat[mat] = []
					(by_mat[mat] as Array).append([mi.mesh, si, rel])
		for c in n.get_children():
			stack.append(c)
	inst.free()
	if by_mat.is_empty():
		_mesh_cache[key] = null
		return null
	var am := ArrayMesh.new()
	for mat_v in by_mat.keys():
		var mat: Material = mat_v
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for entry_v in by_mat[mat]:
			var entry: Array = entry_v
			st.append_from(entry[0], int(entry[1]), entry[2])
		st.commit(am)
		var out_mat := mat
		if mat != null and not recolor_suffix.is_empty() \
				and _mat_matches(mat.resource_name, recolor_suffix):
			if override_mat != null:
				out_mat = override_mat
			elif mat is BaseMaterial3D:
				var dup := (mat as BaseMaterial3D).duplicate() as BaseMaterial3D
				dup.albedo_color = recolor_color
				out_mat = dup
		am.surface_set_material(am.get_surface_count() - 1, out_mat)
	_mesh_cache[key] = am
	return am


static func _rel_transform(n: Node, root_node: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	var cur: Node = n
	while cur != null and cur != root_node:
		if cur is Node3D:
			t = (cur as Node3D).transform * t
		cur = cur.get_parent()
	return t


## 通用 MultiMesh 建批：transforms 为世界变换，origin 为节点原点
## （区/格中心，实例变换自动相对化供距离裁剪计距），colors 可空
## （空=不用实例色；非空须与 transforms 等长，作 tint 乘子）。
static func place_multimesh(parent: Node, node_name: String, mesh: Mesh,
		transforms: Array, colors: Array, origin: Vector3,
		vis_begin: float, vis_end: float, shadow: bool,
		expand: Vector3) -> MultiMeshInstance3D:
	if mesh == null or transforms.is_empty():
		return null
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = colors.size() == transforms.size()
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	var lo := Vector3(INF, INF, INF)
	var hi := Vector3(-INF, -INF, -INF)
	for i in transforms.size():
		var t: Transform3D = transforms[i]
		var rel := Transform3D(t.basis, t.origin - origin)
		mm.set_instance_transform(i, rel)
		if mm.use_colors:
			mm.set_instance_color(i, colors[i])
		lo = lo.min(rel.origin)
		hi = hi.max(rel.origin)
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.position = origin
	mmi.custom_aabb = AABB(lo - expand, (hi - lo) + expand * 2.0)
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow \
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if vis_begin > 0.0:
		mmi.visibility_range_begin = vis_begin
		mmi.visibility_range_begin_margin = 15.0
	if vis_end > 0.0:
		mmi.visibility_range_end = vis_end
		mmi.visibility_range_end_margin = 20.0
	parent.add_child(mmi)
	return mmi


# ---------------------------------------------------------------- 静态道具队列
## Campus.build 开始时清队列（防重复 build 累积）。
static func reset_static() -> void:
	_static_queue.clear()


## 登记一件静态道具变换（调用方已确认 GLB 可用并抑制程序化视觉、
## 保留碰撞）。transform 为世界变换（原点=道具地面中心）。
static func queue_static(slug: String, transform: Transform3D) -> void:
	if not _static_queue.has(slug):
		_static_queue[slug] = []
	(_static_queue[slug] as Array).append(transform)


## Campus.build 末尾（WB.finalize 后）按 slug×象限建 MultiMesh 批。
## 象限原点 (±106,0,±81)，custom_aabb 供视锥剔除，距离裁剪按
## STATIC_VIS_END。返回 {slug: 件数} 供日志/汇报。
static func flush_static(parent: Node3D) -> Dictionary:
	var counts: Dictionary = {}
	for slug_v in _static_queue.keys():
		var slug := str(slug_v)
		var mesh := merged_mesh(slug)
		if mesh == null:
			continue
		var by_zone: Dictionary = {}
		for t_v in _static_queue[slug]:
			var t: Transform3D = t_v
			var zone := (1 if t.origin.x >= 0.0 else 0) \
				+ (2 if t.origin.z >= 0.0 else 0)
			if not by_zone.has(zone):
				by_zone[zone] = []
			(by_zone[zone] as Array).append(t)
		var total := 0
		for zone_v in by_zone.keys():
			var zone := int(zone_v)
			var origin := Vector3(106.0 if zone & 1 else -106.0, 0.0,
				81.0 if zone & 2 else -81.0)
			var items: Array = by_zone[zone]
			if place_multimesh(parent, "BlenderProp_%s_z%d" % [slug, zone],
					mesh, items, [], origin, 0.0,
					float(STATIC_VIS_END.get(slug, 340.0)), true,
					STATIC_EXPAND.get(slug, Vector3(3, 3, 3))) != null:
				total += items.size()
		if total > 0:
			counts[slug] = total
	if not counts.is_empty():
		var parts: Array[String] = []
		for slug_v in counts.keys():
			parts.append("%s=%d" % [str(slug_v), int(counts[slug_v])])
		print("[BlenderProps] static ", ", ".join(parts))
	_static_queue.clear()
	return counts

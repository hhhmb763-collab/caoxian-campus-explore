# 载具/道具/家具/动物 Blender 精细建模（参数化，云端无界面运行）。
# 用法: blender -b --factory-startup --python-exit-code 1 \
#         --python tools/blender/build_prop.py -- <slug>
# 产物: assets/models/blender/<slug>.glb + docs/blender_preview_<slug>.png
#
# 坐标约定（与程序化版逐件对齐，集成方零改坐姿/布点）:
#   本脚本全部用 Godot 坐标书写 (x 右 / y 上 / z 南)，helper 内部换算
#   Blender (x, -z, y)，导出 glTF Y-up 后与 Godot 坐标一一对应。
#   ebike   车头 -Z，原点地面中心，轮心 (0,.31,-.62)/(0,.31,.58)，
#           座面顶 .93@z.18，车把枢轴 (0,1.28,-.36) 握把 (±.26,1.30,-.36)
#   car     车头 +Z，原点=现有 BodyRoot 原点（轮底 y=.16 停车场面层
#           内置），包络 x±1.35/z±2.30/车顶2.50，轮心 (±1.02,.70,±1.19)
#           R.54，驾驶座 +x 座面顶1.17，方向盘枢轴 (.55,1.66,.12)
#   helicopter 机头 -Z，原点=现有 _visual 原点（滑橇底 y=.07），
#           主旋翼枢轴 (0,3.36,.25) 直径10.6，尾桨 (.28,2.8,6.35)，
#           座面顶1.07@z-.62，周期杆枢轴 (.44,.56,-.92) 握把 y1.60
#   tree_*  原点树干基座地面（根颈下沉 -.18），圆冠高~6.6/针叶~7.7/
#           垂枝~6.5，与 vegetation.gd 三树种同高，MultiMesh 实例缩放不变
#   streetlight 原点杆基座地面，杆高6.0，灯臂朝 +X，灯头中心 (1.25,6.05,0)
#   basketball_hoop 原点立柱基座地面，篮板朝 -Z，篮筐中心 (0,3.05,-1.45)
#           篮板中心 (0,3.45,-1.05) 1.8x1.05（campus.gd 原尺寸）
#   backpack 原点=现有包顶背部枢轴，背板贴合面 z≈0，包体向 -Z、
#           肩带向 +Z 过肩至 z=.245，包体约 .35x.45x.18
#   bench   座面1.9x.55 高.54，靠背在 -Z 侧（人朝 +Z 坐）
#   trash_bin 原点地面中心，桶径.55 高.80（原程序化 .55x.76）
#   flagpole 原点基座地面中心，三级石基+17m杆+金球顶18.85，红旗朝 +X
#   bulletin_board 长轴 Z（原 4.6 长），双面朝 ±X，顶棚高~2.35
#   soccer_goal 门口朝 -Z，门柱 x±3.66 横梁高2.44，球网向 +Z 进深1.6
#   desk_chair 原点课桌中心地面，桌面1.43x.77 高.75，椅在 +Z 侧
#           学生朝 -Z（抽屉/膝部面朝 +Z 椅侧，与 Kenney desk 一致）
#   bunk_bed 长轴 Z 2.05，宽1.07 高1.59，枕头在 -Z 端（同 Kenney bunk）
#   canteen_table 桌面1.90x1.01 高.74，四椅 x±.45/z±.78 面向餐桌
#   blackboard 板面朝 +Z，板长4.7 中心高1.78，讲台在板前 z=+1.35
#   shrub   原点地面，冠幅2.6 高~1.05（vegetation shrub_mesh 原尺寸）
#   flower_cluster 原点地面，冠幅~.95 花高~.45（queue_flower_cluster）
#   umbrella 原点=NPC 地面原点，伞面半径.62 中心高2.07，柄在 x=0 轴线
#           （集成时整体偏移 (.27,0,.04) 同现有 _build_umbrella）
#   cat/dog 朝 +Z，原点地面中心，体高/体长同 AnimalManager；四腿/尾/
#           头为独立枢轴组（leg_fl/fr/rl/rr、tail、head）可直接套动画
#   bird    朝 +Z，原点=身体中心（栖息点），双翼组 wing_l/r 枢轴
#           (±.05,.04,0) 同现有收翅转角基准
#   snowman 朝 +Z，原点地面中心，三段雪球同 weather.gd 尺寸（未缩放）
#   bike_rack 长轴 X 6.0，深2.2，高2.6，开口朝 +Z（新件，无程序化版）
#   fire_hydrant 原点地面中心，高~.78，出水口朝 +Z（新件）
#
# 活动件不与车身合并：按 (活动组, 材质) 合并，组原点设在枢轴，
# 节点名 joined_<组>_<材质>；静态件组名 body。材质每件 <=10 种。
# 预览环境 preview_ 前缀，渲染后、导出前删除（同 build_building.py）。
import os, sys, math, random
sys.path.insert(0, os.path.dirname(__file__))
from common import *
import bpy
from mathutils import Vector, Matrix

BUDGETS = {
    "ebike": 12000, "car": 20000, "helicopter": 20000,
    "tree_round": 6000, "tree_pine": 6000, "tree_willow": 6000,
    "streetlight": 3000, "basketball_hoop": 4000, "backpack": 6000,
    "bench": 3000, "trash_bin": 3000, "flagpole": 6000,
    "bulletin_board": 3000, "soccer_goal": 3000, "desk_chair": 8000,
    "bunk_bed": 8000, "canteen_table": 8000, "blackboard": 8000,
    "shrub": 3000, "flower_cluster": 3000, "umbrella": 3000,
    "cat": 6000, "dog": 6000, "bird": 6000, "snowman": 3000,
    "bike_rack": 8000, "fire_hydrant": 3000,
}
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
if not argv or argv[0] not in BUDGETS:
    raise SystemExit(f"用法: build_prop.py -- <slug>，slug ∈ {sorted(BUDGETS)}")
SLUG = argv[0]
reset_scene()
rng = random.Random(sum(SLUG.encode()) * 131 + len(SLUG))

_n = [0]
def nm(group, base):
    _n[0] += 1
    return f"{group}__{base}_{_n[0]}"

def P(g):
    """Godot (x,y,z) -> Blender (x,-z,y)。"""
    return (g[0], -g[2], g[1])

def mat(name, hex_color, roughness=0.85, metallic=0.0, noise=0.0,
        alpha=1.0, emission=0.0):
    m = material(f"{SLUG}_{name}", hex_color, roughness=roughness,
                 metallic=metallic, noise=noise)
    bsdf = m.node_tree.nodes["Principled BSDF"]
    if alpha < 1.0:
        bsdf.inputs["Alpha"].default_value = alpha
        for attr, val in (("surface_render_method", "BLENDED"),
                          ("blend_method", "BLEND")):
            if hasattr(m, attr):
                try:
                    setattr(m, attr, val)
                except Exception:
                    pass
    if emission > 0:
        for key in ("Emission Color", "Emission"):
            if key in bsdf.inputs:
                h = hex_color.lstrip("#")
                rgb = [int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4)]
                lin = [c / 12.92 if c <= 0.04045
                       else ((c + 0.055) / 1.055) ** 2.4 for c in rgb]
                bsdf.inputs[key].default_value = (*lin, 1.0)
                break
        if "Emission Strength" in bsdf.inputs:
            bsdf.inputs["Emission Strength"].default_value = emission
    return m

def B(group, base, loc, dims, material_, bevel=0.0, rot=(0, 0, 0)):
    """盒子（Godot 坐标/尺寸；rot 为 Godot 欧拉角，仅单轴旋转）。"""
    rx, ry, rz = rot
    return box(nm(group, base), P(loc), (dims[0], dims[2], dims[1]),
               material_, bevel=bevel, rot=(rx, -rz, ry))

def mesh_obj(group, base, verts_g, faces, material_, smooth=False):
    mesh = bpy.data.meshes.new(nm(group, base))
    mesh.from_pydata([P(v) for v in verts_g], [], faces)
    mesh.update()
    mesh.uv_layers.new()
    if smooth:
        for poly in mesh.polygons:
            poly.use_smooth = True
    obj = bpy.data.objects.new(mesh.name, mesh)
    bpy.context.collection.objects.link(obj)
    if material_:
        mesh.materials.append(material_)
    return obj

def limb(group, base, a, b, r0, material_, r1=None, verts=8):
    """两点间锥台管（枝干/支柱/网线/绳索），a->b 半径 r0->r1。"""
    pa, pb = Vector(P(a)), Vector(P(b))
    d = pb - pa
    bpy.ops.mesh.primitive_cone_add(
        location=(pa + pb) / 2, radius1=r0,
        radius2=r0 if r1 is None else r1, depth=d.length, vertices=verts)
    obj = bpy.context.active_object
    obj.name = nm(group, base)
    obj.rotation_mode = "QUATERNION"
    obj.rotation_quaternion = Vector((0, 0, 1)).rotation_difference(
        d.normalized())
    for poly in obj.data.polygons:
        poly.use_smooth = True
    if material_:
        obj.data.materials.append(material_)
    return obj

_AXIS_ROT = {"y": (0, 0, 0), "z": (math.radians(90), 0, 0),
             "x": (0, math.radians(90), 0)}

def disc(group, base, loc, radius, depth, material_, axis="y", verts=18,
         r2=None):
    """圆柱/锥台，axis 为 Godot 轴向（y 竖直/z 前后/x 左右）。"""
    if r2 is None:
        bpy.ops.mesh.primitive_cylinder_add(
            location=P(loc), radius=radius, depth=depth, vertices=verts)
    else:
        bpy.ops.mesh.primitive_cone_add(
            location=P(loc), radius1=radius, radius2=r2, depth=depth,
            vertices=verts)
    obj = bpy.context.active_object
    obj.name = nm(group, base)
    obj.rotation_euler = _AXIS_ROT[axis]
    for poly in obj.data.polygons:
        poly.use_smooth = True
    if material_:
        obj.data.materials.append(material_)
    return obj

def torus(group, base, loc, major, minor, material_, axis="y",
          major_seg=24, minor_seg=8, scale_axis=1.0):
    bpy.ops.mesh.primitive_torus_add(
        location=P(loc), major_radius=major, minor_radius=minor,
        major_segments=major_seg, minor_segments=minor_seg)
    obj = bpy.context.active_object
    obj.name = nm(group, base)
    obj.rotation_euler = _AXIS_ROT[axis]
    if scale_axis != 1.0:
        obj.scale = (1.0, 1.0, scale_axis)  # 局部 z=环轴，压扁/拉宽截面
    for poly in obj.data.polygons:
        poly.use_smooth = True
    if material_:
        obj.data.materials.append(material_)
    return obj

def blob(group, base, loc, radii, material_, subdiv=2, jitter=0.0,
         smooth=True, seed=0):
    """椭球簇（树冠/机身/动物身体），jitter 做不规则轮廓。"""
    bpy.ops.mesh.primitive_ico_sphere_add(
        location=P(loc), radius=1.0, subdivisions=subdiv)
    obj = bpy.context.active_object
    obj.name = nm(group, base)
    if jitter > 0:
        r = random.Random(seed * 7919 + _n[0])
        for v in obj.data.vertices:
            v.co *= 1.0 + r.uniform(-jitter, jitter)
    obj.scale = (radii[0], radii[2], radii[1])
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    obj.select_set(False)
    if smooth:
        for poly in obj.data.polygons:
            poly.use_smooth = True
    if material_:
        obj.data.materials.append(material_)
    return obj

def loft(group, base, sections, material_, points=18, power=0.55):
    """沿 Godot z 的超椭圆截面放样（车身/机身/包体曲面分段）。
    sections: [(z, 半宽, y底, y顶), ...]，power 越小截面越方。"""
    verts, faces = [], []
    for z, hw, y0, y1 in sections:
        yc, hh = (y0 + y1) / 2, (y1 - y0) / 2
        for i in range(points):
            t = 2 * math.pi * i / points
            c, s = math.cos(t), math.sin(t)
            x = hw * math.copysign(abs(c) ** power, c)
            y = yc + hh * math.copysign(abs(s) ** power, s)
            verts.append((x, y, z))
    for j in range(len(sections) - 1):
        for i in range(points):
            a = j * points + i
            b = j * points + (i + 1) % points
            faces.append((a, b, b + points, a + points))
    for j, flip in ((0, True), (len(sections) - 1, False)):
        z, hw, y0, y1 = sections[j]
        ci = len(verts)
        verts.append((0, (y0 + y1) / 2, z))
        for i in range(points):
            a = j * points + i
            b = j * points + (i + 1) % points
            faces.append((ci, b, a) if flip else (ci, a, b))
    return mesh_obj(group, base, verts, faces, material_, smooth=True)

def extrude_x(group, base, profile_zy, x0, x1, material_):
    """(z,y) 多边形沿 x 拉伸（尾翼/长椅侧架/挡泥板截面）。"""
    n = len(profile_zy)
    verts = [(x0, y, z) for z, y in profile_zy] + \
            [(x1, y, z) for z, y in profile_zy]
    faces = []
    for i in range(n):
        j = (i + 1) % n
        faces.append((n + i, n + j, j, i))
    for i in range(1, n - 1):
        faces.append((0, i, i + 1))
        faces.append((n, n + i + 1, n + i))
    return mesh_obj(group, base, verts, faces, material_)

def extrude_z(group, base, poly_xy, z0, z1, material_):
    """(x,y) 多边形沿 z 拉伸（校徽星/标牌）。"""
    n = len(poly_xy)
    verts = [(x, y, z0) for x, y in poly_xy] + \
            [(x, y, z1) for x, y in poly_xy]
    faces = []
    for i in range(n):
        j = (i + 1) % n
        faces.append((i, j, n + j, n + i))
    for i in range(1, n - 1):
        faces.append((0, i + 1, i))
        faces.append((n, n + i, n + i + 1))
    return mesh_obj(group, base, verts, faces, material_)

def extrude_y(group, base, poly_xz, y0, y1, material_):
    """(x,z) 多边形沿 y 拉伸（桨叶/桌面异形）。"""
    n = len(poly_xz)
    verts = [(x, y0, z) for x, z in poly_xz] + \
            [(x, y1, z) for x, z in poly_xz]
    faces = []
    for i in range(n):
        j = (i + 1) % n
        faces.append((i, n + i, n + j, j))
    for i in range(1, n - 1):
        faces.append((0, i, i + 1))
        faces.append((n, n + i + 1, n + i))
    return mesh_obj(group, base, verts, faces, material_)

def lathe(group, base, profile_ry, material_, center=(0, 0), segments=20,
          cap_top=True, cap_bottom=True):
    """绕竖直轴回转（垃圾桶/消防栓/灯罩），profile=[(半径,y),...] 自下而上。"""
    verts, faces = [], []
    for r, y in profile_ry:
        for i in range(segments):
            t = 2 * math.pi * i / segments
            verts.append((center[0] + r * math.cos(t), y,
                          center[1] + r * math.sin(t)))
    for j in range(len(profile_ry) - 1):
        for i in range(segments):
            a = j * segments + i
            b = j * segments + (i + 1) % segments
            faces.append((a, a + segments, b + segments, b))
    for j, cap, flip in ((0, cap_bottom, True),
                         (len(profile_ry) - 1, cap_top, False)):
        if not cap:
            continue
        ci = len(verts)
        verts.append((center[0], profile_ry[j][1], center[1]))
        for i in range(segments):
            a = j * segments + i
            b = j * segments + (i + 1) % segments
            faces.append((ci, a, b) if flip else (ci, b, a))
    return mesh_obj(group, base, verts, faces, material_, smooth=True)

def star_poly(cx, cy, r_out, r_in=None):
    r_in = r_in or r_out * 0.42
    pts = []
    for i in range(10):
        t = math.pi / 2 + i * math.pi / 5
        r = r_out if i % 2 == 0 else r_in
        pts.append((cx + r * math.cos(t), cy + r * math.sin(t)))
    return pts

def strap(group, base, points_yz, x, width, thick, material_):
    """y-z 平面内的扁带（肩带/安全带），points=[(y,z),...]。"""
    objs = []
    for (y0, z0), (y1, z1) in zip(points_yz, points_yz[1:]):
        length = math.hypot(y1 - y0, z1 - z0) + thick
        objs.append(B(group, base, (x, (y0 + y1) / 2, (z0 + z1) / 2),
                      (width, length, thick), material_,
                      rot=(math.atan2(z1 - z0, y1 - y0), 0, 0)))
    return objs

def arc_boxes(group, base, center, radius, width, thick, material_,
              ang0, ang1, count=9, plane="zy", ry=None):
    """弧形分段（挡泥板/轮眉）：plane=zy 时绕 x 轴，角度自 +y 向 +z。"""
    for i in range(count):
        t = ang0 + (ang1 - ang0) * (i + 0.5) / count
        seg = radius * abs(ang1 - ang0) / count + 0.02
        if plane == "zy":
            loc = (center[0], center[1] + (ry or radius) * math.cos(t),
                   center[2] + radius * math.sin(t))
            B(group, base, loc, (width, thick, seg), material_,
              rot=(t, 0, 0))
        else:  # xy 平面绕 z 轴（提手/弯柄）
            loc = (center[0] + radius * math.sin(t),
                   center[1] + radius * math.cos(t), center[2])
            B(group, base, loc, (seg, thick, width), material_,
              rot=(0, 0, -t))

def rotate_objs(objs, axis_g, pivot_g, deg):
    """把一组已建对象绕 Godot 轴/枢轴整体旋转（方向盘倾角等）。"""
    axis_b = {"x": (1, 0, 0), "y": (0, 0, 1), "z": (0, -1, 0)}[axis_g]
    m = Matrix.Translation(Vector(P(pivot_g))) @ \
        Matrix.Rotation(math.radians(deg), 4, Vector(axis_b)) @ \
        Matrix.Translation(-Vector(P(pivot_g)))
    for obj in objs:
        obj.matrix_world = m @ obj.matrix_world

def wheel(group, center, radius, width, tire_m, rim_m, dark_m,
          spokes=5, spoke_w=0.09, rim_ratio=0.62):
    """汽车轮：轮胎环+轮辋+辐条+轮毂+刹车盘，轴向 x。"""
    cx, cy, cz = center
    torus(group, "tire", center, radius - width * 0.32, width * 0.32,
          tire_m, axis="x", major_seg=30, minor_seg=12, scale_axis=1.45)
    rim_r = radius * rim_ratio
    disc(group, "brake", center, rim_r * 0.82, width * 0.5, dark_m,
         axis="x", verts=24)
    torus(group, "rimlip", (cx + width * 0.36, cy, cz), rim_r, 0.035,
          rim_m, axis="x", major_seg=28, minor_seg=8)
    torus(group, "rimlip", (cx - width * 0.36, cy, cz), rim_r, 0.035,
          rim_m, axis="x", major_seg=28, minor_seg=8)
    for i in range(spokes):
        t = 2 * math.pi * i / spokes + 0.3
        dy, dz = math.cos(t), math.sin(t)
        B(group, "spoke", (cx, cy + dy * rim_r * 0.52, cz + dz * rim_r * 0.52),
          (width * 0.72, rim_r * 1.04, spoke_w), rim_m, rot=(t, 0, 0))
    disc(group, "hub", center, radius * 0.20, width * 0.86, rim_m,
         axis="x", verts=16)
    for i in range(5):
        t = 2 * math.pi * i / 5
        disc(group, "lug", (cx + width * 0.44, cy + math.cos(t) * radius * 0.12,
                            cz + math.sin(t) * radius * 0.12),
             0.022, 0.03, dark_m, axis="x", verts=6)

# ============================ 小电驴 ============================
def build_ebike():
    paint = mat("paint", "#2b5ea7", roughness=0.32, metallic=0.15)
    dark = mat("dark", "#1c1e22", roughness=0.7)
    rubber = mat("rubber", "#17181a", roughness=0.95, noise=22.0)
    chrome = mat("chrome", "#c8ccd2", roughness=0.28, metallic=0.85)
    seat_m = mat("seat", "#23262b", roughness=0.85, noise=18.0)
    mirror = mat("mirror", "#bfe0f0", roughness=0.08, metallic=0.9)
    head_m = mat("lamp_head", "#fff3b0", roughness=0.25, emission=0.7)
    tail_m = mat("lamp_tail", "#d92b2b", roughness=0.3, emission=0.8)
    amber = mat("lamp_amber", "#f2a81d", roughness=0.3, emission=0.6)
    screen = mat("screen", "#19d3c5", roughness=0.2, emission=0.9)
    # 车轮组（枢轴=轮心，可滚动）：轮胎/轮辋/辐条/轮毂/碟刹
    for group, cz, hub_r in (("wheel_f", -0.62, 0.055), ("wheel_r", 0.58, 0.11)):
        torus(group, "tire", (0, 0.31, cz), 0.252, 0.058, rubber, axis="x",
              major_seg=28, minor_seg=10)
        torus(group, "rim", (0, 0.31, cz), 0.235, 0.020, chrome, axis="x",
              major_seg=28, minor_seg=6)
        disc(group, "hub", (0, 0.31, cz), hub_r, 0.13, chrome, axis="x",
             verts=14)
        for i in range(12):
            t = 2 * math.pi * i / 12
            x = 0.035 if i % 2 else -0.035
            limb(group, "spoke", (x, 0.31, cz),
                 (0, 0.31 + math.cos(t) * 0.23, cz + math.sin(t) * 0.23),
                 0.006, chrome, verts=5)
    disc("wheel_f", "disc", (0.055, 0.31, -0.62), 0.105, 0.012, chrome,
         axis="x", verts=24)
    B("body", "caliper", (0.07, 0.40, -0.53), (0.05, 0.09, 0.07), tail_m)
    # 前叉/挡泥板/车头罩/大灯/转向灯
    for sx in (-1, 1):
        limb("body", "fork", (sx * 0.07, 0.31, -0.62),
             (sx * 0.05, 1.04, -0.46), 0.026, chrome, r1=0.032)
        limb("body", "forkcover", (sx * 0.07, 0.62, -0.56),
             (sx * 0.055, 1.0, -0.47), 0.042, paint, r1=0.045)
    arc_boxes("body", "fender_f", (0, 0.31, -0.62), 0.355, 0.19, 0.025,
              paint, -1.15, 0.75, count=10)
    loft("body", "cowl", [(-0.70, 0.09, 0.62, 0.98), (-0.62, 0.165, 0.52, 1.13),
                          (-0.50, 0.175, 0.48, 1.19), (-0.36, 0.15, 0.46, 1.10)],
         paint, points=16, power=0.5)
    B("body", "legshield", (0, 0.72, -0.345), (0.30, 0.55, 0.04), dark,
      bevel=0.02, rot=(math.radians(8), 0, 0))
    disc("body", "headlamp_ring", (0, 1.02, -0.685), 0.095, 0.05, chrome,
         axis="z", verts=20)
    blob("body", "headlamp", (0, 1.02, -0.70), (0.082, 0.082, 0.035), head_m,
         subdiv=2)
    for sx in (-1, 1):
        limb("body", "signal_stalk", (sx * 0.15, 0.95, -0.58),
             (sx * 0.22, 0.95, -0.60), 0.014, dark, verts=6)
        blob("body", "signal", (sx * 0.25, 0.95, -0.60), (0.045, 0.035, 0.035),
             amber, subdiv=1)
    disc("body", "badge", (0, 0.82, -0.685), 0.045, 0.015, chrome, axis="z",
         verts=16)
    # 转向柱（静态）+ 车把组（枢轴 0,1.28,-.36，随转向偏转）
    limb("body", "column", (0, 0.98, -0.50), (0, 1.27, -0.37), 0.035, chrome)
    disc("steer", "bar", (0, 1.30, -0.36), 0.022, 0.58, dark, axis="x",
         verts=10)
    B("steer", "clamp", (0, 1.22, -0.35), (0.07, 0.16, 0.07), chrome)
    for sx in (-1, 1):
        disc("steer", "grip", (sx * 0.26, 1.30, -0.36), 0.029, 0.16, rubber,
             axis="x", verts=12)
        disc("steer", "barend", (sx * 0.35, 1.30, -0.36), 0.024, 0.025,
             chrome, axis="x", verts=10)
        B("steer", "lever", (sx * 0.24, 1.28, -0.43), (0.16, 0.014, 0.03),
          chrome, rot=(0, sx * math.radians(18), 0))
        B("steer", "pod", (sx * 0.16, 1.31, -0.36), (0.07, 0.06, 0.07), dark,
          bevel=0.015)
        limb("steer", "mirror_stalk", (sx * 0.30, 1.32, -0.36),
             (sx * 0.33, 1.54, -0.36), 0.013, chrome, verts=6)
        B("steer", "mirror_shell", (sx * 0.33, 1.59, -0.36),
          (0.17, 0.12, 0.03), dark, bevel=0.02)
        B("steer", "mirror_face", (sx * 0.33, 1.59, -0.342),
          (0.145, 0.095, 0.008), mirror)
    B("steer", "dash", (0, 1.37, -0.405), (0.30, 0.17, 0.05), dark,
      bevel=0.02, rot=(math.radians(-18), 0, 0))
    B("steer", "dash_screen", (0, 1.378, -0.378), (0.25, 0.125, 0.012),
      screen, rot=(math.radians(-18), 0, 0))
    for sx in (-1, 1):
        B("steer", "indicator", (sx * 0.19, 1.33, -0.38), (0.035, 0.035, 0.02),
          amber)
    limb("body", "cable", (0.10, 1.26, -0.38), (0.08, 0.95, -0.46), 0.010,
         dark, verts=5)
    # 脚踏板/电池仓/车身主体/座椅/尾箱
    B("body", "floorboard", (0, 0.435, -0.12), (0.40, 0.07, 0.72), rubber,
      bevel=0.02)
    for i in range(6):
        B("body", "floor_rib", (0, 0.472, -0.40 + i * 0.11),
          (0.34, 0.008, 0.035), dark)
    for sx in (-1, 1):
        B("body", "skirt", (sx * 0.20, 0.38, -0.12), (0.04, 0.16, 0.66), paint,
          rot=(0, 0, sx * math.radians(10)))
    B("body", "battery", (0, 0.27, -0.05), (0.34, 0.20, 0.55), dark, bevel=0.02)
    B("body", "battery_seam", (0, 0.27, -0.05), (0.35, 0.015, 0.56), chrome)
    disc("body", "charge_port", (0.18, 0.30, -0.20), 0.035, 0.02, chrome,
         axis="x", verts=12)
    loft("body", "body_main", [(-0.34, 0.17, 0.40, 0.72), (-0.05, 0.21, 0.34, 0.80),
                               (0.32, 0.215, 0.34, 0.82), (0.62, 0.20, 0.40, 0.84),
                               (0.88, 0.16, 0.50, 0.86)], paint, points=16,
         power=0.5)
    for sx in (-1, 1):
        B("body", "side_stripe", (sx * 0.215, 0.52, 0.30), (0.012, 0.07, 0.62),
          chrome, rot=(math.radians(-6), 0, 0))
        B("body", "passenger_peg", (sx * 0.24, 0.42, 0.42), (0.12, 0.03, 0.09),
          rubber)
    B("body", "seat", (0, 0.86, 0.18), (0.40, 0.14, 0.78), seat_m, bevel=0.055)
    B("body", "seat_nose", (0, 0.83, -0.24), (0.30, 0.11, 0.16), seat_m,
      bevel=0.04, rot=(math.radians(10), 0, 0))
    for z in (-0.05, 0.18, 0.41):
        B("body", "seat_stitch", (0, 0.932, z), (0.34, 0.006, 0.014), chrome)
    B("body", "tailbox", (0, 0.98, 0.78), (0.42, 0.34, 0.40), paint, bevel=0.06)
    B("body", "tailbox_seam", (0, 1.06, 0.78), (0.43, 0.018, 0.41), dark)
    B("body", "tailbox_latch", (0, 0.94, 0.99), (0.09, 0.07, 0.025), chrome)
    B("body", "reflector", (0, 1.02, 0.985), (0.20, 0.05, 0.015), tail_m)
    for sx in (-1, 1):
        limb("body", "rack", (sx * 0.16, 0.78, 0.62), (sx * 0.16, 0.84, 0.92),
             0.018, chrome, verts=6)
        limb("body", "shock", (sx * 0.17, 0.34, 0.56), (sx * 0.18, 0.72, 0.72),
             0.030, chrome, r1=0.036)
        limb("body", "swingarm", (sx * 0.09, 0.33, 0.18), (sx * 0.09, 0.31, 0.58),
             0.032, dark, r1=0.026)
    arc_boxes("body", "fender_r", (0, 0.31, 0.58), 0.355, 0.20, 0.025, paint,
              0.25, 1.35, count=8)
    B("body", "mudflap", (0, 0.30, 0.94), (0.22, 0.34, 0.03), rubber,
      rot=(math.radians(14), 0, 0))
    B("body", "taillight", (0, 0.72, 0.97), (0.24, 0.10, 0.05), tail_m,
      bevel=0.02)
    for sx in (-1, 1):
        blob("body", "signal_r", (sx * 0.20, 0.70, 0.94), (0.04, 0.032, 0.032),
             amber, subdiv=1)
    B("body", "plate", (0, 0.52, 1.00), (0.24, 0.15, 0.015), chrome,
      rot=(math.radians(12), 0, 0))
    B("body", "belt_cover", (-0.13, 0.36, 0.38), (0.035, 0.16, 0.52), dark,
      bevel=0.015)
    limb("body", "kickstand", (-0.15, 0.34, 0.22), (-0.36, 0.03, 0.40),
         0.020, dark, r1=0.016)
    B("body", "stand_foot", (-0.37, 0.02, 0.42), (0.10, 0.025, 0.07), dark)
    return dict(cam=(2.7, 1.7, -3.4), look=(0, 0.65, 0.05), lens=46,
                ground_y=0.0, ground="asphalt", person=(1.15, 0, 0.55),
                pivots={"wheel_f": (0, 0.31, -0.62), "wheel_r": (0, 0.31, 0.58),
                        "steer": (0, 1.28, -0.36)})

# ============================ 汽车 ============================
def build_car():
    paint = mat("paint", "#e8ebef", roughness=0.30, metallic=0.18)
    glass = mat("glass", "#7fa8c4", roughness=0.10, metallic=0.1, alpha=0.38)
    rubber = mat("rubber", "#17181a", roughness=0.95, noise=20.0)
    chrome = mat("chrome", "#c8ccd2", roughness=0.25, metallic=0.85)
    dark = mat("dark", "#22252b", roughness=0.72)
    trim = mat("trim", "#4a5160", roughness=0.65)
    seat_m = mat("seat", "#3a4a63", roughness=0.88, noise=16.0)
    head_m = mat("lamp_head", "#fff3b0", roughness=0.22, emission=0.7)
    tail_m = mat("lamp_tail", "#c62f2f", roughness=0.28, emission=0.8)
    screen = mat("screen", "#2b7ea6", roughness=0.2, emission=0.9)
    # 车身下部放样（曲面分段）+ 座舱 + 玻璃带 + 车顶
    loft("body", "lower", [(-2.30, 0.92, 0.80, 1.52), (-2.18, 1.20, 0.66, 1.60),
                           (-1.70, 1.31, 0.60, 1.60), (-0.80, 1.35, 0.58, 1.58),
                           (0.30, 1.35, 0.58, 1.58), (1.20, 1.34, 0.58, 1.58),
                           (1.85, 1.30, 0.60, 1.50), (2.20, 1.18, 0.68, 1.36),
                           (2.32, 0.95, 0.82, 1.26)], paint, points=20, power=0.48)
    # 座舱不做实心放样（会挡住内饰/驾驶员）：车顶+横梁+立柱+玻璃带
    for sx in (-1, 1):
        B("body", "belt_rail", (sx * 1.18, 1.66, -0.35), (0.10, 0.18, 2.95),
          paint, bevel=0.03)
        B("body", "header_rail", (sx * 1.13, 2.40, -0.38), (0.12, 0.14, 2.35),
          paint, bevel=0.03)
    B("body", "cowl_panel", (0, 1.62, 1.18), (2.20, 0.22, 0.35), paint,
      bevel=0.05)
    B("body", "rear_deck", (0, 1.64, -1.92), (2.15, 0.20, 0.42), paint,
      bevel=0.05)
    B("body", "roof_header_f", (0, 2.44, 0.80), (2.05, 0.13, 0.22), paint,
      bevel=0.04)
    B("body", "roof_header_r", (0, 2.44, -1.58), (2.05, 0.13, 0.24), paint,
      bevel=0.04)
    loft("body", "glass_band", [(-1.80, 1.10, 1.74, 2.30), (-1.30, 1.19, 1.74, 2.34),
                                (-0.30, 1.205, 1.74, 2.34), (0.55, 1.19, 1.74, 2.32),
                                (1.02, 1.10, 1.74, 2.22)], glass, points=20,
         power=0.5)
    B("body", "roof", (0, 2.485, -0.38), (2.02, 0.09, 2.30), paint, bevel=0.04)
    B("body", "windshield", (0, 2.0, 1.06), (2.10, 0.95, 0.02), glass,
      rot=(math.radians(-32), 0, 0))
    B("body", "rear_window", (0, 2.0, -1.88), (2.02, 0.85, 0.02), glass,
      rot=(math.radians(26), 0, 0))
    for sx in (-1, 1):  # A/B/C 柱压住玻璃带分窗
        B("body", "a_pillar", (sx * 1.12, 2.02, 0.94), (0.11, 1.05, 0.15),
          paint, rot=(math.radians(-32), 0, 0))
        B("body", "b_pillar", (sx * 1.20, 2.04, -0.28), (0.07, 0.62, 0.13), dark)
        B("body", "c_pillar", (sx * 1.14, 2.02, -1.58), (0.10, 0.85, 0.34),
          paint, rot=(math.radians(24), 0, 0))
        B("body", "window_trim", (sx * 1.21, 1.72, -0.35), (0.04, 0.05, 2.85),
          chrome)
    B("body", "shark_fin", (0, 2.58, -1.30), (0.05, 0.16, 0.34), paint,
      rot=(math.radians(-14), 0, 0))
    # 车轮组（前轮可转向+滚动）+ 轮拱暗井/轮眉
    for group, cx, cz in (("wheel_fl", 1.02, 1.19), ("wheel_fr", -1.02, 1.19),
                          ("wheel_rl", 1.02, -1.19), ("wheel_rr", -1.02, -1.19)):
        wheel(group, (cx, 0.70, cz), 0.54, 0.44, rubber, chrome, dark)
        sx = 1 if cx > 0 else -1
        disc("body", "wheel_well", (sx * 1.27, 0.70, cz), 0.63, 0.05, dark,
             axis="x", verts=26)
        arc_boxes("body", "arch", (sx * 1.32, 0.70, cz), 0.63, 0.09, 0.07,
                  paint, -1.25, 1.25, count=11)
    # 前脸：格栅/大灯/保险杠/雾灯/车牌
    B("body", "grille", (0, 1.08, 2.30), (1.35, 0.34, 0.07), dark, bevel=0.03)
    for i in range(4):
        B("body", "grille_slat", (0, 0.97 + i * 0.075, 2.345),
          (1.28, 0.028, 0.02), chrome)
    disc("body", "logo", (0, 1.10, 2.36), 0.085, 0.03, chrome, axis="z",
         verts=18)
    B("body", "bumper_f", (0, 0.72, 2.28), (2.30, 0.30, 0.16), paint, bevel=0.06)
    B("body", "intake", (0, 0.66, 2.37), (1.55, 0.16, 0.04), dark)
    for sx in (-1, 1):
        B("body", "headlamp", (sx * 0.88, 1.24, 2.27), (0.62, 0.20, 0.10),
          head_m, bevel=0.05, rot=(0, sx * math.radians(-10), 0))
        B("body", "drl", (sx * 0.88, 1.33, 2.32), (0.56, 0.035, 0.03), screen)
        disc("body", "fog", (sx * 0.92, 0.68, 2.37), 0.075, 0.04, head_m,
             axis="z", verts=14)
        B("body", "wiper", (sx * 0.48, 1.72, 1.30), (0.70, 0.025, 0.045), dark,
          rot=(math.radians(-32), 0, sx * math.radians(6)))
    B("body", "plate_f", (0, 0.86, 2.38), (0.52, 0.16, 0.02), chrome)
    # 车尾：尾灯/镀铬条/保险杠/排气/车牌
    B("body", "bumper_r", (0, 0.76, -2.28), (2.30, 0.34, 0.16), paint, bevel=0.06)
    B("body", "tail_strip", (0, 1.40, -2.32), (1.90, 0.05, 0.03), chrome)
    for sx in (-1, 1):
        B("body", "taillamp", (sx * 0.86, 1.34, -2.30), (0.66, 0.19, 0.08),
          tail_m, bevel=0.05, rot=(0, sx * math.radians(8), 0))
        disc("body", "exhaust", (sx * 0.78, 0.52, -2.34), 0.055, 0.16, chrome,
             axis="z", verts=12)
        B("body", "reflector", (sx * 0.95, 0.88, -2.37), (0.34, 0.06, 0.02),
          tail_m)
    B("body", "plate_r", (0, 1.08, -2.34), (0.52, 0.17, 0.02), chrome)
    B("body", "spoiler", (0, 1.66, -2.24), (1.85, 0.05, 0.30), paint,
      rot=(math.radians(8), 0, 0))
    # 侧面：门缝/腰线/门把手/侧裙/后视镜/油箱盖
    for sx in (-1, 1):
        B("body", "crease", (sx * 1.355, 1.30, -0.05), (0.015, 0.035, 3.55),
          chrome)
        B("body", "skirt", (sx * 1.30, 0.60, 0), (0.10, 0.16, 2.55), dark)
        for z in (0.62, -0.72):
            B("body", "door_seam", (sx * 1.355, 1.12, z), (0.012, 0.92, 0.018),
              dark)
        for z in (0.38, -0.96):
            B("body", "handle", (sx * 1.37, 1.44, z), (0.04, 0.045, 0.24),
              chrome, bevel=0.015)
        B("body", "mirror_stalk", (sx * 1.34, 1.64, 0.82), (0.26, 0.06, 0.08),
          dark)
        B("body", "mirror_shell", (sx * 1.52, 1.70, 0.82), (0.34, 0.24, 0.09),
          paint, bevel=0.04)
        B("body", "mirror_face", (sx * 1.52, 1.70, 0.77), (0.29, 0.19, 0.015),
          chrome)
    disc("body", "fuel_flap", (-1.34, 1.38, -1.78), 0.11, 0.02, paint,
         axis="x", verts=16)
    # 内饰（第一人称可见，坐标同现有程序化内饰）
    B("body", "floor", (0, 0.59, -0.1), (2.3, 0.1, 3.7), dark)
    B("body", "console", (0, 0.92, 0.2), (0.5, 0.36, 1.5), trim, bevel=0.05)
    limb("body", "gear", (0, 1.08, 0.42), (0, 1.30, 0.36), 0.025, chrome)
    blob("body", "gear_knob", (0, 1.33, 0.35), (0.055, 0.055, 0.055), dark,
         subdiv=1)
    for i in range(2):
        disc("body", "cupholder", (0, 1.11, -0.08 + i * 0.24), 0.075, 0.02,
             dark, verts=14)
    B("body", "dash", (0, 1.52, 1.0), (2.3, 0.44, 0.55), dark, bevel=0.06)
    B("body", "dash_top", (0, 1.78, 0.95), (2.3, 0.1, 0.72), trim,
      rot=(math.radians(-6), 0, 0))
    B("body", "cluster_hood", (0.55, 1.78, 0.80), (0.92, 0.16, 0.42), dark,
      bevel=0.04)
    B("body", "cluster", (0.55, 1.69, 0.62), (0.82, 0.36, 0.04), dark)
    for gx in (0.36, 0.74):
        disc("body", "gauge_ring", (gx, 1.70, 0.60), 0.15, 0.03, chrome,
             axis="z", verts=20)
        disc("body", "gauge_face", (gx, 1.70, 0.585), 0.125, 0.035, trim,
             axis="z", verts=20)
    B("body", "needle", (0.36, 1.76, 0.56), (0.02, 0.16, 0.012), tail_m,
      rot=(0, 0, math.radians(-35)))
    B("body", "center_screen", (-0.08, 1.72, 0.72), (0.60, 0.38, 0.04), screen,
      bevel=0.02)
    for vx in (-0.85, 0.05, 1.0):
        B("body", "vent", (vx, 1.64, 0.72), (0.30, 0.09, 0.03), dark)
        for i in range(3):
            B("body", "vent_slat", (vx, 1.615 + i * 0.028, 0.735),
              (0.27, 0.008, 0.01), trim)
    for i in range(5):
        B("body", "dash_btn", (-0.32 + i * 0.12, 1.44, 0.72),
          (0.08, 0.05, 0.02), trim)
    limb("body", "column", (0.55, 1.42, 0.52), (0.55, 1.62, 0.20), 0.045, dark)
    # 方向盘组（枢轴 .55,1.66,.12，可转动）
    torus("steering", "rim", (0.55, 1.66, 0.12), 0.205, 0.024, rubber,
          axis="z", major_seg=28, minor_seg=10)
    B("steering", "spoke_h", (0.55, 1.64, 0.13), (0.40, 0.055, 0.04), trim)
    B("steering", "spoke_v", (0.55, 1.53, 0.13), (0.055, 0.24, 0.04), trim)
    B("steering", "horn", (0.55, 1.66, 0.10), (0.17, 0.13, 0.07), dark,
      bevel=0.025)
    disc("steering", "horn_logo", (0.55, 1.66, 0.062), 0.035, 0.015, chrome,
         axis="z", verts=12)
    for sx in (0.55, -0.55):  # 前排座椅（座面顶1.17 同现有）
        B("body", "seat_base", (sx, 0.78, -0.18), (0.5, 0.42, 0.5), dark)
        B("body", "seat_cushion", (sx, 1.08, -0.18), (0.64, 0.18, 0.66),
          seat_m, bevel=0.06)
        B("body", "seat_back", (sx, 1.50, -0.52), (0.64, 0.88, 0.17), seat_m,
          bevel=0.06, rot=(math.radians(10), 0, 0))
        B("body", "headrest", (sx, 2.08, -0.60), (0.36, 0.24, 0.14), seat_m,
          bevel=0.05)
        for i in range(3):
            B("body", "seat_stitch", (sx - 0.18 + i * 0.18, 1.175, -0.18),
              (0.014, 0.006, 0.55), trim)
        strap("body", "belt", [(1.95, -0.62), (1.45, -0.48), (1.12, -0.30)],
              sx + (0.30 if sx > 0 else -0.30), 0.055, 0.012, dark)
    B("body", "bench_cushion", (0, 1.02, -1.38), (2.0, 0.2, 0.62), seat_m,
      bevel=0.06)
    B("body", "bench_back", (0, 1.44, -1.72), (2.0, 0.85, 0.17), seat_m,
      bevel=0.06, rot=(math.radians(10), 0, 0))
    for hx in (-0.6, 0.0, 0.6):
        B("body", "bench_headrest", (hx, 2.0, -1.80), (0.36, 0.22, 0.13),
          seat_m, bevel=0.045)
    for sx in (-1, 1):  # 门内衬/扶手/内拉手
        B("body", "door_card", (sx * 1.16, 0.98, -0.1), (0.09, 1.0, 3.5), trim)
        B("body", "armrest", (sx * 1.10, 1.24, -0.15), (0.10, 0.08, 0.95), dark,
          bevel=0.03)
        B("body", "inner_handle", (sx * 1.10, 1.48, 0.35), (0.05, 0.05, 0.30),
          chrome)
        B("body", "speaker", (sx * 1.11, 0.82, 0.55), (0.03, 0.30, 0.30), dark)
    B("body", "headliner", (0, 2.38, -0.35), (2.3, 0.09, 3.1), trim)
    B("body", "rearview", (0, 2.18, 0.98), (0.66, 0.22, 0.05), dark, bevel=0.02)
    B("body", "rearview_face", (0, 2.18, 0.95), (0.60, 0.17, 0.012), chrome)
    for px in (0.42, 0.62):
        B("body", "pedal", (px, 0.78, 0.78), (0.11, 0.20, 0.03), dark,
          rot=(math.radians(-28), 0, 0))
    return dict(cam=(5.2, 2.9, 5.6), look=(0, 1.15, 0), lens=42,
                ground_y=0.16, ground="asphalt", person=(2.6, 0.16, 1.4),
                pivots={"wheel_fl": (1.02, 0.70, 1.19),
                        "wheel_fr": (-1.02, 0.70, 1.19),
                        "wheel_rl": (1.02, 0.70, -1.19),
                        "wheel_rr": (-1.02, 0.70, -1.19),
                        "steering": (0.55, 1.66, 0.12)})

# ============================ 直升机 ============================
def build_helicopter():
    red = mat("paint_red", "#c62f2f", roughness=0.34, metallic=0.12)
    white = mat("paint_white", "#f2f3f5", roughness=0.38, metallic=0.1)
    dark = mat("dark", "#1c1e22", roughness=0.7)
    glass = mat("glass", "#5d8fb5", roughness=0.10, metallic=0.1, alpha=0.34)
    metal = mat("metal", "#8a9099", roughness=0.35, metallic=0.8)
    seat_m = mat("seat", "#4a3b2c", roughness=0.88, noise=16.0)
    yellow = mat("yellow", "#f2c230", roughness=0.5)
    head_m = mat("lamp_head", "#fff3b0", roughness=0.25, emission=0.8)
    tail_m = mat("lamp_tail", "#e83a2f", roughness=0.3, emission=0.9)
    screen = mat("screen", "#2b9e8f", roughness=0.2, emission=0.9)
    # 后机身放样 + 白腰线 + 机腹；前部下机身让出座舱（飞行员透玻璃可见）
    loft("body", "fuselage", [(-0.25, 1.06, 0.48, 2.58), (0.45, 1.10, 0.48, 2.60),
                              (1.35, 1.02, 0.58, 2.48), (2.15, 0.78, 0.82, 2.28),
                              (2.62, 0.48, 1.12, 2.10)], red, points=20, power=0.55)
    loft("body", "cheatline", [(-0.20, 1.085, 1.12, 1.44), (0.6, 1.125, 1.12, 1.44),
                               (1.5, 1.03, 1.16, 1.46), (2.3, 0.72, 1.30, 1.56)],
         white, points=20, power=0.55)
    loft("body", "belly", [(-1.9, 0.80, 0.42, 0.85), (-0.6, 0.92, 0.40, 0.88),
                           (0.9, 0.90, 0.42, 0.90), (2.2, 0.55, 0.72, 1.15)],
         dark, points=16, power=0.55)
    loft("body", "nose", [(-2.38, 0.42, 0.72, 1.30), (-2.05, 0.82, 0.55, 1.42),
                          (-1.35, 0.98, 0.48, 1.44), (-0.55, 1.04, 0.46, 1.46),
                          (-0.18, 1.06, 0.46, 1.48)], red, points=20, power=0.55)
    for sx in (-1, 1):  # 下车门板 + 门把手/铰链/脚踏
        B("body", "door", (sx * 1.01, 0.97, -0.85), (0.07, 0.92, 2.05), red,
          bevel=0.03)
        B("body", "door_stripe", (sx * 1.05, 1.28, -0.85), (0.03, 0.26, 2.05),
          white)
        B("body", "door_handle", (sx * 1.06, 1.18, -0.25), (0.04, 0.05, 0.26),
          metal)
        B("body", "step", (sx * 1.12, 0.52, -0.70), (0.30, 0.05, 0.55), metal)
    # 座舱玻璃罩放样 + 风挡框/中柱/雨刮
    loft("body", "canopy", [(-2.34, 0.48, 1.28, 2.02), (-2.02, 0.88, 1.30, 2.38),
                            (-1.35, 1.02, 1.32, 2.54), (-0.55, 1.06, 1.34, 2.58),
                            (-0.16, 1.07, 1.36, 2.58)], glass, points=20,
         power=0.6)
    limb("body", "center_pillar", (0, 1.42, -2.30), (0, 2.42, -1.92), 0.045,
         dark, verts=8)
    for sx in (-1, 1):
        limb("body", "a_pillar", (sx * 0.86, 1.36, -2.02), (sx * 0.98, 2.44, -1.30),
             0.05, dark, verts=8)
        limb("body", "wiper", (sx * 0.34, 1.48, -2.28), (sx * 0.52, 1.98, -2.14),
             0.016, dark, verts=5)
        B("body", "window_frame", (sx * 1.07, 1.95, -0.55), (0.04, 1.05, 0.08),
          dark)
    B("body", "roof_frame", (0, 2.56, -0.85), (1.95, 0.10, 1.85), red, bevel=0.04)
    # 发动机舱/进气格栅/排气
    B("body", "engine_deck", (0, 2.68, 0.55), (1.45, 0.52, 2.15), white,
      bevel=0.12)
    for i in range(5):
        B("body", "intake_slat", (0, 2.96, -0.05 + i * 0.22), (0.95, 0.03, 0.12),
          dark)
    for sx in (-1, 1):
        limb("body", "exhaust", (sx * 0.72, 2.58, 1.05), (sx * 0.92, 2.50, 1.55),
             0.13, metal, r1=0.15, verts=12)
        disc("body", "exhaust_mouth", (sx * 0.93, 2.50, 1.57), 0.12, 0.04, dark,
             axis="z", verts=12)
    # 尾梁/平尾/垂尾/尾橇
    limb("body", "tailboom", (0, 1.92, 2.30), (0, 2.30, 6.55), 0.36, red,
         r1=0.15, verts=14)
    limb("body", "tailband", (0, 2.13, 4.55), (0, 2.19, 5.15), 0.235, white,
         r1=0.205, verts=14)
    B("body", "stabilizer", (0, 2.25, 5.20), (2.30, 0.09, 0.62), red, bevel=0.03)
    for sx in (-1, 1):
        B("body", "stab_tip", (sx * 1.12, 2.32, 5.20), (0.06, 0.24, 0.50), yellow)
    extrude_x("body", "fin", [(5.92, 2.05), (6.78, 2.10), (6.72, 3.48),
                              (6.18, 3.52), (5.98, 2.75)], -0.06, 0.06, red)
    extrude_x("body", "fin_tip", [(6.18, 3.20), (6.72, 3.18), (6.72, 3.48),
                                  (6.18, 3.52)], -0.065, 0.065, yellow)
    extrude_x("body", "ventral", [(6.05, 2.05), (6.75, 2.08), (6.62, 1.45),
                                  (6.25, 1.50)], -0.05, 0.05, yellow)
    limb("body", "tail_skid", (0, 1.55, 6.45), (0, 1.18, 6.85), 0.035, metal)
    disc("body", "tail_hub_cap", (0.14, 2.80, 6.35), 0.15, 0.30, metal,
         axis="x", verts=12)
    # 尾桨组（枢轴 .28,2.8,6.35，绕 x 转）
    disc("rotor_tail", "hub", (0.28, 2.80, 6.35), 0.09, 0.10, dark, axis="x",
         verts=10)
    B("rotor_tail", "blade", (0.28, 2.80, 6.35), (0.06, 1.90, 0.17), dark,
      bevel=0.02)
    for sy in (-1, 1):
        B("rotor_tail", "tip", (0.28, 2.80 + sy * 0.86, 6.35),
          (0.07, 0.24, 0.18), yellow)
    # 滑橇起落架
    for sx in (-1, 1):
        limb("body", "skid", (sx * 0.95, 0.14, -1.85), (sx * 0.95, 0.14, 2.35),
             0.07, metal, verts=10)
        limb("body", "skid_nose", (sx * 0.95, 0.14, -1.85),
             (sx * 0.95, 0.42, -2.38), 0.065, metal, r1=0.05, verts=10)
        for zz in (-1.15, 1.25):
            limb("body", "strut", (sx * 0.95, 0.18, zz), (sx * 0.66, 0.72, zz),
                 0.055, metal, verts=8)
    for zz in (-1.15, 1.25):
        limb("body", "cross_tube", (-0.95, 0.34, zz), (0.95, 0.34, zz), 0.05,
             metal, verts=8)
    # 主旋翼：桅杆/斜盘静态，桨毂+4 桨叶组（枢轴 0,3.36,.25）
    disc("body", "mast", (0, 3.08, 0.25), 0.10, 0.55, dark, verts=12)
    disc("body", "swashplate", (0, 3.20, 0.25), 0.30, 0.07, metal, verts=18)
    blob("rotor_main", "hub", (0, 3.36, 0.25), (0.30, 0.16, 0.30), dark,
         subdiv=2)
    disc("rotor_main", "hub_cap", (0, 3.52, 0.25), 0.12, 0.10, yellow, verts=12)
    for i in range(4):
        t = i * math.pi / 2 + 0.4
        dx, dz = math.cos(t), math.sin(t)
        px, pz = -dz, dx
        root = (dx * 0.35, 3.36, 0.25 + dz * 0.35)
        tip = (dx * 5.28, 3.36, 0.25 + dz * 5.28)
        poly = [(root[0] + px * 0.20, root[2] + pz * 0.20),
                (tip[0] + px * 0.15, tip[2] + pz * 0.15),
                (tip[0] - px * 0.15, tip[2] - pz * 0.15),
                (root[0] - px * 0.20, root[2] - pz * 0.20)]
        extrude_y("rotor_main", "blade", poly, 3.33, 3.39, dark)
        tip_c = (dx * 5.02, 3.36, 0.25 + dz * 5.02)
        B("rotor_main", "blade_tip", tip_c, (0.55, 0.07, 0.32), yellow,
          rot=(0, -t, 0))
        limb("rotor_main", "grip", (dx * 0.18, 3.36, 0.25 + dz * 0.18),
             (dx * 0.55, 3.36, 0.25 + dz * 0.55), 0.075, metal, verts=8)
        limb("rotor_main", "pitch_link", (dx * 0.42, 3.34, 0.25 + dz * 0.42),
             (dx * 0.30, 3.20, 0.25 + dz * 0.30), 0.018, metal, verts=5)
    # 机头探照灯/航行灯/天线/空速管
    disc("body", "searchlight", (0, 1.10, -2.32), 0.17, 0.12, dark, axis="z",
         verts=16)
    disc("body", "searchlens", (0, 1.10, -2.39), 0.145, 0.03, head_m, axis="z",
         verts=16)
    blob("body", "nav_l", (1.13, 2.10, 0.40), (0.07, 0.07, 0.07), tail_m, subdiv=1)
    blob("body", "nav_r", (-1.13, 2.10, 0.40), (0.07, 0.07, 0.07), screen, subdiv=1)
    limb("body", "antenna", (0, 0.48, 1.55), (0, 0.18, 1.75), 0.02, dark, verts=5)
    limb("body", "pitot", (0.55, 1.30, -2.25), (0.62, 1.30, -2.75), 0.018, metal,
         verts=5)
    # 座舱内饰（坐标同现有 _build_cockpit）
    B("body", "floor", (0, 0.42, -0.7), (1.9, 0.1, 2.7), dark)
    B("body", "console", (0, 0.78, -1.15), (0.44, 0.52, 1.25), dark, bevel=0.04)
    for i in range(9):
        B("body", "console_btn", (-0.12 + (i % 3) * 0.12, 1.06,
                                 -1.50 + (i // 3) * 0.35),
          (0.05, 0.03, 0.05), screen if i % 3 == 0 else yellow)
    B("body", "panel", (0, 1.40, -1.86), (1.9, 0.72, 0.26), dark, bevel=0.05,
      rot=(math.radians(10), 0, 0))
    B("body", "glareshield", (0, 1.88, -1.78), (1.9, 0.07, 0.52), dark)
    for gx in (-0.66, -0.22, 0.22, 0.66):
        for gy in (1.28, 1.56):
            disc("body", "gauge_ring", (gx, gy, -1.72), 0.13, 0.04, white,
                 axis="z", verts=16)
            disc("body", "gauge_face", (gx, gy, -1.70), 0.105, 0.045, dark,
                 axis="z", verts=16)
    blob("body", "attitude", (0.44, 1.62, -1.68), (0.11, 0.11, 0.06), screen,
         subdiv=1)
    B("body", "mfd", (-0.44, 1.24, -1.70), (0.52, 0.34, 0.03), screen,
      bevel=0.015)
    # 周期杆组（枢轴 .44,.56,-.92）+ 总距杆组（枢轴 .10,.58,-.55）
    disc("stick", "boot", (0.44, 0.62, -0.92), 0.11, 0.16, dark, verts=12,
         r2=0.05)
    limb("stick", "shaft", (0.44, 0.62, -0.92), (0.44, 1.52, -0.94), 0.028, dark)
    B("stick", "grip", (0.44, 1.60, -0.94), (0.09, 0.17, 0.10), dark, bevel=0.03,
      rot=(math.radians(18), 0, 0))
    B("stick", "trigger", (0.44, 1.56, -1.00), (0.03, 0.08, 0.03), tail_m)
    limb("collective", "shaft", (0.10, 0.62, -0.55), (0.10, 1.46, -0.90),
         0.028, dark)
    B("collective", "grip", (0.10, 1.52, -0.92), (0.09, 0.09, 0.24), dark,
      bevel=0.03)
    for px in (0.24, 0.64):
        B("body", "pedal", (px, 0.80, -1.55), (0.20, 0.26, 0.04), metal,
          rot=(math.radians(-32), 0, 0))
    for sx in (0.44, -0.44):  # 双座椅（座面顶1.07）
        B("body", "seat_base", (sx, 0.68, -0.62), (0.5, 0.42, 0.5), dark)
        B("body", "seat_cushion", (sx, 0.98, -0.62), (0.66, 0.18, 0.66),
          seat_m, bevel=0.06)
        B("body", "seat_back", (sx, 1.42, -0.28), (0.66, 0.95, 0.17), seat_m,
          bevel=0.06, rot=(math.radians(9), 0, 0))
        B("body", "headrest", (sx, 2.02, -0.36), (0.38, 0.26, 0.14), seat_m,
          bevel=0.05)
        strap("body", "harness", [(1.92, -0.40), (1.40, -0.36), (1.05, -0.55)],
              sx, 0.09, 0.014, tail_m)
    B("body", "bulkhead", (0, 1.55, 0.55), (1.95, 2.0, 0.10), dark)
    B("body", "bulk_window", (0, 1.95, 0.49), (0.9, 0.6, 0.04), glass)
    B("body", "headliner", (0, 2.52, -0.55), (1.95, 0.09, 2.5), white)
    disc("body", "extinguisher", (0, 0.72, 0.28), 0.075, 0.42, tail_m, verts=12)
    B("body", "first_aid", (-0.72, 0.72, 0.30), (0.34, 0.26, 0.14), white,
      bevel=0.02)
    B("body", "aid_cross_v", (-0.72, 0.72, 0.22), (0.07, 0.20, 0.015), tail_m)
    B("body", "aid_cross_h", (-0.72, 0.72, 0.22), (0.20, 0.07, 0.015), tail_m)
    return dict(cam=(9.5, 5.2, -11.5), look=(0, 1.9, 1.6), lens=40,
                ground_y=0.07, ground="grass", person=(3.4, 0.07, -2.6),
                pivots={"rotor_main": (0, 3.36, 0.25),
                        "rotor_tail": (0.28, 2.80, 6.35),
                        "stick": (0.44, 0.56, -0.92),
                        "collective": (0.10, 0.58, -0.55)})

# ============================ 树木 ============================
def _tree_mats(dark_g, mid_g, light_g):
    return (mat("bark", "#5d4630", roughness=0.95, noise=14.0),
            mat("leaf_dark", dark_g, roughness=0.92, noise=10.0),
            mat("leaf_mid", mid_g, roughness=0.92, noise=10.0),
            mat("leaf_light", light_g, roughness=0.92, noise=10.0))

def _trunk(bark, points, radii):
    for (a, b, r0, r1) in zip(points, points[1:], radii, radii[1:]):
        limb("body", "trunk", a, b, r0, bark, r1=r1, verts=9)
    for i in range(5):  # 根颈外张
        t = 2 * math.pi * i / 5 + 0.4
        limb("body", "root", (0, 0.32, 0),
             (math.cos(t) * 0.55, -0.16, math.sin(t) * 0.55),
             0.13, bark, r1=0.045, verts=6)

def build_tree_round():
    bark, ld, lm, ll = _tree_mats("#3e6b34", "#578c3f", "#7cb254")
    lean = (0.22, 0, -0.14)
    _trunk(bark, [(0, -0.18, 0), (0.03, 1.4, -0.02), (lean[0], 2.75, lean[2])],
           [0.46, 0.30, 0.17])
    crown = (lean[0], 4.55, lean[2])
    greens = [lm, ld, ll, lm, ld, lm]
    for i in range(5):  # 主枝+次枝伸入冠内
        t = 2 * math.pi * i / 5 + 0.5
        tip = (crown[0] + math.cos(t) * 1.45, crown[1] + rng.uniform(-0.7, 0.45),
               crown[2] + math.sin(t) * 1.45)
        mid = ((lean[0] + tip[0]) / 2, 3.55, (lean[2] + tip[2]) / 2)
        limb("body", "branch", (lean[0], 2.6, lean[2]), mid, 0.11, bark,
             r1=0.07, verts=6)
        limb("body", "branch", mid, tip, 0.07, bark, r1=0.032, verts=5)
        tip2 = (tip[0] + rng.uniform(-0.6, 0.6), tip[1] + 0.55,
                tip[2] + rng.uniform(-0.6, 0.6))
        limb("body", "twig", mid, tip2, 0.045, bark, r1=0.02, verts=5)
    blob("body", "crown", crown, (1.85, 1.45, 1.85), lm, subdiv=2, jitter=0.16,
         seed=11)
    for i in range(6):
        t = 2 * math.pi * i / 6 + 0.35
        dist = 1.55 + (i % 3) * 0.22
        c = (crown[0] + math.cos(t) * dist, crown[1] - 0.55 + (i % 2) * 0.85,
             crown[2] + math.sin(t) * dist)
        r = 1.02 + (i % 3) * 0.16
        blob("body", "crown_ring", c, (r, r * 0.82, r), greens[i], subdiv=2,
             jitter=0.20, seed=20 + i)
    blob("body", "crown_top", (crown[0] - 0.25, crown[1] + 1.18, crown[2] + 0.2),
         (1.18, 0.92, 1.18), ll, subdiv=2, jitter=0.18, seed=31)
    blob("body", "crown_under", (crown[0] + 0.7, crown[1] - 1.38, crown[2] - 0.5),
         (1.05, 0.72, 1.05), ld, subdiv=2, jitter=0.18, seed=32)
    for i in range(10):  # 小叶簇破轮廓
        t = rng.uniform(0, 2 * math.pi)
        dist = rng.uniform(1.7, 2.45)
        c = (crown[0] + math.cos(t) * dist, crown[1] + rng.uniform(-1.15, 1.25),
             crown[2] + math.sin(t) * dist)
        r = rng.uniform(0.42, 0.66)
        blob("body", "leaf_cluster", c, (r, r * 0.8, r), greens[i % 6],
             subdiv=1, jitter=0.24, seed=40 + i)
    return dict(cam=(7.5, 4.6, -9.5), look=(0, 3.4, 0), lens=42,
                ground_y=0.0, ground="grass", person=(3.6, 0, 1.8), pivots={})

def build_tree_pine():
    bark, ld, lm, ll = _tree_mats("#2c5238", "#38684a", "#4d8560")
    _trunk(bark, [(0, -0.18, 0), (0, 1.6, 0), (0.05, 4.2, 0.03), (0.08, 6.9, 0.05)],
           [0.40, 0.26, 0.15, 0.06])
    tiers = [(1.35, 1.82), (2.45, 1.58), (3.55, 1.32), (4.65, 1.02), (5.70, 0.70)]
    greens = [ld, lm, ld, lm, ll]
    for j, (y, r) in enumerate(tiers):
        blob("body", "tier", (0.03 * j, y + 0.42, 0.02 * j), (r, 0.62, r),
             greens[j], subdiv=2, jitter=0.15, seed=60 + j)
        for i in range(7):  # 层缘下垂小簇
            t = 2 * math.pi * i / 7 + j * 0.45
            c = (math.cos(t) * r * 0.92, y + 0.16, math.sin(t) * r * 0.92)
            blob("body", "tier_rim", c, (0.40, 0.34, 0.40), greens[(j + i) % 5],
                 subdiv=1, jitter=0.22, seed=70 + j * 7 + i)
        for i in range(4):  # 层下枝
            t = 2 * math.pi * i / 4 + j * 0.7
            limb("body", "branch", (0, y + 0.25, 0),
                 (math.cos(t) * r * 0.85, y + 0.05, math.sin(t) * r * 0.85),
                 0.05, bark, r1=0.025, verts=5)
    blob("body", "tip", (0.08, 7.18, 0.05), (0.36, 0.58, 0.36), ll, subdiv=2,
         jitter=0.14, seed=99)
    return dict(cam=(7.0, 4.8, -9.5), look=(0, 3.8, 0), lens=42,
                ground_y=0.0, ground="grass", person=(3.4, 0, 1.6), pivots={})

def build_tree_willow():
    bark, ld, lm, ll = _tree_mats("#4d7a3a", "#6da34a", "#8fc163")
    _trunk(bark, [(0, -0.18, 0), (0.05, 1.9, 0), (-0.08, 3.35, 0.06)],
           [0.44, 0.28, 0.15])
    for i in range(3):
        t = 2 * math.pi * i / 3 + 0.5
        limb("body", "branch", (-0.08, 3.25, 0.06),
             (math.cos(t) * 1.35, 4.60, math.sin(t) * 1.35), 0.09, bark,
             r1=0.04, verts=6)
    blob("body", "dome", (0, 5.18, 0), (1.78, 1.06, 1.78), lm, subdiv=2,
         jitter=0.15, seed=111)
    blob("body", "dome_top", (0.5, 5.78, -0.3), (1.08, 0.76, 1.08), ll,
         subdiv=2, jitter=0.17, seed=112)
    blob("body", "dome_side", (-0.95, 5.35, 0.55), (0.95, 0.72, 0.95), ld,
         subdiv=2, jitter=0.17, seed=113)
    greens = [lm, ll, ld, lm]
    for i in range(9):  # 周圈下垂长簇+细枝
        t = 2 * math.pi * i / 9 + 0.25
        dist = 1.62 + (i % 3) * 0.20
        c = (math.cos(t) * dist, 3.78 + (i % 2) * 0.32, math.sin(t) * dist)
        blob("body", "droop", c, (0.54, 1.28, 0.54), greens[i % 4], subdiv=2,
             jitter=0.20, seed=120 + i)
        limb("body", "droop_stem", (math.cos(t) * 1.15, 4.95, math.sin(t) * 1.15),
             (c[0], c[1] - 1.05, c[2]), 0.022, ld, r1=0.012, verts=4)
    for i in range(8):
        t = rng.uniform(0, 2 * math.pi)
        c = (math.cos(t) * rng.uniform(1.5, 2.2), rng.uniform(3.1, 4.3),
             math.sin(t) * rng.uniform(1.5, 2.2))
        blob("body", "droop_small", c, (0.34, 0.72, 0.34), greens[i % 4],
             subdiv=1, jitter=0.24, seed=140 + i)
    return dict(cam=(7.5, 4.4, -9.5), look=(0, 3.6, 0), lens=42,
                ground_y=0.0, ground="grass", person=(3.6, 0, 1.8), pivots={})

# ============================ 路灯 ============================
def build_streetlight():
    pole_m = mat("pole", "#3a3f47", roughness=0.5, metallic=0.55)
    dark = mat("dark", "#22252b", roughness=0.65, metallic=0.3)
    lamp_m = mat("lamp", "#ffdf9e", roughness=0.25, emission=1.4)
    chrome = mat("chrome", "#c8ccd2", roughness=0.3, metallic=0.8)
    disc("body", "flange", (0, 0.045, 0), 0.24, 0.09, pole_m, verts=18)
    for i in range(4):
        t = math.pi / 4 + i * math.pi / 2
        disc("body", "bolt", (math.cos(t) * 0.18, 0.11, math.sin(t) * 0.18),
             0.025, 0.05, chrome, verts=6)
    disc("body", "base_collar", (0, 0.34, 0), 0.175, 0.52, pole_m, verts=16,
         r2=0.125)
    B("body", "access_panel", (0, 0.36, -0.145), (0.16, 0.34, 0.025), dark,
      bevel=0.01)
    disc("body", "panel_screw", (0, 0.48, -0.165), 0.016, 0.015, chrome,
         axis="z", verts=6)
    disc("body", "pole", (0, 3.0, 0), 0.115, 6.0, pole_m, verts=14, r2=0.072)
    torus("body", "ring_low", (0, 0.62, 0), 0.125, 0.022, dark, major_seg=18,
          minor_seg=6)
    torus("body", "ring_high", (0, 5.68, 0), 0.082, 0.018, dark, major_seg=16,
          minor_seg=6)
    # 弯臂（灯头中心 1.25,6.05 同现有）+ 斜撑
    pts = [(0, 5.82, 0), (0.42, 6.00, 0), (0.90, 6.08, 0), (1.22, 6.06, 0)]
    for a, b in zip(pts, pts[1:]):
        limb("body", "arm", a, b, 0.048, pole_m, r1=0.040, verts=10)
    limb("body", "brace", (0, 5.42, 0), (0.82, 6.04, 0), 0.020, pole_m, verts=6)
    B("body", "head_housing", (1.25, 6.10, 0), (0.82, 0.17, 0.36), dark,
      bevel=0.05)
    for i in range(4):
        B("body", "heat_fin", (1.02 + i * 0.16, 6.21, 0), (0.035, 0.07, 0.30),
          pole_m)
    B("body", "lens", (1.25, 6.005, 0), (0.62, 0.045, 0.26), lamp_m, bevel=0.02)
    disc("body", "photocell", (0.98, 6.23, 0), 0.035, 0.06, chrome, verts=10)
    disc("body", "pole_cap", (0, 6.03, 0), 0.075, 0.07, dark, verts=12)
    return dict(cam=(4.6, 3.6, -6.2), look=(0.55, 3.1, 0), lens=42,
                ground_y=0.0, ground="paving", person=(1.5, 0, 1.3), pivots={})

# ============================ 篮球架 ============================
def build_basketball_hoop():
    green = mat("green", "#2e6b4f", roughness=0.5, metallic=0.35)
    white = mat("board", "#f2f2ee", roughness=0.55)
    red = mat("red", "#c0392b", roughness=0.55)
    orange = mat("rim", "#d96c2c", roughness=0.4, metallic=0.5)
    net_m = mat("net", "#d8d8d2", roughness=0.9)
    grey = mat("base", "#8a8d90", roughness=0.85, noise=12.0)
    B("body", "base_pad", (0, 0.07, 0.12), (0.72, 0.14, 0.95), grey, bevel=0.03)
    disc("body", "pole", (0, 1.95, 0), 0.145, 3.9, green, verts=16, r2=0.115)
    torus("body", "collar", (0, 0.32, 0), 0.16, 0.03, green, major_seg=16,
          minor_seg=6)
    for i in range(4):
        t = math.pi / 4 + i * math.pi / 2
        disc("body", "bolt", (math.cos(t) * 0.24, 0.17, 0.12 + math.sin(t) * 0.24),
             0.028, 0.06, grey, verts=6)
    B("body", "arm", (0, 3.74, -0.55), (0.16, 0.18, 1.18), green)
    limb("body", "brace", (0, 2.85, -0.02), (0, 3.62, -1.0), 0.045, green,
         verts=8)
    for sx in (-1, 1):
        limb("body", "side_brace", (0, 3.30, -0.05), (sx * 0.72, 3.72, -1.0),
             0.032, green, verts=7)
    # 篮板 1.8x1.05 中心 (0,3.45,-1.05) + 边框 + 红方框 + 底部护垫
    B("body", "board", (0, 3.45, -1.05), (1.80, 1.05, 0.07), white, bevel=0.02)
    for sx in (-1, 1):
        B("body", "board_frame_v", (sx * 0.88, 3.45, -1.095), (0.06, 1.05, 0.03),
          green)
    for sy in (-1, 1):
        B("body", "board_frame_h", (0, 3.45 + sy * 0.505, -1.095),
          (1.80, 0.06, 0.03), green)
    B("body", "square_t", (0, 3.565, -1.10), (0.75, 0.05, 0.02), red)
    B("body", "square_b", (0, 3.035, -1.10), (0.75, 0.05, 0.02), red)
    for sx in (-1, 1):
        B("body", "square_v", (sx * 0.35, 3.30, -1.10), (0.05, 0.58, 0.02), red)
    B("body", "pad", (0, 2.98, -1.10), (1.80, 0.14, 0.06), green, bevel=0.025)
    # 篮筐（中心 0,3.05,-1.45 径.46）+ 弹簧座 + 网
    B("body", "rim_mount", (0, 3.02, -1.16), (0.16, 0.14, 0.22), orange)
    disc("body", "rim_spring", (0, 2.96, -1.20), 0.045, 0.12, grey, axis="z",
         verts=10)
    torus("body", "rim", (0, 3.05, -1.45), 0.207, 0.023, orange, major_seg=28,
          minor_seg=8)
    rings = [(0.20, 3.03, 0.0), (0.155, 2.83, 0.26), (0.125, 2.63, 0.0)]
    ring_pts = []
    for r, y, off in rings:
        pts = []
        for i in range(12):
            t = 2 * math.pi * i / 12 + off
            pts.append((math.cos(t) * r, y, -1.45 + math.sin(t) * r))
        ring_pts.append(pts)
    for j in range(2):
        for i in range(12):
            limb("body", "net", ring_pts[j][i], ring_pts[j + 1][i], 0.008,
                 net_m, verts=4)
            limb("body", "net", ring_pts[j][i],
                 ring_pts[j + 1][(i + 1) % 12], 0.008, net_m, verts=4)
    for r, y, _off in rings[1:]:
        torus("body", "net_ring", (0, y, -1.45), r, 0.007, net_m, major_seg=24,
              minor_seg=4)
    return dict(cam=(4.4, 3.2, -7.0), look=(0, 2.1, -0.7), lens=42,
                ground_y=0.0, ground="court", person=(2.2, 0, -2.4), pivots={})

# ============================ 书包 ============================
def build_backpack():
    main_m = mat("main", "#8c2434", roughness=0.88, noise=18.0)
    trim = mat("trim", "#f0ece4", roughness=0.85)
    dark = mat("dark", "#23262b", roughness=0.9, noise=16.0)
    accent = mat("accent", "#274b73", roughness=0.8)
    reflect = mat("reflective", "#c8ccd2", roughness=0.35, metallic=0.6)
    gold = mat("emblem", "#d9a441", roughness=0.35, metallic=0.7)
    # 包体放样（背板面 z≈0，包体向 -Z，约 .35x.45x.18）
    loft("body", "pack", [(0.005, 0.145, -0.425, -0.01), (-0.07, 0.165, -0.445, 0.005),
                          (-0.14, 0.155, -0.435, -0.02), (-0.175, 0.125, -0.40, -0.06)],
         main_m, points=18, power=0.42)
    B("body", "back_pad", (0, -0.22, 0.012), (0.25, 0.34, 0.028), dark,
      bevel=0.03)
    for sx in (-1, 1):
        B("body", "back_rib", (sx * 0.07, -0.22, 0.028), (0.07, 0.30, 0.018),
          accent, bevel=0.02)
    B("body", "bottom", (0, -0.425, -0.075), (0.30, 0.05, 0.16), dark, bevel=0.02)
    B("body", "bottom_stripe", (0, -0.39, -0.16), (0.26, 0.018, 0.012), trim)
    # 前袋+袋盖+拉链+校徽+反光条
    loft("body", "front_pocket", [(-0.155, 0.105, -0.385, -0.165),
                                  (-0.195, 0.10, -0.375, -0.175),
                                  (-0.21, 0.085, -0.355, -0.195)],
         main_m, points=16, power=0.45)
    B("body", "pocket_flap", (0, -0.185, -0.19), (0.20, 0.045, 0.05), accent,
      bevel=0.015)
    B("body", "pocket_zip", (0, -0.212, -0.212), (0.165, 0.013, 0.01), dark)
    for i in range(9):
        B("body", "zip_tooth", (-0.072 + i * 0.018, -0.212, -0.218),
          (0.008, 0.008, 0.006), reflect)
    B("body", "zip_pull", (0.095, -0.235, -0.212), (0.016, 0.045, 0.008), gold,
      rot=(0, 0, math.radians(-18)))
    disc("body", "emblem_disc", (0, -0.29, -0.212), 0.047, 0.012, gold,
         axis="z", verts=20)
    torus("body", "emblem_ring", (0, -0.29, -0.218), 0.047, 0.007, accent,
          axis="z", major_seg=20, minor_seg=6)
    extrude_z("body", "emblem_star", star_poly(0, -0.29, 0.032), -0.224, -0.216,
              trim)
    B("body", "reflect_strip", (0, -0.362, -0.205), (0.175, 0.017, 0.008),
      reflect)
    # 主拉链 U 形 + 双拉头
    for sx in (-1, 1):
        B("body", "main_zip", (sx * 0.128, -0.20, -0.152), (0.013, 0.29, 0.01),
          dark)
        B("body", "main_pull", (sx * 0.128, -0.085, -0.162), (0.017, 0.05, 0.008),
          gold, rot=(0, 0, sx * math.radians(-16)))
    B("body", "main_zip_top", (0, -0.052, -0.145), (0.262, 0.013, 0.01), dark)
    # 侧袋+松紧口+水壶
    for sx in (-1, 1):
        B("body", "side_pocket", (sx * 0.163, -0.32, -0.07), (0.04, 0.14, 0.10),
          main_m, bevel=0.015)
        B("body", "side_elastic", (sx * 0.165, -0.255, -0.07),
          (0.042, 0.022, 0.102), trim)
        B("body", "compression", (sx * 0.168, -0.16, -0.07), (0.02, 0.16, 0.035),
          dark)
        B("body", "buckle", (sx * 0.172, -0.16, -0.07), (0.025, 0.05, 0.05),
          dark, bevel=0.008)
    disc("body", "bottle", (0.172, -0.27, -0.07), 0.031, 0.19, accent, verts=14)
    disc("body", "bottle_cap", (0.172, -0.165, -0.07), 0.020, 0.035, dark,
         verts=10)
    # 提手
    arc_boxes("body", "handle", (0, -0.005, -0.07), 0.055, 0.032, 0.018, dark,
              -1.35, 1.35, count=7, plane="xy")
    for sx in (-1, 1):
        B("body", "handle_mount", (sx * 0.055, -0.01, -0.07), (0.03, 0.045, 0.04),
          dark)
    # 双肩带：背段->过肩->胸前（z 至 .245）+ 饰条+调节扣+胸带
    for sx in (-1, 1):
        x = sx * 0.105
        path = [(-0.16, 0.02), (-0.02, 0.035), (0.035, 0.13), (0.005, 0.245),
                (-0.14, 0.252), (-0.275, 0.248)]
        strap("body", "shoulder_strap", path, x, 0.06, 0.018, dark)
        strap("body", "strap_stripe", path[2:], x, 0.016, 0.024, trim)
        B("body", "adjuster", (x, -0.20, 0.262), (0.065, 0.05, 0.016), dark,
          bevel=0.006)
        B("body", "adjuster_bar", (x, -0.20, 0.272), (0.05, 0.012, 0.008),
          reflect)
    B("body", "sternum_strap", (0, -0.10, 0.258), (0.21, 0.032, 0.014), dark)
    B("body", "sternum_buckle", (0, -0.10, 0.268), (0.055, 0.04, 0.014), accent,
      bevel=0.006)
    return dict(cam=(0.62, 0.18, -0.95), look=(0, -0.20, -0.02), lens=48,
                ground_y=-0.46, ground="paving", person=None, pivots={},
                torso=True)

# ============================ 长椅 ============================
def build_bench():
    wood = mat("wood", "#9a6b42", roughness=0.82, noise=14.0)
    wood2 = mat("wood_light", "#b58554", roughness=0.82, noise=14.0)
    iron = mat("iron", "#2e4a3e", roughness=0.5, metallic=0.55)
    chrome = mat("bolt", "#c8ccd2", roughness=0.3, metallic=0.8)
    for i in range(4):  # 座面木条（1.9x.55 顶高.54）
        B("body", "seat_slat", (0, 0.505, -0.20 + i * 0.14), (1.90, 0.055, 0.115),
          wood if i % 2 else wood2, bevel=0.015)
    for i in range(3):  # 靠背木条微倾
        B("body", "back_slat", (0, 0.72 + i * 0.17, -0.30 - i * 0.035),
          (1.90, 0.13, 0.045), wood if i % 2 else wood2, bevel=0.015,
          rot=(math.radians(-12), 0, 0))
    for sx in (-1, 1):  # 铸铁侧架：前腿/后腿连靠背/扶手/横撑
        x = sx * 0.86
        extrude_x("body", "side_frame",
                  [(0.26, 0.0), (0.30, 0.0), (0.24, 0.48), (-0.24, 0.48),
                   (-0.34, 1.06), (-0.42, 1.06), (-0.30, 0.0), (-0.22, 0.0),
                   (-0.16, 0.40), (0.16, 0.40)], x - 0.035, x + 0.035, iron)
        B("body", "armrest", (x, 0.68, 0.02), (0.09, 0.05, 0.62), wood,
          bevel=0.02)
        limb("body", "arm_support", (x, 0.48, 0.24), (x, 0.67, 0.26), 0.028,
             iron, verts=7)
        for z in (-0.20, 0.20):
            disc("body", "foot_pad", (x, 0.02, z), 0.075, 0.04, iron, verts=10)
        for i in range(4):
            disc("body", "seat_bolt", (sx * 0.90, 0.535, -0.20 + i * 0.14),
                 0.016, 0.02, chrome, axis="x", verts=6)
    limb("body", "tie_rod", (-0.86, 0.22, 0.10), (0.86, 0.22, 0.10), 0.022,
         iron, verts=7)
    return dict(cam=(2.6, 1.7, -3.2), look=(0, 0.55, 0), lens=44,
                ground_y=0.0, ground="paving", person=(1.7, 0, 0.9), pivots={})

# ============================ 垃圾桶 ============================
def build_trash_bin():
    green = mat("green", "#3f6b4f", roughness=0.55, metallic=0.35)
    dark = mat("dark", "#1e2226", roughness=0.8)
    yellow = mat("band", "#e8c832", roughness=0.55)
    chrome = mat("chrome", "#c8ccd2", roughness=0.3, metallic=0.8)
    white = mat("label", "#f0ece4", roughness=0.7)
    lathe("body", "bin", [(0.20, 0.02), (0.255, 0.06), (0.275, 0.30),
                          (0.275, 0.62), (0.285, 0.68)], green, segments=22)
    for i in range(12):  # 竖向加强筋
        t = 2 * math.pi * i / 12
        B("body", "rib", (math.cos(t) * 0.278, 0.36, math.sin(t) * 0.278),
          (0.028, 0.52, 0.028), green, rot=(0, -t, 0))
    torus("body", "rim", (0, 0.685, 0), 0.278, 0.024, dark, major_seg=26,
          minor_seg=7)
    lathe("body", "lid", [(0.285, 0.68), (0.27, 0.75), (0.18, 0.80),
                          (0.05, 0.825)], green, segments=22)
    B("body", "slot", (0, 0.62, -0.272), (0.30, 0.11, 0.03), dark, bevel=0.02)
    B("body", "slot_lip", (0, 0.685, -0.278), (0.34, 0.025, 0.035), chrome)
    torus("body", "band", (0, 0.52, 0), 0.280, 0.020, yellow, major_seg=26,
          minor_seg=6)
    B("body", "label", (0, 0.36, -0.285), (0.20, 0.16, 0.015), white, bevel=0.01)
    for i in range(3):
        B("body", "label_line", (0, 0.40 - i * 0.045, -0.295),
          (0.14 - i * 0.025, 0.018, 0.008), green)
    B("body", "pedal", (0, 0.06, -0.32), (0.20, 0.035, 0.12), chrome,
      rot=(math.radians(-10), 0, 0))
    disc("body", "base", (0, 0.025, 0), 0.24, 0.05, dark, verts=20)
    return dict(cam=(1.35, 1.05, -1.65), look=(0, 0.42, 0), lens=46,
                ground_y=0.0, ground="paving", person=(0.95, 0, 0.55),
                pivots={})

# ============================ 旗杆红旗 ============================
def build_flagpole():
    stone = mat("stone", "#b9b4a8", roughness=0.9, noise=12.0)
    stone2 = mat("stone_light", "#cfc9ba", roughness=0.9, noise=12.0)
    silver = mat("silver", "#c9ced4", roughness=0.28, metallic=0.85)
    gold = mat("gold", "#d9a441", roughness=0.3, metallic=0.8)
    red = mat("flag_red", "#c62f2f", roughness=0.85, noise=8.0)
    dark = mat("dark", "#2b2e33", roughness=0.7)
    B("body", "base1", (0, 0.28, 0), (4.6, 0.56, 4.6), stone, bevel=0.04)
    B("body", "base2", (0, 0.80, 0), (3.3, 0.50, 3.3), stone2, bevel=0.04)
    disc("body", "base3", (0, 1.35, 0), 0.50, 0.65, stone, verts=22)
    disc("body", "collar", (0, 1.72, 0), 0.20, 0.18, silver, verts=16)
    disc("body", "pole", (0, 10.1, 0), 0.105, 17.0, silver, verts=16, r2=0.055)
    blob("body", "finial", (0, 18.85, 0), (0.19, 0.19, 0.19), gold, subdiv=2)
    disc("body", "finial_neck", (0, 18.62, 0), 0.06, 0.14, gold, verts=10)
    # 红旗面：波浪网格朝 +X 展开（x .16..3.86，y 16.58..18.52）
    nx, ny = 14, 7
    verts, faces = [], []
    for j in range(ny + 1):
        for i in range(nx + 1):
            fx = i / nx
            x = 0.16 + fx * 3.70
            y = 16.58 + (j / ny) * 1.94 - fx * fx * 0.22
            z = math.sin(fx * 5.2 + j * 0.35) * 0.16 * fx
            verts.append((x, y, z))
    for j in range(ny):
        for i in range(nx):
            a = j * (nx + 1) + i
            faces.append((a, a + 1, a + nx + 2, a + nx + 1))
    mesh_obj("body", "flag", verts, faces, red, smooth=True)
    # 五星（双面，左上 canton）
    for side in (-1, 1):
        z0 = side * 0.065
        extrude_z("body", "star_big", star_poly(0.78, 18.02, 0.30),
                  min(z0, z0 + side * 0.02), max(z0, z0 + side * 0.02), gold)
        for k, (sx, sy) in enumerate(((1.28, 18.30), (1.38, 18.08),
                                      (1.38, 17.82), (1.28, 17.60))):
            extrude_z("body", "star_small", star_poly(sx, sy, 0.10),
                      min(z0, z0 + side * 0.02), max(z0, z0 + side * 0.02),
                      gold)
    limb("body", "halyard", (0.10, 18.45, 0.10), (0.13, 2.30, 0.10), 0.012,
         dark, verts=5)
    limb("body", "halyard2", (-0.10, 18.45, 0.10), (-0.13, 2.30, 0.10), 0.012,
         dark, verts=5)
    B("body", "winch", (0, 2.15, 0.16), (0.24, 0.34, 0.14), dark, bevel=0.03)
    disc("body", "winch_wheel", (0.16, 2.15, 0.16), 0.11, 0.04, silver,
         axis="x", verts=14)
    for sx in (-1, 1):
        B("body", "plaque", (sx * 0.0, 0.82, -1.66), (1.5, 0.34, 0.03), gold)
        break
    return dict(cam=(11.5, 8.5, -15.5), look=(1.0, 8.6, 0), lens=34,
                ground_y=0.0, ground="paving", person=(3.6, 0, 2.6), pivots={})

# ============================ 宣传栏 ============================
def build_bulletin_board():
    frame = mat("frame", "#39414a", roughness=0.5, metallic=0.5)
    panel = mat("panel", "#e8e4d8", roughness=0.8)
    roof_m = mat("roof", "#2e5a7a", roughness=0.55, metallic=0.3)
    red = mat("red", "#c62f2f", roughness=0.7)
    poster_a = mat("poster_a", "#7fb2d9", roughness=0.85)
    poster_b = mat("poster_b", "#a8c69a", roughness=0.85)
    glass = mat("glass", "#b9d2e2", roughness=0.12, alpha=0.22)
    grey = mat("text", "#6a6e74", roughness=0.85)
    for sz in (-1, 1):  # 立柱（长轴 Z，总长 4.6）
        B("body", "post", (0, 1.05, sz * 2.05), (0.16, 2.10, 0.16), frame,
          bevel=0.02)
        B("body", "foot", (0, 0.06, sz * 2.05), (0.55, 0.12, 0.45), frame,
          bevel=0.02)
    B("body", "frame_box", (0, 1.30, 0), (0.18, 1.70, 4.60), frame, bevel=0.03)
    B("body", "panel", (0, 1.32, 0), (0.20, 1.48, 4.36), panel)
    for side in (-1, 1):  # 双面海报+标题条+文字线+玻璃
        x = side * 0.115
        B("body", "title_bar", (x, 1.92, 0), (0.025, 0.24, 4.10), red)
        for i in range(6):
            B("body", "title_char", (side * 0.132, 1.92, -1.55 + i * 0.62),
              (0.012, 0.14, 0.34), panel)
        for i, z in enumerate((-1.45, 0.0, 1.45)):
            B("body", "poster", (x, 1.22, z), (0.022, 1.02, 1.24),
              poster_a if i % 2 == 0 else poster_b)
            B("body", "poster_img", (side * 0.13, 1.48, z), (0.012, 0.42, 1.02),
              red if i == 1 else frame)
            for j in range(4):
                B("body", "poster_line", (side * 0.13, 1.12 - j * 0.13, z),
                  (0.012, 0.035, 0.95 - j * 0.09), grey)
        B("body", "glass", (side * 0.145, 1.32, 0), (0.012, 1.48, 4.36), glass)
    for side in (-1, 1):  # 双坡顶棚
        B("body", "roof_slab", (side * 0.30, 2.32, 0), (0.72, 0.07, 5.05),
          roof_m, bevel=0.02, rot=(0, 0, side * math.radians(-16)))
    B("body", "ridge", (0, 2.46, 0), (0.16, 0.09, 5.05), frame, bevel=0.03)
    B("body", "sill", (0, 0.42, 0), (0.34, 0.10, 4.70), frame, bevel=0.02)
    return dict(cam=(5.6, 2.6, -4.6), look=(0, 1.25, 0), lens=42,
                ground_y=0.0, ground="paving", person=(2.4, 0, 2.2), pivots={})

# ============================ 足球门 ============================
def build_soccer_goal():
    white = mat("frame", "#f2f2ee", roughness=0.4, metallic=0.4)
    net_m = mat("net", "#e4e6e2", roughness=0.9)
    dark = mat("dark", "#2b2e33", roughness=0.7)
    # 门柱 x±3.66 横梁 2.44，门口朝 -Z，网箱向 +Z 进深（顶1.0/底1.6）
    for sx in (-1, 1):
        disc("body", "post", (sx * 3.66, 1.22, 0), 0.075, 2.44, white, verts=14)
        limb("body", "top_rail", (sx * 3.66, 2.44, 0), (sx * 3.66, 2.44, 1.0),
             0.045, white, verts=8)
        limb("body", "back_slant", (sx * 3.66, 2.44, 1.0),
             (sx * 3.66, 0.05, 1.62), 0.045, white, verts=8)
        limb("body", "ground_rail", (sx * 3.66, 0.05, 0), (sx * 3.66, 0.05, 1.62),
             0.04, white, verts=8)
        disc("body", "post_cap", (sx * 3.66, 2.47, 0), 0.085, 0.06, dark, verts=12)
        B("body", "anchor", (sx * 3.66, 0.04, 1.55), (0.30, 0.08, 0.30), dark)
    disc("body", "crossbar", (0, 2.44, 0), 0.075, 7.47, white, axis="x", verts=14)
    limb("body", "back_top", (-3.66, 2.44, 1.0), (3.66, 2.44, 1.0), 0.04, white,
         verts=8)
    limb("body", "back_bottom", (-3.66, 0.05, 1.62), (3.66, 0.05, 1.62), 0.04,
         white, verts=8)
    # 球网：后网斜面网格 + 顶网 + 两侧网（细柱）
    for i in range(15):
        x = -3.66 + i * (7.32 / 14)
        limb("body", "net_back_v", (x, 2.42, 1.0), (x, 0.07, 1.60), 0.011, net_m,
             verts=4)
        limb("body", "net_top", (x, 2.44, 0.02), (x, 2.44, 1.0), 0.011, net_m,
             verts=4)
    for j in range(6):
        f = j / 5
        y = 2.42 - f * 2.35
        z = 1.0 + f * 0.60
        limb("body", "net_back_h", (-3.66, y, z), (3.66, y, z), 0.011, net_m,
             verts=4)
    for j in range(3):
        z = 0.28 + j * 0.36
        limb("body", "net_top_h", (-3.66, 2.44, z), (3.66, 2.44, z), 0.011,
             net_m, verts=4)
    for sx in (-1, 1):
        x = sx * 3.66
        for i in range(4):
            f = i / 3
            limb("body", "net_side_v", (x, 2.44, f * 1.0),
                 (x, 0.05, f * 1.62), 0.011, net_m, verts=4)
        for j in range(4):
            y = 0.55 + j * 0.55
            z_back = 1.62 - (y / 2.44) * 0.62
            limb("body", "net_side_h", (x, y, 0.0), (x, y, z_back), 0.011,
                 net_m, verts=4)
    return dict(cam=(6.8, 3.4, -8.5), look=(0, 1.25, 0.7), lens=42,
                ground_y=0.0, ground="grass", person=(4.8, 0, -1.6), pivots={})

# ============================ 课桌椅 ============================
def _chair(cx, cz, facing_z, seat_m, frame_m, seat_h=0.46, back_h=0.89):
    """简易椅：facing_z=+1 坐者朝 +Z（靠背在 -Z），-1 反之。"""
    B("body", "chair_seat", (cx, seat_h, cz), (0.42, 0.05, 0.42), seat_m,
      bevel=0.02)
    B("body", "chair_back", (cx, (seat_h + back_h) / 2 + 0.06,
                             cz - facing_z * 0.22),
      (0.42, back_h - seat_h - 0.02, 0.045), seat_m, bevel=0.02,
      rot=(facing_z * math.radians(-7), 0, 0))
    for sx in (-1, 1):
        for sz in (-1, 1):
            limb("body", "chair_leg", (cx + sx * 0.18, seat_h - 0.02,
                                       cz + sz * 0.18),
                 (cx + sx * 0.20, 0.02, cz + sz * 0.20), 0.021, frame_m,
                 verts=7)
            disc("body", "chair_glide", (cx + sx * 0.20, 0.015, cz + sz * 0.20),
                 0.032, 0.03, frame_m, verts=8)
        limb("body", "chair_side_rail", (cx + sx * 0.19, 0.16, cz - 0.19),
             (cx + sx * 0.19, 0.16, cz + 0.19), 0.014, frame_m, verts=6)

def build_desk_chair():
    top_m = mat("desktop", "#d9c39a", roughness=0.6, noise=10.0)
    wood = mat("wood", "#b08954", roughness=0.75, noise=12.0)
    steel = mat("steel", "#8a9099", roughness=0.35, metallic=0.8)
    blue = mat("chair_blue", "#2b5ea7", roughness=0.55)
    dark = mat("dark", "#2b2e33", roughness=0.8)
    book_r = mat("book_red", "#c62f2f", roughness=0.8)
    book_b = mat("book_blue", "#274b73", roughness=0.8)
    paper = mat("paper", "#f5f2ea", roughness=0.9)
    # 双人课桌 1.43x.77 桌面高.75，学生朝 -Z，椅在 +Z
    B("body", "desktop", (0, 0.735, 0), (1.43, 0.05, 0.77), top_m, bevel=0.02)
    B("body", "desk_edge", (0, 0.70, -0.37), (1.43, 0.045, 0.035), wood)
    B("body", "modesty", (0, 0.46, -0.30), (1.28, 0.44, 0.04), wood, bevel=0.015)
    for sx in (-1, 1):  # 双抽屉（朝椅侧 +Z）+ 拉手
        B("body", "drawer", (sx * 0.36, 0.60, 0.30), (0.62, 0.16, 0.035), wood,
          bevel=0.012)
        B("body", "drawer_handle", (sx * 0.36, 0.60, 0.335), (0.20, 0.025, 0.025),
          steel)
        B("body", "desk_side", (sx * 0.66, 0.42, 0), (0.05, 0.56, 0.66), wood,
          bevel=0.015)
        for sz in (-1, 1):
            limb("body", "desk_leg", (sx * 0.64, 0.70, sz * 0.30),
                 (sx * 0.66, 0.03, sz * 0.32), 0.028, steel, verts=8)
            disc("body", "desk_glide", (sx * 0.66, 0.02, sz * 0.32), 0.042, 0.04,
                 dark, verts=9)
    B("body", "book_groove", (0, 0.763, -0.30), (1.20, 0.008, 0.035), wood)
    B("body", "foot_rail", (0, 0.18, 0.30), (1.28, 0.04, 0.04), steel)
    # 桌面书本/练习本/铅笔/水杯
    B("body", "book1", (-0.38, 0.785, -0.08), (0.30, 0.045, 0.22), book_r,
      rot=(0, math.radians(8), 0))
    B("body", "book1_pages", (-0.375, 0.782, -0.08), (0.285, 0.036, 0.205),
      paper, rot=(0, math.radians(8), 0))
    B("body", "book2", (0.34, 0.782, 0.02), (0.28, 0.04, 0.21), book_b,
      rot=(0, math.radians(-6), 0))
    B("body", "notebook", (0.05, 0.77, 0.16), (0.34, 0.015, 0.24), paper,
      rot=(0, math.radians(4), 0))
    limb("body", "pencil", (-0.08, 0.775, 0.20), (0.08, 0.775, 0.13), 0.007,
         book_r, verts=5)
    disc("body", "cup", (0.58, 0.83, -0.22), 0.042, 0.14, blue, verts=14)
    disc("body", "cup_lid", (0.58, 0.905, -0.22), 0.045, 0.02, dark, verts=14)
    _chair(0, 0.78, -1, blue, steel)
    return dict(cam=(2.3, 1.8, -2.7), look=(0, 0.55, 0.15), lens=44,
                ground_y=0.0, ground="floor", person=(1.55, 0, 0.9), pivots={})

# ============================ 上下铺 ============================
def build_bunk_bed():
    frame = mat("frame", "#4a5560", roughness=0.45, metallic=0.6)
    wood = mat("wood", "#b08954", roughness=0.75, noise=12.0)
    mattress = mat("mattress", "#e8e4d8", roughness=0.9, noise=14.0)
    blanket = mat("blanket", "#406ba8", roughness=0.92, noise=16.0)
    blanket2 = mat("blanket2", "#4d8c7a", roughness=0.92, noise=16.0)
    pillow = mat("pillow", "#f5f2ea", roughness=0.92, noise=14.0)
    dark = mat("dark", "#2b2e33", roughness=0.8)
    # 1.07 宽 x 1.59 高 x 2.05 长（z），枕头 -Z 端
    for sx in (-1, 1):
        for sz in (-1, 1):
            disc("body", "post", (sx * 0.50, 0.80, sz * 0.99), 0.038, 1.60,
                 frame, verts=10)
            blob("body", "post_cap", (sx * 0.50, 1.62, sz * 0.99),
                 (0.045, 0.045, 0.045), frame, subdiv=1)
    for sz in (-1, 1):  # 床头/床尾横档+竖条
        for y in (0.32, 0.86, 1.42):
            limb("body", "end_rail", (-0.50, y, sz * 0.99), (0.50, y, sz * 0.99),
                 0.028, frame, verts=8)
        for i in range(5):
            limb("body", "end_bar", (-0.36 + i * 0.18, 0.34, sz * 0.99),
                 (-0.36 + i * 0.18, 1.40, sz * 0.99), 0.016, frame, verts=6)
    for level, (my, bl) in enumerate(((0.45, blanket), (1.37, blanket2))):
        for sx in (-1, 1):
            B("body", "side_rail", (sx * 0.50, my - 0.10, 0), (0.05, 0.14, 2.0),
              frame)
        for i in range(7):  # 床板条
            B("body", "slat", (0, my - 0.13, -0.84 + i * 0.28), (0.96, 0.03, 0.16),
              wood)
        B("body", "mattress", (0, my, 0), (0.95, 0.17, 1.98), mattress, bevel=0.05)
        B("body", "blanket", (0, my + 0.115, 0.28), (0.97, 0.07, 1.38), bl,
          bevel=0.045)
        B("body", "blanket_fold", (0, my + 0.16, -0.36), (0.97, 0.05, 0.22), bl,
          bevel=0.03)
        B("body", "sheet_stripe", (0, my + 0.155, -0.50), (0.97, 0.02, 0.10),
          pillow)
        blob("body", "pillow", (0, my + 0.16, -0.76), (0.32, 0.085, 0.21),
             pillow, subdiv=2, jitter=0.05, seed=200 + level)
    # 上铺护栏（+X 侧留梯口）+ 爬梯
    limb("body", "guard_top", (0.52, 1.72, -0.95), (0.52, 1.72, 0.35), 0.026,
         frame, verts=8)
    limb("body", "guard_mid", (0.52, 1.56, -0.95), (0.52, 1.56, 0.35), 0.020,
         frame, verts=7)
    for z in (-0.95, -0.45, 0.05, 0.35):
        limb("body", "guard_post", (0.52, 1.40, z), (0.52, 1.72, z), 0.018,
             frame, verts=6)
    for sx in (0.30, 0.52):
        limb("body", "ladder_rail", (sx, 0.02, 1.06), (sx, 1.58, 1.02), 0.026,
             frame, verts=8)
    for i in range(5):
        y = 0.30 + i * 0.30
        limb("body", "ladder_rung", (0.30, y, 1.05), (0.52, y, 1.05), 0.020,
             frame, verts=7)
    B("body", "storage_box", (-0.05, 0.16, 0.45), (0.80, 0.28, 0.62), dark,
      bevel=0.03)
    B("body", "storage_lid", (-0.05, 0.315, 0.45), (0.84, 0.04, 0.66), blanket)
    return dict(cam=(3.1, 2.1, -3.6), look=(0, 0.85, 0), lens=42,
                ground_y=0.0, ground="floor", person=(1.7, 0, 1.2), pivots={})

# ============================ 食堂餐桌椅 ============================
def build_canteen_table():
    top_m = mat("tabletop", "#e0ddd4", roughness=0.45, noise=8.0)
    steel = mat("steel", "#8a9099", roughness=0.35, metallic=0.8)
    blue = mat("chair_blue", "#406ba8", roughness=0.55)
    tray_m = mat("tray", "#2e6b4f", roughness=0.6)
    ceramic = mat("ceramic", "#f5f2ea", roughness=0.35)
    food = mat("food", "#d98a3a", roughness=0.85)
    dark = mat("dark", "#2b2e33", roughness=0.8)
    # 桌面 1.90x1.01 高.74
    B("body", "tabletop", (0, 0.715, 0), (1.90, 0.055, 1.01), top_m, bevel=0.025)
    B("body", "table_edge", (0, 0.675, 0), (1.84, 0.04, 0.95), steel)
    for sx in (-1, 1):
        for sz in (-1, 1):
            limb("body", "table_leg", (sx * 0.82, 0.68, sz * 0.40),
                 (sx * 0.86, 0.03, sz * 0.43), 0.032, steel, verts=9)
            disc("body", "table_glide", (sx * 0.86, 0.02, sz * 0.43), 0.05, 0.04,
                 dark, verts=9)
        limb("body", "table_stretcher", (sx * 0.84, 0.22, -0.41),
             (sx * 0.84, 0.22, 0.41), 0.020, steel, verts=7)
    limb("body", "table_beam", (-0.82, 0.60, 0), (0.82, 0.60, 0), 0.028, steel,
         verts=8)
    for sx in (-0.45, 0.45):
        for sz in (-1, 1):
            _chair(sx, sz * 0.82, -sz, blue, steel, seat_h=0.45, back_h=0.86)
    # 餐盘/碗/筷子/汤碗
    for i, (tx, tz) in enumerate(((-0.45, -0.24), (0.45, 0.24))):
        B("body", "tray", (tx, 0.755, tz), (0.52, 0.025, 0.36), tray_m,
          bevel=0.02, rot=(0, math.radians(4 if i else -5), 0))
        disc("body", "rice_bowl", (tx - 0.13, 0.80, tz), 0.075, 0.07, ceramic,
             verts=16, r2=0.09)
        blob("body", "rice", (tx - 0.13, 0.845, tz), (0.075, 0.03, 0.075),
             ceramic, subdiv=1)
        disc("body", "dish", (tx + 0.14, 0.785, tz - 0.07), 0.085, 0.035,
             ceramic, verts=16, r2=0.10)
        blob("body", "dish_food", (tx + 0.14, 0.81, tz - 0.07),
             (0.07, 0.028, 0.07), food, subdiv=1, jitter=0.15, seed=210 + i)
        disc("body", "soup", (tx + 0.13, 0.795, tz + 0.11), 0.055, 0.06,
             ceramic, verts=14, r2=0.068)
        for k in range(2):
            limb("body", "chopstick", (tx - 0.20, 0.775, tz + 0.13 + k * 0.025),
                 (tx + 0.02, 0.775, tz + 0.16 + k * 0.025), 0.005, dark, verts=4)
    disc("body", "kettle", (0, 0.84, 0), 0.085, 0.20, steel, verts=16, r2=0.07)
    limb("body", "kettle_spout", (0.07, 0.88, 0), (0.16, 0.96, 0), 0.020, steel,
         r1=0.013, verts=7)
    arc_boxes("body", "kettle_handle", (0, 0.94, 0), 0.075, 0.025, 0.018, dark,
              -1.3, 1.3, count=7, plane="xy")
    return dict(cam=(3.0, 2.2, -3.4), look=(0, 0.55, 0), lens=42,
                ground_y=0.0, ground="floor", person=(2.0, 0, 1.1), pivots={})

# ============================ 黑板讲台 ============================
def build_blackboard():
    board_m = mat("board", "#2e4f43", roughness=0.75, noise=10.0)
    frame = mat("frame", "#4a5560", roughness=0.45, metallic=0.55)
    red = mat("red", "#c62f2f", roughness=0.75)
    chalk = mat("chalk", "#f0f2ee", roughness=0.95)
    wood = mat("wood", "#8a5f3a", roughness=0.72, noise=12.0)
    wood2 = mat("wood_light", "#b08954", roughness=0.72, noise=12.0)
    dark = mat("dark", "#2b2e33", roughness=0.8)
    gold = mat("gold", "#e8c85a", roughness=0.6)
    # 黑板 4.7 长中心高1.78 板面朝 +Z + 红横幅 + 粉笔槽
    B("body", "board_frame", (0, 1.78, 0), (4.70, 1.50, 0.07), frame, bevel=0.02)
    B("body", "board", (0, 1.78, 0.045), (4.50, 1.34, 0.035), board_m)
    for sx in (-1, 1):
        B("body", "board_leg", (sx * 2.05, 0.52, -0.05), (0.09, 1.05, 0.09),
          frame)
        B("body", "board_foot", (sx * 2.05, 0.04, 0.05), (0.34, 0.08, 0.55),
          frame, bevel=0.02)
        limb("body", "board_brace", (sx * 2.05, 0.10, 0.28),
             (sx * 2.05, 1.05, -0.04), 0.028, frame, verts=7)
    B("body", "banner", (0, 2.78, 0.02), (3.40, 0.36, 0.05), red, bevel=0.015)
    for i in range(8):  # 横幅金字块（字形占位，远看成字）
        B("body", "banner_char", (-1.40 + i * 0.40, 2.78, 0.052),
          (0.24, 0.22, 0.012), gold)
    B("body", "chalk_tray", (0, 1.06, 0.13), (4.50, 0.045, 0.16), frame,
      bevel=0.015)
    for i in range(4):
        limb("body", "chalk_stick", (-1.8 + i * 0.35, 1.095, 0.14),
             (-1.68 + i * 0.35, 1.095, 0.14), 0.011, chalk, verts=6)
    B("body", "eraser", (1.75, 1.11, 0.13), (0.24, 0.05, 0.09), wood, bevel=0.015)
    B("body", "eraser_felt", (1.75, 1.082, 0.13), (0.24, 0.018, 0.09), dark)
    # 粉笔字行（短横线组）+ 几何图（圆+三角+坐标轴）
    for row in range(4):
        y = 2.22 - row * 0.24
        x = -2.05
        while x < -0.35:
            w = rng.uniform(0.14, 0.42)
            B("body", "chalk_line", (x + w / 2, y, 0.068), (w, 0.028, 0.008),
              chalk)
            x += w + rng.uniform(0.07, 0.16)
    torus("body", "chalk_circle", (1.25, 1.92, 0.07), 0.34, 0.012, chalk,
          axis="z", major_seg=30, minor_seg=5)
    limb("body", "chalk_tri", (0.91, 1.62, 0.07), (1.59, 1.62, 0.07), 0.011,
         chalk, verts=5)
    limb("body", "chalk_tri", (1.59, 1.62, 0.07), (1.25, 2.26, 0.07), 0.011,
         chalk, verts=5)
    limb("body", "chalk_tri", (1.25, 2.26, 0.07), (0.91, 1.62, 0.07), 0.011,
         chalk, verts=5)
    limb("body", "chalk_axis", (0.35, 1.35, 0.07), (2.05, 1.35, 0.07), 0.010,
         chalk, verts=5)
    limb("body", "chalk_axis", (0.50, 1.22, 0.07), (0.50, 2.30, 0.07), 0.010,
         chalk, verts=5)
    for i in range(7):  # 抛物线粉笔点
        fx = -0.55 + i * 0.18
        blob("body", "chalk_dot", (0.50 + fx + 0.55, 1.38 + fx * fx * 1.5, 0.07),
             (0.022, 0.022, 0.01), chalk, subdiv=1)
    # 讲台（板前 z=1.35）：斜面台+挡板+话筒+讲义
    B("body", "podium_body", (0, 0.52, 1.35), (0.68, 1.04, 0.55), wood,
      bevel=0.03)
    B("body", "podium_front", (0, 0.58, 1.06), (0.56, 0.78, 0.035), wood2,
      bevel=0.015)
    extrude_z("body", "podium_emblem", star_poly(0, 0.72, 0.11), 1.035, 1.055,
              gold)
    B("body", "podium_top", (0, 1.09, 1.35), (0.78, 0.05, 0.65), wood2,
      bevel=0.02, rot=(math.radians(10), 0, 0))
    B("body", "podium_lip", (0, 1.06, 1.63), (0.78, 0.06, 0.04), wood)
    B("body", "podium_base", (0, 0.05, 1.35), (0.78, 0.10, 0.65), wood,
      bevel=0.02)
    B("body", "lecture_notes", (-0.10, 1.135, 1.32), (0.36, 0.025, 0.27), chalk,
      rot=(math.radians(10), math.radians(6), 0))
    limb("body", "mic_stem", (0.24, 1.10, 1.28), (0.18, 1.42, 1.42), 0.013,
         dark, verts=6)
    blob("body", "mic_head", (0.175, 1.45, 1.44), (0.035, 0.05, 0.035), dark,
         subdiv=1)
    disc("body", "water_cup", (-0.28, 1.17, 1.48), 0.04, 0.12, red, verts=12)
    return dict(cam=(3.6, 2.3, -5.6), look=(0, 1.45, 0.35), lens=40,
                ground_y=0.0, ground="floor", person=(2.9, 0, 1.6), pivots={})

# ============================ 灌木/花簇/雨伞 ============================
def build_shrub():
    _bark, ld, lm, ll = _tree_mats("#3a6331", "#4f8038", "#6da34a")
    greens = [ld, lm, ll, lm, ld, lm]
    blob("body", "shrub_main", (0, 0.52, 0), (0.78, 0.54, 0.78), lm, subdiv=2,
         jitter=0.18, seed=301)
    for i in range(7):
        t = 2 * math.pi * i / 7 + 0.4
        dist = 0.62 + (i % 3) * 0.14
        c = (math.cos(t) * dist, 0.38 + (i % 2) * 0.26, math.sin(t) * dist)
        r = 0.40 + (i % 3) * 0.09
        blob("body", "shrub_cluster", c, (r, r * 0.82, r), greens[i % 6],
             subdiv=1, jitter=0.22, seed=310 + i)
    for i in range(9):
        t = rng.uniform(0, 2 * math.pi)
        c = (math.cos(t) * rng.uniform(0.75, 1.12), rng.uniform(0.55, 0.98),
             math.sin(t) * rng.uniform(0.75, 1.12))
        r = rng.uniform(0.20, 0.32)
        blob("body", "shrub_tip", c, (r, r * 0.85, r), greens[i % 6], subdiv=1,
             jitter=0.26, seed=330 + i)
    for i in range(5):
        t = 2 * math.pi * i / 5
        limb("body", "shrub_stem", (0, 0.05, 0),
             (math.cos(t) * 0.45, 0.48, math.sin(t) * 0.45), 0.035, _bark,
             r1=0.02, verts=5)
    return dict(cam=(2.7, 1.7, -3.4), look=(0, 0.52, 0), lens=44,
                ground_y=0.0, ground="grass", person=(2.0, 0, 0.9), pivots={})

def build_flower_cluster():
    _bark, ld, lm, ll = _tree_mats("#3a6331", "#55853c", "#7cb254")
    petal = mat("petal", "#c94f43", roughness=0.8)
    petal2 = mat("petal2", "#e8a0b8", roughness=0.8)
    center_m = mat("flower_center", "#e8c85a", roughness=0.8)
    stem_m = mat("stem", "#3d6b35", roughness=0.9)
    blob("body", "leaf_base", (0, 0.16, 0), (0.46, 0.20, 0.46), lm, subdiv=1,
         jitter=0.20, seed=401)
    for i in range(6):
        t = 2 * math.pi * i / 6 + 0.3
        c = (math.cos(t) * 0.34, 0.15 + (i % 2) * 0.07, math.sin(t) * 0.34)
        blob("body", "leaf_cluster", c, (0.24, 0.16, 0.24),
             [ld, lm, ll][i % 3], subdiv=1, jitter=0.24, seed=410 + i)
    for i in range(9):
        t = rng.uniform(0, 2 * math.pi)
        dist = rng.uniform(0.05, 0.38)
        fx, fz = math.cos(t) * dist, math.sin(t) * dist
        fy = rng.uniform(0.34, 0.50)
        limb("body", "stem", (fx * 0.5, 0.10, fz * 0.5), (fx, fy - 0.03, fz),
             0.011, stem_m, verts=5)
        pm = petal if i % 2 == 0 else petal2
        for k in range(5):
            a = 2 * math.pi * k / 5 + i
            disc("body", "petal", (fx + math.cos(a) * 0.055, fy,
                                   fz + math.sin(a) * 0.055),
                 0.052, 0.022, pm, verts=8)
        disc("body", "flower_center", (fx, fy + 0.020, fz), 0.034, 0.035,
             center_m, verts=9)
        B("body", "leaf", (fx * 0.75 + 0.07, fy * 0.55, fz * 0.75),
          (0.15, 0.018, 0.07), ll, rot=(0, a, 0))
    return dict(cam=(1.25, 0.95, -1.55), look=(0, 0.28, 0), lens=46,
                ground_y=0.0, ground="grass", person=(1.05, 0, 0.65),
                pivots={})

def build_umbrella():
    canopy = mat("canopy", "#c62f2f", roughness=0.55, noise=6.0)
    canopy2 = mat("canopy_alt", "#f0ece4", roughness=0.55, noise=6.0)
    dark = mat("dark", "#26282c", roughness=0.7)
    metal = mat("metal", "#3a3f47", roughness=0.35, metallic=0.8)
    # 伞面半径.62 中心高2.07（同现有），16 瓣扇形+扇贝边，红白相间
    seg = 16
    rim = []
    for i in range(seg):
        t = 2 * math.pi * i / seg
        rim.append((math.cos(t) * 0.62, 1.94 + (0.035 if i % 2 else 0.0),
                    math.sin(t) * 0.62))
    for i in range(seg):
        a, b = rim[i], rim[(i + 1) % seg]
        mid = ((a[0] + b[0]) / 2 * 0.55, 2.13, (a[2] + b[2]) / 2 * 0.55)
        mesh_obj("body", "canopy_panel",
                 [(0, 2.22, 0), mid, a, b],
                 [(0, 1, 3), (1, 2, 3)], canopy if i % 2 == 0 else canopy2,
                 smooth=True)
        limb("body", "rib", (0, 2.06, 0), a, 0.008, metal, verts=4)
        disc("body", "rib_tip", a, 0.016, 0.03, dark, verts=6)
    disc("body", "ferrule", (0, 2.30, 0), 0.016, 0.17, metal, verts=8, r2=0.006)
    disc("body", "runner", (0, 1.98, 0), 0.035, 0.07, dark, verts=10)
    for i in range(8):  # 撑骨
        t = 2 * math.pi * i / 8
        limb("body", "stretcher", (0, 1.96, 0),
             (math.cos(t) * 0.34, 2.08, math.sin(t) * 0.34), 0.007, metal,
             verts=4)
    disc("body", "shaft", (0, 1.52, 0), 0.014, 1.12, metal, verts=8)
    # J 形弯柄
    arc_boxes("body", "handle_curve", (0.055, 0.96, 0), 0.055, 0.03, 0.028,
              dark, 1.57, 4.71, count=7, plane="xy")
    limb("body", "handle_grip", (0, 1.02, 0), (0, 0.94, 0), 0.017, dark, verts=7)
    B("body", "strap", (0.10, 1.90, 0.10), (0.035, 0.16, 0.012), canopy,
      rot=(0, math.radians(45), math.radians(18)))
    return dict(cam=(1.9, 1.85, -2.5), look=(0, 1.45, 0), lens=44,
                ground_y=0.0, ground="paving", person=(0.55, 0, 0.35),
                pivots={})

# ============================ 猫/狗/鸟 ============================
def _quadruped(is_cat):
    if is_cat:
        fur = mat("fur", "#8a7a68", roughness=0.95, noise=18.0)
        fur2 = mat("fur_dark", "#5d5044", roughness=0.95, noise=18.0)
        cream = mat("cream", "#e8ddca", roughness=0.95)
        pink = mat("pink", "#d98a9a", roughness=0.8)
        body_y, bw, bh, bl = 0.30, 0.20, 0.22, 0.46
        head_z, leg_x, leg_z, leg_len = 0.30, 0.07, 0.16, 0.24
    else:
        fur = mat("fur", "#a87c50", roughness=0.95, noise=18.0)
        fur2 = mat("fur_dark", "#7a5636", roughness=0.95, noise=18.0)
        cream = mat("cream", "#f0e2cc", roughness=0.95)
        pink = mat("pink", "#d98a9a", roughness=0.8)
        body_y, bw, bh, bl = 0.46, 0.30, 0.34, 0.68
        head_z, leg_x, leg_z, leg_len = 0.44, 0.10, 0.24, 0.36
    dark = mat("dark", "#1c1a18", roughness=0.6)
    collar_m = mat("collar", "#c62f2f" if is_cat else "#2b5ea7", roughness=0.7)
    gold = mat("tag", "#d9a441", roughness=0.35, metallic=0.7)
    blob("body", "torso", (0, body_y, 0), (bw / 2, bh / 2, bl / 2), fur,
         subdiv=2, jitter=0.04, seed=501)
    blob("body", "chest", (0, body_y - 0.03, bl * 0.30),
         (bw * 0.42, bh * 0.44, bl * 0.26), cream, subdiv=2, seed=502)
    blob("body", "hips", (0, body_y + 0.02, -bl * 0.34),
         (bw * 0.52, bh * 0.50, bl * 0.24), fur, subdiv=2, seed=503)
    if is_cat:  # 虎斑条纹
        for i in range(4):
            torus("body", "stripe", (0, body_y + 0.015, -0.14 + i * 0.10),
                  bw * 0.50, 0.016, fur2, axis="z", major_seg=18, minor_seg=5,
                  scale_axis=1.0)
    else:  # 背部鞍斑
        blob("body", "saddle", (0, body_y + bh * 0.34, -0.05),
             (bw * 0.46, bh * 0.26, bl * 0.34), fur2, subdiv=2, seed=504)
    # 头组（枢轴颈部）
    hy = body_y + (0.10 if is_cat else 0.12)
    blob("head", "skull", (0, hy, head_z),
         (0.095, 0.09, 0.095) if is_cat else (0.13, 0.125, 0.14), fur,
         subdiv=2, seed=505)
    blob("head", "muzzle", (0, hy - 0.045, head_z + (0.11 if is_cat else 0.16)),
         (0.05, 0.04, 0.06) if is_cat else (0.075, 0.06, 0.10), cream,
         subdiv=2, seed=506)
    blob("head", "nose", (0, hy - 0.02, head_z + (0.165 if is_cat else 0.25)),
         (0.020, 0.014, 0.014) if is_cat else (0.032, 0.024, 0.022),
         pink if is_cat else dark, subdiv=1)
    for sx in (-1, 1):
        blob("head", "eye", (sx * (0.045 if is_cat else 0.065), hy + 0.03,
                             head_z + (0.075 if is_cat else 0.105)),
             (0.016, 0.020, 0.012) if is_cat else (0.020, 0.022, 0.014),
             dark, subdiv=1)
        if is_cat:
            disc("head", "ear", (sx * 0.065, hy + 0.125, head_z - 0.02),
                 0.042, 0.11, fur, verts=8, r2=0.008)
            disc("head", "ear_inner", (sx * 0.065, hy + 0.115, head_z + 0.005),
                 0.026, 0.08, pink, verts=7, r2=0.005)
            for k in range(3):  # 胡须
                limb("head", "whisker",
                     (sx * 0.04, hy - 0.04 + k * 0.018, head_z + 0.13),
                     (sx * 0.17, hy - 0.055 + k * 0.03, head_z + 0.17),
                     0.0025, cream, verts=3)
        else:
            blob("head", "ear_floppy", (sx * 0.14, hy + 0.02, head_z - 0.03),
                 (0.035, 0.11, 0.065), fur2, subdiv=2, seed=507)
            blob("head", "brow", (sx * 0.065, hy + 0.085, head_z + 0.10),
                 (0.032, 0.016, 0.02), cream, subdiv=1)
    if not is_cat:  # 舌头
        B("head", "tongue", (0, hy - 0.105, head_z + 0.20), (0.055, 0.018, 0.11),
          pink, bevel=0.008, rot=(math.radians(18), 0, 0))
    torus("body", "collar", (0, hy - 0.075, head_z - 0.10),
          0.085 if is_cat else 0.125, 0.018, collar_m, axis="z", major_seg=20,
          minor_seg=6)
    disc("body", "tag", (0, hy - 0.165, head_z - 0.045), 0.026, 0.01, gold,
         axis="z", verts=12)
    # 四腿组（枢轴髋部，同现有 leg 节点位置）
    pivots = {"head": (0, hy - 0.02, head_z - 0.08)}
    leg_y = body_y - 0.16 if is_cat else body_y - 0.16
    for name, lx, lz in (("leg_fl", leg_x, leg_z), ("leg_fr", -leg_x, leg_z),
                         ("leg_rl", leg_x, -leg_z), ("leg_rr", -leg_x, -leg_z)):
        hip_y = leg_y + 0.10
        pivots[name] = (lx, hip_y, lz)
        limb(name, "leg", (lx, hip_y, lz), (lx, hip_y - leg_len + 0.05, lz),
             0.030 if is_cat else 0.042, fur,
             r1=0.024 if is_cat else 0.034, verts=8)
        blob(name, "paw", (lx, 0.035, lz + 0.025),
             (0.034, 0.032, 0.055) if is_cat else (0.048, 0.042, 0.075),
             cream, subdiv=1)
        for k in range(3):
            B(name, "toe_line", (lx - 0.018 + k * 0.018, 0.045,
                                 lz + (0.072 if is_cat else 0.095)),
              (0.006, 0.03, 0.008), fur2)
    # 尾组（枢轴尾根，弯曲分段）
    tail_z = -0.24 if is_cat else -0.36
    pivots["tail"] = (0, body_y + 0.06, tail_z)
    if is_cat:
        pts = [(0, body_y + 0.06, tail_z), (0, body_y + 0.22, tail_z - 0.10),
               (0.02, body_y + 0.40, tail_z - 0.13), (0.05, body_y + 0.52,
                                                         tail_z - 0.07)]
    else:
        pts = [(0, body_y + 0.06, tail_z), (0, body_y + 0.20, tail_z - 0.14),
               (0.02, body_y + 0.34, tail_z - 0.24)]
    for a, b in zip(pts, pts[1:]):
        limb("tail", "tail_seg", a, b, 0.026 if is_cat else 0.034, fur,
             r1=0.020 if is_cat else 0.026, verts=7)
    blob("tail", "tail_tip", pts[-1], (0.028, 0.028, 0.028), cream, subdiv=1)
    if is_cat:
        return dict(cam=(1.05, 0.72, -1.35), look=(0, 0.34, 0.05), lens=46,
                    ground_y=0.0, ground="paving", person=(0.95, 0, 0.7),
                    pivots=pivots)
    return dict(cam=(1.55, 1.0, -1.95), look=(0, 0.48, 0.05), lens=46,
                ground_y=0.0, ground="grass", person=(1.35, 0, 0.9),
                pivots=pivots)

def build_cat():
    return _quadruped(True)

def build_dog():
    return _quadruped(False)

def build_bird():
    feather = mat("feather", "#5a6a7d", roughness=0.92, noise=16.0)
    feather2 = mat("feather_dark", "#3d4a5c", roughness=0.92, noise=16.0)
    breast = mat("breast", "#c8b8a0", roughness=0.92)
    beak_m = mat("beak", "#e0a824", roughness=0.5)
    dark = mat("dark", "#1c1a18", roughness=0.6)
    leg_m = mat("legs", "#c47a4a", roughness=0.8)
    # 原点=身体中心，朝 +Z（同现有 Bird 节点）
    blob("body", "torso", (0, 0, 0), (0.068, 0.062, 0.125), feather, subdiv=2,
         jitter=0.03, seed=601)
    blob("body", "breast", (0, -0.025, 0.055), (0.055, 0.05, 0.085), breast,
         subdiv=2, seed=602)
    blob("head", "skull", (0, 0.052, 0.135), (0.052, 0.052, 0.052), feather2,
         subdiv=2, seed=603)
    blob("head", "cheek", (0, 0.028, 0.155), (0.045, 0.04, 0.045), breast,
         subdiv=1)
    limb("head", "beak", (0, 0.038, 0.175), (0, 0.030, 0.255), 0.020, beak_m,
         r1=0.004, verts=7)
    for sx in (-1, 1):
        blob("head", "eye", (sx * 0.042, 0.068, 0.165), (0.011, 0.011, 0.011),
             dark, subdiv=1)
    for i in range(3):  # 头冠羽
        limb("head", "crest", (0, 0.10, 0.12), ((i - 1) * 0.02, 0.16, 0.05),
             0.008, feather2, r1=0.004, verts=4)
    for sx, group in ((1, "wing_l"), (-1, "wing_r")):
        for i in range(4):  # 层叠飞羽（收翅姿态，枢轴 ±.05,.04,0）
            B(group, "flight_feather",
              (sx * (0.13 + i * 0.035), 0.035 - i * 0.012, -0.03 - i * 0.035),
              (0.30 - i * 0.03, 0.012, 0.085), feather if i % 2 else feather2,
              bevel=0.008, rot=(0, sx * math.radians(-14), sx * math.radians(24)))
        blob(group, "shoulder", (sx * 0.075, 0.045, 0.03), (0.055, 0.04, 0.085),
             feather, subdiv=1)
    for i in range(5):  # 尾羽扇
        a = (i - 2) * 0.16
        B("body", "tail_feather", (math.sin(a) * 0.16, 0.005, -0.20),
          (0.045, 0.010, 0.20), feather2 if i % 2 else feather, bevel=0.006,
          rot=(math.radians(-8), -a, 0))
    for sx in (-1, 1):
        limb("body", "leg", (sx * 0.03, -0.055, 0.02), (sx * 0.03, -0.135, 0.02),
             0.007, leg_m, verts=5)
        for k in range(3):
            a = (k - 1) * 0.55
            limb("body", "toe", (sx * 0.03, -0.14, 0.02),
                 (sx * 0.03 + math.sin(a) * 0.045, -0.145,
                  0.02 + math.cos(a) * 0.05), 0.005, leg_m, verts=4)
    return dict(cam=(0.62, 0.38, -0.85), look=(0, 0.02, 0), lens=48,
                ground_y=-0.16, ground="paving", person=None, pivots={
                    "head": (0, 0.04, 0.10), "wing_l": (0.05, 0.04, 0),
                    "wing_r": (-0.05, 0.04, 0)}, perch=True)

# ============================ 雪人/车棚/消防栓 ============================
def build_snowman():
    snow = mat("snow", "#f4f7fc", roughness=0.65, noise=20.0)
    coal = mat("coal", "#14161a", roughness=0.6)
    carrot = mat("carrot", "#e8731a", roughness=0.8)
    scarf_m = mat("scarf", "#c62f2f", roughness=0.9, noise=16.0)
    branch = mat("branch", "#59402a", roughness=0.95)
    hat_m = mat("hat", "#1e2028", roughness=0.7)
    blob("body", "base_mound", (0, 0.06, 0), (0.85, 0.14, 0.85), snow, subdiv=2,
         jitter=0.06, seed=701)
    blob("body", "snow_bottom", (0, 0.55, 0), (0.65, 0.575, 0.65), snow,
         subdiv=2, jitter=0.03, seed=702)
    blob("body", "snow_mid", (0, 1.28, 0), (0.46, 0.44, 0.46), snow, subdiv=2,
         jitter=0.03, seed=703)
    blob("body", "snow_head", (0, 1.88, 0), (0.32, 0.31, 0.32), snow, subdiv=2,
         jitter=0.03, seed=704)
    for sx in (-1, 1):
        blob("body", "eye", (sx * 0.12, 1.98, 0.29), (0.04, 0.04, 0.04), coal,
             subdiv=1)
        blob("body", "cheek", (sx * 0.20, 1.84, 0.25), (0.055, 0.04, 0.03),
             scarf_m, subdiv=1)
    limb("body", "nose", (0, 1.86, 0.28), (0, 1.84, 0.68), 0.075, carrot,
         r1=0.008, verts=10)
    for i in range(5):  # 煤块微笑
        a = -0.7 + i * 0.35
        blob("body", "smile", (math.sin(a) * 0.17, 1.76 - abs(math.sin(a)) * 0.05,
                               0.285 - abs(a) * 0.03), (0.022, 0.022, 0.022),
             coal, subdiv=1)
    for i in range(3):
        blob("body", "button", (0, 1.48 - i * 0.24, 0.43 - i * 0.03),
             (0.045, 0.045, 0.045), coal, subdiv=1)
    for sx in (-1, 1):  # 树枝手臂+手指
        limb("body", "arm", (sx * 0.38, 1.42, 0), (sx * 1.02, 1.78, 0.05),
             0.038, branch, r1=0.022, verts=7)
        for k, (dx, dy) in enumerate(((0.16, 0.16), (0.20, 0.02), (0.14, -0.12))):
            limb("body", "finger", (sx * 0.98, 1.76, 0.05),
                 (sx * (0.98 + dx), 1.76 + dy, 0.05), 0.016, branch, r1=0.008,
                 verts=5)
    torus("body", "scarf_ring", (0, 1.60, 0), 0.30, 0.095, scarf_m,
          major_seg=22, minor_seg=9)
    B("body", "scarf_tail", (0.20, 1.30, 0.40), (0.20, 0.55, 0.07), scarf_m,
      bevel=0.03, rot=(math.radians(8), 0, math.radians(6)))
    for i in range(4):
        B("body", "scarf_fringe", (0.14 + i * 0.045, 1.00, 0.43),
          (0.018, 0.09, 0.02), scarf_m)
    disc("body", "hat_brim", (0, 2.14, 0), 0.50, 0.07, hat_m, verts=22)
    disc("body", "hat_top", (0.02, 2.36, 0), 0.33, 0.42, hat_m, verts=22, r2=0.30)
    torus("body", "hat_band", (0.01, 2.20, 0), 0.335, 0.035, scarf_m,
          major_seg=22, minor_seg=7)
    return dict(cam=(3.4, 2.3, -4.6), look=(0, 1.25, 0), lens=44,
                ground_y=0.0, ground="snow", person=(2.2, 0, 1.0), pivots={})

def build_bike_rack():
    frame = mat("frame", "#2e5a7a", roughness=0.45, metallic=0.55)
    roof_m = mat("roof", "#7fb2d9", roughness=0.4, metallic=0.2, alpha=0.75)
    steel = mat("steel", "#8a9099", roughness=0.35, metallic=0.8)
    dark = mat("dark", "#2b2e33", roughness=0.75)
    white = mat("sign", "#f0ece4", roughness=0.7)
    red = mat("red", "#c62f2f", roughness=0.7)
    # 长6.0 深2.2 高2.6 弧形棚顶，开口朝 +Z
    for sx in (-2.85, -0.95, 0.95, 2.85):
        for sz in (-0.95, 0.95):
            disc("body", "column", (sx, 1.25, sz), 0.06, 2.5, frame, verts=12)
            disc("body", "column_base", (sx, 0.05, sz), 0.13, 0.10, dark,
                 verts=12)
    for sz in (-0.95, 0.95):
        limb("body", "eave_beam", (-3.0, 2.48, sz), (3.0, 2.48, sz), 0.05,
             frame, verts=8)
    for sx in (-2.85, -0.95, 0.95, 2.85):  # 弧形椽条
        pts = []
        for i in range(9):
            f = i / 8
            z = -1.25 + f * 2.5
            y = 2.50 + math.sin(f * math.pi) * 0.34
            pts.append((sx, y, z))
        for a, b in zip(pts, pts[1:]):
            limb("body", "rafter", a, b, 0.04, frame, verts=7)
    for i in range(8):  # 弧形顶板分段（半透明阳光板）
        f0, f1 = i / 8, (i + 1) / 8
        zc = -1.25 + (f0 + f1) / 2 * 2.5
        yc = 2.53 + math.sin((f0 + f1) / 2 * math.pi) * 0.34
        slope = math.atan2(math.cos((f0 + f1) / 2 * math.pi) * 0.34 * math.pi,
                           2.5)
        B("body", "roof_panel", (0, yc, zc), (6.15, 0.035, 0.36), roof_m,
          rot=(-slope, 0, 0))
    for sx in (-1, 1):  # 端部斜撑
        limb("body", "brace", (sx * 2.85, 1.55, -0.95), (sx * 2.85, 2.45, -0.25),
             0.032, frame, verts=7)
        limb("body", "brace", (sx * 2.85, 1.55, 0.95), (sx * 2.85, 2.45, 0.25),
             0.032, frame, verts=7)
    # 停车架：8 个倒 U 形锁车架 + 纵向地轨
    for sz in (-0.55, 0.55):
        limb("body", "ground_rail", (-2.7, 0.06, sz), (2.7, 0.06, sz), 0.035,
             steel, verts=8)
    for i in range(8):
        x = -2.45 + i * 0.70
        limb("body", "hoop_leg", (x, 0.05, -0.55), (x, 0.78, -0.55), 0.028,
             steel, verts=8)
        limb("body", "hoop_leg", (x, 0.05, 0.55), (x, 0.78, 0.55), 0.028,
             steel, verts=8)
        arc_boxes("body", "hoop_top", (x, 0.78, 0), 0.55, 0.055, 0.055, steel,
                  -1.45, 1.45, count=9, ry=0.20)
    B("body", "sign", (0, 2.18, 1.02), (1.70, 0.42, 0.05), white, bevel=0.02)
    for i in range(5):
        B("body", "sign_char", (-0.60 + i * 0.30, 2.18, 1.052),
          (0.19, 0.26, 0.012), red)
    disc("body", "sign_wheel", (-0.72, 2.14, 1.06), 0.09, 0.02, frame, axis="z",
         verts=14)
    return dict(cam=(6.2, 3.8, -7.6), look=(0, 1.25, 0), lens=40,
                ground_y=0.0, ground="paving", person=(3.9, 0, 1.8), pivots={})

def build_fire_hydrant():
    red = mat("red", "#c62f2f", roughness=0.42, metallic=0.25)
    red2 = mat("red_dark", "#9e2424", roughness=0.48, metallic=0.25)
    silver = mat("silver", "#c8ccd2", roughness=0.3, metallic=0.85)
    yellow = mat("yellow", "#e8c832", roughness=0.5)
    dark = mat("dark", "#2b2e33", roughness=0.7)
    lathe("body", "body", [(0.21, 0.03), (0.20, 0.10), (0.155, 0.16),
                           (0.145, 0.48), (0.165, 0.54), (0.13, 0.62),
                           (0.07, 0.72), (0.02, 0.76)], red, segments=22)
    disc("body", "base_flange", (0, 0.035, 0), 0.24, 0.07, red2, verts=22)
    for i in range(6):
        t = 2 * math.pi * i / 6
        disc("body", "base_bolt", (math.cos(t) * 0.20, 0.085, math.sin(t) * 0.20),
             0.022, 0.045, silver, verts=6)
    torus("body", "band_low", (0, 0.18, 0), 0.158, 0.024, red2, major_seg=22,
          minor_seg=7)
    torus("body", "band_reflective", (0, 0.50, 0), 0.152, 0.026, yellow,
          major_seg=22, minor_seg=7)
    # 两侧小出水口 + 正面大出水口（朝 +Z…预览自 -Z 看，盖面朝相机侧）
    for sx in (-1, 1):
        disc("body", "side_outlet", (sx * 0.17, 0.42, 0), 0.075, 0.14, red,
             axis="x", verts=16)
        disc("body", "side_cap", (sx * 0.255, 0.42, 0), 0.085, 0.055, silver,
             axis="x", verts=16)
        disc("body", "side_nut", (sx * 0.30, 0.42, 0), 0.032, 0.05, dark,
             axis="x", verts=6)
    disc("body", "front_outlet", (0, 0.40, -0.17), 0.105, 0.15, red, axis="z",
         verts=18)
    disc("body", "front_cap", (0, 0.40, -0.26), 0.12, 0.06, silver, axis="z",
         verts=18)
    disc("body", "front_nut", (0, 0.40, -0.31), 0.042, 0.055, dark, axis="z",
         verts=6)
    for sx in (-1, 1):  # 防盗链（小环串）
        for i in range(5):
            f = i / 4
            x = sx * (0.26 - f * 0.13)
            y = 0.38 - math.sin(f * math.pi) * 0.13
            torus("body", "chain_link", (x, y, -0.10 - f * 0.08), 0.022, 0.006,
                  silver, axis="z", major_seg=10, minor_seg=4)
    disc("body", "top_nut", (0, 0.79, 0), 0.045, 0.07, dark, verts=6)
    B("body", "label", (0, 0.30, -0.152), (0.13, 0.09, 0.015), yellow,
      bevel=0.008)
    return dict(cam=(1.15, 0.95, -1.45), look=(0, 0.42, 0), lens=46,
                ground_y=0.0, ground="paving", person=(0.95, 0, 0.55),
                pivots={})

BUILDERS = {
    "ebike": build_ebike, "car": build_car, "helicopter": build_helicopter,
    "tree_round": build_tree_round, "tree_pine": build_tree_pine,
    "tree_willow": build_tree_willow, "streetlight": build_streetlight,
    "basketball_hoop": build_basketball_hoop, "backpack": build_backpack,
    "bench": build_bench, "trash_bin": build_trash_bin,
    "flagpole": build_flagpole, "bulletin_board": build_bulletin_board,
    "soccer_goal": build_soccer_goal, "desk_chair": build_desk_chair,
    "bunk_bed": build_bunk_bed, "canteen_table": build_canteen_table,
    "blackboard": build_blackboard, "shrub": build_shrub,
    "flower_cluster": build_flower_cluster, "umbrella": build_umbrella,
    "cat": build_cat, "dog": build_dog, "bird": build_bird,
    "snowman": build_snowman, "bike_rack": build_bike_rack,
    "fire_hydrant": build_fire_hydrant,
}

# ============================ 预览/合并/导出 ============================
def preview_env(spec):
    gy = spec.get("ground_y", 0.0)
    styles = {"grass": "#6f9a58", "asphalt": "#4a4d52", "paving": "#b9b6ab",
              "court": "#4d7a5c", "floor": "#cbbfa8", "snow": "#eef2f8"}
    ground_m = material("preview_ground", styles[spec.get("ground", "paving")],
                        noise=16.0)
    box("preview_ground", (0, 0, gy - 0.06), (60, 60, 0.1), ground_m)
    if spec.get("ground") == "asphalt":
        box("preview_road", (0, 0, gy - 0.005), (60, 7.5, 0.03),
            material("preview_road", "#3c3f45", noise=18.0))
        for i in range(7):
            box(f"preview_lane_{i}", (-15 + i * 5, 0, gy + 0.012),
                (2.6, 0.18, 0.012), material("preview_white", "#f2f2ee"))
    if spec.get("ground") == "floor":
        box("preview_wall", (0, 3.2, gy + 1.9), (30, 0.2, 3.8),
            material("preview_wall", "#e6e1d4", noise=8.0))
        box("preview_wall_side", (-6.5, 0, gy + 1.9), (0.2, 14, 3.8),
            material("preview_wall2", "#ddd6c6", noise=8.0))
    if spec.get("court_lines"):
        pass
    if spec.get("torso"):  # 书包贴合预览：躯干块
        box("preview_torso", P((0, -0.20, 0.12)), (0.44, 0.24, 0.82),
            material("preview_cloth", "#8c2434", noise=10.0), bevel=0.09)
        bpy.ops.mesh.primitive_ico_sphere_add(location=P((0, 0.42, 0.15)),
                                              radius=0.13, subdivisions=2)
        head = bpy.context.active_object
        head.name = "preview_head"
        head.data.materials.append(material("preview_skin", "#e0b498"))
    if spec.get("perch"):
        limb("preview", "perch", (-0.45, -0.16, 0.02), (0.45, -0.16, 0.02),
             0.028, material("preview_branch", "#6b4f35"), verts=8)
        # limb 命名带组前缀，改回 preview_ 以便导出前删除
        bpy.context.active_object.name = "preview_perch"
    person = spec.get("person")
    if person:  # 1.7m 比例人（灰蓝剪影，只作尺度参照）
        px, py, pz = person
        cloth = material("preview_person", "#5a6a80")
        skin = material("preview_skin", "#e0b498")
        cylinder("preview_person_leg_l", P((px - 0.09, py + 0.42, pz)),
                 0.065, 0.84, cloth, vertices=8)
        cylinder("preview_person_leg_r", P((px + 0.09, py + 0.42, pz)),
                 0.065, 0.84, cloth, vertices=8)
        box("preview_person_torso", P((px, py + 1.13, pz)), (0.40, 0.24, 0.62),
            cloth, bevel=0.08)
        bpy.ops.mesh.primitive_ico_sphere_add(
            location=P((px, py + 1.60, pz)), radius=0.125, subdivisions=2)
        head = bpy.context.active_object
        head.name = "preview_person_head"
        head.data.materials.append(skin)

def join_by_group_material(pivots):
    """应用修改器+变换后按 (活动组, 材质) 合并，组原点设到枢轴。"""
    objs = [o for o in bpy.data.objects
            if o.type == "MESH" and not o.name.startswith("preview_")]
    mats = {o.data.materials[0].name for o in objs if o.data.materials}
    print(f"[blender] {SLUG} parts={len(objs)} materials={len(mats)} {sorted(mats)}")
    if len(mats) > 10:
        raise SystemExit(f"材质超限: {len(mats)} > 10")
    for obj in objs:
        bpy.ops.object.select_all(action="DESELECT")
        bpy.context.view_layer.objects.active = obj
        obj.select_set(True)
        while obj.modifiers:
            bpy.ops.object.modifier_apply(modifier=obj.modifiers[0].name)
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    groups = {}
    for obj in objs:
        group = obj.name.split("__")[0]
        key = (group, obj.data.materials[0].name if obj.data.materials else "none")
        groups.setdefault(key, []).append(obj)
    for (group, mat_name), group_objs in sorted(groups.items()):
        if len(group_objs) > 1:
            bpy.ops.object.select_all(action="DESELECT")
            for obj in group_objs:
                obj.select_set(True)
            bpy.context.view_layer.objects.active = group_objs[0]
            bpy.ops.object.join()
        joined = bpy.context.view_layer.objects.active \
            if len(group_objs) > 1 else group_objs[0]
        pivot = pivots.get(group, (0, 0, 0))
        bpy.context.scene.cursor.location = P(pivot)
        bpy.ops.object.select_all(action="DESELECT")
        bpy.context.view_layer.objects.active = joined
        joined.select_set(True)
        bpy.ops.object.origin_set(type="ORIGIN_CURSOR")
        joined.name = f"joined_{group}_{mat_name}"
    print(f"[blender] joined into {len(groups)} nodes")

def print_bounds():
    lo = [1e9] * 3
    hi = [-1e9] * 3
    for obj in bpy.data.objects:
        if obj.type != "MESH" or obj.name.startswith("preview_"):
            continue
        for corner in obj.bound_box:
            w = obj.matrix_world @ Vector(corner)
            g = (w.x, w.z, -w.y)  # 回 Godot 坐标汇报
            for i in range(3):
                lo[i] = min(lo[i], g[i])
                hi[i] = max(hi[i], g[i])
    print(f"[blender] {SLUG} godot_bounds min={tuple(round(v, 3) for v in lo)} "
          f"max={tuple(round(v, 3) for v in hi)}")

spec = BUILDERS[SLUG]()
preview_env(spec)
join_by_group_material(spec.get("pivots", {}))
print_bounds()
render_preview(f"docs/blender_preview_{SLUG}.png",
               cam_loc=P(spec["cam"]), look_at=P(spec["look"]),
               lens=spec.get("lens", 44))
for obj in list(bpy.data.objects):
    if obj.type in ("CAMERA", "LIGHT") or obj.name.startswith("preview_"):
        bpy.data.objects.remove(obj, do_unlink=True)
export_glb(f"assets/models/blender/{SLUG}.glb", max_tris=BUDGETS[SLUG])
print(f"[blender] {SLUG} done budget={BUDGETS[SLUG]}")

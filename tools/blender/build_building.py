# 全校建筑 Blender 精细建模（参数化，云端 GitHub Actions 无界面运行）。
# 用法: blender -b --factory-startup --python-exit-code 1 \
#         --python tools/blender/build_building.py -- <slug>
# slug: main teaching1 teaching2 teaching3 training1 training2 training3
#       dorm_dangxiao dorm_girls dorm_boys dorm_zhigao canteen
#       hall_yiti hall_dangxiao stand   （校门见 build_gate.py）
# 坐标: 原点=建筑中心地面，x 东 / y 北 / z 上，南立面 y=-d/2，1 单位=1 米。
# 尺寸/层数/类型读 data/campus.json（按中文名匹配，stand 用 stand 条目）。
# 细节对标并超过程序化版 scripts/world/campus.gd _building +
# landmarks.gd 地标：逐层墙面色差、窗洞暗边+逐窗玻璃深浅/亮窗+竖梃
# 横档+窗台、窗间壁柱、深蓝腰线+石条、勒脚、宿舍南阳台、空调外机
# 格栅、排水管+管卡、入口台阶/雨棚斜拉杆/招牌带/门廊柱/玻璃门/壁灯、
# 侧门、坡屋顶四坡+屋脊+檐沟+通风帽+瓦楞、平顶女儿墙压顶+屋顶设备、
# 角柱、接触阴影裙边、地标立体字。导出前按材质合并（控 draw call）。
# 面数预算: 单栋 <=26000 三角面，主楼 <=40000，看台 <=26000。
import os, sys, math
sys.path.insert(0, os.path.dirname(__file__))
from common import *
import bpy

SLUGS = {
    "main": "主楼",
    "teaching1": "教学楼1", "teaching2": "教学楼2", "teaching3": "教学楼3",
    "training1": "实训楼1", "training2": "实训楼2", "training3": "实训楼3",
    "dorm_dangxiao": "党校宿舍", "dorm_girls": "女生宿舍",
    "dorm_boys": "男生宿舍", "dorm_zhigao": "职高宿舍",
    "canteen": "食堂", "hall_yiti": "艺体楼", "hall_dangxiao": "党校",
    "stand": "操场看台",
}
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
if not argv or argv[0] not in SLUGS:
    raise SystemExit(f"用法: build_building.py -- <slug>，slug ∈ {sorted(SLUGS)}")
SLUG = argv[0]
NAME = SLUGS[SLUG]
data = campus()
reset_scene()

_n = [0]
def nm(base):
    _n[0] += 1
    return f"{base}_{_n[0]}"

def B(base, loc, dims, mat, bevel=0.0, rot=None):
    return box(nm(base), loc, dims, mat, bevel=bevel, rot=rot)

def CYL(base, loc, radius, depth, mat, vertices=10, rot=(0, 0, 0)):
    return cylinder(nm(base), loc, radius, depth, mat,
                    vertices=vertices, rot=rot)

def shade(hex_color, f):
    h = hex_color.lstrip("#")
    rgb = [min(255, max(0, int(int(h[i:i+2], 16) * f))) for i in (0, 2, 4)]
    return "#%02x%02x%02x" % tuple(rgb)

def mesh_obj(base, verts, faces, mat):
    mesh = bpy.data.meshes.new(nm(base))
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    mesh.uv_layers.new()
    obj = bpy.data.objects.new(mesh.name, mesh)
    bpy.context.collection.objects.link(obj)
    if mat:
        mesh.materials.append(mat)
    return obj

# 平面片（窗暗边/玻璃/梃档/栏杆条）：2 三角面代替盒子 12 面，省面主力。
# facing: S/N/E/W 为外法线方向，u 为从外侧看的右手方向。
_U = {"S": (1, 0), "N": (-1, 0), "E": (0, 1), "W": (0, -1)}
def quad(base, center, w, h, mat, facing):
    ux, uy = _U[facing]
    cx, cy, cz = center
    verts = []
    for su, sv in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
        verts.append((cx + ux * su * w / 2, cy + uy * su * w / 2,
                      cz + sv * h / 2))
    return mesh_obj(base, verts, [(0, 1, 2, 3)], mat)

def join_by_material():
    """应用 bevel 后按材质合并：2000 个小件 -> <=14 个节点，控 draw call。"""
    objs = [o for o in bpy.data.objects
            if o.type == "MESH" and not o.name.startswith("preview_")]
    for obj in objs:
        while obj.modifiers:
            bpy.ops.object.select_all(action="DESELECT")
            bpy.context.view_layer.objects.active = obj
            obj.select_set(True)
            bpy.ops.object.modifier_apply(modifier=obj.modifiers[0].name)
    groups = {}
    for obj in objs:
        key = obj.data.materials[0].name if obj.data.materials else "none"
        groups.setdefault(key, []).append(obj)
    for key, group in groups.items():
        if len(group) < 2:
            group[0].name = f"joined_{key}"
            continue
        bpy.ops.object.select_all(action="DESELECT")
        for obj in group:
            obj.select_set(True)
        bpy.context.view_layer.objects.active = group[0]
        bpy.ops.object.join()
        bpy.context.active_object.name = f"joined_{key}"
    print(f"[blender] joined into {len(groups)} material nodes")

def finish(cam_loc, look_at, max_tris, lens=36):
    join_by_material()
    render_preview(f"docs/blender_preview_{SLUG}.png",
                   cam_loc=cam_loc, look_at=look_at, lens=lens)
    for obj in list(bpy.data.objects):
        if obj.type in ("CAMERA", "LIGHT") or obj.name.startswith("preview_"):
            bpy.data.objects.remove(obj, do_unlink=True)
    export_glb(f"assets/models/blender/{SLUG}.glb", max_tris=max_tris)
    print(f"[blender] {SLUG} ({NAME}) done")

def preview_env(w, d, h, stand=False):
    asphalt = material("preview_asphalt", "#4a4d52", noise=18.0)
    paving = material("preview_paving", "#b9b6ab", noise=12.0)
    grass = material("preview_grass", "#6f9a58", noise=20.0)
    trunk = material("preview_trunk", "#6b4f35")
    leaf = material("preview_leaf", "#3d6b35", noise=14.0)
    white = material("preview_white", "#f2f2ee")
    if stand:
        track = material("preview_track", "#a85a48", noise=16.0)
        box("preview_ground", (0, 0, -0.06), (90, 110, 0.1), grass)
        box("preview_track", (-17, 0, 0.0), (20, 95, 0.06), track)
        box("preview_field", (-34, 0, 0.0), (16, 80, 0.06),
            material("preview_field", "#5d8a58", noise=20.0))
        for i in range(5):
            box(f"preview_lane_{i}", (-24 + i * 3.5, 0, 0.05),
                (0.18, 92, 0.02), white)
        trees = [(12, -30), (12, 30), (-8, -36), (-8, 36)]
    else:
        box("preview_ground", (0, -4, -0.06), (w + 80, d + 90, 0.1), grass)
        box("preview_road", (0, -(d / 2 + 17), 0.0), (w + 80, 10, 0.06),
            asphalt)
        box("preview_sidewalk", (0, -(d / 2 + 11.4), 0.01),
            (w + 80, 1.6, 0.06), paving)
        box("preview_plaza", (0, -(d / 2 + 6.2), 0.0), (w * 0.86, 9, 0.05),
            paving)
        box("preview_path", (0, -(d / 2 + 6.2), 0.02), (7, 12, 0.04),
            material("preview_path", "#c9c2ae", noise=12.0))
        for i in range(9):
            box(f"preview_lane_{i}", (-w / 2 - 30 + i * (w + 60) / 8,
                -(d / 2 + 17), 0.05), (4.5, 0.22, 0.02), white)
        trees = [(x, -(d / 2 + 13.5)) for x in
                 (-w / 2 - 6, -w / 4, w / 4, w / 2 + 6)]
        trees += [(-w / 2 - 8, d / 4), (w / 2 + 8, d / 4)]
        for i, sx in enumerate((-1, 1)):  # 入口两侧绿篱
            for j in range(4):
                sphere(f"preview_shrub_{i}_{j}",
                       (sx * 4.6, -(d / 2 + 4.5 + j * 3.2), 0.75),
                       (0.85, 0.85, 0.65), leaf)
    for i, (tx, ty) in enumerate(trees):
        cylinder(f"preview_tree_trunk_{i}", (tx, ty, 1.6), 0.18, 3.2,
                 trunk, vertices=8)
        sphere(f"preview_tree_canopy_{i}", (tx, ty, 4.6), (1.9, 1.9, 1.6),
               leaf)
        sphere(f"preview_tree_canopy2_{i}", (tx + 1.0, ty + 0.5, 3.9),
               (1.3, 1.3, 1.1), leaf)

# ============================ 操场看台 ============================
# 朝西：座位西低东高（x -7..+7），背景墙东侧 x=+6，长度沿 y（北南）54。
def build_stand():
    st = data["stand"]
    w, d = float(st["w"]), float(st["d"])  # 14 x 54
    stone = material("stone", "#b5b2a8", noise=60.0)
    stone_l = material("stone_light", "#cfccc0", noise=60.0)
    trim = stone_l  # 与浅石材合并省材质槽
    frame = material("frame", "#39414a", roughness=0.55, metallic=0.3)
    roof_m = material("roof_blue", "#2c4a7c", roughness=0.6, noise=50.0)
    red = material("red", "#c81e1e", roughness=0.55)
    blue = material("seat_blue", "#2b5fc7", roughness=0.6)
    yellow = material("seat_yellow", "#f2c230", roughness=0.6)
    white = material("white_text", "#f5f5f2", roughness=0.5)
    wood = material("wood", "#7a4a2b", roughness=0.8)
    green = material("mural_green", "#4e7d5a", roughness=0.9)
    cream = material("wall_cream", "#e8e4d8", noise=40.0)
    shadow = material("shadow", "#24261f", roughness=1.0)
    B("shadow_skirt", (0, 0, 0.03), (w + 3, d + 3, 0.06), shadow)
    B("base_slab", (0, 0, 0.12), (w + 1.2, d + 1.2, 0.24), trim, bevel=0.04)

    tiers = 8
    tier_top = []
    for i in range(tiers):  # 阶梯主体（西低东高）
        top = 0.9 + i * 0.55
        tier_top.append(top)
        B("tier", (-4.2 + i * 1.18, 0, top / 2), (1.25, 50, top),
          stone_l if i % 2 == 0 else stone)
        B("tier_nosing", (-4.2 + i * 1.18 - 0.58, 0, top - 0.05),
          (0.12, 50, 0.1), trim)
    zone_mats = [red, blue, yellow]  # 沿 y 北->南：红/蓝/黄（同程序化版）
    for i in range(tiers):  # 座椅段 + 靠背（超程序化版只有座块）
        sx = -4.08 + i * 1.18
        for j in range(16):
            if j in (4, 11):
                continue  # 走道
            sy = 22.5 - j * 3.0
            zm = zone_mats[0 if j < 5 else (1 if j < 11 else 2)]
            B("seat", (sx, sy, tier_top[i] + 0.26), (0.62, 2.55, 0.52), zm)
            B("seat_back", (sx + 0.37, sy, tier_top[i] + 0.68),
              (0.14, 2.55, 0.8), zm)
    slope = -math.atan2(0.55, 1.18)  # 坡道东高西低
    for ay in (-10.5, 10.5):  # 走道斜坡 + 防滑条
        B("aisle_ramp", (0.3, ay, 2.95), (9.6, 2.4, 0.14), trim,
          rot=(0, slope, 0))
        for k in range(6):
            B("aisle_strip", (-3.4 + k * 1.5, ay, 1.28 + k * 0.7),
              (0.5, 2.4, 0.06), frame, rot=(0, slope, 0))
    B("red_carpet", (0.3, 0, 2.98), (9.6, 3.0, 0.1), red, rot=(0, slope, 0))
    for ey in (-1.42, 1.42):  # 红毯金边
        B("carpet_edge", (0.3, ey, 3.02), (9.6, 0.16, 0.06), yellow,
          rot=(0, slope, 0))
    for ry in (-12.0, -9.0, 9.0, 12.0):  # 走道扶手 + 立柱
        B("handrail", (0.3, ry, 3.85), (9.6, 0.09, 0.09), frame,
          rot=(0, slope, 0))
        for k in range(5):
            px = -3.6 + k * 2.0
            pz = 0.9 + (px + 4.2) / 1.18 * 0.55
            CYL("rail_post", (px, ry, pz + 0.45), 0.035, 0.95, frame,
                vertices=6)
    # 前挡墙（中央红毯与两走道留 3m 入口）+ 压顶 + 入口台阶
    for y0, y1 in ((-25, -12), (-9, -1.5), (1.5, 9), (12, 25)):
        B("front_wall", (-5.15, (y0 + y1) / 2, 0.45), (0.6, y1 - y0, 0.9),
          stone)
        B("front_wall_cap", (-5.15, (y0 + y1) / 2, 0.96),
          (0.78, y1 - y0, 0.12), trim)
    for gy in (-10.5, 0.0, 10.5):
        B("entry_step1", (-6.35, gy, 0.15), (1.1, 3.0, 0.3), stone_l)
        B("entry_step2", (-5.75, gy, 0.3), (0.9, 3.0, 0.6), stone_l)
    for sy in (-1, 1):  # 翼墙 + 压顶 + 壁柱
        B("wing_wall", (0.5, sy * 25.2, 2.5), (10.5, 0.6, 5.0), stone_l,
          bevel=0.04)
        B("wing_cap", (0.5, sy * 25.2, 5.12), (10.7, 0.85, 0.25), trim)
        for px in (-3.5, 0.5, 4.5):
            B("wing_pilaster", (px, sy * 25.55, 2.5), (0.55, 0.18, 5.0),
              stone)
    text3d(nm("stand_sign"), "看台", (0.5, -25.72, 3.6), 1.1, roof_m,
           extrude=0.05)
    # 主席台桌 + 红色桌裙 + 椅子
    for dy in (-4.4, 0.0, 4.4):
        B("desk", (-4.3, dy, 1.35), (0.9, 3.8, 0.85), wood)
        B("desk_top", (-4.3, dy, 1.82), (1.05, 4.0, 0.08), stone_l)
        quad("desk_skirt", (-4.77, dy, 1.3), 3.6, 0.75, red, "W")
        for cy in (dy - 1.0, dy + 1.0):
            B("chair_seat", (-3.55, cy, 1.35), (0.5, 0.5, 0.1), wood)
            B("chair_back", (-3.32, cy, 1.75), (0.1, 0.5, 0.8), wood)
    # 背景墙（东侧 x=+6）+ 压边 + 勒脚 + 壁柱
    B("back_wall", (6.0, 0, 4.75), (0.6, 38, 9.5), cream, bevel=0.04)
    B("back_wall_cap", (6.0, 0, 9.72), (0.9, 38.6, 0.45), roof_m)
    B("back_wall_skirt", (5.95, 0, 0.35), (0.8, 38.4, 0.7), stone)
    for py in (-18.5, -9.5, 9.5, 18.5):
        B("back_pilaster", (5.62, py, 4.75), (0.22, 0.65, 9.5), stone_l)
    # 奥运五环（朝西观看左->右 蓝黑红 / 黄绿；蓝在北侧 y+）
    rings = [(blue, 4.4, 8.25), (frame, 0.0, 8.25), (red, -4.4, 8.25),
             (yellow, 2.2, 7.05), (green, -2.2, 7.05)]
    for rm, ry, rz in rings:
        CYL("ring", (5.58, ry, rz), 1.05, 0.22, rm, vertices=20,
            rot=(0, math.radians(90), 0))
        CYL("ring_inner", (5.56, ry, rz), 0.74, 0.26, cream, vertices=20,
            rot=(0, math.radians(90), 0))
    # 山水壁画：三角山峰棱柱 + 雪顶 + 红日 + 边框
    for i in range(5):
        my = -13.0 + i * 6.5
        mh = 3.6 if i % 2 == 0 else 2.9
        verts = [(5.5, my - 2.3, 1.15), (5.5, my + 2.3, 1.15),
                 (5.5, my, 1.15 + mh), (5.72, my - 2.3, 1.15),
                 (5.72, my + 2.3, 1.15), (5.72, my, 1.15 + mh)]
        faces = [(0, 2, 1), (3, 4, 5), (0, 1, 4, 3), (1, 2, 5, 4),
                 (2, 0, 3, 5)]
        mesh_obj("mural_peak", verts, faces, green)
        CYL("mural_snow", (5.48, my, 1.15 + mh - 0.28), 0.34, 0.1, white,
            vertices=12, rot=(0, math.radians(90), 0))
    CYL("mural_sun", (5.56, -11.0, 5.6), 0.78, 0.2, red, vertices=20,
        rot=(0, math.radians(90), 0))
    B("mural_frame_t", (5.6, 0, 6.45), (0.16, 33, 0.18), wood)
    B("mural_frame_b", (5.6, 0, 0.95), (0.16, 33, 0.18), wood)
    for fy in (-16.5, 16.5):
        B("mural_frame_s", (5.6, fy, 3.7), (0.16, 0.18, 5.6), wood)
    # 顶棚：后立柱 + 柱础柱头 + 斜撑 + 檩条 + 斜顶（西缘抬高）+ 横幅
    for py in (-20, -10, 0, 10, 20):
        CYL("column", (5.1, py, 5.35), 0.18, 10.7, frame, vertices=12)
        CYL("column_base", (5.1, py, 0.14), 0.36, 0.28, stone, vertices=12)
        B("column_cap", (5.1, py, 10.55), (0.55, 0.55, 0.3), frame)
        B("brace", (-0.2, py, 10.9), (11.0, 0.16, 0.16), frame,
          rot=(0, 0.12, 0))
    for px in (-5.0, -2.5, 0.0, 2.5, 5.0):  # 檩条
        B("purlin", (px, 0, 11.02 - math.tan(0.12) * (px - 0.2)),
          (0.18, 53, 0.18), frame)
    B("canopy_roof", (0.2, 0, 11.3), (13.5, 54, 0.28), roof_m, bevel=0.04,
      rot=(0, 0.12, 0))
    B("canopy_under", (0.2, 0, 11.08), (13.5, 54, 0.1), stone_l,
      rot=(0, 0.12, 0))
    B("front_beam", (-5.9, 0, 10.6), (0.3, 34, 1.35), frame)
    for hy in (-12, 0, 12):  # 横梁吊杆
        CYL("hanger", (-5.9, hy, 11.65), 0.045, 0.85, frame, vertices=6)
    B("banner", (-6.12, 0, 10.6), (0.14, 26, 1.2), red)
    for bz in (11.24, 9.96):
        B("banner_edge", (-6.12, 0, bz), (0.18, 26.2, 0.09), yellow)
    # 横幅立体字朝西：rot=(90,0,-90)，从操场（西）看左北右南正读
    text3d(nm("banner_text"), "曹县高级技工学校运动会", (-6.28, 0, 10.6),
           1.0, white, rot=(math.radians(90), 0, math.radians(-90)),
           extrude=0.05)
    preview_env(w, d, 12.2, stand=True)
    finish(cam_loc=(-36, -34, 16), look_at=(1, 0, 4.5), max_tris=26000,
           lens=35)

# ============================ 14 栋建筑 ============================
# 配色/窗型对齐 campus.gd _SEMI_STYLE 与 _building（程序化版为下限）。
STYLE = {  # type -> [墙色, 亮窗比例, 屋面色, 腰线色]
    "main":     ["#c9bfa9", 0.35, "#3a5578", "#3e5878"],
    "teaching": ["#d2c7b0", 0.30, "#3a5578", "#3e5878"],
    "training": ["#c9c0aa", 0.28, "#3a5578", "#3e5878"],
    "dorm":     ["#d6cbb6", 0.45, "#3a5578", "#3e5878"],
    "canteen":  ["#d0c6b4", 0.50, "#a8a9a4", "#3e5878"],
    "hall":     ["#cbc4b8", 0.25, "#b4b8b4", "#3e5878"],
}
BAY = {  # type -> [开间, 窗宽, 窗高(None=层高-1.1 竖条窗)]
    "teaching": [4.2, 2.3, 1.7], "training": [3.6, 2.0, 1.7],
    "dorm": [4.0, 1.9, 1.5], "canteen": [4.8, 3.4, 2.3],
    "hall": [3.4, 1.5, None], "main": [3.1, 1.9, 2.0],
}

def build_building():
    b = next(x for x in data["buildings"] if x["name"] == NAME)
    w, d = float(b["w"]), float(b["d"])
    floors, fh, typ = int(b["floors"]), float(b["floor_height"]), b["type"]
    height = floors * fh
    ry = 0.35 + height  # 屋面标高（同程序化版）
    style = STYLE[typ]
    seed = sum(ord(c) for c in NAME)
    # 逐栋微差（同类楼不完全克隆，同程序化版思路）
    wall_hex = shade(style[0], 0.98 if seed % 3 == 0 else
                     1.015 if seed % 3 == 1 else 1.0)
    wall = material("wall", wall_hex, noise=40.0)
    wall_dark = material("wall_dark", shade(wall_hex, 0.87), noise=40.0)
    wall_mid = material("wall_mid", shade(wall_hex, 0.97), noise=40.0)
    # 主楼材质槽紧张：trim 并入 wall_mid（色差极小）
    trim = wall_mid if typ == "main" else material("trim", "#bfb49c", noise=60.0)
    frame = material("frame", "#39414a", roughness=0.55, metallic=0.3)
    glass_a = material("glass_a", "#86a6ba", roughness=0.18, metallic=0.15)
    glass_b = material("glass_b", "#5f7f96", roughness=0.18, metallic=0.15)
    glass_lit = material("glass_lit",
                         "#c2b294" if typ in ("dorm", "canteen") else "#b9c0b4",
                         roughness=0.35)
    roof_m = material("roof_blue", style[2] if typ in
                      ("teaching", "training", "dorm") else "#3a5578",
                      roughness=0.6, noise=50.0)
    # 坡屋顶楼腰线与屋面同为深蓝，合并省材质槽；平顶楼腰线独立
    waist = roof_m if typ in ("teaching", "training", "dorm") else \
        material("waist_blue", style[3], roughness=0.6)
    red = material("red", "#c81e1e", roughness=0.55)
    gold = material("gold", "#e8c15a", roughness=0.35, metallic=0.65)
    white = material("white_text", "#f5f5f2", roughness=0.5)
    shadow = material("shadow", "#24261f", roughness=1.0)
    flat_roof = roof_m if typ == "main" else \
        material("roof_surface", style[2], roughness=0.9, noise=60.0)
    green = material("badge_green", "#3d8446", roughness=0.7)

    bay, win_w, win_h = BAY[typ]
    if win_h is None:
        win_h = fh - 1.1
    nbay = max(3, int(w / bay))
    bay_w = w / nbay
    nend = max(2, int(d / 5.0))
    end_bay = d / nend
    openings = [(-w * 0.32, 3.2), (0.0, 5.0), (w * 0.32, 3.2)] \
        if typ in ("canteen", "hall") else [(0.0, 5.0)]
    # 窗跳过区（地标/幕墙/招牌遮挡处不做窗，防穿插）: (面, 中心, 半宽, z0, z1)
    skip = []
    if typ == "main":
        skip.append(("S", 0.0, 9.5, 0.0, 11.4))          # 入口玻璃幕墙
    if typ in ("dorm", "canteen", "hall"):
        skip.append(("S", 0.0, 7.0, ry - 2.4, ry + 0.5))  # 顶部招牌
    if typ == "teaching":
        skip.append(("E", -5.5, 2.7, 4.2, 12.2))          # 专业展板
        skip.append(("E", 6.0, 1.2, 7.5, 17.5))           # 竖字+编号
    if typ == "training":
        skip.append(("W", 6.0, 1.2, 7.5, 17.5))

    def skipped(side, coord, zc):
        return any(s == side and abs(coord - c) < hw and z0 < zc < z1
                   for s, c, hw, z0, z1 in skip)

    def glass_mat(i, f, side_i):
        h = abs(seed * 31 + i * 17 + f * 7 + side_i * 13 + i * f * 3)
        ratio = style[1] + (0.25 if f == 0 and typ in ("canteen", "hall")
                            else 0.0)
        if h % 100 < min(ratio, 0.75) * 100:
            return glass_lit
        return glass_a if h % 2 == 0 else glass_b

    def window(side, coord, zc, ww, wh, i, f, side_i):
        # 窗洞暗边 + 玻璃 + 横档/竖梃（平面片）+ 石材窗台（盒）
        gm = glass_mat(i, f, side_i)
        if side in ("S", "N"):
            sgn = -1 if side == "S" else 1
            quad("win_reveal", (coord, sgn * (d / 2 + 0.02), zc),
                 ww + 0.24, wh + 0.24, frame, side)
            quad("win_glass", (coord, sgn * (d / 2 + 0.045), zc),
                 ww, wh, gm, side)
            quad("win_transom", (coord, sgn * (d / 2 + 0.07), zc),
                 ww, 0.09, frame, side)
            mull = (-ww / 6, ww / 6) if ww > 2.6 else (0.0,)
            for mx in mull:
                quad("win_mullion", (coord + mx, sgn * (d / 2 + 0.07), zc),
                     0.07, wh, frame, side)
            if typ == "hall":
                for hz in (-wh * 0.25, wh * 0.25):
                    quad("win_transom2", (coord, sgn * (d / 2 + 0.07),
                         zc + hz), ww, 0.07, frame, side)
            B("win_sill", (coord, sgn * (d / 2 + 0.2), zc - wh / 2 - 0.07),
              (ww + 0.25, 0.34, 0.13), trim)
        else:
            sgn = 1 if side == "E" else -1
            quad("win_reveal", (sgn * (w / 2 + 0.02), coord, zc),
                 ww + 0.24, wh + 0.24, frame, side)
            quad("win_glass", (sgn * (w / 2 + 0.045), coord, zc),
                 ww, wh, gm, side)
            quad("win_transom", (sgn * (w / 2 + 0.07), coord, zc),
                 ww, 0.09, frame, side)
            quad("win_mullion", (sgn * (w / 2 + 0.07), coord, zc),
                 0.07, wh, frame, side)
            B("win_sill", (sgn * (w / 2 + 0.2), coord, zc - wh / 2 - 0.07),
              (0.34, ww + 0.25, 0.13), trim)

    # 基座 + 接触阴影裙边
    B("shadow_skirt", (0, 0, 0.03), (w + 5.5, d + 5.5, 0.06), shadow)
    B("base_slab", (0, 0, 0.175), (w + 3, d + 3, 0.35), trim, bevel=0.04)

    for f in range(floors):
        y0 = 0.35 + f * fh
        win_cy = y0 + fh * 0.55
        wall_f = wall_dark if f == 0 else wall_mid if f % 2 == 1 else wall
        # 南墙（首层留门洞+门楣，同程序化版 CR-01 净高 3.0）
        if f == 0:
            cursor = -w / 2
            for ox, ow in openings:
                if ox - ow / 2 > cursor + 0.01:
                    seg = ox - ow / 2 - cursor
                    B("wall_s", (cursor + seg / 2, -(d / 2 - 0.15),
                       y0 + fh / 2), (seg, 0.3, fh), wall_f)
                B("wall_lintel", (ox, -(d / 2 - 0.15), y0 + (3.0 + fh) / 2),
                  (ow, 0.3, fh - 3.0), wall_f)
                cursor = ox + ow / 2
            if cursor < w / 2 - 0.01:
                seg = w / 2 - cursor
                B("wall_s", (cursor + seg / 2, -(d / 2 - 0.15), y0 + fh / 2),
                  (seg, 0.3, fh), wall_f)
        else:
            B("wall_s", (0, -(d / 2 - 0.15), y0 + fh / 2), (w, 0.3, fh),
              wall_f)
        B("wall_n", (0, d / 2 - 0.15, y0 + fh / 2), (w, 0.3, fh), wall_f)
        for sgn in (-1, 1):
            B("wall_end", (sgn * (w / 2 - 0.15), 0, y0 + fh / 2),
              (0.3, d, fh), wall_f)
        # 窗阵列：南/北 + 山墙
        for side, side_i in (("S", 1), ("N", 0)):
            for i in range(nbay):
                wx = -w / 2 + bay_w * (i + 0.5)
                if f == 0 and side == "S" and any(
                        abs(wx - ox) < ow / 2 + 0.9 for ox, ow in openings):
                    continue
                if not skipped(side, wx, win_cy):
                    window(side, wx, win_cy, win_w, win_h, i, f, side_i)
                if typ == "dorm" and side == "S" and f > 0:
                    # 南阳台：挑板+栏板+压顶+侧挡板+栏杆竖条
                    B("balcony_slab", (wx, -(d / 2 + 0.85), y0 + 0.06),
                      (2.7, 1.5, 0.14), trim)
                    B("balcony_rail", (wx, -(d / 2 + 1.55), y0 + 0.62),
                      (2.7, 0.12, 1.0), trim)
                    B("balcony_cap", (wx, -(d / 2 + 1.55), y0 + 1.16),
                      (2.7, 0.16, 0.09), frame)
                    for bx in (-1.29, 1.29):
                        B("balcony_side", (wx + bx, -(d / 2 + 0.85),
                          y0 + 0.62), (0.12, 1.5, 1.0), trim)
                    for bi in range(5):
                        quad("balcony_bar", (wx - 1.08 + bi * 0.54,
                             -(d / 2 + 1.63), y0 + 0.62), 0.06, 0.92,
                             frame, "S")
        for side, side_i in (("E", 2), ("W", 3)):
            for i in range(nend):
                wy = -d / 2 + end_bay * (i + 0.5)
                if skipped(side, wy, win_cy):
                    continue
                window(side, wy, win_cy, win_w * 0.8, win_h, i + 40, f,
                       side_i)
        # 深蓝腰线（整圈盒）+ 腰线下细石条 + 窗下通长石材带
        B("waist", (0, 0, y0 + fh - 0.2), (w + 0.35, d + 0.35, 0.4), waist)
        B("waist_stone", (0, 0, y0 + fh - 0.5), (w + 0.2, d + 0.2, 0.12),
          trim)
        band_y = win_cy - win_h / 2 - 0.26
        if f == 0:  # 首层石材带避开门洞分段
            cursor = -w / 2
            for ox, ow in openings:
                if ox - ow / 2 > cursor + 0.01:
                    seg = ox - ow / 2 - cursor
                    B("win_band", (cursor + seg / 2, -(d / 2 + 0.05), band_y),
                      (seg, 0.2, 0.16), trim)
                cursor = ox + ow / 2
            if cursor < w / 2 - 0.01:
                seg = w / 2 - cursor
                B("win_band", (cursor + seg / 2, -(d / 2 + 0.05), band_y),
                  (seg, 0.2, 0.16), trim)
            B("win_band", (0, d / 2 + 0.05, band_y), (w + 0.1, 0.2, 0.16),
              trim)
            for sgn in (-1, 1):
                B("win_band", (sgn * (w / 2 + 0.05), 0, band_y),
                  (0.2, d + 0.1, 0.16), trim)
        elif not (typ == "dorm" and f > 0):
            B("win_band", (0, 0, band_y), (w + 0.1, d + 0.1, 0.16), trim)
        else:  # 宿舍上层南面被阳台遮挡，只做北+山墙
            B("win_band", (0, d / 2 + 0.05, band_y), (w + 0.1, 0.2, 0.16),
              trim)
            for sgn in (-1, 1):
                B("win_band", (sgn * (w / 2 + 0.05), 0, band_y),
                  (0.2, d + 0.1, 0.16), trim)
        if f == 0:  # 勒脚（正面避门洞）
            cursor = -w / 2
            for ox, ow in openings:
                if ox - ow / 2 > cursor + 0.01:
                    seg = ox - ow / 2 - cursor
                    B("skirt", (cursor + seg / 2, -(d / 2 + 0.06), y0 + 0.32),
                      (seg, 0.4, 0.65), frame)
                cursor = ox + ow / 2
            if cursor < w / 2 - 0.01:
                seg = w / 2 - cursor
                B("skirt", (cursor + seg / 2, -(d / 2 + 0.06), y0 + 0.32),
                  (seg, 0.4, 0.65), frame)
            B("skirt", (0, d / 2 + 0.06, y0 + 0.32), (w + 0.15, 0.4, 0.65),
              frame)
            for sgn in (-1, 1):
                B("skirt", (sgn * (w / 2 + 0.06), 0, y0 + 0.32),
                  (0.4, d + 0.15, 0.65), frame)
    # 窗间壁柱（通高，腰线横切分段感）+ 四角角柱
    for pi in range(nbay + 1):
        px = -w / 2 + bay_w * pi
        if typ == "main" and abs(px) < 9.5:
            B("pilaster_s", (px, -(d / 2 + 0.07), (11.2 + ry) / 2),
              (0.3, 0.14, ry - 11.2), wall_mid)
        else:
            B("pilaster_s", (px, -(d / 2 + 0.07), 0.35 + height / 2),
              (0.3, 0.14, height), wall_mid)
        B("pilaster_n", (px, d / 2 + 0.07, 0.35 + height / 2),
          (0.3, 0.14, height), wall_mid)
    for pi in range(nend + 1):
        py = -d / 2 + end_bay * pi
        for sgn in (-1, 1):
            B("pilaster_end", (sgn * (w / 2 + 0.07), py, 0.35 + height / 2),
              (0.14, 0.3, height), wall_mid)
    for sx in (-1, 1):
        for sy in (-1, 1):
            B("corner_pillar", (sx * (w / 2 - 0.1), sy * (d / 2 - 0.1),
              0.35 + height / 2), (0.55, 0.55, height), trim, bevel=0.03)

    # ---- 空调外机（机身+格栅面+横条+顶盖+支架，南密北疏确定性分布）----
    def ac_unit(x, z, side):
        sgn = -1 if side == "S" else 1
        fy = sgn * (d / 2)
        B("ac_body", (x, fy + sgn * 0.35, z), (0.95, 0.55, 0.7), white)
        quad("ac_grille", (x, fy + sgn * 0.64, z), 0.78, 0.52, frame, side)
        for gz in (-0.16, 0.0, 0.16):
            quad("ac_bar", (x, fy + sgn * 0.66, z + gz), 0.7, 0.045,
                 shadow, side)
        B("ac_cap", (x, fy + sgn * 0.35, z + 0.39), (1.02, 0.62, 0.08), trim)
        B("ac_bracket", (x, fy + sgn * 0.28, z - 0.42), (0.8, 0.5, 0.08),
          frame)
    if typ in ("teaching", "training", "dorm", "main"):
        for i in range(nbay):
            wx = -w / 2 + bay_w * (i + 0.5)
            for f in range(1, floors):
                z = 0.35 + f * fh + 0.55
                if (i * 7 + f * 3) % 3 == 0 and not skipped("S", wx, z + 1):
                    ac_unit(wx, z, "S")
                if (i * 5 + f * 3) % 4 == 0:
                    ac_unit(wx, z, "N")
    # ---- 排水管（贴壁柱避入口）+ 管卡 + 底部弯头；深楼山墙补管 ----
    def drain_pipe(x, y, along_x):
        CYL("drain", (x, y, 0.35 + height / 2), 0.075, height, frame,
            vertices=6)
        B("drain_elbow", (x + (0.14 if along_x and x > 0 else
           -0.14 if along_x else 0), y + (0 if along_x else
           0.14 if y > 0 else -0.14), 0.3),
          (0.42, 0.16, 0.16) if along_x else (0.16, 0.42, 0.16), frame)
        for f in range(floors):
            B("pipe_clamp", (x, y, 0.35 + f * fh + fh - 0.55),
              (0.21, 0.21, 0.09), shadow)
    for sgn in (-1, 1):
        for pi in range(nbay + 1):
            if pi % 3 != 0 and pi != nbay:
                continue
            px = -w / 2 + bay_w * pi
            if sgn < 0 and abs(px) < 4.0:
                continue
            drain_pipe(px, sgn * (d / 2 + 0.24), False)
    if d >= 28:
        for sgn in (-1, 1):
            for py in (-d * 0.32, d * 0.32):
                drain_pipe(sgn * (w / 2 + 0.24), py, True)

    # ---- 入口门厅：台阶+雨棚（收边/灯带/斜拉杆）+招牌带+门廊柱+玻璃门+壁灯 ----
    entry_w = 14.0 if typ in ("canteen", "hall", "main") else 10.0
    fy = -(d / 2)
    steps = 4 if typ == "main" else 3
    step_w = 18.0 if typ == "main" else entry_w
    for i in range(steps):
        B("entry_step", (0, fy - (2.2 - i * 0.7), 0.12 + i * 0.12),
          (step_w, 1.4, 0.24), trim)
    if typ == "main":
        for sgn in (-1, 1):  # 台阶侧挡墙
            B("step_cheek", (sgn * 9.2, fy - 1.6, 0.45), (0.4, 4.6, 0.35),
              trim, rot=(0.1, 0, 0))
    canopy_w = 15.0 if typ == "main" else entry_w + 1.0
    B("canopy", (0, fy - 1.6, 3.9), (canopy_w, 3.6, 0.3), waist, bevel=0.04)
    B("canopy_edge", (0, fy - 3.42, 3.84), (canopy_w + 0.15, 0.12, 0.24),
      frame)
    B("canopy_light", (0, fy - 2.9, 3.72), (entry_w * 0.8, 0.18, 0.06),
      glass_lit)
    for sgn in (-1, 1):
        CYL("canopy_rod", (sgn * (entry_w / 2 - 0.8), fy - 1.75, 4.62),
            0.035, 3.7, frame, vertices=6, rot=(-0.4, 0, 0))
        B("porch_pillar", (sgn * (entry_w / 2 - 0.3), fy - 0.3, 2.3),
          (0.55, 0.55, 4.6), trim, bevel=0.03)
        CYL("canopy_column", (sgn * (canopy_w / 2 - 0.7), fy - 3.0, 1.95),
            0.17, 3.9, frame, vertices=10)
        B("wall_lamp", (sgn * 3.1, fy - 0.22, 2.6), (0.22, 0.18, 0.42),
          glass_lit)
    B("sign_band", (0, fy - 0.28, 4.62), (entry_w, 0.3, 1.05), waist,
      bevel=0.03)
    for bz in (4.06, 5.18):
        B("sign_band_edge", (0, fy - 0.3, bz), (entry_w + 0.15, 0.34, 0.09),
          frame)
    if typ in ("main", "teaching", "training"):
        text3d(nm("entry_sign"), NAME, (0, fy - 0.52, 4.62), 0.95, white,
               extrude=0.04)
    else:  # 宿舍/食堂/艺体/党校招牌在立面顶部（见地标段），入口带加金线
        B("sign_band_line", (0, fy - 0.46, 4.62), (entry_w * 0.7, 0.05, 0.09),
          white)
    # 玻璃门：4 扇叠两侧中央留通道 + 深色门厅内衬（防看穿空壳）
    B("lobby_dark", (0, fy + 1.3, 1.5), (6.5, 1.6, 3.0), shadow)
    for dx in (-2.35, -1.85, 1.85, 2.35):
        B("glass_door", (dx, fy + 0.1, 1.55), (0.95, 0.12, 2.9), glass_lit)
        B("door_frame", (dx + (0.48 if dx < 0 else -0.48), fy - 0.02, 1.55),
          (0.08, 0.08, 2.9), frame)
    B("door_transom", (0, fy - 0.02, 3.02), (5.0, 0.1, 0.14), frame)
    # 侧门（食堂/艺体/党校）：玻璃门扇+台阶+雨棚收边灯带
    if typ in ("canteen", "hall"):
        for sgn in (-1, 1):
            ox = sgn * w * 0.32
            B("side_door", (ox, fy + 0.1, 1.5), (3.2, 0.14, 3.0), glass_lit)
            for mx in (-0.8, 0.0, 0.8):
                quad("side_door_mullion", (ox + mx, fy - 0.02, 1.5),
                     0.08, 3.0, frame, "S")
            B("side_step", (ox, fy - 2.0, 0.09), (4.4, 1.6, 0.18), trim)
            B("side_canopy", (ox, fy - 0.9, 3.25), (4.4, 2.0, 0.22), waist,
              bevel=0.03)
            B("side_canopy_edge", (ox, fy - 1.92, 3.2), (4.55, 0.1, 0.18),
              frame)
            B("side_canopy_light", (ox, fy - 1.6, 3.1), (3.6, 0.14, 0.05),
              glass_lit)
            B("side_lobby_dark", (ox, fy + 1.1, 1.5), (3.4, 1.4, 3.0), shadow)

    # ---- 屋顶 ----
    if typ in ("teaching", "training", "dorm"):
        # 深蓝四坡屋顶（自定义网格）+ 屋脊 + 封檐 + 檐沟 + 瓦楞 + 通风帽
        rh = 2.4
        ex, ey = w / 2 + 0.7, d / 2 + 0.7
        ridge = (w - d) / 2
        verts = [(-ex, -ey, ry), (ex, -ey, ry), (ex, ey, ry), (-ex, ey, ry),
                 (-ridge, 0, ry + rh), (ridge, 0, ry + rh)]
        faces = [(0, 1, 5, 4), (2, 3, 4, 5), (1, 2, 5), (3, 0, 4),
                 (3, 2, 1, 0)]
        mesh_obj("hip_roof", verts, faces, roof_m)
        B("ridge", (0, 0, ry + rh + 0.12), (w - d + 2.0, 1.1, 0.35),
          roof_m, bevel=0.04)
        B("fascia", (0, 0, ry - 0.12), (w + 1.5, d + 1.5, 0.5), roof_m)
        B("gutter", (0, 0, ry - 0.45), (w + 1.65, d + 1.65, 0.18), frame)
        slope_len = math.hypot(ey, rh)
        ang = math.atan2(rh, ey)
        nx = int(ridge * 2 / 2.4)
        for i in range(nx + 1):  # 南北坡瓦楞（超程序化版光坡面）
            rx = -ridge + i * 2.4
            if abs(rx) > ridge:
                continue
            for sgn in (-1, 1):
                B("roof_rib", (rx, sgn * ey / 2, ry + rh / 2 + 0.04),
                  (0.09, slope_len, 0.07), waist, rot=(-sgn * ang, 0, 0))
        for i in range(int(w / 14.0)):  # 通风帽（管+帽盖）
            vx = -w / 2 + 8.0 + i * 14.0
            CYL("vent", (vx, 0, ry + rh + 0.45), 0.35, 0.9, trim,
                vertices=10)
            cone(nm("vent_cap"), (vx, 0, ry + rh + 1.05), 0.55, 0.35, frame,
                 vertices=10)
    else:
        # 平顶：屋面+女儿墙+石材压顶+檐口收口带+屋顶设备+楼梯间小间
        B("roof_slab", (0, 0, ry + 0.05), (w, d, 0.3), flat_roof)
        for sgn in (-1, 1):
            B("parapet", (0, sgn * (d / 2 - 0.2), ry + 0.65), (w, 0.4, 1.0),
              wall)
            B("parapet", (sgn * (w / 2 - 0.2), 0, ry + 0.65), (0.4, d, 1.0),
              wall)
            B("parapet_cap", (0, sgn * (d / 2 - 0.2), ry + 1.22),
              (w + 0.55, 0.85, 0.16), trim)
            B("parapet_cap", (sgn * (w / 2 - 0.2), 0, ry + 1.22),
              (0.85, d + 0.55, 0.16), trim)
        B("cornice", (0, 0, ry - 0.32), (w + 0.24, d + 0.24, 0.24), trim)
        if typ == "hall":  # 双条采光天窗 + 分格 + 空调机组
            for cy in (-8.0, 8.0):
                B("skylight", (0, cy, ry + 0.8), (w * 0.6, 5.5, 1.0), glass_b)
                for sgn in (-1, 1):
                    B("skylight_roof", (0, cy + sgn * 1.35, ry + 1.42),
                      (w * 0.6 + 0.8, 3.4, 0.18), waist,
                      rot=(-sgn * 0.28, 0, 0))
                for i in range(9):
                    B("skylight_mullion", (-w * 0.3 + i * w * 0.6 / 8, cy,
                      ry + 1.34), (0.16, 5.6, 0.14), frame)
            for i in range(3):
                ux = -w * 0.32 + i * w * 0.32
                B("roof_ac", (ux, -17.0, ry + 0.95), (4.2, 2.6, 1.6), white)
                for fx in (-1.0, 1.0):
                    CYL("roof_ac_fan", (ux + fx, -17.0, ry + 1.85), 0.65,
                        0.25, frame, vertices=12)
        elif typ == "canteen":  # 排烟风机 + 管廊 + 小采光带
            for i in range(4):
                ux = -w * 0.32 + i * w * 0.21
                CYL("exhaust", (ux, 5.0, ry + 0.85), 0.8, 1.1, trim,
                    vertices=12)
                CYL("exhaust_cap", (ux, 5.0, ry + 1.5), 0.95, 0.22, waist,
                    vertices=12)
            B("exhaust_duct", (0, 9.5, ry + 0.75), (w * 0.72, 1.4, 1.1), trim)
            B("skylight", (0, -6.0, ry + 0.55), (w * 0.5, 4.0, 0.7), glass_b)
            for i in range(7):
                B("skylight_mullion", (-w * 0.25 + i * w * 0.5 / 6, -6.0,
                  ry + 0.95), (0.14, 4.1, 0.12), frame)
        else:  # 主楼光伏阵列 + 空调机组
            for row_y in (-d * 0.21, d * 0.21):
                for i in range(int(w / 7.0)):
                    px = -w / 2 + 5.0 + i * 7.0
                    B("pv_frame", (px, row_y, ry + 0.48), (5.75, 3.55, 0.06),
                      frame, rot=(0.24, 0, 0))
                    B("pv_panel", (px, row_y, ry + 0.56), (5.6, 3.4, 0.12),
                      roof_m, rot=(0.24, 0, 0))
                    for lx in (-2.4, 2.4):
                        B("pv_leg", (px + lx, row_y - 1.2, ry + 0.28),
                          (0.12, 0.12, 0.55), frame)
                        B("pv_leg", (px + lx, row_y + 1.2, ry + 0.14),
                          (0.12, 0.12, 0.28), frame)
            for i in range(2):
                ux = w * 0.18 + i * w * 0.2
                B("roof_ac", (ux, d * 0.32, ry + 0.95), (4.2, 2.6, 1.6), white)
                CYL("roof_ac_fan", (ux, d * 0.32, ry + 1.85), 0.8, 0.25,
                    frame, vertices=12)
        # 楼梯间屋面小间 + 压顶 + 门 + 小窗 + 通气管
        hx = -w * 0.32
        B("stair_hut", (hx, 0, ry + 1.3), (7, 6, 2.6), wall, bevel=0.04)
        B("stair_hut_cap", (hx, 0, ry + 2.75), (7.6, 6.6, 0.3), trim)
        B("stair_hut_door", (hx + 1.5, -3.05, ry + 1.15), (1.1, 0.12, 2.3),
          frame)
        quad("stair_hut_win", (hx - 1.5, -3.06, ry + 1.7), 1.4, 1.0,
             glass_b, "S")
        CYL("hut_vent", (hx + 2.2, 1.8, ry + 3.3), 0.14, 0.9, frame,
            vertices=8)

    # ---- 地标字（landmarks.gd 对应细节，立体字 text3d）----
    if typ == "main":
        # 入口玻璃幕墙（南立面中央 17m 宽约 3 层高，门洞留空）
        cy_c, ch = 0.35 + (11.2 - 0.35) / 2, 11.2 - 0.35
        for sgn in (-1, 1):
            quad("curtain", (sgn * 5.5, fy - 0.12, cy_c), 6.0, ch, glass_a,
                 "S")
            B("curtain_edge", (sgn * 8.6, fy - 0.17, cy_c), (0.35, 0.3, ch),
              frame)
            B("curtain_base", (sgn * 5.6, fy - 0.2, 0.55), (6.2, 0.2, 0.4),
              trim)
        quad("curtain_top", (0, fy - 0.12, (3.9 + 11.2) / 2), 5.0, 7.3,
             glass_b, "S")
        for mx in (-8.6, -6.45, -4.3, -2.15, 0.0, 2.15, 4.3, 6.45, 8.6):
            if abs(mx) < 2.6:  # 门洞内竖梃只做上段
                B("curtain_mullion", (mx, fy - 0.2, (3.9 + 11.2) / 2),
                  (0.16, 0.12, 7.3), frame)
            else:
                B("curtain_mullion", (mx, fy - 0.2, cy_c), (0.16, 0.12, ch),
                  frame)
        for tz in (3.9, 7.8, 11.2):
            B("curtain_transom", (0, fy - 0.2, tz), (17.4, 0.14, 0.2), frame)
        for tz in (1.95, 5.85, 9.5):
            B("curtain_transom2", (0, fy - 0.2, tz), (17.4, 0.1, 0.09), frame)
        # 楼顶红字 + 校徽圆牌 + 支架（字朝南）
        sign_y, sign_z = -(d / 2 - 2.5), ry + 2.65
        for i in range(7):
            px = -15.0 + i * 5.0
            B("sign_post", (px, sign_y + 0.6, ry + 1.85), (0.18, 0.18, 3.7),
              frame)
            B("sign_brace", (px, sign_y + 1.6, ry + 1.5), (0.12, 0.12, 3.4),
              frame, rot=(0.62, 0, 0))
        for bz in (ry + 1.35, ry + 3.55):
            B("sign_beam", (0, sign_y + 0.6, bz), (31.0, 0.18, 0.18), frame)
        text3d(nm("roof_sign_l"), "自立自强", (-7.6, sign_y, sign_z), 2.2,
               red, extrude=0.12)
        text3d(nm("roof_sign_r"), "拼搏奉献", (7.6, sign_y, sign_z), 2.2,
               red, extrude=0.12)
        CYL("badge_gold", (0, sign_y + 0.15, sign_z), 2.2, 0.35, gold,
            vertices=24, rot=(math.radians(90), 0, 0))
        CYL("badge_face", (0, sign_y + 0.1, sign_z), 1.9, 0.4, white,
            vertices=24, rot=(math.radians(90), 0, 0))
        for sgn in (-1, 1):  # 校徽叶形
            B("badge_leaf", (sgn * 0.75, sign_y - 0.18, sign_z + 0.55),
              (0.55, 0.14, 1.9), green, rot=(0, sgn * 0.55, 0))
            B("badge_leaf2", (sgn * 0.95, sign_y - 0.18, sign_z - 0.35),
              (0.45, 0.14, 1.5), green, rot=(0, sgn * 0.95, 0))
        B("badge_stem", (0, sign_y - 0.18, sign_z - 0.7), (0.32, 0.14, 1.7),
          green)
        CYL("badge_dot", (0, sign_y - 0.18, sign_z + 1.05), 0.42, 0.16, red,
            vertices=16, rot=(math.radians(90), 0, 0))
    elif typ in ("teaching", "training"):
        num = NAME[-1]
        east = typ == "teaching"
        gx = (w / 2 + 0.3) if east else -(w / 2 + 0.3)
        face = "E" if east else "W"
        # 山墙编号圆牌 + 竖字（教学东山墙朝东 / 实训西山墙朝西）
        CYL("num_badge", (gx, 6.0, 15.6), 0.95, 0.22, gold, vertices=20,
            rot=(0, math.radians(90), 0))
        text3d(nm("num_text"), num,
               (gx + (0.18 if east else -0.18), 6.0, 15.6), 1.25, red,
               rot=(math.radians(90), 0,
                    math.radians(90 if east else -90)), extrude=0.04)
        text3d(nm("gable_sign"), "教\n学\n楼" if east else "实\n训\n楼",
               (gx, 6.0, 10.6), 1.7, gold,
               rot=(math.radians(90), 0,
                    math.radians(90 if east else -90)),
               extrude=0.06, line_spacing=1.05)
        if east:  # 红色专业展板（金边+标题+白字行）
            B("board", (w / 2 + 0.18, -5.5, 8.2), (0.28, 4.6, 7.5), red,
              bevel=0.03)
            for bz in (8.2 - 3.85, 8.2 + 3.85):
                B("board_edge", (w / 2 + 0.2, -5.5, bz), (0.32, 4.85, 0.28),
                  gold)
            text3d(nm("board_title"), "专业设置", (w / 2 + 0.42, -5.5, 10.9),
                   0.8, white, rot=(math.radians(90), 0, math.radians(90)),
                   extrude=0.03)
            for i in range(5):
                quad("board_line", (w / 2 + 0.36, -5.5, 9.7 - i * 0.88),
                     3.6, 0.17, white, "E")
        # 南立面红色竖幅（落在窗间壁柱位，不挡窗）
        banner_x = 25.33 if east else -21.6
        B("banner", (banner_x, fy - 0.42, 11.0), (1.7, 0.22, 10.0), red,
          bevel=0.03)
        for bz in (6.1, 15.9):
            B("banner_edge", (banner_x, fy - 0.44, bz), (1.85, 0.26, 0.14),
              gold)
        text3d(nm("banner_text"),
               "技\n能\n成\n才" if east else "实\n训\n育\n人",
               (banner_x, fy - 0.6, 11.0), 1.5, white, extrude=0.04,
               line_spacing=1.05)
    elif typ in ("dorm", "canteen", "hall"):
        # 南立面顶部蓝底白字招牌（立体字）
        board_h = 1.9 if typ == "hall" else 1.7
        sign_z = ry - 1.25
        B("top_sign", (0, fy - 0.3, sign_z), (13.0, 0.3, board_h), waist,
          bevel=0.03)
        for bz in (sign_z - board_h / 2 - 0.04, sign_z + board_h / 2 + 0.04):
            B("top_sign_edge", (0, fy - 0.32, bz), (13.15, 0.34, 0.09), frame)
        text3d(nm("top_sign_text"), NAME, (0, fy - 0.55, sign_z),
               1.45 if typ == "hall" else 1.3, white, extrude=0.05)

    preview_env(w, d, ry)
    cam_dist = max(w, d) * 1.12
    finish(cam_loc=(w * 0.72, -cam_dist, ry * 0.72 + 6),
           look_at=(0, 0, ry * 0.42),
           max_tris=40000 if typ == "main" else 26000, lens=36)

if SLUG == "stand":
    build_stand()
else:
    build_building()

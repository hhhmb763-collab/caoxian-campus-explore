# 校门 B1 精细版：按现有程序化版真实坐标（landmarks.gd _gate）重做，
# 细节必须超过程序化版才替换（2026-12-23 用户硬标准）。
# 局部坐标：原点=校门开口中心围墙线 Godot(-50,162)，x 东 / y 北 / z 上。
#   塔楼 Godot(-30,156) -> (20,6)；石碑 (-72,128) -> (-22,34)；
#   门卫室 (-69,154) -> (-19,8)；伸缩门 z=162 -> y=0。
# 超过程序化版的细节：立体金字（竖排+石碑+门卫室）、边缘倒角、塔楼
# 角柱/分格缝/多层檐口/塔顶四角攒尖+金球、窗带横档加密、门洞雨棚台阶、
# 石碑金边框+侧柱帽+碑后灌木、伸缩门剪叉/行走轮/警示条、门卫室窗框
# 竖梃窗台/空调格栅/排水管/屋顶女儿墙、材质噪点凹凸质感。
import os, sys, math
sys.path.insert(0, os.path.dirname(__file__))
from common import *

data = campus()
W = data["gate"]["width"]  # 26m 开口
reset_scene()

wall = material("wall_grey", "#9aa0a3", noise=6.0)
wall_light = material("wall_light", "#e3ded0", noise=6.0)
stone = material("stone", "#b5b2a8", noise=9.0)
stone_light = material("stone_light", "#cfccc0", noise=9.0)
trim = material("trim_blue", "#2c4a7c", roughness=0.6)
frame = material("frame", "#2e3338", roughness=0.55, metallic=0.3)
glass = material("glass", "#5f7f96", roughness=0.18, metallic=0.15)
gold = material("gold", "#e8c15a", roughness=0.35, metallic=0.65)
red = material("red_stone", "#8e1f1f", roughness=0.45, noise=7.0)
red_dark = material("red_dark", "#6e1717", roughness=0.5)
silver = material("silver", "#c9ced4", roughness=0.35, metallic=0.75)
dark = material("dark", "#3a3f45", roughness=0.6)
yellow = material("yellow", "#f2c230", roughness=0.6)
green = material("shrub", "#3d6b35", roughness=0.95, noise=14.0)
soil = material("soil", "#5a4632", roughness=1.0)

# ================= 塔楼（东侧，18m+） =================
TX, TY = 20.0, 6.0
box("tower_step", (TX, TY, 0.15), (9.4, 9.4, 0.3), stone_light, bevel=0.04)
box("tower_base", (TX, TY, 0.55), (8.4, 8.4, 0.8), stone, bevel=0.05)
box("tower_body", (TX, TY, 9.4), (6.6, 6.6, 17.2), wall, bevel=0.06)
for sx in (-1, 1):  # 四角角柱（立面层次）
    for sy in (-1, 1):
        box(f"tower_pilaster_{sx}_{sy}", (TX + sx * 3.28, TY + sy * 3.28, 9.4),
            (0.55, 0.55, 17.2), stone_light, bevel=0.03)
for i, by in enumerate([5.0, 9.5, 14.0]):  # 横向分格带 + 上下细线脚
    box(f"tower_band_{i}", (TX, TY, by), (6.95, 6.95, 0.38), stone, bevel=0.03)
    box(f"tower_bandline_{i}", (TX, TY, by + 0.32), (6.8, 6.8, 0.1), frame)
for i in range(5):  # 南面竖向分格缝
    box(f"tower_groove_{i}", (TX - 2.4 + i * 1.2, TY - 3.32, 9.4),
        (0.04, 0.03, 16.4), stone)
# 多层檐口 + 攒尖塔顶 + 金球
box("tower_cornice1", (TX, TY, 18.2), (7.8, 7.8, 0.55), stone, bevel=0.04)
box("tower_cornice2", (TX, TY, 18.65), (7.0, 7.0, 0.4), stone_light, bevel=0.03)
box("tower_roofbase", (TX, TY, 19.05), (5.6, 5.6, 0.5), trim, bevel=0.03)
cone("tower_spire", (TX, TY, 20.15), 3.6, 1.8, trim, vertices=4,
     rot=(0, 0, math.radians(45)))
cylinder("tower_finial_rod", (TX, TY, 21.35), 0.05, 0.7, gold, vertices=8)
sphere("tower_finial", (TX, TY, 21.85), (0.34, 0.34, 0.34), gold)
# 东西侧竖向窗带 + 加密横档
for s in (-1, 1):
    box(f"tower_winband_{s}", (TX + s * 3.34, TY, 9.5), (0.14, 1.15, 12.2),
        glass, bevel=0.02)
    box(f"tower_winframe_{s}", (TX + s * 3.30, TY, 9.5), (0.1, 1.35, 12.5),
        frame)
    for i in range(8):
        box(f"tower_mullion_{s}_{i}", (TX + s * 3.43, TY, 4.2 + i * 1.55),
            (0.06, 1.2, 0.09), frame)
# 南门：门框/门扇分格/雨棚/台阶/壁灯
box("tower_door_frame", (TX, TY - 3.34, 1.6), (2.0, 0.16, 3.0), frame, bevel=0.02)
box("tower_door", (TX, TY - 3.40, 1.55), (1.7, 0.1, 2.7), trim)
box("tower_door_split", (TX, TY - 3.47, 1.55), (0.06, 0.05, 2.7), frame)
for s in (-1, 1):
    cylinder(f"tower_handle_{s}", (TX + s * 0.18, TY - 3.52, 1.5), 0.035, 0.5,
             silver, vertices=8)
    sphere(f"tower_lamp_{s}", (TX + s * 1.7, TY - 3.5, 3.1),
           (0.14, 0.14, 0.14), gold)
box("tower_canopy", (TX, TY - 3.95, 3.35), (3.2, 1.3, 0.14), trim, bevel=0.03)
for i in range(3):
    box(f"tower_step_{i}", (TX, TY - 3.8 - i * 0.42, 0.42 - i * 0.14),
        (3.0 - i * 0.0, 0.45, 0.16), stone_light)
# 竖排金字（南/北双面，真实立体字）
text3d("tower_sign_s", "曹\n县\n技\n工\n学\n校", (TX, TY - 3.48, 10.6), 4.6, gold, line_spacing=0.45)
text3d("tower_sign_n", "曹\n县\n技\n工\n学\n校", (TX, TY + 3.48, 10.6), 4.6, gold, line_spacing=0.45,
       rot=(math.radians(90), 0, math.radians(180)))

# ================= 红色石碑（入口内西侧，长12m） =================
SX, SY = -22.0, 34.0
box("stele_step", (SX, SY, 0.12), (13.8, 2.4, 0.24), stone_light, bevel=0.03)
box("stele_base", (SX, SY, 0.38), (13.0, 1.7, 0.5), stone, bevel=0.04)
box("stele_body", (SX, SY, 1.5), (12.0, 0.9, 2.2), red, bevel=0.06)
box("stele_cap", (SX, SY, 2.78), (12.6, 1.35, 0.36), red_dark, bevel=0.04)
box("stele_cap2", (SX, SY, 3.02), (11.8, 1.1, 0.16), stone, bevel=0.02)
for s in (-1, 1):  # 侧柱 + 柱帽 + 金边框
    box(f"stele_pillar_{s}", (SX + s * 6.25, SY, 1.6), (0.8, 1.3, 3.2),
        stone, bevel=0.04)
    box(f"stele_pillarcap_{s}", (SX + s * 6.25, SY, 3.32), (1.05, 1.55, 0.26),
        stone_light, bevel=0.03)
for fy in (-0.48, 0.48):  # 金字边框（上下金线）
    box(f"stele_goldline_t{fy}", (SX, SY + fy, 2.42), (11.2, 0.05, 0.07), gold)
    box(f"stele_goldline_b{fy}", (SX, SY + fy, 0.72), (11.2, 0.05, 0.07), gold)
text3d("stele_sign_s", "山东省曹县职业教育中等专业学校", (SX, SY - 0.52, 1.58),
       1.9, gold, extrude=0.04)
text3d("stele_sign_n", "山东省曹县职业教育中等专业学校", (SX, SY + 0.52, 1.58),
       1.9, gold, extrude=0.04, rot=(math.radians(90), 0, math.radians(180)))
box("stele_soil", (SX, SY + 1.9, 0.09), (12.6, 1.7, 0.18), soil)
for i in range(5):  # 碑后灌木（不规则球冠）
    sphere(f"stele_shrub_{i}", (SX - 5 + i * 2.5, SY + 1.9, 0.75),
           (1.05, 0.85, 0.7), green)

# ================= 伸缩门（半收，西段展开东侧通行） =================
box("gate_track", (0, 0, 0.05), (26.0, 0.4, 0.08), frame)
for i, ry in enumerate([0.3, 0.8, 1.32]):
    box(f"gate_rail_{i}", (-3.5, ry * 0 + 0, ry), (17.0, 0.11, 0.11), silver)
for i in range(11):
    vx = -11.8 + i * 1.66
    box(f"gate_bar_{i}", (vx, 0, 0.8), (0.1, 0.1, 1.38), silver)
    box(f"gate_barcap_{i}", (vx, 0, 1.53), (0.16, 0.16, 0.09), frame)
    if i % 2 == 0:  # 行走轮 + 轮架
        cylinder(f"gate_wheel_{i}", (vx, 0, 0.16), 0.15, 0.09, dark,
                 vertices=14, rot=(math.radians(90), 0, 0))
        box(f"gate_wheelfork_{i}", (vx, 0, 0.34), (0.07, 0.2, 0.22), frame)
for i in range(5):  # 剪叉斜撑
    bx = -10.1 + i * 3.32
    box(f"gate_scissor_a{i}", (bx, 0.02, 0.8), (2.15, 0.06, 0.06), silver,
        rot=(0, math.radians(31), 0))
    box(f"gate_scissor_b{i}", (bx, -0.02, 0.8), (2.15, 0.06, 0.06), silver,
        rot=(0, math.radians(-31), 0))
# 门头机箱（红）+ 警示灯 + 黄黑警示条
box("gate_motor", (5.3, 0, 0.88), (0.6, 0.7, 1.76), red, bevel=0.05)
box("gate_motor_panel", (5.3, -0.37, 1.15), (0.42, 0.04, 0.6), frame)
sphere("gate_motor_light", (5.3, 0, 1.92), (0.11, 0.11, 0.11), yellow)
for i in range(4):
    box(f"gate_warn_{i}", (5.12 + (i % 2) * 0.36, -0.37, 0.28 + (i // 2) * 0.24),
        (0.3, 0.03, 0.18), yellow if i % 2 == 0 else dark,
        rot=(0, 0, math.radians(35)))
box("gate_drive", (-12.6, 0, 0.62), (1.35, 1.0, 1.24), wall, bevel=0.04)
for i in range(4):  # 驱动箱散热格栅
    box(f"gate_vent_{i}", (-12.6, -0.52, 0.35 + i * 0.2), (0.95, 0.03, 0.09),
        frame)

# ================= 门卫室（开口西侧） =================
GX, GY = -19.0, 8.0
box("guard_skirt", (GX, GY, 0.18), (7.25, 5.25, 0.36), stone, bevel=0.03)
box("guard_body", (GX, GY, 1.72), (7.0, 5.0, 3.1), wall_light, bevel=0.05)
box("guard_roof", (GX, GY, 3.42), (7.95, 5.95, 0.3), trim, bevel=0.04)
box("guard_parapet_f", (GX, GY - 2.82, 3.72), (7.95, 0.18, 0.34), wall_light)
box("guard_parapet_b", (GX, GY + 2.82, 3.72), (7.95, 0.18, 0.34), wall_light)
box("guard_parapet_l", (GX - 3.88, GY, 3.72), (0.18, 5.95, 0.34), wall_light)
box("guard_parapet_r", (GX + 3.88, GY, 3.72), (0.18, 5.95, 0.34), wall_light)
# 南窗三扇：窗框/玻璃/竖梃/窗台
box("guard_win_frame", (GX + 0.9, GY - 2.52, 1.98), (4.65, 0.14, 1.55), frame,
    bevel=0.02)
box("guard_win_glass", (GX + 0.9, GY - 2.56, 1.98), (4.4, 0.08, 1.35), glass)
for i, mx in enumerate([-0.55, 0.9, 2.35]):
    box(f"guard_mullion_{i}", (GX + mx, GY - 2.62, 1.98), (0.09, 0.06, 1.4),
        frame)
box("guard_win_sill", (GX + 0.9, GY - 2.62, 1.16), (4.8, 0.3, 0.12),
    stone_light, bevel=0.02)
# 东窗（朝入口）
box("guard_ewin_frame", (GX + 3.52, GY, 1.98), (0.14, 3.45, 1.55), frame,
    bevel=0.02)
box("guard_ewin_glass", (GX + 3.56, GY, 1.98), (0.08, 3.2, 1.35), glass)
for i, my in enumerate([-1.05, 0.0, 1.05]):
    box(f"guard_emullion_{i}", (GX + 3.62, GY + my, 1.98), (0.06, 0.09, 1.4),
        frame)
# 门 + 雨棚 + 台阶 + 招牌字
box("guard_door_frame", (GX - 2.4, GY - 2.52, 1.32), (1.25, 0.14, 2.5), frame,
    bevel=0.02)
box("guard_door", (GX - 2.4, GY - 2.57, 1.3), (1.05, 0.08, 2.32), trim)
box("guard_door_glass", (GX - 2.4, GY - 2.62, 1.85), (0.7, 0.04, 0.8), glass)
sphere("guard_knob", (GX - 2.02, GY - 2.66, 1.25), (0.05, 0.05, 0.05), silver)
box("guard_canopy", (GX - 2.4, GY - 3.05, 2.72), (1.9, 1.05, 0.12), trim,
    bevel=0.03)
box("guard_step", (GX - 2.4, GY - 2.95, 0.1), (1.7, 0.8, 0.2), stone_light)
text3d("guard_sign", "门卫室", (GX + 0.9, GY - 2.62, 3.02), 1.5, trim,
       extrude=0.04)
# 空调外机（格栅+风扇圈）+ 排水管
box("guard_ac", (GX - 3.78, GY - 1.2, 2.3), (0.52, 1.1, 0.82), silver, bevel=0.03)
cylinder("guard_ac_fan", (GX - 4.06, GY - 1.2, 2.3), 0.3, 0.05, frame,
         vertices=20, rot=(0, math.radians(90), 0))
for i in range(3):
    box(f"guard_ac_grille_{i}", (GX - 4.07, GY - 1.2, 2.08 + i * 0.22),
        (0.03, 0.85, 0.05), frame)
cylinder("guard_drain", (GX + 3.62, GY + 2.35, 1.7), 0.06, 3.4, silver,
         vertices=10)

# ================= 门楣（campus.gd _gate_base，Godot z=136 -> y=26） =================
white_text = material("white_text", "#f5f5f2", roughness=0.5)
for s in (-1, 1):
    box(f"lintel_pillar_base_{s}", (s * 15, 26, 0.25), (3.1, 3.1, 0.5), stone,
        bevel=0.04)
    box(f"lintel_pillar_{s}", (s * 15, 26, 3.2), (2.2, 2.2, 6.0), wall,
        bevel=0.05)
    box(f"lintel_pillar_band_{s}", (s * 15, 26, 5.2), (2.45, 2.45, 0.28),
        stone_light, bevel=0.02)
    box(f"lintel_pillar_cap_{s}", (s * 15, 26, 6.45), (3.0, 3.0, 0.55), trim,
        bevel=0.04)
box("lintel_beam", (0, 26, 7.35), (34, 1.25, 1.6), trim, bevel=0.05)
box("lintel_beam_top", (0, 26, 8.28), (34.6, 1.55, 0.28), stone_light, bevel=0.03)
box("lintel_beam_line", (0, 25.34, 6.68), (33.6, 0.06, 0.12), gold)
text3d("lintel_sign_s", "曹县高级技工学校", (0, 25.3, 7.35), 3.4, white_text,
       extrude=0.05)
text3d("lintel_sign_n", "曹县高级技工学校", (0, 26.7, 7.35), 3.4, white_text,
       extrude=0.05, rot=(math.radians(90), 0, math.radians(180)))

# ================= 预览环境（不导出） =================
asphalt = material("preview_asphalt", "#4a4d52", noise=18.0)
paving = material("preview_paving", "#b9b6ab", noise=12.0)
grass = material("preview_grass", "#6f9a58", noise=20.0)
white = material("preview_white", "#f2f2ee")
box("preview_ground", (0, 14, -0.06), (95, 85, 0.1), grass)
box("preview_road", (0, -11, 0.0), (95, 13, 0.06), asphalt)  # 校门外公路
box("preview_apron", (0, -2.2, 0.01), (40, 4.6, 0.06), paving)  # 门前铺装
box("preview_plaza", (-4, 22, 0.0), (55, 42, 0.05), paving)
for i in range(7):  # 黄色网格禁停线（门前）
    box(f"preview_grid_x{i}", (-12 + i * 4, -6.5, 0.05), (0.18, 5.5, 0.02),
        yellow)
for i in range(3):
    box(f"preview_grid_y{i}", (0, -8.6 + i * 2.1, 0.05), (25, 0.18, 0.02),
        yellow)
for i in range(8):  # 公路车道线
    box(f"preview_lane_{i}", (-42 + i * 12, -11, 0.05), (4.5, 0.22, 0.02), white)
for side in (-1, 1):  # 两侧围墙栅栏（预览上下文，游戏内已有围墙）
    cx = side * 21.5
    box(f"preview_fence_wall_{side}", (cx, 0, 0.35), (17, 0.35, 0.7), stone)
    for i in range(18):
        box(f"preview_fence_bar_{side}_{i}",
            (cx - 8 + i * 0.95, 0, 1.25), (0.07, 0.07, 1.15), frame)
    box(f"preview_fence_rail_{side}", (cx, 0, 1.8), (17, 0.09, 0.09), frame)
    box(f"preview_fence_rail2_{side}", (cx, 0, 0.85), (17, 0.09, 0.09), frame)

trunk = material("preview_trunk", "#6b4f35")
for i, (tx2, ty2) in enumerate([(-30, 18), (-30, 30), (14, 26), (26, 18),
                                (-8, 40), (8, 42)]):  # 预览行道树
    cylinder(f"preview_tree_trunk_{i}", (tx2, ty2, 1.6), 0.18, 3.2, trunk,
             vertices=8)
    sphere(f"preview_tree_canopy_{i}", (tx2, ty2, 4.6), (1.9, 1.9, 1.6), green)
    sphere(f"preview_tree_canopy2_{i}", (tx2 + 1.0, ty2 + 0.5, 3.9),
           (1.3, 1.3, 1.1), green)

render_preview("docs/blender_preview_gate.png",
               cam_loc=(41, -53, 19), look_at=(-6, 10, 6), lens=38)
import bpy
for obj in list(bpy.data.objects):
    if obj.type in ("CAMERA", "LIGHT") or obj.name.startswith("preview_"):
        bpy.data.objects.remove(obj, do_unlink=True)
export_glb("assets/models/blender/gate.glb", max_tris=30000)
print("[blender] gate detailed done")

# 校门样板（B1）：塔楼约18m + 竖字牌位 + 红色石碑 + 伸缩门 + 门卫室
# 参数读 data/campus.json gate（x=-50,z=136,width=26），原点=校门中心地面。
# 竖排「曹县技工学校」文字由 Godot 端 Label3D 叠加（系统字体），模型只留牌面。
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
from common import *

data = campus()
gate = data["gate"]
W = gate["width"]  # 26m 门宽
reset_scene()

wall = material("wall", "#e8e4da")
trim = material("trim", "#334e73", roughness=0.6)
glass = material("glass", "#46586a", roughness=0.25, metallic=0.1)
red = material("red_stone", "#a52a2a", roughness=0.5)
metal = material("metal", "#8a9199", roughness=0.4, metallic=0.7)
dark = material("dark", "#3a3f45")

# 主塔楼（西侧，18m）：塔身 + 檐口 + 塔顶
box("tower", (-W/2 - 2.5, 0, 9), (5, 5, 18), wall)
box("tower_cornice", (-W/2 - 2.5, 0, 16.2), (5.8, 5.8, 0.6), trim)
box("tower_top", (-W/2 - 2.5, 0, 18.4), (4.2, 4.2, 1.4), trim)
box("tower_sign", (-W/2 - 2.5, -2.56, 10), (1.6, 0.12, 11), dark)  # 竖字牌面朝南
for i in range(4):  # 塔楼南面窗
    box(f"tower_win_{i}", (-W/2 - 4.2, -2.53, 3 + i * 3.6), (1.1, 0.1, 1.8), glass)

# 东侧门柱 + 横梁（门楣）
box("pillar_e", (W/2 + 1.5, 0, 4), (3, 3, 8), wall)
box("pillar_e_cap", (W/2 + 1.5, 0, 8.3), (3.6, 3.6, 0.6), trim)
box("beam", (0, 0, 7.2), (W + 4, 0.8, 1.2), trim)

# 伸缩门（半开状态示意：栅栏段）
for i in range(14):
    x = -W/2 + 1 + i * 0.85
    box(f"gate_bar_{i}", (x, 0, 0.85), (0.08, 0.08, 1.7), metal)
box("gate_rail_top", (-W/2 + 6.5, 0, 1.65), (12, 0.1, 0.12), metal)
box("gate_rail_bot", (-W/2 + 6.5, 0, 0.25), (12, 0.1, 0.12), metal)
box("gate_motor", (-W/2 + 0.6, 0, 0.6), (0.9, 0.7, 1.2), dark)

# 红色石碑（校门外东南，斜置）
box("stele", (W/2 + 6, -4, 1.1), (4.6, 0.7, 2.2), red, rot_z=-0.35)
box("stele_base", (W/2 + 6, -4, 0.2), (5.2, 1.2, 0.4), dark, rot_z=-0.35)

# 门卫室（塔楼内侧）
box("guard_room", (-W/2 - 8, 3, 1.6), (4.5, 3.5, 3.2), wall)
box("guard_roof", (-W/2 - 8, 3, 3.45), (5.1, 4.1, 0.5), trim)
box("guard_win", (-W/2 - 8, 1.2, 1.8), (3.4, 0.1, 1.4), glass)
box("guard_door", (-W/2 - 5.7, 3, 1.1), (0.1, 1.0, 2.2), dark)

# 地面参考（仅预览渲染，导出前删除）
ground = box("preview_ground", (0, 0, -0.05), (70, 40, 0.1),
             material("ground", "#9aa08f"))

render_preview("docs/blender_preview_gate.png",
               cam_loc=(34, -52, 15), look_at=(-3, 0, 6))
# 导出前删预览地面/相机/太阳，只留模型本体
import bpy
for obj in list(bpy.data.objects):
    if obj.type in ("CAMERA", "LIGHT") or obj.name == "preview_ground":
        bpy.data.objects.remove(obj, do_unlink=True)
export_glb("assets/models/blender/gate.glb", max_tris=30000)
print("[blender] gate done")

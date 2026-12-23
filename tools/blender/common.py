# Blender 建模公共库（云端 GitHub Actions 无界面运行，本地只写脚本）
# 约定：场景单位=米，原点=建筑中心地面，x 东 / y 北(Blender) 对应
# Godot x 东 / z 南，导出 GLB 时 glTF 标准自动转换 Y-up。
import bpy, json, os, math

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))

def campus():
    with open(os.path.join(ROOT, "data", "campus.json"), encoding="utf-8") as f:
        return json.load(f)

def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0
    return scene

def material(name, hex_color, roughness=0.85, metallic=0.0, noise=0.0):
    mat = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes["Principled BSDF"]
    h = hex_color.lstrip("#")
    rgb = [int(h[i:i+2], 16) / 255.0 for i in (0, 2, 4)]
    # sRGB -> linear 近似
    lin = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in rgb]
    bsdf.inputs["Base Color"].default_value = (*lin, 1.0)
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    if noise > 0:
        # 程序化噪点凹凸（预览质感；glTF 不导出节点，游戏内靠几何+粗糙度）
        nodes, links = mat.node_tree.nodes, mat.node_tree.links
        tex = nodes.new("ShaderNodeTexNoise")
        tex.inputs["Scale"].default_value = noise
        tex.inputs["Detail"].default_value = 4.0
        bump = nodes.new("ShaderNodeBump")
        bump.inputs["Strength"].default_value = 0.25
        bump.inputs["Distance"].default_value = 0.05
        links.new(tex.outputs["Fac"], bump.inputs["Height"])
        links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
    return mat

def box(name, loc, dims, mat, rot_z=0.0, bevel=0.0, rot=None):
    bpy.ops.mesh.primitive_cube_add(location=loc)
    obj = bpy.context.active_object
    obj.name = name
    obj.dimensions = dims
    obj.rotation_euler = rot if rot else (0, 0, rot_z)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    if bevel > 0:
        # 边缘倒角：去积木塑料感的关键（导出 apply 时烘焙进网格）
        mod = obj.modifiers.new("bevel", "BEVEL")
        mod.width = min(bevel, min(dims) * 0.45)
        mod.segments = 2
    if mat:
        obj.data.materials.append(mat)
    return obj

def cylinder(name, loc, radius, depth, mat, vertices=16, rot=(0, 0, 0)):
    bpy.ops.mesh.primitive_cylinder_add(location=loc, radius=radius,
                                        depth=depth, vertices=vertices)
    obj = bpy.context.active_object
    obj.name = name
    obj.rotation_euler = rot
    if mat:
        obj.data.materials.append(mat)
    return obj

def cone(name, loc, radius, depth, mat, vertices=4, rot=(0, 0, 0)):
    bpy.ops.mesh.primitive_cone_add(location=loc, radius1=radius, radius2=0.0,
                                    depth=depth, vertices=vertices)
    obj = bpy.context.active_object
    obj.name = name
    obj.rotation_euler = rot
    if mat:
        obj.data.materials.append(mat)
    return obj

def sphere(name, loc, scale, mat):
    bpy.ops.mesh.primitive_ico_sphere_add(location=loc, radius=1.0,
                                          subdivisions=2)
    obj = bpy.context.active_object
    obj.name = name
    obj.scale = scale
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    for poly in obj.data.polygons:
        poly.use_smooth = True
    if mat:
        obj.data.materials.append(mat)
    return obj

_FONT = None
def text3d(name, body, loc, size, mat, rot=(math.radians(90), 0, 0),
           extrude=0.06, line_spacing=1.15):
    """真实立体字（金字招牌）。云端 runner 装 fonts-noto-cjk 后加载；
    无字体时回退默认字体（中文会缺字，CI 已装字体保证可用）。"""
    global _FONT
    if _FONT is None:
        for path in ("/usr/share/fonts/opentype/noto/NotoSerifCJK-Bold.ttc",
                     "/usr/share/fonts/truetype/noto/NotoSerifCJK-Bold.ttc"):
            if os.path.exists(path):
                _FONT = bpy.data.fonts.load(path)
                break
        else:
            _FONT = False
    bpy.ops.object.text_add(location=loc)
    obj = bpy.context.active_object
    obj.name = name
    curve = obj.data
    curve.body = body
    curve.size = size
    curve.extrude = extrude
    curve.bevel_depth = 0.0
    curve.resolution_u = 2  # 降立体字面数（默认12会爆预算）
    curve.align_x = "CENTER"
    curve.align_y = "CENTER"
    if hasattr(curve, "space_line"):
        curve.space_line = line_spacing
    if _FONT:
        curve.font = _FONT
    obj.rotation_euler = rot
    if mat:
        curve.materials.append(mat)
    # 转网格进 GLB（文字对象 glTF 不导出）
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    bpy.ops.object.convert(target="MESH")
    return bpy.context.active_object

def tri_count():
    total = 0
    for obj in bpy.data.objects:
        if obj.type == "MESH":
            obj.data.calc_loop_triangles()
            total += len(obj.data.loop_triangles)
    return total

def export_glb(rel_path, max_tris=30000):
    tris = tri_count()
    print(f"[blender] triangles={tris} budget={max_tris}")
    if tris > max_tris:
        raise SystemExit(f"面数超预算: {tris} > {max_tris}")
    out = os.path.join(ROOT, rel_path)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=out, export_format="GLB",
                              export_apply=True, export_yup=True)
    print(f"[blender] exported {out} {os.path.getsize(out)} bytes")
    return out

def render_preview(rel_path, cam_loc, look_at, resolution=(1280, 720), lens=50):
    """Cycles CPU 低采样预览（runner 无 GPU，EEVEE 需 OpenGL 不可靠）。"""
    scene = bpy.context.scene
    # 太阳 + 天空
    bpy.ops.object.light_add(type="SUN", location=(30, -30, 50))
    sun = bpy.context.active_object
    sun.data.energy = 4.0
    sun.rotation_euler = (math.radians(50), 0, math.radians(35))
    world = bpy.data.worlds.new("World")
    scene.world = world
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[0].default_value = (0.55, 0.7, 0.9, 1)
    world.node_tree.nodes["Background"].inputs[1].default_value = 0.7
    bpy.ops.object.camera_add(location=cam_loc)
    cam = bpy.context.active_object
    direction = [look_at[i] - cam_loc[i] for i in range(3)]
    cam.rotation_euler = direction_to_euler(direction)
    cam.data.lens = lens
    scene.camera = cam
    scene.render.engine = "CYCLES"
    scene.cycles.samples = 32
    scene.cycles.device = "CPU"
    scene.cycles.use_denoising = True
    scene.render.resolution_x, scene.render.resolution_y = resolution
    out = os.path.join(ROOT, rel_path)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    scene.render.filepath = out
    bpy.ops.render.render(write_still=True)
    print(f"[blender] rendered {out}")

def direction_to_euler(d):
    from mathutils import Vector
    return Vector(d).to_track_quat("-Z", "Y").to_euler()

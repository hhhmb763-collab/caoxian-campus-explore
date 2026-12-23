# Blender CLI / Python 建模参考（权威来源整理）

> 用户规矩（2026-12-23）：全面了解清楚再做，文档保存本地要有权威性。
> 本文档以 **Blender 官方手册 / 官方 Python API（docs.blender.org）** 为权威来源，
> 非官方实践单独标注。项目锁定 **Blender 4.2.9 LTS**（云端 workflow 缓存），
> 写脚本前先查本文 + 官方链接对应版本页，不要边做边猜。
> 配套：`docs/blender-plan.md`（排期/预算）、`tools/blender/common.py`（公共库）、
> `.github/workflows/blender.yml`（云端执行）。

## 官方来源索引

| 主题 | 官方来源 |
|---|---|
| 命令行参数 | https://docs.blender.org/UATEST/manual/en/dev/advanced/command_line/arguments.html |
| glTF 2.0 导入导出（4.2 LTS） | https://docs.blender.org/manual/ko/4.2/addons/import_export/scene_gltf2.html |
| glTF 2.0（新版对照） | https://docs.blender.org/manual/en/5.2/addons/scene_gltf2.html |
| 导出算子 API（gltf/fbx 签名） | https://docs.blender.org/api/2.90/bpy.ops.export_scene.html |
| Cycles 采样/降噪（4.2 LTS） | https://docs.blender.org/manual/sr/4.2/render/cycles/render_settings/sampling.html |
| Principled BSDF | https://docs.blender.org/manual/en/2.92/render/shader_nodes/shader/principled.html |
| ShaderNode API 类型 | https://docs.blender.org/api/4.3/bpy.types.ShaderNode.html |

注：部分链接语言版本不同（搜索索引所致），内容结构与英文版一致；
查具体参数时把 URL 中语言段换 `en`、版本段换 `4.2` 即对应锁定版本。

---

## 第一级 · 基础：CLI 无界面运行

```bash
# 渲染一帧（参数按顺序执行，渲染标志放最后）
blender -b scene.blend -E CYCLES -o //renders/frame_#### -F PNG -f 1
# 跑建模脚本（本项目标准式）
blender -b --factory-startup --python-exit-code 1 --python tools/blender/build_gate.py
# 传自定义参数：-- 之后原样传递，脚本内 sys.argv[sys.argv.index("--")+1:]
blender -b --python script.py -- --output out.glb --scale 2.0
# 快速验证 API
blender -b --python-expr "import bpy; print(bpy.app.version_string)"
blender -E help   # 列出本构建可用渲染引擎
```

关键参数（官方手册 Command Line Arguments）：

- `-b/--background`：无界面后台模式，渲染/脚本的标配；音频默认禁用。
- `--factory-startup`：忽略用户偏好与插件，保证 CI 可复现。
- `--python-exit-code 1`：**必加**。不加时脚本抛异常 Blender 仍以 0 退出，
  CI 会误判成功（官方：设 0 为禁用）。
- `-P/--python <file>`、`--python-expr`、`--python-text`、`--python-console`。
- `-o` 输出路径（`//` 相对 .blend 目录，`####` 帧号占位）、`-F` 格式、
  `-f` 单帧、`-a` 动画、`-s/-e` 起止帧、`-E` 引擎。
- 参数**按给定顺序执行**：`--python` 在 `-f` 前则先改场景再渲染。

## 第二级 · Python API 建模（bpy）

心智模型：`bpy.data` 是数据图（objects/meshes/materials），
`bpy.ops` 是重放 UI 操作的算子（依赖 context：active object、mode）。
无界面下 `bpy.context.area` 为 None，依赖视口的算子会 poll 失败；
**优先 bpy.data / bmesh 直接建数据**，算子只用于导出/UV/修改器应用等，
调用前显式设 `view_layer.objects.active` 与 `select_set(True)`。

```python
import bpy
bpy.ops.wm.read_factory_settings(use_empty=True)   # 干净场景重跑
scene = bpy.context.scene
scene.unit_settings.system = "METRIC"              # 本项目 1 单位=1 米

# 算子建基本体（简单几何够用，见 common.box）
bpy.ops.mesh.primitive_cube_add(location=(0, 0, 1))
obj = bpy.context.active_object
obj.dimensions = (5, 5, 18)
bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)

# 数据 API 建任意网格（坡屋顶/异形地标用这个）
mesh = bpy.data.meshes.new("Roof")
mesh.from_pydata(vertices, [], faces); mesh.update()
obj = bpy.data.objects.new("Roof", mesh)
bpy.context.collection.objects.link(obj)
```

- bmesh：挤出/倒角/细分等编辑操作（`bmesh.ops.extrude_face_region` 等），
  进阶建模（檐口、台阶、柱廊）用它，比算子可靠。
- 修改器（Bevel/Array/Mirror/Boolean）：建模期可用，导出 `export_apply=True`
  烘焙；Boolean 求解器版本差异注意（5.0 起 FAST 改名 FLOAT，4.2 用 FAST）。
- 面数统计：`mesh.calc_loop_triangles()` 后 `len(mesh.loop_triangles)`，
  本项目导出前强制预算检查（common.export_glb）。
- 版本差异坑：4.0 起 Principled 输入改名（Specular→Specular IOR Level、
  Emission→Emission Color 等）；4.1 移除 `mesh.use_auto_smooth`；
  脚本只用 Base Color/Metallic/Roughness/Alpha 等稳定输入名。

## 第三级 · 材质节点与 UV（决定 GLB 质感）

官方 glTF 手册要点：

- glTF 材质是 **metal/rough PBR**，导出器只认 **Principled BSDF**
  （+ Unlit）；程序化节点网络**不导出**，要用先烘焙成图片贴图再接回 BSDF。
- Base Color 取 Principled 的 Base Color 输入；贴图须 PNG/JPEG，
  其他格式导出时自动转换（耗时）。
- Roughness/Metallic 打包图：Separate RGB 分离，**G→Roughness、B→Metallic**，
  Image Texture 色彩空间设 **Non-Color**，导出器识别后直接拷贝贴图。
- 颜色值是线性空间：十六进制 sRGB 需转线性再赋 default_value（common.material 已处理）。
- UV：基本体自带立方体 UV；自定义网格必须建 UV 层
  （`mesh.uv_layers.new()` + loop 数据）否则贴图错位；
  建筑墙面可用 Smart UV Project 算子（需设 active/selected）或按面尺寸程序化展开，
  保证贴图密度一致（米/纹素恒定），避免大墙小墙纹理比例不一。
- 材质槽数量直接决定 Godot draw call：每栋 ≤4 槽（墙/玻璃/屋顶/trim）。

## 第四级 · 导出 glTF/GLB（进 Godot）

```python
bpy.ops.export_scene.gltf(
    filepath="out.glb", export_format="GLB",   # 单文件二进制
    export_apply=True,        # 应用修改器（不含骨骼）
    export_yup=True,          # glTF 约定 +Y up，Godot 直接对齐
    export_cameras=False, export_lights=False,
    # export_draco_mesh_compression_enable=True,  # Godot 会再压缩，默认不开
)
# FBX（备用，UE4 方向）：bpy.ops.export_scene.fbx(filepath=..., use_mesh_modifiers=True)
```

官方手册要点：四边面/n-gon 自动三角化；曲线等非网格不保留须先转网格；
GPU 实例走 EXT_mesh_gpu_instancing 扩展；动画/形态键/蒙皮支持。
本项目约定：原点=建筑中心地面、导出前删相机/灯光/预览地面、
面数超预算直接失败、GLB 入 `assets/models/blender/` 并登记 LICENSES。

## 第五级 · headless 渲染（Cycles / Eevee）

- **Cycles CPU 无显示/GPU 也能跑**，是 CI 预览的唯一可靠选择；
  Eevee/Workbench 需要 OpenGL/EGL 上下文，无 GPU 服务器会失败或崩溃，
  需 Mesa llvmpipe 软件渲染 + xvfb 虚拟显示才勉强可用（慢且不稳，不采用）。
- Cycles 采样（官方 Sampling 页）：Render Samples 越多越不噪；
  Adaptive Sampling + Noise Threshold（典型 0.1~0.001）自动分配采样；
  Denoising 用 OpenImageDenoise（CPU，默认，质量最高），OptiX 需 NVIDIA GPU。
  本项目预览：32 采样 + 降噪 + 1280×720，单张云端约 20~40 秒。
- Eevee 引擎 id 版本差异：4.2~4.5 为 `BLENDER_EEVEE_NEXT`，5.0 起 `BLENDER_EEVEE`；
  要用先读 `scene.render.bl_rna.properties['engine'].enum_items` 探测，不要硬编码。
- 相机朝向：`Vector(dir).to_track_quat("-Z","Y").to_euler()`（common 已封装）。
- Blender 渲染图 ≠ Godot 实时效果，只作造型/配色预览，确认以游戏内截图为准。

## 第六级 · 批量处理与 GitHub Actions 实践

批量：一个脚本遍历参数表（本项目读 `data/campus.json`），
或 shell 循环逐个 `blender -b --python build_x.py`（进程隔离、失败互不影响）；
批处理 .blend 用 `bpy.ops.wm.open_mainfile` 逐个打开处理保存。

GitHub Actions（本项目已落地 `.github/workflows/blender.yml`）：

- 公开仓库标准 runner 免费不限量：4 vCPU / 16GB RAM / 14GB SSD，单 job 上限 6h；
  私有仓库免费额度 2000 分钟/月（本仓库公开，不受限）。
- Blender 官方 tarball（约 350MB）用 actions/cache 缓存，key 绑版本号；
  首次下载+建模+渲染实测 53 秒，缓存命中后更快。
- 产物：upload-artifact（GLB+预览图，保留 30 天）；可选 commit 回仓库。
- 本地只写脚本不占内存（用户定版）；push `tools/blender/**` 自动跑，
  手动触发可选脚本与是否提交回仓库。
- 失败判定靠 `--python-exit-code 1` + 日志 grep 关键行双保险。

## 本项目执行清单（每栋建筑）

1. 脚本读 campus.json 参数，common.py 公共函数建模，尺寸 1:1 米制。
2. 材质只用 Principled 基础输入，≤4 槽，颜色走 campus.json 色板。
3. 预览渲染固定机位（与 8 机位基线同参数），图入 docs/。
4. 删预览物后导出 GLB，面数/包体预算内，日志打印 triangles/bytes。
5. 云端 workflow 跑通，artifact/commit 产物，游戏内替换开关对比截图，
   用户确认样板再推广；程序化版保留可回滚。

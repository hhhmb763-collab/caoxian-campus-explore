# G0 审计报告：半写实视觉升级（Semi-Realistic）

> 审计日期：2026-12-23（工作区快照，v0.2.1 未提交改动在研中）
> 唯一依据：`docs/semi-realistic-plan.md`（旧 high-quality 两规划作废，仅历史）
> 方法：代码逐项核实际值 + 项目副本（rsync 排除 .git/.godot）本地 Godot 4.4.1
> headless import/运行 + Xvfb/llvmpipe 1280×720 固定机位截图。
> 审计只读：未改任何代码/资源，未 commit/push/发版，未停构建；
> 唯一写入为本报告与 `docs/semi_baseline_*.png` 基线图（docs/.gdignore 排除出包）。
> 真机（Ace 5）未测：帧率/发热/Vulkan 结论均为桌面软件渲染或静态推断，不宣称真机数据。
> 行号以审计时工作区为准；子 Agent G 正改 player/campus/settings/npc，合入后相关结论须复核。

## 0. 核心结论

1. **骨架可承载半写实增量升级，无需大重写**：数据驱动布局（campus.json 14 栋/4 场地/8 路）、
   WB MultiMesh 批处理（9 批次 45,270 实例）、双变体分流（QualityEnv 按渲染方法）、
   画质五档+自定义、路灯真光源池（6 Omni）、NPC 分帧+visibility_range、室内按栋批处理+150m 裁剪。
2. **最大单点问题：材质 kind 未接线**。wb.gd 已定义 asphalt/paving/plaza/metal 四种 PBR 材质
   （含专用 512 细节贴图），但全仓无调用方传入——`Campus.slab()`（campus.gd:148-152）
   把所有地面薄板写死 `"flat"`，道路/广场/人行道/操场/草坪共用同一 ground_detail
   贴图+粗糙度 0.90。G3 样板第一步是接线，不是新做材质。
3. **色彩基线两变体不一致且标准版过曝发白**：标准版曝光 0.92/饱和 0.88/对比 1.04
   （quality_env.gd:70-79），HQ 版曝光约 0.83~1.05/饱和晴天 1.12/对比 1.06
   （quality_env.gd:83-121,230-233）；基线截图标准版正午广场与墙面大面积吹白、天空发灰白，
   与 plan「避免过曝/过饱和、双变体同一调色目标」不符。G1 须先统一。
4. **植被最「积木塑料」**：树只有 1 个 Kenney 橡树模型 MultiMesh（main.gd:212-262，
   单色叶 #527a48/单色干、无个体颜色、无树种差异、无 LOD），灌木/绿篱是 WB.sphere
   几何球（sphere 批次 431 实例）。G4 需换生成方式而非调色。
5. **性能瓶颈不在 WB 批次而在独立节点**：全帧 draw calls 实测 306~1,387（机位相关），
   WB 自估仅 73；大头是 944 个 MeshInstance3D（NPC 配件/载具零件等）+114 Label3D+阴影 pass。
   节点 13,382、碰撞形状 11,315、阴影投射实例 9,646、高档阴影 700m+MSAA 4x+缩放 1.0 默认最高档。
6. **纹理未做 VRAM 压缩**：全部 .import 为 compress/mode=0（lossless）、vram_texture=false，
   与 LICENSES.md「VRAM 压缩导入（ETC2）」登记不符；人物贴图无 mipmap。
   纹理显存实测 55.5~60.2MB、缓冲约 36MB（桌面 Compatibility）。

## 1. 结构盘点

### 1.1 文档与工程配置
- AGENTS.md（协作规范+半写实定版）、REQUIREMENTS.md（#67 半写实）、
  IMPLEMENTED.md（记到 v0.2.0）、CHANGELOG.md（最新 v0.2.0）。
- project.godot：Godot 4.4 features、gl_compatibility、max_fps=120、1280×720、
  stretch canvas_items/expand、物理 60 tick+插值、3d 物理独立线程、
  scaling_3d/scale=0.85（运行时被 settings 覆盖）、etc2_astc import 开关开。
- export_presets.cfg：单 Android preset，Gradle，minSdk 31/targetSdk 35、仅 arm64、
  exclude_filter docs/*（docs/.gdignore 亦存在，基线图不入包双保险）、
  REQUEST_INSTALL_PACKAGES；双变体靠 CI sed 切换 rendering_method 两行
  （.github/workflows/build-android.yml:222-314），16KB ELF+zipalign -P 16 门禁。
- scenes/main.tscn：仅 Main(Node3D)+main.gd，全程序化生成。
- data/campus.json：meta（427×326m）、colors 23 色、buildings 14、areas 4、roads 8、
  gate、stand、spawn。保护清单对象。

### 1.2 脚本（29 个 .gd，约 20,649 行，审计时）
- world/（5）：main.gd 1812 主集成（环境/树/车/NPC/载具/UI/昼夜/截图/v0.2.1 集成，
  最大单文件，plan 要求不往 main 堆逻辑）；campus.gd 730 数据驱动生成
  （地面/道路/广场/操场/建筑外壳/围墙/校外+脚陷地偏移注册表）；wb.gd 304
  MultiMesh 批处理+PBR kind+湿地面；interior.gd 1134 室内；landmarks.gd 364 地标。
- systems/（14）：npc.gd 1649、vehicle.gd 1375、task_system.gd 956、
  update_downloader.gd 883、log_center.gd 869、guard_easter_egg.gd 795、
  lifecycle.gd 754、update_checker.gd 749、audio_manager.gd 748、helicopter.gd 742、
  weather.gd 687（天气+路灯+雪人）、vehicle_driver.gd 573、
  compatibility_diagnostics.gd 392、settings.gd 343、quality_env.gd 247。
- player/（2）：player.gd 1110、joystick.gd 138。
- ui/（7）：settings_panel.gd ~1163、map_panel.gd 639、main_menu.gd 490、hud.gd 404、
  task_panel.gd 292、minimap.gd 217、perf_overlay.gd 91。

### 1.3 资源
assets/models：Kenney CC0（橡树/轿车/课桌/椅/上下铺/食堂桌/Q版男女）、
Quaternius CC0（男女 NPC/主角/动画库）；assets/backup Q 版备份（.gdignore）。
assets/textures：细节图 6×512（wall/ground/asphalt/paving/plaza/roof）+
法线 3×256（wall/ground/roof）+校服 6×512+主角 2×1024。
assets/audio 23 个程序化 wav。assets 总 6.7MB。零 .gdshader（无自定义 shader）。

## 2. G1~G7 逐项审计（五类）

### G1 视觉基础
[已实现且正常]
- 双变体分流：QualityEnv.setup 按 get_current_rendering_method 分流（quality_env.gd:53-66）；
  HQ 建 4 个 ReflectionProbe（广场/主楼前/操场/停车场，UPDATE_ONCE、box_projection、
  关探针阴影，quality_env.gd:32-40,127-139），标准版不建。
- 双版 Filmic 色调映射；HQ Glow（阈值 0.85/softlight，quality_env.gd:104-113）、
  雾大气透视 0.65+太阳散射 0.35+高度雾（quality_env.gd:96-101,219-229）、
  天空梯度收紧（sky_curve 0.08）、探针雨天增益。
- 太阳能量/颜色由 weather PARAMS 驱动（晴 1.0/Color(1,.97,.9)，weather.gd:17-24），
  昼夜角度曲线 main.gd:1467-1485；阴影 blur 标准 1.6/HQ 1.2。
[需优化]
- 双版调色不一致：标准 曝光0.92/饱和0.88/对比1.04 且不随天气变
  （quality_env.gd:70-79，sync_atmosphere 标准版直接 return）；HQ 晴天饱和 1.12、
  曝光 0.90~1.05、蓝天加深 lerp 到 (0.10,0.36,0.86)（quality_env.gd:230-240）。
- 标准版正午过曝（基线图）：广场 albedo #bfb49c/轴线 #cfc8b4 × ground_detail 近白图 ×
  环境光 sky 晴 0.4 × 太阳 1.0，地面 rough0.90/spec0.42。降 albedo 明度比压曝光对症。
- 环境光 ambient_source=SKY、初始 0.32（main.gd:130-131）后被 weather 覆写
  （晴0.4/多云0.5/雪0.65）；无 AO 通道、无 SSAO（Mobile/Compatibility 不支持 SSAO，
  只能烘焙式遮蔽：现有建筑接触裙边+人物接触暗角）。
- 玻璃 metallic 0.60/rough0.08/spec0.90（wb.gd:202-210）偏镜面，
  半写实建议 metallic→0.2、rough→0.18 试。
[未实现] G1 产出「基线参数表+白天/黄昏/夜晚同机位」尚无（本审计为升级前留档，
黄昏机位建议 G1 补 17.5 时同机位）。
[兼容风险] Vulkan 回退 OpenGL 自动落标准基线（compatibility_diagnostics.gd:140-163），
保底成立；但 Glow/探针/FXAA 全失，夜景落差大，G6 须双版同看。

### G2 建筑半写实
[已实现且正常]
- 数据驱动立面按 type 分 bay/win（campus.gd:444-467：教学 bay4.2/窗2.3×1.7、
  主楼 bay3.1/窗1.9×2.0、宿舍 bay4.0+南阳台、食堂大窗、hall 竖条窗），
  整墙+玻璃+中横档+窗台+深蓝腰线+勒脚+四角柱+接触裙边。
- 细节件：空调外机、雨棚/门廊柱/玻璃门/招牌带、坡屋顶四坡+封檐+通风帽、
  平顶女儿墙+压顶、主楼光伏、hall 天窗、食堂排烟风机、楼顶红字校徽/竖字/展板。
- 墙面 box kind rough0.92/metal0/spec0.38+wall_detail 512 三平面（uv0.55≈1.8m 周期）
  +wall_normal 256 nscale0.45（wb.gd:30,198-242），细节图兼作 roughness 图。
[需优化]
- 墙色仅两色 wall #d8d4c9/wall_grey #c9cbc6 偏白正午吹白，无按 type 色差、
  无瓷砖分缝（wall_detail 为噪声颗粒无规则分缝）。
- 窗只有中横档，无竖档/窗框，玻璃盒贴墙外凸 0.17m（campus.gd:506）无凹入感；
  夜晚全玻璃整体发光（main.gd:1482-1485，emission (night-0.45)*1.1 封顶 0.605），
  无亮窗比例/色温分区，与 plan G2/G6 冲突。
- 立面除腰线/勒脚/角柱外全平；山墙小窗无横档窗台。
[未实现] PBR 五通道缺 AO（wb.gd 无 ao）；排水管无；屋顶设备仅通风帽/风机/光伏；
楼名牌 billboard 悬浮（ry+3.4）半写实下游戏化，保留与否样板确认。
[需重构] 亮窗比例需玻璃拆批（现 glass 单批 3,306 实例同材质），
改 wb.gd kind+campus.gd 窗生成+main.gd 夜晚逻辑三处，协调者排期。
landmarks.gd 坐标硬编码（如教学楼 czs 写死，landmarks.gd:306-332），
与「细节数据驱动」有差距，推广期收敛。

### G3 道路与地面
[已实现且正常]
- 道路网/人行道/斑马线/绿带/减速带（campus.gd:191-272）、广场拼花+绿化+花坛
  （campus.gd:274-289、landmarks.gd:251-303）、停车场车位线、操场分道线/
  足球场条纹/篮球场 12 块+磨损斑块（campus.gd:312-428）。
- 湿地面已接线：weather 每帧 WB.set_wetness（weather.gd:191-193），
  地面粗糙度降至约 1/3（下限 0.18）、压暗 0.74、spec+0.30（wb.gd:187-196）；
  整校覆盖层 440×340（weather.gd:58-72）做雨暗/雪白。
[需优化/未实现]
- **asphalt/paving/plaza/metal 四 kind 零调用**（全仓 grep 仅 wb.gd 定义），
  slab() 写死 flat。沥青/广场/人行道/草坪/跑道同材质同贴图，
  asphalt/paving/plaza 三张 512 贴图 preload 占显存从不显示。
  plan「独立材质色彩层次」未实现，但接线成本低，样板最高性价比。
- 井盖/排水口/雨水篦无；路缘石只是浅色铺装带无高差几何；标线纯白无磨损。
- 草坪与铺装同材质，仅实例色区分（grass #5d8a58/grass_dark #4c7350），无草丛层次。
- 雪覆盖整校单层半透明白 alpha0.75，屋顶/树冠无积雪，标准版雪面 rough 恒 0.25 偏亮。
- 无独立水洼，全地面均匀降粗糙易油亮，wet 下限 0.18 待雨天图定。
[兼容风险] 地面薄板顶面高出碰撞面 6~30cm 靠 ground_visual_offset 抬模型
（campus.gd:10-40，v0.2.1 在研）；G3 改厚度/顶面须同步注册表，
只改 kind/颜色可完全避开。

### G4 植被
[已实现且正常] 树 MultiMesh+树干碰撞+密度随画质（visible_instance_count，
main.gd:1032-1033）；布点避建筑/场地/路心（main.gd:185-262）；灌木/花坛布局已有。
[需优化/未实现]
- 单树种 Kenney 橡树，缩放 4.4~6.0（main.gd:242-244）、叶单色 #527a48/干 #6b4a33/
  rough0.95（main.gd:233-238），无个体色（未开 use_colors）、无形态差异、
  树冠低多边形几何体，与 plan 差距最大。
- 灌木全 sphere 几何球两色交替 #2e6b34/#3d8446；花点 0.55m 彩球；无草丛地被。
- 无 LOD/距离裁剪（树 MultiMesh 无 visibility_range）；密度档按序号截断，
  低密度先消失后生成区域，分布不均（main.gd:1033）。
[需重构] 新植被生成模块（不规则多簇冠+实例色+2~3 形态），替换 _setup_trees 单模型路径，
布点/碰撞/密度接口保留；树冠入 WB sphere 批次零新增 draw call 但计阴影投射。

### G5 人物、车辆与设施
[已实现且正常]
- 人物正常比例 Quaternius CC0，主角 1024/NPC 512 校服贴图，
  粗糙度分区贴图运行时生成（皮肤约0.52/布料0.84~0.92/深色0.78，
  player.gd:291-313、npc.gd:233-257），头发 rough0.48，metallic0/spec0.42；
  书包绑 spine_03+弹簧；接触暗角（玩家 alpha0.36、NPC 28~38m 渐隐）；
  脚贴地补偿 MODEL_FOOT_Y=0.052（player.gd:65）+ground_visual_offset（在研）。
- NPC 40 人随档显隐（12/25/40）、情侣/老师/团体/动物/雨伞、分帧更新、
  visibility_range 本体140m/书包60m（npc.gd:584-585,707-708）。
- 轿车 Kenney+换色+窗洞镂空+内饰；电车/直升机程序化；车灯 Spot
  （range26/angle32/energy2.2，vehicle.gd:239-246）；直升机玻璃 rough0.12/spec0.7。
[需优化]
- 车漆无独立 PBR（GLB 自带材质只乘 tint，vehicle.gd:971-989）；
  电车/直升机 _mat 统一 rough0.6/0.55（vehicle.gd:69-74、helicopter.gd:71-76），
  轮胎/金属/车灯无分区；车辆无接触暗角。
- 设施走 WB 通用材质（长椅/宣传栏/垃圾桶 campus.gd:261-272），
  旗杆银色非 metal kind；路灯杆 rough0.6/metal0.4。
- 人物贴图无 mipmap 远景闪烁；NPC 约 7k 面×40 顶点大户。
[未实现] 设施/车辆接触阴影无。

### G6 天气与昼夜
[已实现且正常]
- 五天气参数表+3 秒过渡（weather.gd:17-24,124-150），雨 3640/雪 1600 粒子随档
  （低关/中0.55/高1.0），闪电+延迟雷声，室内停粒子。
- 夜晚实时灯受控：路灯 81 盏 MultiMesh 灯头/光晕/光斑+6 Omni 池
  （range17/attenuation1.15/无阴影，0.4s 重分配）；手电 Spot range45/energy2.2；
  全场实时灯约 1 方向+6 Omni+手电+载具灯≈10，符合 plan 光源池。
- 昼夜预设 7.5/12/17.5/21.5+自动流逝，路灯黄昏渐亮，窗光/glow 批次 emission0.85。
[需优化]
- 夜空不暗：基线夜图天空灰白、地面全黑（fog_light_color 不随夜色变，见 §5）；
  全玻璃同亮（见 G2）；glow 批次 3,729 实例恒定 emission 昼夜不分；
  路灯光晕 alpha0.55/光斑0.30 叠 HQ Glow 可能过曝，须双版夜景核。
- 雪覆盖/屋顶无雪；_lamp_mat 死代码（main.gd:45,1480-1481 全仓无赋值恒 null），
  G6 顺手清理。

### G7 性能与兼容
[已实现且正常]
- 五档参数表真实可感知（settings.gd:28-32）：低[缩放0.6/阴影关/NPC12/AA关/视距260/
  树0.5/贴图低]、中[0.8/阴影低/NPC25/MSAA2x/420/0.8/中]、
  高[1.0/阴影高/NPC40/MSAA4x/600/1.0/高]；自动按 GPU 推荐
  （Adreno7/8、Immortalis、Mali-G7x→高，settings.gd:243-250）；
  自定义逐项（缩放0.5~1.0、NPC0~60、视距150~600、贴图 mipmap bias +1/0/-0.5）。
  默认高档（settings.gd:35）+老存档自动档迁移高（settings.gd:92-108，在研）。
- 阴影距离随档 [0,320,700]m（main.gd:1021）；视距=相机 far；
  HQ 后期随档（quality_env.gd:160-199）；PerfOverlay 现成
  （FPS/帧时间/1%low/draw/节点/显存/GPU）。
- minSdk31/target35/arm64/16KB 门禁；标准保底+Vulkan 回退诊断+兼容性诊断页。
[需优化]
- 档位参数表未文档化（本节可作底稿）；纹理分级只有 mipmap bias 无尺寸/压缩分级；
  无动态分辨率（plan 限定自动/自定义手动档内，现自动为静态推荐，文档须写清）；
  建筑/树木/地标无 LOD 无距离裁剪，无遮挡裁剪（无 OccluderInstance3D）。
[兼容风险]
- 默认高档全开 Ace 5 稳 60 未真机验证，MSAA4x+缩放1.0 带宽首要验证项；
  纹理 lossless 对 Mali 带宽敏感；本地 4.4.1 与 CI 4.5.1 差异以 CI 为准。

## 3. 性能瓶颈（桌面实测+静态估计，真机未测）

副本 headless import 约 44~64s（冷导入 57 资源）；headless 启动到 campus built
约 17.9s 墙钟（同期多 Agent 抢 CPU、1.5 核共享，只作量级）。
WB 日志：batches=9 instances=45,270（flat143/box8,797/sphere431/flatcyl40/cyl263/
glow3,729/glass3,306/inbox28,406/roof155）labels=64 collision_shapes=8,003
shadow_casters=9,646 est_draw_calls=73；节点 13,237；路灯 81+Omni6；NPC40。
截图机位实测（标准版/默认高档/1280×720/llvmpipe，fps 无意义）：
draw_calls 主楼1364/主干道1269/教学楼1387/树木交界1231/操场306/人物1365/白天1245/夜晚1035，
primitives 1.55M~2.32M，纹理显存 55.5~60.2MB，缓冲约 36.0MB，节点约 13,382。
节点普查：CollisionShape3D 11,315（WB 8,003+家具/树木/载具）、MeshInstance3D 944、
Label3D 114、Skeleton3D 48、AnimationPlayer 48、MultiMeshInstance3D 27
（实例合计 51,829）、CanvasLayer 11。

瓶颈排序（推断，待真机 PerfOverlay 验证）：
0. Draw call 提交 306~1,387：大头 944 独立 MeshInstance+114 Label3D+阴影 pass，
   G7 第一优化（合并 NPC 配件网格、Label3D 距离裁剪），优先于再压 WB 实例。
1. 阴影：9,646 投射实例×700m，方向光阴影每帧重绘全校；
   G2/G4 新细节件默认入 box 即投阴影，须定小件不投阴影策略。
2. 实例顶点：45,270 WB 实例+室内家具 MultiMesh（课桌椅 715×2×3 栋等）+
   NPC 骨骼约 7k 面×40（含蒙皮）。
3. 碰撞 11,315 形状：物理宽相位与射线成本；画质升级不应再增碰撞。
4. 填充率：MSAA4x+缩放1.0+Glow(HQ)+透明玻璃 3,306+覆盖层/光晕透明面。
5. 纹理显存实测 55~60MB（lossless）：asphalt/paving/plaza 约 4.2MB 现无效占用
   （接线后转有效）；改 ETC2/ASTC 可降至约 1/4~1/8，但 v0.2.0 曾因 VRAM 压缩
   导入挂起改无损，恢复前须 CI 副本验证导入耗时。
6. 加载：_ready 主线程同步生成全校+40 NPC（main.gd:89-115）无分帧，
   真机冷启动未测，G7 记录。

## 4. 修改文件清单与所有权建议

- 建筑组 G2：wb.gd（kind/玻璃分批）、campus.gd:_building、landmarks.gd、
  assets/textures。冲突：campus.gd 正被 G 改脚陷地，样板在其合入后动，
  或新模块 building_detail.gd 由 campus 调用。
- 地面组 G3：campus.gd:slab/_road/_sidewalks/_plaza/_parking/_track/_basketball、
  wb.gd 地面 kind。slab 加 kind 触脚陷地注册表，须与 G 同批评审。
- 植被组 G4：新模块 scripts/world/vegetation.gd（建议）+main.gd:_setup_trees
  接口替换（main 协调者所有，植被组给函数协调者集成）。
- 光照色彩组 G1/G6：quality_env.gd（主战场无人改）、weather.gd PARAMS、
  main.gd 环境/昼夜段（协调者集成）、campus.json colors（保护文件，协调者确认）。
- 人物车辆组 G5：player.gd/npc.gd（G 在改，排其后）、vehicle.gd/helicopter.gd
  材质段、vehicle_driver.gd。
- 性能组 G7：settings.gd（G 在改迁移，排其后）、quality_env.apply_quality、
  perf_overlay.gd、纹理 .import（CI 验证）、main.gd 阴影/视距段。
排期：v0.2.1 合入（尤其 G 四文件）→ G1 参数表+地面接线+植被模块三样板并行
（文件不重叠）→ 样板截图用户确认 → 分批推广。campus/main/wb 三组共用，
样板期按函数段划界、协调者集成，禁三组同改一文件。

## 5. 基线截图（升级前，固定机位）

参数统一：标准版 Compatibility（本地 4.4.1）、默认高档、1280×720、晴天、UI 隐藏、
第三人称（臂长4.6m/眼高1.62m/FOV68，人物近景臂长2.1m）、正午 12:00（夜晚 21.5）。
机位在副本临时加入 semi_* 模式不写回仓库。存 docs/（不入包）：
- 主楼正面 `docs/semi_baseline_main.png`：(-46,0.4,92) 朝北。广场/墙面吹白、
  窗扁平、悬浮 Label3D、灌木球/花球、树冠几何面。
- 主干道 `docs/semi_baseline_road.png`：西干道 (-82,0.4,125) 朝北。沥青蓝灰光滑拉丝、
  绿带薄荷饱和、人行道吹白、行道树棒棒糖冠。
- 教学楼 `docs/semi_baseline_teaching.png`：(33,0.4,140) 朝北。墙纯白无分缝、
  窗蓝灰平板+中横档、空调外机可见、前景地面吹白。
- 树木道路交界 `docs/semi_baseline_tree.png`：(-68,0.4,94) 朝西北 yaw-32。
  草坪薄荷、灌木球、花坛糖果球、广场白面，植被塑料感最集中。
- 操场 `docs/semi_baseline_playground.png`：(82,0.4,47) 朝东。跑道粉平、
  足球场薄荷绿、看台座椅高饱和、天空灰白。
- 人物近景 `docs/semi_baseline_character.png`：同主楼机位臂长 2.1m（副本临时改常量）。
  正常比例、红白校服、书包绑骨骼可见；接触暗角偏蓝、广场吹白衬托人物剪影硬。
- 白天 `docs/semi_baseline_day.png`：校门上空 (-46,16,152) 朝北飞行视角，全校轴线总览。
- 夜晚 `docs/semi_baseline_night.png`：同主楼机位 21:30。**全窗同亮同色温、
  建筑纯黑剪影、广场全黑、路灯光晕弱，且天空仍灰白不暗**（雾色/天空未随夜色压暗，
  weather.gd:_apply 只 lerp 天空顶/地平线色、fog_light_color 不随 time_sky_dark 变），
  是 G1/G6 夜景第一修正项。
注：HQ Vulkan 基线未拍（本地无 Vulkan 路径验证），样板验收须双版同机位；
黄昏 17.5 建议 G1 补。

## 6. 样板实施建议

范围（plan 定版）：主楼+教学楼1、广场前道路+广场地面、广场/主干道树木。
样板外保持现版同图对照，未确认不推广。

### 6.1 前置 G1
quality_env.gd 出基线参数表双版统一曝光/饱和/对比（先降地面/墙面 albedo 明度，
再定曝光；HQ 饱和1.12 与标准0.88 取中双版同值起步）。天空/雾/地面同图校。

### 6.2 建筑（主楼+教学楼1）
wb.gd box spec0.38→0.30 试、墙面分缝细节图（512 三平面 uv0.55 周期1.8m，
分缝间距与周期整除）、glass metallic0.60→0.2/rough0.08→0.18；
campus.gd:_building 白名单栋加窗竖档+窗框（小件不投阴影）、层间分缝、墙色按 type 微差；
亮窗 glass 拆批约30% 确定性分布与 G6 同图验收。
隔离：不改坐标/尺寸/门洞/室内，细节纯视觉无碰撞，白名单外零变化。

### 6.3 地面（广场+广场前道路）
campus.gd:slab() 加 kind 参数（默认 flat 兼容），_plaza→plaza、_road→asphalt、
_sidewalks→paving。先全校接线（材质已存在、draw+3 批次）再样板调参；
与「样板外保持现版」张力备选为仅样板坐标段生效，协调者与用户二选一，
审计推荐全校接线（接线本身是修 bug）。wb.gd 现值 asphalt rough0.94/uv0.40、
plaza rough0.84/uv0.125、paving rough0.88/uv0.25 先出图再调；
广场 #bfb49c 降明度去饱和、道路 #55575a 向中性灰、标线灰白磨损、
井盖/雨水篦小件沿样板路段（纯视觉不投阴影）。
隔离：不动薄板顶面/厚度（脚陷地零影响）、不改道路坐标宽度。

### 6.4 植被（广场/主干道）
新 vegetation.gd：树干+3~5 簇不规则压扁球冠、实例色明度变化、圆冠/锥形/垂枝三形态，
入 WB sphere/cyl 批次或独立 MultiMesh(use_colors)；布点/碰撞沿用现有 spots，
密度改均匀抽稀。样板只换广场两侧+西干道，其余 Kenney 橡树对照；
灌木多簇小球+色差、花球降饱和。红线：报 instances/shadow_casters/draw 前后差。

### 6.5 验收
同 8 机位+黄昏、双版出图；PerfOverlay 同机位记录（桌面只记 draw/显存）；
回归移动/驾驶/天气/设置/存档/UI/脚贴地四区。

## 7. 风险与未验证
- 真机未测：Ace 5 稳 60、HQ Vulkan 观感/帧率/发热、MSAA4x 带宽、
  天玑兼容、Android 12~17 全系。
- 快照漂移：多 Agent 并行改工作区，G 合入后相关结论复核。
- 纹理压缩恢复须 CI 副本验证（导入挂起史）；LICENSES.md 登记与实际不符须同步修正。
- 既有 bug 先修：_lamp_mat 死代码、asphalt 等未接线 kind，不删功能绕过。
- 加载桌面量级不可外推真机；HQ 升级前基线缺失，样板开工前补拍。

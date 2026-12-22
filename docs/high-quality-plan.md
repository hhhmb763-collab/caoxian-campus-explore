# 高画质版规划（UE 风 / GTA5 视觉方向）

> 状态：**用户已确认双 APK 变体方案（路线 A），G1 准备已在分支 `hq/g1-prep` 完成、待 v0.1.2 发布后合并**（2026-12-22）。G1 已交付：双导出预设（标准 `Android` 不变 + 高画质 `Android HQ`，`custom_features="hq"`）、CI matrix 双变体构建（`standard`/`hq`，APK 名 `-standard`/`-hq`，双变体校验断言、Release 双 APK 并列+选包指引）、环境参数基线（`docs/hq-environment-params.md` + `scripts/systems/hq_environment.gd`，未接入 main.gd）。未做：游戏内更新按变体选包、设置页显示渲染器/变体、真机 A/B 定版（均在合并后）。用户目标：UE4 那种真实光影，参照 GTA5——阳光感强、色彩通透、建筑立面细节密、地面材质真实、载具质感、昼夜光影。已确认路线：先做 Godot 高画质版接近该效果，不直接转 UE4。
> 依据：本地 Godot 4.5 官方文档 `tutorials/rendering/renderers.rst` 等（见文末出处）。

## 0. 差距边界（如实标注，不夸大）

- GTA5 是 RAGE 引擎 + 数百人团队多年打磨的资产量（高模建筑、扫描级贴图、动态 GI 近似、体积云等），手机上（哪怕骁龙 8 Gen 3）也跑不了原版规格；本项目是程序化建模校园，目标是**视觉方向接近**：通透阳光、蓝天、高饱和但不溢、PBR 材质、密立面细节、夜景灯光氛围、雨天湿地面。
- 做不到/不承诺：照片级人物与建筑、GTA5 级车流人群密度、体积光雾（Mobile 渲染器不支持）、SSAO/SSR/SDFGI（Mobile 渲染器不支持，Forward+ 才有且官方明说移动端优化差）。
- 能做到：Vulkan Mobile 渲染 + PBR + 高质量阴影 + 天空反射探针 + 雾与大气透视 + 色调映射 + 立面细节密度提升 + 夜景/湿地面氛围。预期观感从「低多边形干净风」升到「半写实阳光校园」，与 GTA5 仍有明显差距，主要差在资产精度与光照全局感。

## 1. 方案定版（G1 决策）

### 渲染器选择：Mobile（Vulkan），不用 Forward+
- 官方文档：Forward+ 移动端「Supported, but poorly optimized. Use Mobile or Compatibility instead」；Mobile 为新款移动设备设计，含大部分高级特性。
- Mobile 有：PBR、反射探针（每 mesh 8 个）、LightmapGI 烘焙、Glow、雾（深度/高度）、色调映射、FXAA、Decal、景深、PCSS（点/聚光）。
- Mobile 没有：SSAO、SSR、SSIL、SDFGI、体积雾、TAA、FSR2。这些不做，或用替代手段（烘焙 AO 贴图、反射探针、湿地面低粗糙度+探针反射模拟）。

### 与 Compatibility 保底共存：双 APK 变体（推荐）
渲染器是启动期决定的，运行时不能热切换（`rendering/renderer/rendering_method.mobile` 项目设置，实际生效值用 `RenderingServer.get_current_rendering_method()` 读）。三条共存路线：

| 路线 | 做法 | 优点 | 缺点 |
|---|---|---|---|
| A 双 APK 变体（推荐） | CI 同一代码构建两包：标准版 `gl_compatibility`、高画质版 `mobile`（构建时改项目设置），同签名同包名，Release 并列发布，游戏内更新按当前变体选资产 | 低端机保底不丢；高画质包可放 ASTC 贴图；互不拖累 | CI 构建时间约翻倍（有缓存可接受）；更新逻辑需区分变体 |
| B 单包切 Mobile | 只发 Vulkan 包 | 维护最简 | 天玑/老骁龙 Vulkan 驱动 bug 无自动回退（官方回退只在 Vulkan 不支持时触发，驱动有 bug 不回退），兼容面收窄，违背既有适配规格 |
| C 单包 Compatibility 内升级 | 不切渲染器，只做材质/光照/色调升级 | 零兼容风险 | 无 FXAA/Decal/景深/探针上限低，效果上限明显低于 A |

**已定版 A（用户确认）。**用户 Ace 5（骁龙 8 Gen 3）装高画质版；中低端装标准版。两版功能一致，仅渲染与贴图规格不同。

### 兼容风险与回退
- Vulkan 驱动风险集中在部分天玑 Mali/Immortalis 与老骁龙 Adreno：表现为闪退、花屏、阴影错误。回退策略：①标准版 APK 始终并列发布，Release 说明写清选包指引；②高画质版内检测实际渲染方法与 GPU 名，FPS 窗与日志上报带渲染器字段，出问题可定位；③`rendering/rendering_device/fallback_to_opengl3` 保持默认 true，Vulkan 完全不支持的设备自动落 Compatibility。
- ASTC 贴图只进高画质包（Compatibility 下 ASTC 高质量选项禁用，标准版继续 ETC2）。

## 2. 分阶段计划

### G1 渲染切换 + 色调映射/曝光（先行，验证地基）
- CI 双变体构建（标准/高画质），游戏内更新按变体选包；设置页显示当前渲染器与变体。
- 高画质环境基线：天空（ProceduralSky 阳光蓝天参数）、环境光源 Sky、Filmic 色调映射定版（AgX 经官方文档核对排除：`tonemap_white` 固定 16.29 不适合 Mobile 渲染器；ACES 为 A/B 备选，见 `docs/hq-environment-params.md`）、曝光与饱和度/对比度调至 GTA5 式通透（高饱和阳光、蓝天不灰）。
- 验收：Ace 5 高画质版启动正常、实际渲染方法=mobile；同机位截图（主楼广场/教学楼/操场/夜景）与标准版对照；高画质档 60 帧目标（见第 3 节）。

### G2 PBR 材质贴图
- 墙面/屋顶/路面/人行道/广场铺装/跑道/草地：程序化生成或 CC0 PBR 贴图（albedo+normal+roughness），三平面映射沿用现有 WB 批处理材质体系，按 kind 分材质参数（粗糙度/金属度/法线强度）。
- 路面标线、人行道缘石、井盖、斑马线等地面细节以贴图+Decal（Mobile 支持）补密度。
- 玻璃：低粗糙度+天空反射，窗框金属度；载具车漆：清漆感（低粗糙度+探针反射），轮胎/塑料件粗糙度分区。
- 许可：CC0 贴图逐个登记 LICENSES.md；程序化贴图零许可成本优先。
- 验收：近距离截图墙面/路面/玻璃/车漆质感对照；包体增量在上限内。

### G3 光照、阴影、雾效、反射
- 太阳光：阴影分辨率/级联按画质档，阴影柔和度调优；黄昏低角度长影。
- 反射探针：广场、操场、停车场、主楼前等关键点布探针（Mobile 每 mesh 8 个上限内规划），玻璃与车漆吃探针反射。
- 雾与大气透视：深度雾参数按天气/时段，远山/远楼空气感；高度雾营造清晨氛围（Mobile 支持深度+高度雾）。
- 室内：LightmapGI 烘焙可行性验证（程序化生成场景烘焙流程成本）；不可行则探针+补光方案。烘焙需 RenderingDevice 硬件，CI/本地烘焙后随包发布，标准版可渲染烘焙光照图。
- 验收：同机位昼/昏/夜截图；阴影无明显锯齿爬行；帧率达标。

### G4 建筑立面细节密度
- 立面构件加密：窗框分格、空调外机、落水管、女儿墙压顶、入口雨棚、台阶扶手、招牌底板、墙面分缝/腰线、屋顶设备（水箱/光伏支架/排风）。
- 全部走 WB MultiMesh 批处理，控制新增实例数与 draw call（细节靠实例复用，不靠新材质）。
- 对照航拍/用户补充照片逐栋校准，先主楼+教学楼样板，用户确认后再全校推广（沿用 M4 样板流程）。
- 验收：样板楼近景截图对照航拍；实例数/draw call 增量记录。

### G5 夜景灯光 + 雨天湿地面
- 夜景：路灯光晕（Glow）+ 近处真光源池（已有路灯系统升级）、建筑窗户亮灯率与色温变化、校门/主楼招牌发光、车灯光束感。
- 雨天湿地面：地面材质动态降粗糙度+探针反射增强、覆盖层改反射感、水洼贴花（Decal）随机分布；雨丝与路灯光晕呼应。
- 验收：夜景/雨夜同机位截图；Glow 开关随画质档，低档关。

### G6 人物真实化配合
- 与在研真实人物（Quaternius CC0+校服重绘）衔接：人物材质 PBR 化（皮肤/校服粗糙度分区）、贴图规格高画质版 1024、阴影投射与接触感（脚下暗角贴花弥补无 SSAO）。
- 验收：人物近景截图；40 NPC 帧率达标。

### G7 性能与兼容回退（贯穿每阶段，收尾定版）
- 画质档位接入：高画质档启用全部 UE 风效果（Glow/FXAA/高阴影/探针全开），中档减项，低档关后期；自定义画质新增项（后期开关等）不破坏现有帧率五档与参数。
- 兼容矩阵验证：骁龙/天玑代表机型分档表更新（docs/compatibility.md），选包指引写入 Release 与游戏内更新弹窗。
- 回退演练：高画质版异常时标准版覆盖安装数据保留（同包名同签名）验证。

## 3. 验收标准（每阶段通用）

- **同机位截图**：主楼广场、教学楼、操场、夜景四机位，升级前后对照入 docs/，用户目检确认方向。
- **帧率**：Ace 5 高画质档目标稳定 60 帧（FPS 窗数据+发热观察，用户真机测）；中档机型（骁龙 7 系/天玑 8200 级）高画质版中档 45~60 帧；低端机走标准版不退步。
- **包体**：高画质版 APK 上限 150MB（现约 73.5MB，贴图增量受控）；标准版不因高画质工作涨包体。
- **兼容**：双变体同签名同包名可互相覆盖；minSdk31/target35/arm64/16KB 校验两变体全过；游戏内更新选对变体。
- **不破坏**：帧率五档、自定义画质、天气、昼夜、载具、NPC 等既有功能回归；headless 校验无错误。

## 4. 排期关系（与在研修复）

- 在研 v0.1.2（楼梯/视角/真实人物/直升机/汽车驾驶/NPC 扩展/音效/更新等）先完成发布，高画质不插队改共享文件（main.gd/wb.gd/settings.gd 均为协调 Agent 所有权）。
- G1 准备已在独立 worktree/分支 `hq/g1-prep` 先行（不碰 v0.1.2 在研文件），v0.1.2 发布后合并再接入 main.gd/weather.gd；G2~G7 排在其后。G2~G5 可与后续功能版并行分工，但材质/环境文件所有权先行划分，避免多 Agent 同改 wb.gd/main.gd。
- 每阶段一版递增版本号，Release 带更新说明与选包指引；不停止正在进行的构建。

## 5. 文档出处（本地官方文档 4.5）

- 渲染器对比/Forward+ 移动端优化差/Mobile 特性表/回退机制：`tutorials/rendering/renderers.rst`
- 渲染方法项目设置与实际值读取：`classes/class_projectsettings.rst`（rendering/renderer/rendering_method[.mobile]）、`RenderingServer.get_current_rendering_method()`
- 环境后期属性：`classes/class_environment.rst`；FXAA：`classes/class_viewport.rst` screen_space_aa
- 纹理压缩 ASTC/ETC2：`tutorials/assets_pipeline/importing_images.rst`

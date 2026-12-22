# 高画质 + 真实人物合并规划（UE 风 / GTA5 视觉方向）

> 状态：**用户已确认双 APK 变体方案，按本规划实施**（2026-12-22）。目标效果参照 GTA5：阳光通透、色彩饱和、立面细节密、地面材质真实、载具质感、昼夜光影；人物为 GTA5 式真实比例主角与 NPC，不要像素/Q 版。
> 前置：v0.1.2 已发布（真实人物 Quaternius 接入、Q 版备份可回滚）；本规划在其后推进，不与在研修复抢共享文件。
> 依据：`docs/high-quality-plan.md`（渲染选型与 G1~G7）、`~/workspace/caoxian-campus-reference/REALISTIC_CHARACTERS.md`（人物调研）、本地 Godot 4.5 官方文档。

## 0. 差距边界（如实标注）

- GTA5 是 RAGE 引擎 + 大团队资产量，手机跑不了原版规格；本项目目标是**视觉方向接近**：通透阳光、PBR 材质、密立面、夜景/湿地面氛围、真实比例人物，预期从「低多边形干净风」升到「半写实阳光校园」，与 GTA5 仍有明显差距，不夸大。
- Mobile（Vulkan）渲染器没有 SSAO/SSR/SDFGI/体积雾/TAA，用烘焙 AO、反射探针、湿地面低粗糙度、脚下接触暗角替代。
- 人物为半写实（Quaternius），非照片级；更写实走 MakeHuman 二期（见 §3.4）。

## 1. 双 APK 变体（已确认）

| 变体 | 渲染器 | 贴图 | 目标设备 |
|---|---|---|---|
| 标准版 | Compatibility（OpenGL ES 3.0） | ETC2 | 全部骁龙/天玑保底，不闪退 |
| 高画质版 | Mobile（Vulkan） | ASTC | Ace 5（骁龙 8 Gen 3）及中高端 |

- 同一代码、**同包名同签名**，可互相覆盖安装、数据保留；Release 并列双 APK 并写选包指引。
- CI 构建时切换 `rendering/renderer/rendering_method[.mobile]`（gl_compatibility ↔ mobile），不维护两份工程。
- 游戏内更新按当前变体选包（读 `RenderingServer.get_current_rendering_method()` 判定）；设置页显示当前变体与渲染器。
- 回退：Vulkan 驱动 bug 设备装标准版覆盖即可；`fallback_to_opengl3` 保持默认。
- **默认画质策略（用户定版）**：首次启动默认最高画质档——高画质版默认全开 UE 风效果，标准版默认其最高档；自动画质不做默认降级（自动档保留为手动选项）；用户觉得卡自己手动切换，设置页切换入口明显。

## 2. 高画质分阶段 G1~G7

- **G1 渲染切换 + 色调**：CI 双变体构建；高画质环境基线（ProceduralSky 阳光蓝天、环境光 Sky、Filmic/AgX 色调映射对比定版、曝光/饱和调至通透）。
- **G2 PBR 材质**：墙面/屋顶/路面/人行道/广场/跑道/草地 albedo+normal+roughness（程序化优先，CC0 贴图登记 LICENSES）；路面标线/井盖/斑马线贴图+Decal；玻璃低粗糙度+天空反射；车漆清漆感、轮胎分区。
- **G3 光照阴影雾反射**：太阳阴影级联/柔和度按档；广场/操场/停车场/主楼前反射探针；深度+高度雾大气透视；室内 LightmapGI 烘焙可行性验证，不可行则探针+补光。
- **G4 立面细节密度**：窗框分格/空调/落水管/雨棚/招牌/墙面分缝/屋顶设备，WB MultiMesh 批处理；先主楼+教学楼样板，用户确认再全校。
- **G5 夜景 + 湿地面**：路灯 Glow+真光源池升级、窗户亮灯色温、招牌发光、车灯；雨天地面降粗糙度+探针反射+水洼 Decal。
- **G6 人物配合**：见 §3。
- **G7 性能兼容定版**：画质档接入（高档全开 Glow/FXAA/高阴影/探针，中档减项，低档关后期）；兼容矩阵与选包指引；回退演练。

## 3. 真实人物替换（v0.1.2 已落地，本规划做高画质配合与深化）

### 3.1 选型与许可
- Quaternius Universal Base Characters + UAL1 动画库，**CC0 1.0**（许可文件 `assets/models/LICENSE-quaternius.txt` 随仓，LICENSES.md 登记）；男 1.82m/女 1.78m 正常比例，65 骨骼，43 动画（Walk/Jog/Sprint/Idle/Driving/Sitting/Talking）。
- 禁用：Mixamo、Ready Player Me（禁再分发）、Quaternius QAL 新包、KayKit 大头（与「不要 Q 版」冲突）。

### 3.2 校服适配（适配而非暴力移植）
- 贴图 UV 分区重绘：红白（红身白袖）、蓝黑（蓝身黑袖）、老师装三套；头发独立网格换色。
- 主角与 NPC 同模型，主角贴图高清、NPC 512 降级；动画速度与移动同步，走/跑/疾跑/跳/飞行/驾驶坐姿混合。
- 第一人称隐藏主角、驾驶人称继承、相机高度按真实身高。

### 3.3 NPC 扩展配合
- 情侣成对、老师、团体 2~4 人成群 + 头顶聊天气泡、雨天约 85~90% 打伞（极个别没伞随机、情侣共撑）、小动物点缀；数量随画质档。
- 性能：NPC 减面/贴图降级/远距动画降频，40 人同屏中低端可跑（低档 12 人）。

### 3.4 备份回滚与二期
- 旧 Q 版主角/NPC 已备份 `assets/backup/` + git tag `characters-q-v0.1.1`，设置一键回滚开关保留。
- MakeHuman/MPFB（CC0、最写实）评估为主角二期：单人高面可接受，需低面 proxy+绑骨+动画重定向流水线；先出主角对比截图由用户定夺，不阻塞本规划。

### 3.5 高画质人物配合（G6）
- 人物材质 PBR 化：皮肤/校服/头发粗糙度分区，高画质版贴图 1024、标准版 512。
- 阴影投射 + 脚下接触暗角贴花（补无 SSAO）；夜景路灯下人物受光自然。

## 4. 多 Agent 分工与文件所有权

| Agent | 职责 | 文件所有权（只写这些） |
|---|---|---|
| 总协调（本文档作者） | 规划、接口、集成、headless 校验、提交推送发版、三文件同步 | `docs/high-quality-characters-plan.md`、AGENTS/REQUIREMENTS/IMPLEMENTED/CHANGELOG/README |
| CI 双变体 Agent | 双变体构建、变体选包更新、CI 断言 | `.github/workflows/build-android.yml`、`export_presets.cfg`、`docs/ci-notes.md`、`scripts/systems/update_checker.gd` |
| 渲染/光影 Agent | G1 环境色调、G3 阴影雾探针、G5 夜景湿地面 | `scripts/world/main.gd`（环境段）、`scripts/systems/weather.gd`、新建 `scripts/systems/quality_env.gd` |
| 材质 Agent | G2 PBR 材质体系、地面细节、玻璃车漆 | `scripts/world/wb.gd`、`assets/textures/`（新增贴图） |
| 人物 Agent | G6 人物 PBR、接触暗角、动画/气泡/雨伞配合回归 | `scripts/systems/npc.gd`、`scripts/player/player.gd`（人物段） |
| 审查 Agent | 每阶段独立审查，问题入 `docs/code-review.md`，修复入 `docs/code-review-fixed.md` | 上述两文档 |

规则：子 Agent 不擅自 git 操作、不改他人文件；接口变更先报总协调；校验在项目副本目录做防 import 缓存冲突。

### 硬性开工检查项（用户强调，先读文档否则前面写的全废）
每个子 Agent 开工前**必须先读**，读完才许改代码：
1. `AGENTS.md`（协作规范、文件所有权、规格、目录规范）
2. `REQUIREMENTS.md`（用户全部要求，含第 55/56 条高画质与本规划）
3. `IMPLEMENTED.md`（已有实现与验证状态，禁止重复造轮子、禁止改坏已发布功能）
4. `docs/high-quality-plan.md` + 本规划文档
5. 本地 Godot 官方文档相关章节 `~/workspace/caoxian-campus-reference/godot-docs/`（渲染器/环境/材质/导出，先查 INDEX.md）
6. 自己负责文件的现有代码全文（理解已有实现再增量改，**禁止推倒重写**）
每阶段汇报必须注明依据的文档章节；未读文档的改动总协调有权退回。

## 5. 里程碑排期

1. **v0.2.0（G1+G6 起步）**：CI 双变体 + 高画质环境色调定版 + 人物 PBR/接触暗角；Release 双 APK 首发。
2. **v0.2.1（G2）**：PBR 材质与地面细节。
3. **v0.2.2（G3+G5）**：阴影雾探针、夜景湿地面。
4. **v0.2.3（G4）**：立面样板→全校（用户目检样板后推广）。
5. **v0.3.0（G7 定版）**：画质档接入、兼容矩阵、回退演练、MakeHuman 主角评估结论。
- 每版递增版本号、CHANGELOG 对应小节作 Release 说明、游戏内更新按变体选包；**不停止正在进行的构建**。

## 6. 每阶段验收

- **同机位截图**：主楼广场、教学楼、操场、夜景四机位升级前后对照入 `docs/`，用户目检。
- **帧率**：Ace 5 高画质档目标稳定 60 帧（真机 FPS 窗+发热，用户测）；中档机高画质版中档 45~60；标准版不退步。
- **包体**：高画质版 ≤150MB，标准版不因高画质涨包。
- **CI 断言**：双变体同包名同签名、minSdk31/target35/arm64/16KB 对齐、渲染方法与变体一致，全过才发。
- **不破坏**：帧率五档、自定义画质、天气、昼夜、载具、NPC、更新、日志回归；headless 无错误。
- 报告区分已验证/未验证，真机项如实标注待测。

## 7. 风险与回退

- Vulkan 驱动 bug（部分天玑/老骁龙）：标准版并列发布 + 选包指引 + 日志带渲染器/GPU 字段定位。
- 包体/帧率超标：贴图规格分级、探针数量上限、后期开关随档；超标先砍 G4 细节密度不砍帧率。
- 人物观感不满意：设置回滚 Q 版；或启动 MakeHuman 主角二期。
- 双变体维护成本：单代码构建时切换，禁止分叉工程。

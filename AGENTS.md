# AGENTS.md — 曹县校园探索项目协作规范

> 本文件是本仓库的开发总纲。规格变更、里程碑完成、用户新要求落地时，必须同步更新本文件，并在提交说明中注明。

## 1. 项目目标

- 曹县高级技工学校 **1:1 真实尺寸**（校园约 427×326m，占地 200 余亩）安卓校园探索游戏，Godot 4 开发。
- 自由探索 + 飞行模式 + 建筑可进入 + 学生路人 NPC。
- 后续可能转型 UE4：校园布局做成**引擎无关数据表**（`data/campus.json`），生成逻辑与数据分离，UE4 可直接读同一份数据重建（换算见 README「后续移植 UE4 说明」）。
- 先按已有卫星图/航拍视频素材交付可玩版，后续按用户补充的实景照片迭代校准。

## 2. 协作分工（多 Agent）

| 角色 | 职责 | 文件所有权 |
|---|---|---|
| 主 Agent | 只与用户交流、规划、委派、汇报，**不写代码** | — |
| 协调 Agent | 统筹集成、定接口、headless 校验、提交推送、里程碑汇报 | `scripts/world/main.gd`、`scripts/world/campus.gd`、`scripts/world/wb.gd`、`scripts/systems/settings.gd`、`scripts/ui/perf_overlay.gd`、`data/campus.json`、README/CHANGELOG/AGENTS.md |
| 子 Agent B | 玩家控制 + 触屏 UI + 设置页（帧率五档、画质低/中/高/自动/自定义、FPS 悬浮窗开关） | `scripts/player/player.gd`、`scripts/player/joystick.gd`、`scripts/ui/hud.gd`、`scripts/ui/settings_panel.gd`、`scripts/ui/map_panel.gd`、`scripts/ui/minimap.gd` |
| 子 Agent C | NPC 路人 + 建筑室内生成 | `scripts/systems/npc.gd`、`scripts/world/interior.gd`、`data/dialogue.json` |
| 子 Agent D | 云端构建 CI + 安卓导出预设 | `.github/workflows/build-android.yml`、`export_presets.cfg`、`docs/ci-notes.md` |
| 素材分析 Agent | 卫星图/航拍视频加密抽帧量算，产出建模参考 | 仓库外 `~/workspace/caoxian-campus-reference/REFERENCE.md`（副本 `docs/reference.md`） |
| 兼容研究 Agent | 芯片/系统/渲染兼容与性能分档研究 | 仓库外 `~/workspace/caoxian-campus-reference/COMPATIBILITY.md`（副本 `docs/compatibility.md`） |

文件所有权隔离：各 Agent 只写自己负责的文件，不改他人文件、不擅自 git 操作（由协调 Agent 统一提交）。接口先行：类名/函数签名/节点结构由协调 Agent 先定，子 Agent 按约定实现。

## 3. 里程碑与进度

- [x] **M1** 素材核对 + 真实尺寸（427×326m，19 个建筑/场地量算坐标表）
- [x] **M2** 公开仓库 + 引擎无关数据表 + Godot 工程骨架（数据驱动生成建筑/道路/操场/广场，headless 校验通过）
- [x] **M3** 玩家控制 + 建筑可进入 + 设置页 + 功能包（地图传送/导航、昼夜手电、拍照、小地图指南针、默认第三人称+校服换装、打卡、NPC 随机互动、小电车、天气五档）已集成，headless+截图校验通过，真机待测
- [ ] **M4** 精细化还原专项（用户反馈粗糙像塑料）：视觉样板已完成一轮（程序化纹理/配色去饱和/光照校准/立面分格/地标/地面道具），对照航拍迭代中；APK 发布前完成
- [ ] **M5** 云端构建工作流 + Release APK + 验证交付
  - 预研已完成待修正：D 的 workflow/preset（须按 COMPATIBILITY.md 升级 Godot ≥4.5 模板、minSdk=31、16KB 对齐校验）

分步推进：每步完成汇报，等用户确认再继续下一步，不一口气做完。

## 4. 关键规格

### 校园与玩法
- 真实比例：1 单位 = 1 米，不压缩地图；玩家身高约 1.7m，步行约 4.6m/s（可疾跑），飞行约 22m/s。
- 坐标约定：原点 = 校园中心，x 向东为正，z 向南为正（北 = -z），y 向上。方位以卫星图为准（校门南、操场东、宿舍北），教学/实训楼 1 号最靠南。
- 建筑数据表驱动：位置/尺寸/层数/颜色/名称集中在 `data/campus.json`，改布局不改代码。
- 建筑可进入：门洞、室内楼层、楼梯；教室课桌椅+黑板、宿舍床铺、食堂餐桌、场馆舞台座椅。
- 屋顶区分：教学/实训/宿舍深蓝坡屋顶；主楼/艺体楼/党校平顶（艺体楼带天窗、竖条窗）；食堂浅色平顶。
- 地标三件套：主楼顶红字「自立自强 拼搏奉献」+ 校徽、校门塔楼竖字 + 红色石碑、操场看台舞台奥运五环墙。
- 载具小电车：快捷按钮在玩家身旁生成（已有则移至身旁不堆积），靠近约2.5m显示「驾驶」，第三人称跟随、摇杆油门/刹车/转向、最高约40km/h、倒车低速、倾斜转弯、车灯可开关、「下车」退出；与建筑/围墙/树木碰撞减速不穿墙，驾驶与飞行互斥。
- NPC 校服：红白、蓝黑两套为主，在广场/主干道/操场巡逻走动。随机约 20~30% 可互动（头顶「!」），靠近对话、台词池 `data/dialogue.json` 结合天气/地点、停下转身、60 秒冷却。
- 地图传送：真实比例地图读 `campus.json` 绘制，点选建筑/场地传送到入口前空地或导航指引（箭头+距离）；驾驶中传送先下车且电车一并到身旁，飞行中传送落回地面。
- 昼夜：清晨/正午/黄昏/夜晚预设+自动流逝，夜晚路灯与窗户亮灯、玩家手电；拍照隐藏 UI 存 `user://photos/`（存相册下期）；小地图+指南针；打卡 10 点进度保存。
- 视角：默认第三人称（SpringArm 防穿墙、室内拉近），可切第一人称并持久化；校服红白/蓝黑切换。
- 下期路线图：操场跑圈计时、篮球投篮小游戏、上下课铃声与作息表、季节切换、主楼电梯与天台、拍照存安卓相册。

### 系统与处理器适配
- 适配范围：骁龙 + 天玑芯片，Android 12~17；**minSdk = 31，targetSdk = 36**（跟随 Godot 当前稳定模板 android-36 + NDK 29，不手动改 37）。
- 只构建 **arm64-v8a**；渲染器 **Compatibility（OpenGL ES 3.0）** 默认出货，Mobile（Vulkan）仅实验。
- 纹理压缩 **ETC2**（ASTC 在 Compatibility 下禁用）。
- **16KB page size**：用 Godot ≥4.5 导出模板（NDK r28+），CI 强制校验 ELF 对齐（llvm-objdump LOAD align 2**14、zipalign -P 16），不合格构建失败。
- 目标真机：一加 Ace 5（PKG110，Android 17，arm64）。

### 画质与帧率设置
- 帧率五档：30/45/60/90/120，默认 60；按屏幕刷新率提示，90/120 档注明发热耗电；物理 tick 固定 60 + 物理插值。
- 画质：低/中/高/自动（按 GPU 推荐）/自定义，切换即时生效不重启，持久化保存。
- 自定义逐项：渲染缩放 50%~100%（步进 5%）、阴影 关/低/高、路人数量 0~60、抗锯齿 关/FXAA/MSAA 2x/MSAA 4x、可视距离 150~600m、树木密度 0%~100%、贴图质量 低/中/高（mipmap bias 运行时生效）。预设档位本质是给这些参数赋一组值，改任一项自动切自定义。
- 天气系统：大晴天/多云/雨天/下雪/打雷五档，设置页+游戏内快捷按钮切换，平滑过渡约3秒，默认大晴天持久化；雨雪粒子随画质档位缩放（低档关粒子只留雾效），打雷含闪电闪烁+程序化生成雷声，积雪/湿地面用覆盖层表现。
- FPS 性能悬浮窗：FPS/帧时间/1% low、档位、draw calls、节点数、内存/显存、GPU 名称、玩家坐标；默认关，设置/F3 开关，0.5s 刷新，状态持久化。

### 版本与发布
- 版本号从 **0.1.0** 开始，每发布一版递增，同步 CHANGELOG（Release 说明取对应小节）。
- 公开仓库 `hhhmb763-collab/caoxian-campus-explore`，GitHub Actions 云端构建 APK，推 tag 自动发布 Release（文件名带版本号）；本地不构建 APK（费存储），只做 headless 校验。
- **不要停止正在进行的构建**；签名 keystore 只存仓库 Secrets，绝不入库。

## 5. 开发约定

- 程序化生成是兜底与主干：建筑/校园布局必须代码生成保证真实尺寸。现成模型只用于道具类（电动车/树木/家具/篮球架等），且仅在调研确认许可清晰（CC0/宽松许可）、glTF/GLB 兼容、面数与包体可控后逐个适配，仓库加 LICENSES/署名文件；未验证的不要集成，不全量暴力移植。调研见仓库外 `~/workspace/caoxian-campus-reference/ASSETS.md`。
- 纯代码程序化生成校园，不依赖美术资源文件（道具模型除外，见上）；静态场景用 MultiMesh 批处理合批，控制节点数，目标中端手机流畅。
- 先本地 headless 校验（脚本语法/场景加载）再推送，减少 CI 往返；校验在项目副本目录做，避免与并行 Agent 的 import 缓存冲突。
- GDScript 注意类型推断坑：循环变量参与运算时给变量加显式类型。
- 报告区分**已验证 / 未验证**：真机手感、触屏多点、帧率表现须用户真机测，未测不宣称已实测。
- 中文楼名牌/招牌用系统字体（Noto Sans CJK SC 等 fallback），不打包字体文件。

## 6. 目录规范（后续 Agent 严格遵守）

```
scenes/            主场景（main.tscn）
scripts/player/    玩家控制、虚拟摇杆
scripts/ui/        HUD、设置页、地图、小地图、FPS 悬浮窗
scripts/world/     主集成、校园生成、批处理建模、室内、地标
scripts/systems/   天气、载具、NPC、设置数据
data/              campus.json、dialogue.json 等数据（引擎无关）
assets/models/     现成 GLB 模型；assets/textures/ 贴图；assets/audio/ 音频
docs/              reference/compatibility/assets/ci-notes 与截图
根目录只留：project.godot、export_presets.cfg、icon.svg、README.md、AGENTS.md、REQUIREMENTS.md、IMPLEMENTED.md、CHANGELOG.md、LICENSES.md、.gitignore
```
新文件按职责归入对应目录，命名 snake_case；移动文件用 `git mv` 保历史并同步更新引用路径。

## 7. 更新规则

- 规格变更、里程碑完成、用户新要求落地时，同步更新本文件对应章节与第 3 节勾选状态，提交说明注明「更新 AGENTS.md」。
- **三文件同步**：用户新要求先记 `REQUIREMENTS.md`，实现后更新 `IMPLEMENTED.md`（实现方式/验证情况/所在文件，不得把未做的写成已做）与本文件进度，三文件随代码提交同步。
- 素材/兼容/模型参考文档更新后，同步副本到 `docs/reference.md`、`docs/compatibility.md`、`docs/assets.md`。
- **官方文档审计**：新写代码前先查 Godot 官方文档对应章节（docs.godotengine.org）；审计报告（仓库外 `DOCS_AUDIT.md`）出来后逐条落实（错误必修、风险评估后修），修复情况记录到 `IMPLEMENTED.md`；本地 4.4.1 与 CI ≥4.5 模板 API 差异以 CI 构建版本为准校验。

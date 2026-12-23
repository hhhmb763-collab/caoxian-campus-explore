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
- [x] **M4** 精细化全校推广 + 官方文档审计修复（错误 4/5/6/7/8/9/10/11/12/13 已修）+ Kenney 家具/角色模型 + 日志上传集成；headless+截图校验通过，真机待测
- [x] **v0.1.1** 真机反馈修复：楼梯穿模、电车视角、120 帧、主角走路动画（CR-66~69）
- [x] **v0.1.2** 直升机、路灯完善、真实人物（先备份 Q 版可回滚）、复位按钮、看台移对面、性能优化（不降画质）、宿舍间距校准、NPC 情侣/老师/动物/成群气泡、停车场汽车驾驶
- [x] **半写实视觉（2026-12-23 定版，覆盖 UE风/GTA5/照片级目标）** 唯一依据 `docs/semi-realistic-plan.md`（旧高画质规划作废）：G0 审计+主楼/道路/树木三样板用户确认后 G1~G7 全校推广完成，8 机位对比 `docs/semi_after_*.png` vs `docs/semi_baseline_*.png`；双变体与默认最高画质保留
- [x] **v0.3.1 单包+Blender精细版**：单APK默认标准版/设置切精细版重启、Blender 43件全资产精细建模（建筑16+载具3+道具24，Actions matrix并行、每件预览图）、楼梯系统重做114/114、室内剔除性能优化；真机待测
- [x] **v0.3.0 大版本**：半写实 G1–G7 + 原 v0.2.1 功能修复（主界面/后台恢复/诊断/任务/多线程下载/脚陷地）+ 联机（服务器 godot.700370.xyz 状态页、主界面入口、远程同步、断线重连）+ NPC 智能（路径/避让/时段/楼梯/天气行为）同版双 APK 发布；真机未测（帧率/联机双人/天玑）
- [x] **高画质+真实人物（UE风/GTA5方向，历史目标已由半写实覆盖）** 用户已确认双 APK 变体方案，合并规划 `docs/high-quality-characters-plan.md`，v0.2.0 双变体已发布（标准 81,647,826B / HQ 81,647,886B，CI 2m12s，CR-86 导入挂起已修），标准 Compatibility 保底/高画质 Mobile Vulkan 同包名同签名，Ace5 高画质 60 帧、包体≤150MB；真实人物 Quaternius CC0 已于 v0.1.2 接入（Q 版备份可回滚），MakeHuman 主角二期评估
- [x] **M5** 云端构建工作流 + Release APK：Godot 4.5.1+Gradle、minSdk31/target35、16KB 断言、日志密钥注入、**缓存构建工具**（Godot 引擎/模板、Android SDK/NDK、Gradle、导入缓存，key 按工具版本+配置哈希，首次慢后续快）；代码审查 CR-01~CR-44 修复（见 docs/code-review-fixed.md），真机待测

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
- 适配范围：骁龙 + 天玑芯片，Android 12~17；**minSdk = 31，targetSdk = 35**（M4 审计定版：钉死 Godot 4.5.1 + Gradle 构建使 min/target 真正落地；此前 target36 系串版已修正，安卓 17 设备运行 target35 正常）。
- 只构建 **arm64-v8a**；渲染器 **Compatibility（OpenGL ES 3.0）** 默认出货，Mobile（Vulkan）仅实验。
- 纹理压缩 **ETC2**（ASTC 在 Compatibility 下禁用）。
- **16KB page size**：用 Godot 4.5.1 导出模板（NDK r28b），CI 强制校验 ELF 对齐（llvm-objdump LOAD align 2**14、zipalign -P 16），不合格构建失败。
- 目标真机：一加 Ace 5（PKG110，Android 17，arm64）。

### 画质与帧率设置
- 帧率五档：30/45/60/90/120，默认 60；按屏幕刷新率提示，90/120 档注明发热耗电；物理 tick 固定 60 + 物理插值。
- 画质：低/中/高/自动（按 GPU 推荐）/自定义，切换即时生效不重启，持久化保存。
- 自定义逐项：渲染缩放 50%~100%（步进 5%）、阴影 关/低/高、路人数量 0~60、抗锯齿 关/MSAA 2x/MSAA 4x（FXAA 在 Compatibility 下官方不支持，审计后移除）、可视距离 150~600m、树木密度 0%~100%、贴图质量 低/中/高（mipmap bias 运行时生效）。预设档位本质是给这些参数赋一组值，改任一项自动切自定义。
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
根目录只留：project.godot、export_presets.cfg、icon.svg、README.md、AGENTS.md、REQUIREMENTS.md、IMPLEMENTED.md、CHANGELOG.md、LICENSES.md、v<版本号>-预发布.md、.gitignore
```
新文件按职责归入对应目录，命名 snake_case；移动文件用 `git mv` 保历史并同步更新引用路径。

## 7. 更新规则

- 规格变更、里程碑完成、用户新要求落地时，同步更新本文件对应章节与第 3 节勾选状态，提交说明注明「更新 AGENTS.md」。
- **三文件同步**：用户新要求先记 `REQUIREMENTS.md`，实现后更新 `IMPLEMENTED.md`（实现方式/验证情况/所在文件，不得把未做的写成已做）与本文件进度，三文件随代码提交同步。
- 素材/兼容/模型参考文档更新后，同步副本到 `docs/reference.md`、`docs/compatibility.md`、`docs/assets.md`。
- **官方文档审计**：新写代码前先查 Godot 官方文档对应章节（docs.godotengine.org）；审计报告（仓库外 `~/workspace/caoxian-campus-reference/DOCS_AUDIT.md`，错误13/风险10/优化7）已逐条落实：触屏三件套、载具碰撞、FXAA、性能窗、雷雨雨量已修（见 IMPLEMENTED.md）；导出定版方案 M5 落地。本地官方文档库 `~/workspace/caoxian-campus-reference/godot-docs/`（4.4/4.5 双版本，INDEX.md 检索法），写代码前优先查本地文档；本地 4.4.1 与 CI 4.5.1 模板 API 差异以 CI 构建版本为准校验。

## 8. 规范化（后续所有 Agent 遵守，方便维护开发）

- **目录规范**：见第 6 节，新文件按职责归位，根目录只留核心文件；移动用 `git mv` 并同步引用。
- **命名约定**：文件/目录 snake_case；类名 PascalCase 且避免通用名冲突；信号过去式；常量 UPPER_SNAKE；私有变量/函数 `_` 前缀。
- **代码风格**：GDScript 尽量静态类型标注（变量/参数/返回值），循环变量参与运算加显式类型防推断坑；文件头注释说明职责与接口；关键逻辑注释写「为什么」不写「是什么」；不留调试 print（校验日志加模块前缀）。
- **文档三件套同步**：用户新要求先记 `REQUIREMENTS.md`，实现后更新 `IMPLEMENTED.md` 与本文件进度，三文件随代码同提交；未做/未验证如实标注。
- **查官方文档后写代码**：新 API/新领域先查本地文档库 `~/workspace/caoxian-campus-reference/godot-docs/` 对应版本章节，审计问题逐条落实并记录。
- **提交信息规范**：`M<里程碑> <一句话内容>，更新 AGENTS/REQUIREMENTS/IMPLEMENTED`；一提交一主题，不混入无关改动；密钥/本地配置绝不入库。
- **版本号与 CHANGELOG**：从 0.1.0 起每发布递增，`project.godot config/version`、export_presets version/name、CHANGELOG 对应小节三处同步。
- **发布流程**：推 tag → GitHub Actions 云端构建（Godot 4.5.1+Gradle、arm64、minSdk31/target35）→ CI 校验门禁（sdkVersion/targetSdkVersion、16KB ELF 对齐、zipalign -P 16、包内含 log_config.cfg）→ Release 说明取 CHANGELOG 对应小节、APK 文件名带版本号；不停止正在进行的构建。
- **测试校验清单**：headless import+运行无脚本错误 → 关键视角截图目检 → 性能数据（节点/draw call）记录 → 真机待测项在 IMPLEMENTED.md 标注，未测不宣称已测。
- **现成资产许可登记**：只用 CC0/宽松许可单个模型，入仓前验证导入与尺寸，`LICENSES.md` 逐个登记来源/许可/缩放；QAL 等禁再分发资产不入仓。
- **日志上报**：日志中心应用「曹县校园探索」（包名 io.github.hhhmb763.caoxiancampus），密钥只存仓库 Secrets `LOG_CENTER_KEY`，CI 注入 `log_config.cfg`（已 gitignore），代码不硬编码；本地无密钥自动禁用。设置页可关错误自动上报，手动反馈附坐标/画质/帧率/天气/设备/版本/session_id，无网离线队列补传，不传隐私。
- **代码审查闭环**：每里程碑由独立审查 Agent 产出审查报告，整理入库 `docs/code-review.md`（错误清单）；逐条修复后编写 `docs/code-review-fixed.md`（或同文件状态列）记录每条已修复+验证方式+验证结果（headless/截图/真机待测如实标注）；未修复注明原因与排期。审查→修复→验证记录闭环后才算里程碑完成。
- **预版本号排队（2026-12-23 用户定版）**：新要求先写入根目录当前预发布文件（按真实版本号命名，如 `v0.3.0-预发布.md`）排队，不要说完立马做；按文件优先级一点点完成，完成后勾选并注明完成版本；发版后该文件归档 docs/archive/，下一版新建对应版本文件。已在做的半写实/功能修复/联机集成继续。
- **建模必发图（2026-12-23 用户定版）**：每个 Blender 建模产出必须附渲染预览图汇报给用户确认，未发图不算完成；替换类建模还要附与现有程序化版同机位对比图，用户确认更好才推广。

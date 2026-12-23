# 代码审查报告（CODE_REVIEW）

> 审查日期：2026-12-22。审查 Agent 独立只读审查，未改游戏代码；本报告交协调 Agent 逐条修复，修复后另写已修复验证文档。
> 基线：开始时 HEAD `5df23ec` + 未提交改动；审查期间开发 Agent 将该批改动提交为 `8aeba9e8654dcc1186c49fce9f1a4ce3003bb894`，结束复核时工作区仅剩未跟踪 `.github/`。下述行号以 `8aeba9e` 工作区文件为准（GDScript 17 文件约 6957 行）。
> 依据：`AGENTS.md`、`REQUIREMENTS.md`、`IMPLEMENTED.md`、本地官方文档 `godot-docs/`（4.4/4.5）、已有审计 `DOCS_AUDIT.md`（旧问题只复核状态，不重复展开）。
> 方法：三路并行分模块审查（玩家/UI/设置；世界/天气/载具/NPC/数据；日志/CI/许可/文档/安全）+ 坐标类结论脚本计算核对 + 关键证据抽查。未运行游戏、未真机验证；涉及真机的结论标注待测。

## 结论先行

**阻断 4 项、错误 13 项、风险 27 项、优化 21 项（CR-01~CR-65）。** 最严重的不是代码风格，而是三处「已宣称功能实际不可用」和一处发布链未落地：

1. **所有建筑主入口被玻璃门碰撞封死**（CR-01），「建筑可进入」实际走不进去，室内截图是传送拍的。
2. **远离原点的建筑室内家具整批不可见**（CR-02），只剩隐形碰撞。
3. **日志上传端到端断链**（CR-03）：CI 未注入密钥、preset 未开 INTERNET、workflow 未入库。
4. **CI/导出与定版规格不一致**（CR-04，旧 A1/A2 未修）：仍 Godot 4.4.1 + 非 Gradle，minSdk31/target35/16KB 均未落地。

旧审计（DOCS_AUDIT）复核：E1/E3/E4/E7/E10 已修；E5/E6/E8/R4/R5/R6 部分修；R2/R3/R8/R9/R10/A1/A2/A3 未修（A3 已如实标注下期）。详见第 6 节。

---

## 1. 阻断（功能整体失效 / 发布阻断）

### CR-01 所有建筑主入口被玻璃门碰撞封死
- 位置：`scripts/world/campus.gd:345-350` 首层正面留 5m 门洞；`campus.gd:467-469` 5 扇玻璃门 `collide=true`，宽 0.95m、间距 1.05m，缝隙仅 0.1m；`campus.gd:471-474` 食堂/场馆侧门是贴在整墙上的视觉门扇，墙后无洞；主楼幕墙底部石材带横跨门洞 `scripts/world/landmarks.gd:78`（无碰撞，视觉挡腿）。
- 影响：玩家半径 0.35m 无法穿过 0.1m 缝隙；窗后整墙、屋顶有碰撞，室内只能传送进入。直接违背需求 #2 与 IMPLEMENTED「建筑可进入已验证」。
- 建议：玻璃门改 `collide=false` 或只留两侧固定扇、中央留 ≥1.6m 通道；侧门开洞或删视觉门；IMPLEMENTED 修正验证口径。
- 验证：headless 脚本把玩家放每栋楼门前 3m 朝门走 3 秒，断言进入室内范围，14 栋全测。

### CR-02 远建筑室内家具整批不可见（visibility_range 按节点原点计距）
- 位置：`scripts/world/interior.gd:902-907` 家具根节点在世界原点；`interior.gd:1034-1040` 每栋家具 MultiMeshInstance3D 未设 position（原点即世界原点）却设 `visibility_range_end=150`。
- 依据：官方 `godot-docs/4.4/tutorials/3d/visibility_ranges.rst`：End 按相机到实例 origin 距离判定，与 custom_aabb 无关。党校宿舍距原点约 190m、职高宿舍约 216m、男生宿舍约 168m、实训楼1 约 168m，玩家站室内相机距原点 >170m，课桌/上下铺整批消失只剩碰撞。
- 建议：MMI position 设为该栋中心、custom_aabb 改相对坐标；或去掉 visibility_range 只靠 custom_aabb 视锥剔除。
- 验证：传送到职高宿舍室内截图 + 家具批次 visible 断言。

### CR-03 日志上传端到端未接通
- 位置：`.github/workflows/build-android.yml` 全文无 `LOG_CENTER_KEY`/`log_config.cfg` 步骤；`export_presets.cfg:90-91` `permissions/internet=false` 且 custom_permissions 空；`.github/` 未入库 push 不触发构建；`scripts/systems/log_center.gd:41,78-101` 无密钥整模块禁用（设计正确）。
- 影响：三重断点任一存在上报即为零；`AGENTS.md:115` 现行时态写「CI 注入 log_config.cfg」与事实不符，REQUIREMENTS #28「已实现」偏乐观。
- 建议：M5 一并落地——workflow 由 Secrets 生成 `log_config.cfg`（失败即构建失败不静默）、preset 开 INTERNET、workflow 入库；落地前文档改将来时。
- 验证：CI 日志确认注入；`aapt2 dump permissions` 含 INTERNET；APK 内含 `log_config.cfg`（见 CR-40）；真机手动上传收到服务端回执。

### CR-04 CI/preset 与定版规格不一致（旧 A1/A2 未修）
- 位置：`.github/workflows/build-android.yml:29-30,128` 钉 Godot 4.4.1、无 NDK/CMake；`export_presets.cfg:39-46` `use_gradle_build=false` 且 min/target 留空；仓库无 `android/` Gradle 模板；`project.godot:17` features 仍 4.4。对照 `AGENTS.md:54,57` 定版 Godot 4.5.1+Gradle+min31/target35+NDK r28b。
- 依据：官方 `godot-docs/4.5/classes/class_editorexportplatformandroid.rst`：min/target 仅 Gradle 构建使用；4.5 导出需 JDK17+platform35+build-tools 35.0.0+NDK r28b+CMake 3.10.2。
- 影响：出包实际 min/target 为 4.4 模板默认值，不符 Android 12 起要求，16KB 页设备可能无法运行；4.4.1 无 Logger API，自动错误捕获在出货包不存在（CR-38）。
- 建议：按定版一次性升级引擎+模板、Android Gradle 模板入仓、preset 填 min31/target35、CI 装 NDK/CMake、project features 随 4.5 更新。
- 验证：`aapt2 dump badging` 断言 sdkVersion 31/targetSdkVersion 35；ELF LOAD align ≥2**14；`zipalign -c -P 16` 通过；任一不符 CI 失败。

---

## 2. 错误（逻辑错误 / 数据丢失 / 实质风险）

### CR-05 模态隔离只挡触屏，键盘全绕过；地图可叠在设置之上
- 位置：`scripts/player/player.gd:138-146,175-191,209-217` 键盘轮询与 F/空格不查模态；`scripts/ui/hud.gd:145-151` `set_input_enabled(false)` 只关摇杆/按钮；驾驶 `scripts/systems/vehicle.gd:308-312` 同理。叠层：设置 layer20（`settings_panel.gd:55`）、地图 layer25 且按钮常驻（`map_panel.gd:34,280-291`），M 键（`map_panel.gd:64-66`）可在设置之上开地图。
- 建议：Player/Vehicle 加 `input_enabled` 开关，键盘路径先查；模态统一管理（开一关一或按钮互斥）。依据 `godot-docs/4.5/tutorials/inputs/inputevent.rst` 传播顺序。
- 验证：开设置按 WASD/F/空格/M，玩家坐标/飞行不变；设置打开点地图无反应或先关设置。

### CR-06 安卓返回键直接退出游戏
- 位置：`project.godot` 无 `application/config/quit_on_go_back=false`（官方默认 true，`godot-docs/4.5/classes/class_projectsettings.rst`）；全仓无 `NOTIFICATION_WM_GO_BACK_REQUEST` 处理；设置/地图只处理 KEY_ESCAPE（`settings_panel.gd:85-90`、`map_panel.gd:67-69`），安卓返回键不等于 Escape。依据 `godot-docs/4.5/tutorials/inputs/handling_quit_requests.rst`。
- 建议：`quit_on_go_back=false` + 主场景处理 GO_BACK：依次关地图→设置→对话→都关才退出（或二次确认）。
- 验证：真机游戏内/设置/地图分别按返回键，不误退。

### CR-07 「校服」按钮压在摇杆上（720 高画布）
- 位置：摇杆 `hud.gd:182-185` 左下 36..256 × 底-256..底-36，720 高时圆心 (146,574) 半径 110；校服按钮 `main.gd:624-626` 固定 (16,484) 88×48、layer11 高于 HUD layer10，右下角距摇杆圆心约 60px 在底盘圆内。画布高 <788 都重叠，16:9 真机恰 720。
- 影响：视觉重叠，摇杆左上触摸被校服按钮偷走，推左上斜向易误触换装。同类：性能窗 `perf_overlay.gd:17-18` 与对话按钮 `main.gd:848` 右上重叠约 34px。
- 建议：左侧按钮列上移/改右列或按画布高动态排布避让摇杆矩形。
- 验证：1280×720 截图目检无重叠；真机推摇杆左上不触发换装。

### CR-08 下车后玩家朝向与内部 `_yaw` 不同步
- 位置：`vehicle.gd:257` 下车直写 `_player.rotation.y`，但移动/视角用内部 `_yaw`（`player.gd:34,122-125,194-195`），无公开 set_yaw 接口；`setup()` 是唯一同步入口（`player.gd:68-71,113`）。
- 影响：下车移动方向按上车前朝向、画面朝车头，第一次拖视角跳变。
- 建议：Player 加 `set_yaw_deg()` 同步 `_yaw`+旋转，下车/传送统一走它，禁外部直写 rotation.y。
- 验证：面北上车转弯面东下车，前推摇杆向东、拖视角无跳变。

### CR-09 驾驶时玩家本体留在上车点，天气/打卡/位置/对话用旧坐标
- 位置：`vehicle.gd:223-236` 上车只隐藏+停物理不跟随；`main.gd:232` 雨雪跟随 `_player`、`main.gd:418-432` 地点名、`main.gd:813-819` 打卡、`main.gd:923-939` 对话距离全读 `_player.global_position`。
- 影响：骑远 55m 后雨雪不跟随、经过打卡点不打卡、地点名冻结、对话按上车点判距。
- 建议：驾驶中每物理帧同步玩家位置到电车（碰撞已禁用），或抽 `effective_pos()` 共用。
- 验证：雨天骑 100m 雨幕跟随；骑过打卡点进度 +1。

### CR-10 电车车灯朝后照
- 位置：`vehicle.gd:129-131` 车头朝 -Z、灯在 z=-0.68，但 `rotation_degrees=(-8,180,0)`；SpotLight3D 沿 -Z 发光，绕 Y 转 180° 后朝 +Z 车尾。
- 建议：去掉 Y 旋转只留俯角。验证：夜晚开灯光斑在车头前方。

### CR-11 树木/路灯种进建筑、球场、跑道、看台、道路中央
- 位置：`main.gd:152-162` 树位硬编码、`main.gd:494-503` 路灯阵列。脚本核对：树 (85,-132) 在男生宿舍内；x=85 列 4 棵在篮球场、9 棵在操场（含看台座位区）；z=-97 行 5 棵在篮球场、z=120 行 4 棵在操场；x=-12/x=78 列在道路中央。路灯 (-76,-140) 在食堂内、(73,-140) 在男生宿舍内、z=-99 行 3 盏在篮球场。树干带碰撞（`main.gd:191-195`）。
- 建议：生成前用 `Campus.buildings()/areas()` AABB 剔除留边距，或改手工点位表。
- 验证：脚本断言全部树/灯点不在建筑与场地 AABB 内。

### CR-12 停车场两套车重叠同一车位
- 位置：`campus.gd:168-177` 程序化 16 辆与 `main.gd:197-217` Kenney 轿车 4 辆几乎同坐标叠放；程序化车轮 `WB.cyl(...,yaw=PI/2)` 圆柱轴仍竖直是贴地圆盘（`campus.gd:177`，`wb.gd:59-60` 只绕 Y 转）。
- 建议：二选一，保留 Kenney 则删程序化车身或错开车位。验证：停车场俯拍截图。

### CR-13 日志在途批次以条数记账，发送期间队列改动会误删未发日志
- 位置：`log_center.gd:66` `_in_flight` 为计数；`280-318` 入队溢出丢弃/头部裁剪；`368-402` 完成时 `remove_at(0)`×sent。
- 证据：发送期间新日志触发 500 条/256KB 上限，丢弃可删队首在途条目；完成回调仍按原 sent 数删队首，把未发送条目一并删。去重合并改的也可能是已序列化条目，repeat_count 增量丢失。
- 建议：条目加唯一 id，在途保存 id 集合按 id 删除；裁剪跳过在途条目。
- 验证：假服务器延迟响应期间灌 >500 条，断言未发不误删。

### CR-14 手动上传反馈状态机死角：永久「正在上传」或假报成功
- 位置：`log_center.gd:171-188,336-402`；`settings_panel.gd:208-222`。
- 证据：① 已 `_auth_failed` 后再点上传，`_try_flush` 直接返回无信号，UI 永久「正在上传…」标记不清；② `request()` 非 OK 只排退避不清标记不发失败；③ 反馈条目在 100 条批次之后时，在途批次成功即报「已上传」，反馈条目可能仍在队列。
- 建议：manual 标记绑定反馈条目 id，确认删除才发成功；失败路径立即发信号清标记。
- 验证：模拟 401 后再点、队列 >100 条点上传、断网点上传，UI 与真实送达一致。

### CR-15 隐私表述过强：默认开+启动日志+持久安装 ID，关开关不清队列
- 位置：`log_center.gd:65,99-100,126-131,156-162,190-208,492-502`；`settings_panel.gd:411-436`；`AGENTS.md:115`。
- 证据：默认开且每次启动发 info「游戏启动」；每条带持久随机安装 ID 哈希（跨会话可关联）、设备型号、OS、时间戳，反馈另带坐标；设置页隐私说明未提持久 ID 与启动日志。关开关只停新入队，已排队仍发出；手动上传整队发出未说明。队列与设备 ID 明文存 user://。
- 建议：文案如实描述；考虑首次告知或默认仅错误；关开关清队列；手动上传提示附带待传条数。
- 验证：关开关后假服务器断言零请求（含积压）；文案与字段逐项对齐。

### CR-16 客户端密钥可从 APK 提取，URL 可降级明文
- 位置：`log_center.gd:40-41,356-362,472-485`。
- 证据：密钥经 `res://log_config.cfg` 打进公开 Release APK 可解包提取（Secrets 只防仓库泄漏）；`_load_config` 接受任意 url 不校验 scheme/域名，改 http 则 Bearer 明文发送；环境变量可覆盖密钥。
- 建议：服务端密钥限定仅 ingest、限流异常检测、可轮换吊销；客户端强制 https+域名白名单否则禁用。
- 验证：服务端确认密钥权限与限流；cfg 填 http 时拒绝发送。

### CR-17 tag 发布允许临时签名，签名密码 sed 落盘工作区
- 位置：`.github/workflows/build-android.yml:150-198,231-252,263-265,340-361`。
- 证据：无签名 Secrets 时临时生成 keystore，tag 仅 warning 仍发 Release（每版签名不同无法覆盖升级）；密码经 GITHUB_ENV 暴露后续全部步骤并 sed 写入工作区 `export_presets.cfg`，与官方环境变量覆盖重复。
- 建议：tag 缺签名 Secrets 直接失败；去 sed 仅用 `GODOT_ANDROID_KEYSTORE_RELEASE_*`；密码只注入导出步骤。
- 验证：无 Secrets 打 tag 应红；构建后工作区 grep 不到密码。

---

## 3. 风险（可靠性 / 一致性 / 体验明显不对）

### CR-18 触屏无疾跑入口
疾跑仅 `KEY_SHIFT`（`player.gd:191,200-202`），HUD 无疾跑钮（`hud.gd:192-203`），提示文案还写「Shift 疾跑」（`hud.gd:233`）。真机步行恒 4.6m/s、飞行恒 22m/s，427m 横穿慢一倍。建议摇杆推满（>0.92）自动疾跑或加切换钮，文案按平台区分。验证真机推满测速。

### CR-19 地图点击靠 300ms 时间窗去重，按下即选
`map_panel.gd:437-447` 同时处理触摸与模拟鼠标不查 `DEVICE_ID_EMULATION`，靠 `178-184` 300ms/24px 去重（旧优化#7 未落实，其余三处已改 device 去重）；pressed 即触发无拖动取消，双指先后点不同建筑会改选。建议鼠标分支忽略模拟 device 后删时间窗，或 release 位移<阈值才算点击。依据 `godot-docs/4.5/classes/class_inputevent.rst`。验证真机连点/双指/滑动松手。

### CR-20 PerfOverlay 构建时机不一致，bind 顺序脆弱，样本陈旧
其余面板 `_init` 建 UI，唯 `perf_overlay.gd:13-36` 在 `_ready` 建且末尾 `visible=false`；`bind()`（`:38-41`）若 add_child 前调用会被 `_ready` 覆盖，`bind(p,null)` 空引用崩（同类 bind 都有判空）。当前 main 先 add 后 bind 未触发。隐藏期间 `_frame_ms` 不采样不清（`:53-58`），重开混入旧帧。建议 UI 移 `_init`、bind 判空、显示时清样本。

### CR-21 设置存档非法值不收敛
`settings.gd:40` weather 无白名单（旧 R5 仍在），非法值面板显示回退「大晴天」但存档仍非法、天气静默不切换（`weather.gd:81-82`）；`settings.gd:46` aa_mode clamp 0..3，旧值 3 不收敛原样存回；`apply:150` texture_quality 作下标未 clamp，直接赋值可越界，`quality_label:153` 同理。建议 load 白名单回退、aa 统一 clamp 0..2、索引前 clamp。验证手写坏 cfg 启动断言回退不报错。

### CR-22 `setup()` 语义过载：传送即改重生点且不清状态
`player.gd:68-71` setup 同时写 `_spawn_pos`，地图传送走 setup（`main.gd:760`），此后掉出世界重生到上次传送点；`_respawn:107-115` 不清升降/跳跃缓冲/coyote/flying。建议拆 `teleport()` 与 `setup()` 或注释明示，_respawn 清输入状态。

### CR-23 道路数据穿过建筑
`data/campus.json:240` x=-82 路与食堂重叠 7×28m、`:252` x=79 路穿男生宿舍 9×22m、`:246` x=-11 路切食堂东南角、`:264` z=-30 路压党校/艺体楼南缘；人行道同理（`campus.gd:94-97`）。路面无碰撞被墙遮挡大半，但入口/室内地面可见沥青穿楼。建议道路分段避让或按建筑裁剪，俯拍与卫星图对照验证。

### CR-24 校门三处不一致
`campus.gd:503-505` 南围墙柱每 15m，x=-48.5 正落门洞（-63~-37）中央（视觉柱无碰撞）；门楼基座 z=136、围墙 z=163、出生点 z=152 夹中间（`campus.json:288-292`）；伸缩门 z=162（`landmarks.gd:126-140`）与门卫室（`landmarks.gd:145`）无碰撞可穿行/走进墙。建议柱位避门洞、伸缩门/门卫室加碰撞、明确门楼与围墙关系。验证步行出校门全程截图。

### CR-25 校外地面无碰撞，电车出校门坠落无回收
`campus.gd:523-541` 校外 slab/村庄/水面全 `collide=false`，基底只到 427×326（`campus.gd:71`）。玩家有 y<-15 重生，电车 `vehicle.gd:337` 只有重力无边界回收，骑出校门坠虚空相机跟随，只能下车重新生成。建议校外大地面加碰撞或电车 y 阈值回收。验证骑车出南门 50m。

### CR-26 看台实际进不去
`landmarks.gd:162-170` 前挡墙高 0.9m、翼墙高 5m 封死，台阶高差 0.55m > floor_snap 0.35，注释「可逐级走上」不成立，座椅无碰撞。建议前墙留入口、台阶改斜坡碰撞。验证步行上看台顶排。

### CR-27 雪粒子空中消失、雨雪穿屋顶、覆盖层切脚
`weather.gd:114-117,153-167` 雪发射点玩家上方 24m，初速 1.6~2.6、重力 0.4、寿命 6s，落距约 17~23m，多数离地数米消失；雨雪无碰撞跟随玩家，室内照样下；覆盖层 y=0.32（`weather.gd:52-65`）高于路面 slab 顶面，整校半透明面切脚踝且无 render_priority。建议雪发射降至约 14m 或加长寿命、室内关粒子、覆盖层降 0.10 设 render_priority。

### CR-28 黄昏/清晨预设实际是深夜
`main.gd:663` 预设 6.5/12/18.5/21.5，但 `main.gd:694-700` 18.5 时 elev=0 全夜+路灯全亮，6.5 时 sky_dark≈0.79 近夜；初始 _hour=10 不在预设，首次按「时间」跳回 6.5。建议预设改 7.5/12/17.5/21.5 或重标定 elev 曲线，四预设截图比对。

### CR-29 NPC 对话地点台词三池永不命中，可互动比例被画质稀释
`main.gd:885-905` 地点只查建筑名+12m 不查 areas，dialogue.json「操场/广场/校门」三池抽不到，且按玩家位置非 NPC 位置；可互动从 40 人抽（`main.gd:821-844`）但按画质只显示前 N 个（`main.gd:392-395`），低档可见可互动远低于需求 20~30%；对话中降画质隐藏该 NPC 对话不结束（`main.gd:923-927` 只查距离）。建议地点查 areas+建筑、可互动优先排可见名单前、隐藏强制结束对话。

### CR-30 打卡出生即自动打卡、忽略高度
`main.gd:59-64,813-819` 校门打卡点距出生点 4m < 半径 9m，开局即 1/10；只比 XZ，飞行/屋顶路过也打卡。建议移点或半径 5m 加 |y|<3。验证新存档开局 0/10。

### CR-31 传送与下车竞态
`vehicle.gd:239-265` 下车排队物理 tick，靠「距请求位置 >3m」识别传送；`main.gd:753-764` 传送先 stop 再 setup。目的地距上车点 <3m 时下一 tick 把玩家放回电车出口覆盖传送。`start_driving` 本身不查距离/飞行只靠按钮可见性（`vehicle.gd:223-225`、`main.gd:409-410`）。建议传送显式取消 pending stop。

### CR-32 电车生成/下车落点高度与无反馈
`vehicle.gd:149-180` 生成 y 取玩家 y，站基座生成车悬空坠落；查询胶囊底抬高 0.06 只避地面 slab，低障碍漏检；周围全占静默不生成无 toast；飞行中空中生成坠落。建议落点向下射线贴地、全占 toast、飞行中禁止或落地面。

### CR-33 电车相机无防穿墙、可视距离对驾驶无效
`vehicle.gd:350-355` 相机手工 lerp 无碰撞，倒车贴墙穿建筑；`vehicle.gd:82-84` far 固定 900 不随画质；`main.gd:391` 玩家相机 far=max(设置,200)，150m 档实际 200m。建议 SpringArm/射线钳制，far 统一读设置不设下限。

### CR-34 NPC 无碰撞路线穿道具，隐藏仍播动画
`main.gd:238-247` 路线 x=79 穿看台、x=-11 穿树列、广场环线穿灌木长椅；NPC 无碰撞体穿玩家/电车/树。隐藏只关脚本 `_process`，AnimationPlayer 独立运行，40 人骨骼动画全程跑（`main.gd:392-395`、`npc.gd:323-333`）。建议路线避让、隐藏 `process_mode=DISABLED` 或停动画、远距降更新。验证性能窗对比 npc 0/60 档。

### CR-35 室内家具碰撞不一致、东北空腔、共面闪烁、场馆入口被座椅堵
模型课桌/上下铺/食堂桌有碰撞（`interior.gd:1003-1017`），实训台/办公桌/书桌衣柜/柜台/场馆座椅/会议桌/门厅家具全无碰撞（`interior.gd:486-761`）可穿行；楼梯间远墙外东北区块每层封闭无门（`interior.gd:89-106,590-597`）；东侧楼板与出梯平台顶面同高重叠 z-fighting（`interior.gd:137,190-191`）；场馆座椅排横贯南门入口无通道（`interior.gd:689-701`）；主楼办公室进深约 18.7m 家具只占中央（`interior.gd:543-559`）。建议统一碰撞策略、空腔开门、平台错高 0.01、场馆留通道。

### CR-36 数据驱动名不副实 + 无校验
`landmarks.gd` 硬编码建筑坐标，`main.gd:59-64` 打卡点、`238-247` NPC 路线、`152-162` 树位、`campus.gd:92-135` 人行道绿化均硬编码，改 campus.json 不跟随，违背 AGENTS「改布局不改代码」。`campus.gd:12-30,74-78,297-305` 解析失败只 push_error 返回空表，后续 `r["x"]`/`sz[0]` 缺字段直接崩；颜色名写错静默变白；`interior.gd:52-54` 楼宽不足时楼梯伸出墙外无守卫。建议 schema 校验+默认值、地标坐标按名从数据取。验证改一栋楼坐标看地标是否跟随、喂坏 JSON 优雅报错。

### CR-37 日志去重跨会话失效、去重键过粗、上限计数在去重前
`log_center.gd:280-331,456-471`：`_enqueued_msec` 是开机 tick 却随队列落盘，下次启动 now-old 为负恒 ≤60 秒，离线旧条目无限期合并 ts 不更新；去重只比 level+message 忽略 tag/stack；`_auto_error_count` 去重前递增，100 条相同错误耗尽上限后续不同错误全丢；2 秒子串去重误杀。建议落盘用 unix 时间或加载清字段、去重键加 tag、上限按去重后计。

### CR-38 4.4 降级无自动捕获，4.5 Logger 未经验证
`log_center.gd:414-453`；全仓 `report_error` 无模块外调用点，现有 push_error/push_warning 5 处未走它，4.4.1 出货包自动捕获为零。4.5 路径 Logger 在 `_ready` 非官方建议 `_init` 安装，动态脚本签名 `Array` 与官方 `Array[ScriptBacktrace]` 不一致，reload 失败静默降级，本地 4.4.1 无法验证；IMPLEMENTED「已验证假服务器」无测试脚本入仓不可复现。建议 4.5.1 实测三路捕获或 push_* 改走 report_error，测试脚本入仓。

### CR-39 日志队列非原子持久化、毒丸批次整批丢弃或无限重试
`log_center.gd:190-223,309-402`：直接截断覆写，被杀于写一半整队损坏；加载解析失败静默丢弃无备份、条目不校验；extra 键数无上限单条可超队列/批次上限，413 后整批（含正常条目）丢弃，404 同样整批丢；3xx 落入无限退避队首永久阻塞；429 不读 Retry-After；200 不看 body 部分拒绝当全成功。建议临时文件+rename、损坏改名保留、extra 限长、4xx 分类处理、3xx 停发、429 读 Retry-After。

### CR-40 导出包内容未管控
`export_presets.cfg:18-21,64-75`：`export_filter=all_resources` 且 include/exclude 空，docs 约 4.6MB 截图航拍图打入 APK；`log_config.cfg` 非资源文件是否被收录不确定，注入了也可能读不到；launcher adaptive 图标四项全空大概率回退默认图标；`edge_to_edge=false` 与 target35 方向冲突。建议 exclude `docs/*`、include 显式含 log_config 并 CI 断言包内存在、补图标、真机验安全区。验证 `unzip -l` 核对清单体积。

### CR-41 CI 门禁与供应链弱
`.github/workflows/build-android.yml:20-21,40,82-110,200-205,268-291`：校验步只 apksigner verify+aapt2 输出+grep arm64，不判 sdk/target/权限/仅 arm64/16KB/版本/log_config；顶层 `permissions: contents: write` 对所有触发同效；actions 用可变 `@v4` 未钉 SHA；Godot 下载无校验和；`--import || --editor --quit` 掩盖首命令失败，无运行冒烟门禁。建议断言式校验、拆 job 分权、钉 SHA+核对官方 SHA256、导入失败即失败加运行冒烟。

### CR-42 退避可被新错误与手动刷新绕过
`log_center.gd:156-188,336-406`：退避中新 error 把 `_next_flush_msec` 拉到 2 秒后，429/5xx 退避形同虚设；`flush_now` 无条件清零；成功后立即连发下一批与注释「受 5 秒 tick 约束」不符；退避无抖动。建议退避期间只入队、手动保留最小间隔、批间间隔或改注释、加抖动。

### CR-43 HTTP 响应体无上限、重定向未限制
`log_center.gd:86-90,356-365` 只设 timeout 10s，未设 `body_size_limit`（官方默认 -1 无限）与 `max_redirects`（默认 8），异常服务端超大响应耗内存，POST 重定向 Authorization 转发未验证。建议 body 上限 64KB、max_redirects=0。

### CR-44 文档串版多处
`REQUIREMENTS.md:16,24`、`README.md:13-16,48-54`、`CHANGELOG.md:3-13`、`docs/compatibility.md:12-15,78,100,221-223`、`docs/ci-notes.md:1,104-106,142-143`：targetSdk 35/36 并存，compatibility 建议 Godot 4.7.2/NDK29 与钉死 4.5.1 冲突；ci-notes 称 4.4 模板默认 min24/target35 与审计附录 21/34 不一致必有一错待 aapt2 裁定，且「离线不开网络权限」已被日志推翻；README 进度标 M4 待办、抗锯齿仍列 FXAA；CHANGELOG 停在 M3 无 M4/日志条目，workflow 按版本小节提取 Release 说明必然落空；REQUIREMENTS #17 未更新家具/角色。建议以 AGENTS 定版全仓 sweep，CHANGELOG 补 v0.1.0 小节。验证 grep 旧说法清零（历史注明除外）。

---

## 4. 优化（性能 / 视觉 / 规范）

### 性能
- **CR-45 全校单批次无剔除**：`wb.gd:166-195` 各材质一 MultiMesh 覆盖全校未设 custom_aabb，室内约 44k 实例室外全量顶点处理；阴影开启 box/roof/cyl/sphere/glow 五批次进阴影图（`wb.gd:194` 只关 glass/inbox）。建议按区域/建筑拆批次、室内 glow/cyl/sphere 入 inbox 类、设 custom_aabb。
- **CR-46 阴影分档**：高档 700m 超校园对角线约 537m、中档 320m、blur 1.6、默认 PSSM4（`main.gd:116-118,389-390`）；夜晚 sun 能量 0 仍渲染阴影图（旧 R3）。建议夜晚关 shadow、splits 2/2/4、距离 160/320/520。
- **CR-47 树密度截断成片消失+隐形碰撞**（旧 R6 具体化）：`main.gd:396-397` 按生成顺序截断，默认密度 0.8 时两列树整列不可见但 96 个树干碰撞全保留。建议确定性洗牌、密度同步禁用碰撞。
- **CR-48 粒子真缩放**（旧 R2）：雨 3640+雪 1600 固定 amount，amount_ratio 不省 GPU（官方 `class_gpuparticles3d.rst` 明示），preprocess=0 切雪数秒才下满，粒子质量绑阴影档关阴影=关雨雪（`main.gd:398`）。建议按档改真 amount、preprocess 雨约 1.1/雪约 2、解耦独立粒子档。
- **CR-49 每帧分配/全量赋值**：`weather.gd:106-130` 过渡结束仍每帧全量 `_apply`，闪电/过渡每帧分配参数数组；`main.gd:401-416` 每帧 set_input_enabled/visible 无脏检查，模态开时摇杆每帧 queue_redraw（`joystick.gd:61-65`）；地图每 0.15s 全量重绘含大量 `Color.html()` 解析与逐字号测量（`map_panel.gd:449-621`）；perf_overlay 每帧 append+pop_front（`:56-58`）；`main.gd:785-804` 自动时间/导航每帧拼字符串。建议脏标记、颜色提常量、环形缓冲。
- **CR-50 纹理/材质**：细节纹理 256×256 无 mipmap（`wb.gd:100-116`）远处闪烁带宽高；box/inbox/cyl/roof 全开 triplanar（`wb.gd:124-130`）Compatibility 着色成本覆盖全部不透明像素。建议生成 mipmaps、triplanar 只留大面。
- **CR-51 draw call 口径**：WB 7 批次+约 50 Label3D+家具每栋每模型 1 MMI+NPC 40×2 网格+电车约 25 件+轿车多网格，阴影 pass 再乘 cast 批次；IMPLEMENTED 称 draw≈71 与标签数对不上。建议性能窗实测分项记录。
- **CR-52 日志写盘热点**：每次入队全量 JSON 序列化+整文件覆写（上限 256KB），错误风暴主线程反复写盘；裁剪循环逐条重序列化 O(n²)（`log_center.gd:243-355`）；MAX_QUEUE_BYTES 256KB 小于 MAX_BATCH_BYTES 480KB 批次上限永不触发。建议入队节流写盘、统一字节口径。

### 视觉与一致性
- **CR-53 昼夜玻璃全楼齐亮、路灯无光源**：`main.gd:520-523,706-709` 夜晚 glass 批次统一自发光无随机亮灭；路灯只有发光球无实际光源（`main.gd:478-519`），灯杆无碰撞。
- **CR-54 glow 批次颜色失效**（旧优化#7）：`wb.gd:139-142` emission 固定暖白，绿色指示牌/蓝色大屏都发暖白，顶点色只影响 albedo。按颜色拆批次或改注释。
- **CR-55 阳台/空调/招牌带无碰撞**（`campus.gd:361-364,448-464`）飞行落阳台穿落；食堂天窗玻璃无碰撞可坠入（`campus.gd:430`），场馆天窗有碰撞不一致。
- **CR-56 拍照**：`main.gd:736-751` 秒级时间戳连拍同秒覆盖；只隐藏 main 直接子 CanvasLayer；建目录返回值未查。存相册未实现为已知项。
- **CR-57 校服不一致且不持久化**：玩家红白款红上衣（`main.gd:541-545,729-734`）与 NPC 白上衣红袖（`npc.gd:127-132`）不一致；校服选择不持久化（视角有）。
- **CR-58 天气快捷按钮缺失**：AGENTS 规格「设置页+游戏内快捷按钮」，当前只有设置页；雷声延迟切走 storm 仍响（`weather.gd:119-125`）；`weather.gd:43-72` setup 重复调用叠加节点。
- **CR-59 Label3D 背面镜像字**：`wb.gd:66-95` double_sided=true 固定招牌背面镜像；无 visibility_range 远处逐个 draw；长招牌未钉 width（旧优化#4）。
- **CR-60 WB 碰撞近似**：`wb.gd:38-50` 全 BoxShape，圆柱碰撞方盒四角外凸；shape 缓存键 0.01 取整共用厘米级偏差；`wb.gd:21-28` begin 重复调用叠加批次，Interior 家具二次 build 重复追加（`interior.gd:896-1049`）。

### 规范与文档
- **CR-61 目录命名偏差**：根目录 `icon.svg.import`、`.github/` 不在规范清单；systems 清单未提 log_center 且所有权表无归属；模型 kebab-case 与 snake_case 规范冲突；通用 class_name 多（Player/Campus/HUD/NPC 等）同名冲突风险；`.gitignore` 缺 `*.jks`/`*.p12`/`.env` 与 Gradle `android/` 生成物规则。
- **CR-62 资产许可三缺口**：8 个 GLB 登记完整字节数吻合（做得好）；3 个 colormap.png 未登记、tree/sedan 缺字节面数、后 6 模型镜像下载无 URL/哈希溯源弱、`docs/aerial_main.jpg` 来源许可未登记（且会入包分发）、`icon.svg` 自制未声明。
- **CR-63 IMPLEMENTED 表格瑕疵**：`IMPLEMENTED.md:32-37` 空行使最后两行脱离表格且顺序错位；日志行漏 main.gd/project.godot/.gitignore；假服务器验证无留档。
- **CR-64 版本号推导与输入校验**：workflow versionCode 公式 minor/patch ≥100 碰撞；workflow_dispatch version 输入未校验进 sed 与文件名；tag 与 project version/CHANGELOG 无一致性断言。建议正则校验+三处断言。
- **CR-65 固定横屏+禁用态样式**：`project.godot:33` orientation=landscape 单向，反向横屏不允许，建议 sensor_landscape 并真机验挖孔；设置按钮无 disabled 样式（`settings_panel.gd:531-543`），日志区禁用回退默认灰盒。

---

## 5. 密钥与隐私泄露专项

全仓 grep（工作区 85 文件排除 .git/.godot + git 全历史 patch，模式含日志密钥格式、GitHub token、AWS key、私钥头、Bearer 字面量、password/secret/api_key 赋值、keystore 文件名，脱敏汇报）：**未发现任何真实密钥**。仅占位符与 CI 标准 debug keystore 凭据；历史高危模式计数 0；`log_config.cfg` 已 gitignore 且仓库内不存在；无 keystore/jks/pem 入仓。残余风险在分发物与流程：APK 内密钥可提取（CR-16）、密码 sed 落盘（CR-17）、gitignore 缺项（CR-61）。

## 6. 旧审计问题复核状态（DOCS_AUDIT）

| 编号 | 状态 | 证据 |
|---|---|---|
| E1 device=-2 | 已修 | `player.gd:149,158`、`joystick.gd:103,117`、`hud.gd:84` 改用 `InputEvent.DEVICE_ID_EMULATION`；残留地图画布 CR-19 |
| E2 FXAA | 已修 | AA 改关/MSAA2x/MSAA4x（settings 预设与文案同步） |
| E3 电车生成查询 | 已修 | `vehicle.gd:146-209` 排队物理帧、8 方向×3 半径、exclude 自身+玩家；残余 CR-32 |
| E4 胶囊转轴 | 已修 | `vehicle.gd:72-79` rotation.x=PI/2，下车两圈查落点 |
| E5 摇杆模态隔离 | 部分 | 触屏已修（`joystick.gd:61-77`、`main.gd:405`）；键盘绕过+双模态 CR-05 |
| E6 传送 reset 插值 | 部分 | 玩家/电车/下车已 reset；视角切换相机 reparent `main.gd:718-727` 仍无 |
| E7 隐形碰撞 | 已修（未分层） | 未生成禁用碰撞、上车 deferred 禁用玩家形状；全仓仍默认层1，SpringArm 扫电车/树/家具 |
| E8 游戏按钮多点 | 部分 | HUD 四钮自绘 index 跟踪；main 的电车/驾驶/对话/左侧五钮仍普通 Button（`main.gd:321-322,578-579`），摇杆按住时点驾驶/对话受单点限制。依据 `godot-docs/4.5/classes/class_button.rst` |
| E9 性能窗内存 | 已修 | 改显存分项，不再用 release 恒 0 的 MEMORY_STATIC |
| E10 雷雨雨量 | 已修 | `weather.gd:144,155` ratio 除 1.4、amount 3640 |
| R1 中文字体 | 待真机 | SystemFont 安卓不可靠，桌面截图不能证明真机中文；Ace 5 全量验 UI+楼名牌 |
| R2 粒子缩放 | 未修 | CR-48，另雪落距 CR-27 |
| R3 阴影 | 未修 | CR-46 |
| R4 帧率/VSync/Swappy | 部分 | Swappy 已关（`project.godot:27` swappy_mode=0）；VSync 未设 max_fps 不超刷新率，90/120 受当前刷新率封顶；`settings.gd:174` 文案仍称 Swappy 降档已过时；刷新率读当前值非面板上限；45 档+60 tick 插值不均 |
| R5 ConfigFile | 部分 | 已加 schema+迁移+clamp；save 返回值不查、weather 无白名单（CR-21）、滑杆每步全量写盘无防抖、非原子覆写、打卡中文键潜伏 |
| R6 MultiMesh | 部分 | 家具按栋分批+custom_aabb（但 CR-02）；WB 全校批次、树截断隐形碰撞、室内投影未修（CR-45/47） |
| R7 类型标注 | 部分 | 整体较好，仍有未类型化预设数组/批次字典，警告未开 |
| R8 固定像素/安全区 | 未修 | 全仓无 `get_display_safe_area()`；设置面板固定 720×640、小地图固定位、控件贴边；CR-07 为实锤重叠 |
| R9 SpringArm | 未修 | `main.gd:525-529` 无 mask 收窄/排除玩家，靠原点高度暂安全；俯仰不 orbit |
| R10 天气每帧 apply | 未修 | CR-49、CR-27；雾与 far 不联动 |
| A1 min/target 未生效 | 未修 | CR-04，规格已定版落地未做，属已知 M5 待办 |
| A2 16KB 无断言 | 未修 | CR-04 |
| A3 拍照存 user:// | 未修已标注 | 误导注释已改，IMPLEMENTED/AGENTS 标注下期；MediaStore 零权限方案未采纳 |

## 7. 无问题 / 已核对通过的领域

- 摇杆数学（死区/钳制/模拟量/多指防抢）、玩家移动视角数学、跳跃缓冲+coyote、胶囊与眼高一致。
- 小地图/大地图朝向公式、北上固定、指南针；地图传送落点逐个核对 14 栋+4 场地不落入其他建筑，命中优先级合理。
- 设置迁移与预设/自定义切换、FPS 档白名单、MSAA 映射与 Compatibility 一致。
- `data/campus.json`/`dialogue.json` 语法合法，14 栋不重叠在范围内；NPC 路线不穿建筑本体，行走守卫/转身正确，模型回退与二次 setup 清理、校服 UV 守卫齐全。
- 楼梯坡度约 30°、洞口净高、进出门洞逻辑自洽；电车加速/刹车/转向/倾斜与 40km/h 规格一致，生成/下车排队顺序处理了传送流程。
- 天气插值/过渡/持久化/雷声生成无逻辑错误；MultiMesh 格式/颜色/计数顺序正确；地标主体碰撞齐全；昼夜速率/手电/导航箭头/视角 reparent 无误。
- 日志本体设计优于官方 SDK：单 HTTPRequest+超时、批量双上限、退避封顶、401/403 停发保留、离线落盘、双限防爆、随机安装 ID、截断、默认 HTTPS、无密钥禁用，注释交代与官方差异。
- CI 基础卫生：不取消进行中构建、keystore 临时目录 chmod 600、临时密码 add-mask、JDK17、arm64-only、artifact 30 天、Release 含 SHA-256 与临时签名警告。
- 资产登记主体完整，QAL 红线执行到位；目录主体结构与规范一致；三件套对 M5 未完成/真机未测标注总体诚实（CR-03/44 表述除外）；版本号与包名多处一致。

## 8. 待真机验证项（代码声称已测、文档无保证）

- 摇杆/游戏按钮滑出控件外松手是否仍收到 release（官方未明文保证），升降钮丢 release 会持续升降；各测 5 次。
- 设置页滑杆与 ScrollContainer 触摸拖动冲突。
- 中文字体、挖孔安全区、90/120 实际 FPS、触屏多点手感、驾驶/对话/地图点击。

## 9. 建议修复顺序

1. **CR-01 入口解封 + CR-02 家具可见性**（已宣称功能实际不可用，且一两行级修复）。
2. **CR-04 + CR-03 一次性落地**（4.5.1+Gradle+min31/target35+NDK、INTERNET、密钥注入、workflow 入库）→ CR-41/40 断言门禁与包内容 → CR-17 签名门禁去 sed。
3. CR-09 驾驶坐标同步、CR-10 车灯、CR-11/12 生成期 AABB 剔除一次解决多处、CR-06 返回键、CR-05 模态键盘、CR-07 按钮重叠、CR-08 下车朝向。
4. CR-13/14 队列记账与反馈状态机、CR-15/16 隐私文案与服务端密钥收紧、CR-44 文档 sweep+CHANGELOG 补版。
5. CR-18~CR-43 风险逐条修；CR-45~CR-52 性能在真机帧率验证时一并做；CR-53~CR-65 随手修。

修复完成后协调 Agent 应编写已修复验证 MD：逐条对应 CR 编号写修复方式、验证证据（headless/截图/真机）、未修项及原因，不得把未验证写成已验证。

## v0.1.0 真机反馈（CR-66~CR-69）

- CR-66 全部楼梯穿模：踏步视觉与斜坡碰撞错位（脚陷约 0.11~0.25m）、洞口西缘净高仅约 1.96m 相机穿板、斜坡两端凸唇、扶手无碰撞；女生/男生宿舍数据重叠 2.5m，男生宿舍西山墙切进女生楼梯间卡死。
- CR-67 骑电动车无法滑动视角：转视角只在 Player，驾驶相机每帧硬重置车后。
- CR-68 帧率 120 档 FPS 仍 60：project.godot run/max_fps=60 启动锁死。
- CR-69 主角无走路动画（盒子身体静态）。

---

## v0.2.0 独立审查（双变体 CI / FileProvider / quality_env / PBR 材质 / 人物 PBR·书包·脚陷地 / 默认最高画质 / 设置显示变体）

> 审查范围：`AGENTS.md`、`REQUIREMENTS.md`、`IMPLEMENTED.md`、`docs/high-quality-characters-plan.md` + 全部未提交改动（14 个已跟踪文件 diff + 未跟踪的 `scripts/systems/quality_env.gd`、9 张 PBR 贴图及 `.import`、规划文档与 6 张 `docs/hq_*.png` 截图）。只审查未改代码；未跑 headless/CI/真机（避免改动工作区 import 缓存），结论为静态审查 + workflow YAML 解析校验。编号续 CR-70。

### 结论：暂不可发版（有 2 项阻断，均为发版门禁/同步问题，非玩法代码崩溃）

双变体机制、FileProvider 注入、quality_env 分流、人物 PBR/书包/脚底补偿的**实现逻辑总体成立**，未发现会改坏已发布玩法（载具/天气/昼夜/NPC 互动/地图传送/日志）的硬伤；但当前工作区状态直接打 tag 会发出「游戏内版本号仍是 0.1.2」的包，且 CI 无法证明两个 APK 的渲染方法真的不同。修掉 CR-70、CR-71 后可发版，错误/风险项可排 v0.2.1。

### 阻断

- **CR-70 版本号三处同步未做 + CHANGELOG/IMPLEMENTED 未更新**：`project.godot config/version="0.1.2"`、`export_presets.cfg version/name="0.1.2"`、`CHANGELOG.md` 无 v0.2.0 小节、`data/changelog.json` 无 0.2.0 条目、`IMPLEMENTED.md` 无 v0.2.0 行（违反 AGENTS 三文件同步与「版本号三处同步」）。CI 只 sed `export_presets.cfg` 的 version/name+code，**不改 `project.godot`**；而游戏内 `UpdateChecker.current_version()` 与设置页版本读的正是 `config/version`。后果：tag v0.2.0 出的包 APK versionName=0.2.0，但游戏内自认 0.1.2 → 设置页显示 v0.1.2、更新检查永远提示「发现新版本 v0.2.0」形成更新死循环、Release 说明走 awk 兜底的空文案、设置页更新日志缺本版。发版前必须同步五处（project.godot / export_presets / CHANGELOG / changelog.json / IMPLEMENTED，AGENTS 里程碑勾选一并）。
- **CR-71 CI 双变体断言漏洞：不验 APK 内实际渲染方法**：Verify 步骤对双包验了签名/包名/versionName+Code/min31/target35/arm64/双权限/FileProvider manifest+dex/log_config/16KB/zipalign/同证书/SHA256SUMS 两行，覆盖面好；但**没有任何断言证明标准包内是 gl_compatibility、高画质包内是 mobile**。现有保证只有导出前 grep `project.godot` 两行（导出输入正确 ≠ 产物正确）：高画质构建前只 `rm -rf android/build/build`，模板 `src/main/assets` 里的 pck、`.godot` 导入缓存、Gradle 增量若任一层沿用标准版 pck，就会发出两个内容相同的标准版（文件名一个带 -hq），CI 全绿、用户装「高画质版」实际跑 Compatibility、设置页显示标准版、游戏内更新按实际方法选标准包——静默串版且无任何报警。这直接违反规划 §6「渲染方法与变体一致，全过才发」。须补产物级断言，如解包两 APK 的 pck 校验 `project.binary` 中 rendering_method 值不同且与变体对应（至少断言双包 pck 哈希不同 + 各自含目标方法字符串且不含对方，脚本字符串干扰需用 project.binary 段而非全包 grep）。同理规划 §6 的**包体 ≤150MB 无断言**（现仅 `ls -lh` 打印），一并补 `stat` 上限断言。

### 错误（功能与规划/注释不符，应修）

- **CR-72 湿地面接口未接线**：`wb.gd WB.set_wetness()` 已实现且注释称「供 weather 在过渡中逐帧调用」，但全仓无任何调用方；`weather.gd` 只改了地面覆盖层（`_cover_mat`）粗糙度。雨天地面本体（flat/flatcyl 批次）不降粗糙度、不压暗，G5 湿地面只剩覆盖层一层，注释与实际不符。要么 weather `_apply` 里按雨量调 `WB.set_wetness()`（注意标准版是否也启用需定版，现覆盖层湿感仅高画质版），要么改注释标注未接线。
- **CR-73 新增材质 kind 无调用方，贴图白打包**：`wb.gd` 新增 asphalt/paving/plaza/metal 四个 kind，但 `campus.gd` 未改、道路/广场仍走 flat；asphalt/paving/plaza 三张 512 细节图被 preload 进包却从不显示（VRAM 约 0.5MB 浪费，双变体都带）。G2 本期实际生效的只有 wall/ground/roof。接线 campus 或移除 preload 二选一；`_mesh()` 对新 kind 回退 BoxMesh 本身无误。
- **CR-74 高画质版贴图并非 ASTC**：规划 §1 表格定版高画质版 ASTC、标准版 ETC2，且 `LICENSES.md` 写「ASTC 兼容格式同规格」；实际 9 张新贴图 `.import` 均为 `compress/high_quality=false` + etc2 路径，按官方文档 `import_etc2_astc` 语义（低质量档 ETC2、高质量档才 ASTC 4×4）双变体都是 ETC2。功能无碍（Vulkan 设备普遍支持 ETC2），但与规划/登记不符，须改登记措辞或给高画质贴图开 high_quality 并验证双变体导入格式差异（注意导入缓存 key 不含渲染方法，两包共用同一导入产物，真要分格式需 CI 分开导入）。
- **CR-75 高档 FXAA 与 MSAA 4x 叠加**：`quality_env.gd apply_quality` tier=2 无条件开 FXAA，而高档预设 aa_mode=2（MSAA 4x），双重抗锯齿纯增开销与糊感；中档分支已正确写了「已有 MSAA 不叠 FXAA」的逻辑，高档却没用。默认最高画质下这正是 Ace 5 冲 60 帧的直接浪费，tier=2 应同中档按 aa_mode 决定。
- **CR-76 主角回退路径骨骼残留**：`player.gd _build_avatar_q()` 中 Q 模型实例化成功但无 AnimationPlayer 时 `inst.queue_free()`，`_skeleton` 仍指向将被释放的骨骼；随后 `_build_accessories()` 因 `_skeleton != null` 走 Q 版绑骨分支，书包挂到已释放实例上随之消失，程序化回退主角无书包（`_pack_sway` 释放后变 null，`_update_pack_sway` 有守卫不崩）。释放前应 `_skeleton = null`。NPC 侧同类路径用局部变量无此问题。
- **CR-77 人物贴图规格未按变体分级**：规划 §3.5「高画质版贴图 1024、标准版 512」，实际双变体同包同贴图（主角 1024、NPC 512），标准版包体未因高画质涨包这一条守住了，但规格表述与实现不符，规划/IMPLEMENTED 应如实标注为未分级。

### 风险（性能红线 / 兼容 / 观感）

- **CR-78 默认最高画质的性能面**：用户定版首次启动默认高档（render_scale 1.0、MSAA 4x、阴影 700m、NPC 40、可视 600m），标准版对全部骁龙/天玑保底机同样默认高档，与规划 §6「标准版不退步」存在张力——低端机首启即可能发热/掉帧，靠用户手动切档兜底，设置入口明显性需真机确认。另：老用户存档里已持久化的 `quality_mode=3`（旧默认自动，任何一次保存都会落盘）升级后仍是自动，不会被新默认覆盖——符合「首次启动」字面要求，但与「默认最高效果」的预期可能不一致，需向用户明示。
- **CR-79 标准版片元开销上升**：WB 墙面/地面/屋面/室内批次新增法线图，三平面映射下每像素采样从 albedo+roughness（同图）增至再加 normal 三路，且开各向异性过滤；sphere 批次新增加 wall 细节图三平面。Compatibility GLES3 保底机默认高档叠加 CR-78，帧率风险主要在标准版而非高画质版。玻璃 metallic 0.45→0.60、roughness 0.16→0.08，标准版无反射探针、环境反射源未显式设置，玻璃可能变暗/发镜面，需双变体同机位截图对照（现有 `docs/hq_*.png` 未标注渲染器，无法证明是 Mobile 实拍）。
- **CR-80 反射探针刷新卡顿与接缝**：4 个探针在天气过渡结束、时段切换按钮、夜景截图时同时 `refresh_probes()`，每个 UPDATE_ONCE 需 6 面重渲场景，切换瞬间大概率掉帧（高画质版）；自动流逝昼夜不刷新探针，反射光照与时段逐渐脱节。探针 `ambient_mode`/`blend_distance` 未显式设置（默认环境环境光 + 1m 混合），盒体边缘（广场/操场盒界）可能出现亮度接缝。探针捕获时含 NPC/车辆等动态物，反射里会有静态鬼影（轻微）。
- **CR-81 接触暗角与书包的绘制增量**：每 NPC 一份独立材质的透明圆盘（38m 内可见）+ 约 60% NPC 书包单网格投阴影，默认 40 NPC 下近景新增约十余个透明 draw call 与阴影投射者；量级可控，但与 CR-78/79 叠加后应在 Ace 5 真机以 FPS 窗核 60 帧目标（规划 §6 验收项，未验证）。NPC 接触影在 `_process` 不走分帧（40 人距离计算/帧，可忽略）；主角接触影下车时 `vehicle.gd/helicopter.gd` 直接写 `global_position` 不经 `teleport()`，`_contact_ground_y` 残留上车前高度，落地首帧圆盘可能错位一帧（地面多为 y=0，影响极小）。
- **CR-82 变体显示与选包的回退语义**：设置页与更新选包都按**实际**渲染方法判定，高画质包在 Vulkan 不支持设备回退 OpenGL 时设置页显示「标准版（gl_compatibility）」、更新自动改选标准包——行为本身是期望的回退，但用户会以为自己装错了包，Release 选包指引未提这一条。`settings_panel.gd` 把 forward_plus 算高画质版、`update_checker.is_hq_variant()` 只认 mobile，桌面调试口径不一致（安卓无影响）。Release 若只有 -hq 包，标准版用户评分制仍会选中 -hq（回退选唯一包），与「标准版保底」预期相反，属边缘情形。
- **CR-83 FileProvider 断言强度**：dex 断言是字节串 `Landroidx/core/content/FileProvider;` 存在性，引用该类的代码也能命中，不等价于类定义存在；`res/xml/file_paths.xml` 的内容（files-path updates/）无产物级断言（资源缺失时 aapt 链接会红，内容写错不会）。模板补丁全链路（install 模板→注入→不带 install 标志重导出→双包共用）未经 CI 实跑，`docs/ci-notes.md` 已如实标注未验证；若 androidx.core 不在模板传递依赖内，CI 会在 Verify 红灯而非发出坏包，属安全失败。`user://updates` 与 files-path 的对应关系、真机调起安装器仍待真机验证。
- **CR-84 CI 断言小洞**：docs 截图不入包的正则仍是 `docs/m[0-9]_.*\.png`，新增 `docs/hq_*.png`（共约 1.7MB）不在断言覆盖内，目前靠 export_presets `exclude_filter="docs/*"` 兜底；exclude 失效时 hq 截图入包不会被拦。正则应放宽为 `docs/.*\.png`。同签名断言只比第一行 SHA-256 digest（单签名场景足够）。`quality_env.gd` 无 `.uid` 文件（仓库内另有脚本同样无 uid，CI `--import` 会生成，风险低，但新 class_name 文件建议随仓提交 uid 保持稳定）。
- **CR-85 自定义档后期代理语义**：`apply_quality` 自定义模式以 shadow_level 代理后期档——自定义关阴影会连带关 Glow/探针/FXAA，自定义开高阴影则后期全开，与用户逐项调节的预期可能不符，设置页无说明。`set_backpack_suppressed()` 无调用方（驾驶整节点隐藏已覆盖），属预留接口，注释已说明。

### 许可登记

- 新增 9 张 PBR 贴图已在 `LICENSES.md` 登记为程序化自有生成，尺寸（detail 512²、normal 256²）与文件实测一致，法线 OpenGL 式与官方要求一致；但**生成脚本未入仓**（音效有 generate_audio.py 先例），溯源只能靠登记文字，建议补脚本或在登记中注明生成工具与参数。登记中「ASTC 兼容格式」措辞与实际不符（见 CR-74）。书包/接触暗角/粗糙度图均为运行时程序化生成，无第三方素材；`docs/hq_*.png` 为自有截图且被 exclude_filter 排除出包。未发现 QAL/禁再分发资产新增。

### 已核对通过（无问题）

- 双变体机制：同一 preset/包名/签名、构建时切 `rendering_method`+`.mobile` 两行并 grep 断言、trap 恢复 `project.godot`、高画质前清 Gradle 输出防 pck 沿用（意图正确，产物断言缺失见 CR-71）；workflow YAML 解析通过；Release 双 APK+SHA256SUMS+选包指引、artifact 双包齐全。
- FileProvider：authorities 与 `update_checker.gd` 的 `pkg + ".fileprovider"` 一致，exported=false、grantUriPermissions、meta-data、REQUEST_INSTALL_PACKAGES 双保险（preset custom_permissions + manifest 注入 merger 去重）、未授权跳系统设置页、失败回退 shell_open/Release 页；`_install_apk` 新增空守卫无回归。
- 更新选包评分制：双包并列时标准/高画质各选对包、与资产顺序无关、旧单包 Release 回退唯一包、SHA256 按包名匹配双行 SHA256SUMS（逻辑逐项验算通过）。
- quality_env 分流：标准版基线逐项等于 v0.1.2 现值（曝光 0.92/饱和 0.88/对比 1.04/Glow 关/大气透视关），`sync_atmosphere` 标准版直接返回，天气/昼夜参数仍归 weather.gd；`apply_quality` 在 `settings.apply()` 之后调用且回前台重申，帧率五档/自定义逐项未被触碰；探针仅 mobile/forward_plus 创建，标准版零探针开销；Filmic 而非 AgX 的选型有官方依据。
- 默认最高画质：新装/无存档默认 `quality_mode=2`，自动档保留为手动选项（老存档行为见 CR-78）；设置页显示「版本 · 变体（渲染方法）」。
- 人物：脚底补偿主角 0.052m、NPC 男 0.056×缩放/女 0.046×缩放、Q 版 0.025m 与注释实测值自洽，Sprint 附加抬升平滑；书包绑 spine_03/torso、真实尺寸、弹簧晃动有传送/显隐重置与角度钳制，Q 版回滚与程序化回退均有书包；接触暗角双渲染器通用（不用 Decal）、距离渐隐、第一人称隐藏；粗糙度图生成有压缩贴图解压与失败回退；NPC 情侣/老师/团体/雨伞路径未被改动逻辑（仅材质参数与配件构建签名变化，调用点已同步）。
- PBR 材质：只用双渲染器均支持的 StandardMaterial3D 基础属性（roughness/metallic/metallic_specular/normal），无 clearcoat/refraction 等 Compatibility 缺失特性；未知 kind 回退 box 参数；`set_wetness` 本身钳制与 finalize 前后调用均安全（未接线见 CR-72）。

### 未验证（须 CI/真机，勿宣称已测）

双变体 CI 实跑与双包实际渲染方法、FileProvider 真机调起安装器、双包互覆盖数据保留、Ace 5 高画质默认高档 60 帧与发热、标准版低端机默认高档帧率、Mobile 驱动兼容（天玑/老骁龙 Vulkan 花屏回退）、探针刷新掉帧幅度、玻璃/湿地面/夜景 Glow 双变体同机位观感。

### 构建阻断（v0.2.0 首构建实测）

- **CR-86 PBR 贴图 VRAM 压缩导入挂起**：v0.2.0 新增 9 张 PBR 贴图 `.import` 为 `compress/mode=2`（VRAM 压缩，ETC2/ASTC+S3TC 双格式），CI headless `--import` 在 `asphalt_detail.png`（47%）挂起至 job 60 分钟超时被取消（run 51109389375/51109379906，用户批准取消）；本地 Godot 4.4.1 全量 import 180 秒亦未完成且 CPU 近乎空转。根因是 VRAM 纹理编码在 headless 导入路径挂起/极慢，非缓存失效（导入缓存 restore-key 正常命中）。修复见 code-review-fixed.md CR-86。

## v0.2.1 反馈与新增（CR-87~CR-93，2026-12-23）

- **CR-87 载具驾驶人物 Q 版残留**：电驴骑手仍加载 Kenney Q 版模型（大盒书包/大帽），汽车/直升机第三人称无可见驾驶员。修复见 code-review-fixed。
- **CR-88 无游戏主界面**：启动直进游戏，无暂停/返回主界面。新增主界面+暂停菜单。
- **CR-89 切后台黑屏/进程被杀**：回前台只重申帧率环境，缺相机重申/存档/音频暂停；被杀后位置丢失。新增 LifecycleManager。
- **CR-90 无兼容性诊断**：用户无法自查变体/渲染器/GPU 与推荐档位。设置页新增诊断。
- **CR-91 无探索任务系统**：新增随机任务池/面板/奖励/导航/持久化。
- **CR-92 更新下载单线程无断点**：单 HTTPRequest 串行换源、取消删半包。升级 Range 多线程分片+断点续传+回退。
- **CR-93 脚陷地与画质自动迁移**：地面视觉薄板顶面高出碰撞面 0.06~0.30m 且无碰撞（道路 0.14m），鞋底陷进视觉面（模型校准本身 ±1cm 无误）；v0.1.x 老存档 quality_mode=3 自动被原样读回，默认最高未迁移。修复见 code-review-fixed。

## v0.3.0 集成审查（CR-94~CR-99，2026-12-23）

- **CR-94 自动画质未接线**：AutoQualityController 已实现但 main 未挂载，QualityEnv 传 quality_mode=3 与动态档脱节。修复见 code-review-fixed。
- **CR-95 联机未集成**：服务器已部署、客户端模块完成，但主界面无入口、main 无状态上报/远程玩家挂载/模态与返回键互斥。修复见 code-review-fixed。
- **CR-96 G4 路缘脚底偏移未登记**：queue_curb_run 路缘顶面 0.28~0.36 无碰撞且未入地面偏移注册表，踩上陷脚。修复见 code-review-fixed。
- **CR-97 草地斑块压跑道**：操场侧条草地区 x±38.5 落在分道线上、两端区四角越出内场胶囊。修复见 code-review-fixed。
- **CR-98 main 死代码 `_lamp_mat`**：声明后从未赋值，夜间分支恒空转（路灯由 weather 系统驱动）。删除。
- **CR-99 人物/瓷砖贴图无 mipmap**：8 张人物贴图与 wall_tile 2 张 `mipmaps/generate=false` 远景闪烁；无损导入开 mipmap 不走 CR-86 的 ETC2 编码路径。修复见 code-review-fixed。

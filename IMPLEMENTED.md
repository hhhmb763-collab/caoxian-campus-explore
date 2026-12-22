# 已实现文档（IMPLEMENTED）

> 对照 `REQUIREMENTS.md` 逐条记录实现方式、验证情况、所在文件。未做的不得写成已做；真机未测一律标注。

验证口径：本地 Godot 4.4.1 headless import + 运行 180 帧无脚本错误；Xvfb 截图目检（地面/室内/设置/地图/夜晚）。真机（触屏多点、帧率发热、安卓字体）**未验证**，待 M5 出包后用户真机测。

| 需求 | 实现方式 | 文件 | 验证 |
|---|---|---|---|
| 校园建模 427×326m 真实比例 | 数据表驱动程序化生成：14 栋建筑、广场/停车场/400m 操场/篮球场、道路、围墙、校门、校外环境 | `data/campus.json`、`scripts/world/campus.gd`、`scripts/world/wb.gd` | 已验证（截图与卫星图布局一致） |
| 自由探索/飞行 | 步行 4.6m/s、疾跑、跳跃、飞行 22m/s 升降、触屏摇杆+右半屏拖动视角、WASD/空格/F | `scripts/player/player.gd`、`joystick.gd`、`hud.gd` | 已验证逻辑；真机手感未验证 |
| 建筑可进入 | 门洞/走廊/楼梯（斜坡碰撞，v0.1.1 踏步对齐+洞口净高≥2.6m+扶手碰撞）/室内家具 | `scripts/world/interior.gd` | 物理步行逐层验证 59 项 ok、穿模 max 0.026m；真机待测 |
| 路人 NPC | 40 人上限、红白/蓝黑校服、广场/主干道/操场巡逻、摆臂步态，数量随画质 | `scripts/systems/npc.gd`、`main.gd` | 已验证生成运行 |
| 公开仓库/云端构建 | GitHub Actions：Godot 4.5.1+Gradle、缓存构建工具（引擎/模板/SDK/NDK/Gradle/导入）、签名 Secrets、日志密钥注入、校验断言（包名/版本/min31/target35/arm64/INTERNET/log_config 入包/16KB/zipalign）、tag 发布 Release 附 SHA256 | `.github/workflows/build-android.yml`、`export_presets.cfg` | CI 构建验证（见 Release）；真机未验证 |
| 转 UE4 预留 | 引擎无关 JSON 数据表 + README 换算说明 | `data/campus.json`、README | 已实现 |
| 骁龙/天玑+安卓12~17 | Compatibility GLES3、arm64、minSdk31/target35（审计修正：此前 target36 串版；非 Gradle 时 min/target 不生效，M5 切 Gradle 落地）、ETC2、16KB 对齐 CI 校验（须 Godot 4.5.1 模板+Gradle） | `docs/compatibility.md` | 选型已落实；**出包验证未做（M5）** |
| 帧率五档 | 30/45/60/90/120，默认 60，刷新率提示，持久化 | `settings.gd`、`settings_panel.gd` | 已验证 UI；真机帧率未验证 |
| FPS 悬浮窗 | FPS/帧时间/1%low/档位/draw calls/节点/内存显存/GPU/坐标，默认关，F3/设置开关 | `perf_overlay.gd` | 已验证 |
| 画质+自定义 | 低/中/高/自动/自定义；缩放/阴影/路人数/AA/可视距离/树木密度/贴图逐项，即时生效持久化 | `settings.gd`、`settings_panel.gd`、`main.gd` | 已验证 UI 与应用逻辑 |
| 天气五档 | 晴/多云/雨/雪/打雷（闪电+程序化雷声），3 秒平滑过渡，粒子随画质，持久化 | `weather.gd` | 已验证运行；视觉效果真机未验证 |
| 小电车 | 生成按钮身旁生成、靠近驾驶提示、第三人称驾驶、40km/h、倾斜转弯、车灯、下车、碰撞、与飞行互斥；程序化建模（无合适 CC0 模型） | `vehicle.gd`、`main.gd` | 已验证逻辑；驾驶手感未验证 |
| 现成模型 | Kenney CC0 橡树（MultiMesh+碰撞，密度随画质）、轿车（停车场）；其余程序化；QAL 不入仓 | `assets/models/`、`LICENSES.md`、`docs/assets.md` | 已验证导入与运行 |
| 地图传送+导航 | 真实比例地图读 campus.json 绘制、建筑标注、玩家标记朝向、点选传送（入口前空地）/导航（箭头+距离）；驾驶传送先下车且电车一并到身旁，飞行传送落回地面 | `map_panel.gd`、`main.gd` | 已验证地图截图；点击交互真机未验证 |
| 昼夜+手电 | 时间预设清晨/正午/黄昏/夜晚/自动流逝（1 游戏小时=60 秒）；夜晚路灯亮、窗户亮灯、手电开关 | `main.gd`、`weather.gd`（时间缩放叠加） | 已验证夜晚截图 |
| 拍照模式 | 隐藏 UI 截图存 `user://photos/` | `main.gd` | 已验证逻辑；**存安卓相册未实现**（需媒体权限，下期） |
| 小地图+指南针 | 左上角 170×170、半径 90m、建筑矩形、玩家箭头、N/E/S/W | `minimap.gd` | 已验证截图 |
| 视角/校服 | 默认第三人称（SpringArm 防穿墙、室内拉近），按钮切第一人称，持久化；校服红白/蓝黑切换 | `main.gd`、`settings.gd` | 已验证截图 |
| 校园打卡 | 10 个打卡点靠近自动打卡，进度存 `user://checkins.cfg` | `main.gd` | 已验证逻辑 |
| NPC 随机互动 | 每局随机 20~30% 可互动（头顶「!」），靠近「对话」按钮，台词池结合天气/地点，停下转身面对玩家，60 秒冷却 | `data/dialogue.json`、`npc.gd`、`main.gd` | 已验证生成（9/40 等）；对话交互真机未验证 |
| 官方文档审计 | 本地文档库 godot-docs（4.4/4.5）对照审计，错误13/风险10/优化7；已修：触屏 device 常量、摇杆模态隔离、游戏按钮多点、电车胶囊/生成/隐形碰撞/物理排队、FXAA 改 MSAA 三档、性能窗显存、雷雨雨量、模态接线、Swappy 严格帧率 | 各模块文件 | 已验证 headless+功能测试；真机多点待测 |
| 精细化全校推广 | 洞口窗网格（各楼 bay 区分）、坡屋顶封檐、阳台、招牌编号牌、篮球场红绿重写、看台壁画、场地道具；节点 5410、draw≈71 | `campus.gd`、`wb.gd`、`landmarks.gd` | 已验证截图组 docs/m4_*.png |
| Kenney 家具/角色 | 课桌椅/上下铺/食堂桌椅 GLB 按栋 MultiMesh+碰撞；Mini Characters 男女换校服+walk/idle 动画（大头 Q 版，USE_MODEL 可回退） | `interior.gd`、`npc.gd`、`assets/models/`、`LICENSES.md` | 已验证导入运行；真机性能/比例观感待用户定夺 |
| 日志上传 | 官方 SDK 审查后重写队列化上报（批量/退避/去重/离线补传），Autoload，密钥 Secrets 注入本地无密钥禁用，设置开关+手动反馈，4.5+ Logger 自动捕获/4.4 降级 | `scripts/systems/log_center.gd`、`settings_panel.gd` | 已验证无密钥禁用+假服务器批量/离线；**真实上报待 CI 注入** |
| 规范化 | AGENTS.md 第 8 节规范化章节 | `AGENTS.md` | 已实现 |

| 精细化还原样板（校门→广场→主楼） | 程序化噪声+格纹纹理三平面映射、配色去饱和、光照/雾/饱和度校准、玻璃反光、窗带横档窗台、空调外机、接触阴影裙边、入口玻璃门、人行道斑马线宣传栏长椅垃圾桶、地标（主楼顶红字校徽/校门塔楼石碑/看台五环/广场旗杆）、Kenney 树木叶色校准 | `scripts/world/wb.gd`、`campus.gd`、`landmarks.gd`、`main.gd` | 已验证截图 `docs/m4_sample.png`；全校推广与对照航拍迭代进行中 |
| 目录重构 | scenes/scripts 分层/data/assets/docs，git mv 保历史，根目录只留核心文件 | 全仓库 | 已验证 headless import+运行 |

## 未实现 / 下期

- 路线图：跑圈计时、投篮小游戏、上下课铃声与作息表、季节切换、主楼电梯与天台、拍照存相册
| 代码审查修复 | CR-01~CR-44 修复（阻断4/错误13/风险多数），CR-45~65 优化排期下期 | `docs/code-review.md`、`docs/code-review-fixed.md` | 步行进门 14/14、假服务器 47 断言、集成自测 20 项；真机未验证 |

| v0.1.1 修复 | 楼梯穿模、电车滑动视角、120 帧上限、主角走路动画、第三人称相机枢轴 | interior/vehicle/player/settings/main | headless+自测+截图 docs/walk_anim.png；真机待测 |
| v0.1.2 大更新 | 真实人物 Quaternius CC0 主角/NPC（Q版备份 assets/backup+tag/分支，设置回滚）、情侣/老师/动物/成群气泡/雨伞、直升机、停车场汽车驾驶、三载具第一人称内饰+人称继承、复位按钮、路灯81盏自动、雪人、看台移东侧、篮球场竖向、宿舍间距、音效+场景环境音（含延迟雷声）、游戏内更新检测下载、设置更新日志、拍照入相册、性能优化（碰撞-12.4%/阴影实例-27.8%，不降画质） | npc/player/vehicle/helicopter/weather/campus/landmarks/audio_manager/update_checker/settings | headless+自测+截图 docs/v012_*.png；真机待测，FileProvider 安装待 CI 模板补丁 |

| v0.2.0 超级大版本 | 高画质双变体（标准Compatibility/HQ Mobile Vulkan同包名同签名、默认最高画质、quality_env Glow/FXAA/雾/探针、PBR材质+湿地面接线）、人物PBR+接触暗角、书包绑骨骼、脚陷地校准、FileProvider安装器、门卫追逃学彩蛋（设置可关）、设置显示变体 | CI/quality_env/wb/weather/npc/player/update_checker/guard_easter_egg/settings | headless+截图 docs/hq_*.png；审查 CR-70/71/72/75/86 已修，其余排 v0.2.1；CI 双变体断言全过、Release 已发布，真机待测 |

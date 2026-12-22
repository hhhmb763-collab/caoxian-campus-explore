# 曹县校园探索（Caoxian Campus Explore）

按真实比例还原的曹县高级技工学校安卓探索游戏。先用 Godot 4 开发，后续可能转型 UE4，因此校园布局做成引擎无关的数据表，生成逻辑与数据分离。

## 下载安装

到 [Releases](https://github.com/hhhmb763-collab/caoxian-campus-explore/releases) 下载最新 `CaoxianCampus-v<版本>-arm64.apk` 安装。要求 Android 12+、arm64（骁龙/天玑均可）。操作：左摇杆移动、右半屏拖动视角，按钮飞行/跳跃/地图传送/生成小电车/设置（帧率、画质、天气、FPS 悬浮窗）。

## 当前进度（分步推进）

![M2 俯瞰](docs/m2_overview.png)

- ✅ M1 素材核对 + 真实尺寸：校园约 427×326m（占地 200 余亩），游戏按 427×326m、1 单位 = 1 米建，不压缩地图
- ✅ M2 公开仓库 + 引擎无关校园数据表 + Godot 工程骨架：数据驱动生成建筑/道路/操场/广场
- ✅ M3 玩家控制（步行/疾跑/跳跃/飞行/触屏摇杆）+ 建筑可进入（门洞/楼梯/教室宿舍食堂室内）+ 设置页（帧率五档/画质自定义/天气五档/FPS 悬浮窗）+ 小电车载具 + NPC 路人（原 M4 提前集成）
- ✅ M4 精细化全校推广 + 官方文档审计修复 + Kenney 家具/角色模型 + 日志上传
- ✅ M5 云端构建工作流（缓存构建工具）+ Release APK

v0.1.0 先按已有卫星图与视频素材交付可玩版，后续按实景照片继续迭代校准细节。

## 校园布局（卫星图真实方位，北上）

- 南边：校门 → 中央广场 → 主楼（8 层，玻璃幕墙入口 + 宽台阶，楼顶红字“自立自强 拼搏奉献”）
- 东边：400m 标准跑道操场（外廓约 177×92m，足球场 105×68m）+ 篮球场；教学楼 1/2/3、艺体楼在操场西侧
- 西边：实训楼 1/2/3、党校
- 北边一排：职高宿舍、男生宿舍、女生宿舍、食堂、党校宿舍
- 建筑灰白墙面、深蓝屋顶檐口；教学/实训楼约 75×20m、5 层，宿舍 6 层，层高约 3.6m

## 数据驱动结构

```
data/campus.json      引擎无关布局数据（建筑/道路/场地/颜色/出生点，真实米制）
scripts/world/campus.gd     读 JSON 重建校园（Godot 生成逻辑）
scripts/world/wb.gd         批处理建模工具（MultiMesh 合批 + 碰撞）
scripts/world/main.gd       环境光照 + 相机（M3 起为玩家控制）
```

坐标约定：原点 = 校园中心，`x` 向东为正，`z` 向南为正（北 = `-z`），`y` 向上，单位 = 米。建筑 `x/z` 为中心点，`w` 为东西向长度，`d` 为南北向进深。改建筑位置/尺寸/层数只需改 `data/campus.json`，不用动代码。

## 后续移植 UE4 说明

- **数据可直接复用**：`data/campus.json` 是纯 JSON，UE4 用 C++（`FJsonSerializer`）或 Blueprint（Json Blueprint Utilities 插件）读取后，按同样的建筑参数表用 Actor/InstancedStaticMesh 重建校园即可，布局不用重测。
- **坐标系换算**：本数据为 Godot 风格 Y-up（x 东、y 上、z 南）。UE 为 Z-up、单位厘米、左手系（x 前、y 右、z 上）。若 UE 里约定 x 向北、y 向东，则换算为：`UE_X = -z * 100`（北），`UE_Y = x * 100`（东），`UE_Z = y * 100`（上）。建筑尺寸 w/d/floors 同乘 100 转厘米。
- **需在 UE 重写的逻辑**：玩家控制（CharacterMovement/飞行模式）、触屏虚拟摇杆 UI（UMG）、NPC 巡逻（AIController/行为树或简单样条移动）、楼名牌文字（TextRender/UMG Widget 组件）、材质与光照（Lumen/移动端光照档位）。这些是引擎相关层，数据层不受影响。
- **构建差异**：UE4 无法在 GitHub 官方 runner 上构建（Epic 授权 + 引擎体积），需自托管 runner（装 UE4.27 + Android SDK/NDK 的机器）或本地打包；Godot 版可直接用 GitHub Actions 云端构建 APK。

## 系统 / 处理器适配

- **目标设备**：一加 Ace 5（PKG110，Android 17，arm64）为真机基准；适配范围为**骁龙 + 天玑芯片、Android 12~17**。
- **CPU 架构**：APK 只构建 **arm64-v8a**（现代手机主流，包体小、性能好）；默认不加 arm32（armeabi-v7a），如后续需要兼容老设备再评估开启。
- **渲染器**：Godot **Compatibility（OpenGL ES 3.0）**，保证中低端 GPU 兼容，不走 Vulkan-only 路线。
- **系统版本**：**minSdk = 31（Android 12）**，覆盖 Android 12~17；targetSdk = 35（Godot 4.5.1 + Gradle 构建定版，NDK r28b；Android 17 真机可正常运行 target 35 的 APK）。
- **GPU 兼容**：Compatibility 渲染器基于 OpenGL ES 3.0，Godot 官方文档确认 Adreno 306 / Mali-T628 起支持，覆盖骁龙 Adreno 与天玑 Mali/Immortalis。
- **16KB page size**：CI 构建后校验 APK 原生库 16KB 对齐（Android 官方要求，NDK r28+ 默认对齐）；须用 Godot ≥4.5 的导出模板（4.4 及更早模板 .so 未做 16KB 对齐，M5 构建时升级引擎版本并跑 llvm-objdump/zipalign -P 16 三条校验，不合格 CI 失败）。
- **纹理压缩**：Compatibility 渲染器下用 ETC2（ASTC 的 High Quality 选项在 Compatibility 下禁用，切 Mobile/Vulkan 实验版时再评估）。
- **性能分档**（设置页自由切换低/中/高/自动/自定义，自动按 GPU 推荐；自定义可逐项调渲染缩放50%~100%、阴影关/低/高、路人0~60、抗锯齿关/MSAA2x/4x（FXAA 在 Compatibility 下不支持）、可视距离150~600m、树木密度0%~100%、贴图质量低/中/高（mipmap bias 运行时生效）；预设档位即给这些参数赋一组值，改任一项自动切自定义；全部即时生效不重启、持久化保存；与帧率五档、FPS 悬浮窗开关同放设置页）：
  - 低：渲染缩放 0.6、关阴影、NPC 12
  - 中：渲染缩放 0.8、阴影开（单级联）、NPC 25
  - 高：渲染缩放 1.0、阴影高质量、NPC 40（MSAA 2x 可选）
  - 动态分辨率按帧时间自动微调渲染缩放；帧率档位 30/45/60/90/120 可切换（默认 60，设置里按屏幕刷新率提示，90/120 档更发热耗电；物理 tick 固定 60 + 物理插值保证高刷平滑；选择持久化保存）。
- **性能悬浮窗**：FPS/帧时间/1% low、档位、draw calls、节点数、内存/显存、GPU 名称、玩家坐标；默认关，设置或 F3 开关，状态持久化。
- **输入**：触屏（虚拟摇杆 + 拖动视角 + 按钮）与键盘鼠标（WASD/空格/F 飞行）双支持。
- **场景性能**：静态校园用 MultiMesh 批处理合批（几种材质 = 几个 draw call），碰撞形状挂单一 StaticBody，控制节点数量。

## 构建（M5 落地）

GitHub Actions 云端构建安卓 APK（arm64），推 `vX.Y.Z` 标签自动发布 Release 附 APK。本地不构建 APK，只用 Godot headless 做脚本/场景校验：

```bash
godot --headless --path . --quit-after 10
```

# 曹县校园探索（Caoxian Campus Explore）

按真实比例还原的曹县高级技工学校安卓探索游戏。先用 Godot 4 开发，后续可能转型 UE4，因此校园布局做成引擎无关的数据表，生成逻辑与数据分离。

## 当前进度（分步推进）

![M2 俯瞰](docs/m2_overview.png)

- ✅ M1 素材核对 + 真实尺寸：校园约 427×326m（占地 200 余亩），游戏按 430×330m、1 单位 = 1 米建，不压缩地图
- ✅ M2 公开仓库 + 引擎无关校园数据表 + Godot 工程骨架：数据驱动生成建筑/道路/操场/广场
- ⏳ M3 玩家控制（步行/飞行/触屏摇杆）+ 建筑可进入（门洞/楼梯/室内）
- ⏳ M4 NPC 路人 + 细节（校门塔楼/看台/楼顶字/树木路灯）
- ⏳ M5 云端构建工作流 + Release APK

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
scripts/campus.gd     读 JSON 重建校园（Godot 生成逻辑）
scripts/wb.gd         批处理建模工具（MultiMesh 合批 + 碰撞）
scripts/main.gd       环境光照 + 相机（M3 起为玩家控制）
```

坐标约定：原点 = 校园中心，`x` 向东为正，`z` 向南为正（北 = `-z`），`y` 向上，单位 = 米。建筑 `x/z` 为中心点，`w` 为东西向长度，`d` 为南北向进深。改建筑位置/尺寸/层数只需改 `data/campus.json`，不用动代码。

## 后续移植 UE4 说明

- **数据可直接复用**：`data/campus.json` 是纯 JSON，UE4 用 C++（`FJsonSerializer`）或 Blueprint（Json Blueprint Utilities 插件）读取后，按同样的建筑参数表用 Actor/InstancedStaticMesh 重建校园即可，布局不用重测。
- **坐标系换算**：本数据为 Godot 风格 Y-up（x 东、y 上、z 南）。UE 为 Z-up、单位厘米、左手系（x 前、y 右、z 上）。若 UE 里约定 x 向北、y 向东，则换算为：`UE_X = -z * 100`（北），`UE_Y = x * 100`（东），`UE_Z = y * 100`（上）。建筑尺寸 w/d/floors 同乘 100 转厘米。
- **需在 UE 重写的逻辑**：玩家控制（CharacterMovement/飞行模式）、触屏虚拟摇杆 UI（UMG）、NPC 巡逻（AIController/行为树或简单样条移动）、楼名牌文字（TextRender/UMG Widget 组件）、材质与光照（Lumen/移动端光照档位）。这些是引擎相关层，数据层不受影响。
- **构建差异**：UE4 无法在 GitHub 官方 runner 上构建（Epic 授权 + 引擎体积），需自托管 runner（装 UE4.27 + Android SDK/NDK 的机器）或本地打包；Godot 版可直接用 GitHub Actions 云端构建 APK。

## 构建（M5 落地）

GitHub Actions 云端构建安卓 APK（arm64），推 `vX.Y.Z` 标签自动发布 Release 附 APK。本地不构建 APK，只用 Godot headless 做脚本/场景校验：

```bash
godot --headless --path . --quit-after 10
```

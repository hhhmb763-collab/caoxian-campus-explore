# Blender 渲染建模 · 评估与排期（2026-12-23）

用户要求（2026-12-23 21:06）：校园游戏使用 Blender 渲染建模。
按预发布排队规矩已写入 `v0.3.1-预发布.md`，不打乱当前版本，逐步实施。

## 本机评估（实测）

- 磁盘：可用 110GB，充足；Blender apt 版 4.0.2 安装体积约 77MB（+依赖）。
- 内存：总 7.8GiB，评估时可用仅约 233MiB（多 Agent 并行占用），
  **Blender 必须限并行**：单进程、渲染用 EEVEE/Workbench 低采样、
  禁 Cycles 高采样全景渲染；建模脚本本身内存占用低（纯几何生成）。
- CPU：4 核。脚本建模秒级；离线预览渲染单张 1280×720 EEVEE 可接受。
- **定版（2026-12-23 用户确认）：Blender 建模与渲染走 GitHub Actions 云端**，
  本地不装不跑（内存不多），本地只写 `tools/blender/*.py` 脚本。
  公开仓库标准 runner 免费不限量：4 vCPU / 16GB RAM / 14GB SSD，单 job 上限 6h；
  无 GPU，预览渲染用 Cycles CPU 32 采样（EEVEE 需 OpenGL 在 runner 不可靠）。
  Blender 4.2.9 官方 tarball 用 actions/cache 缓存，首次下载约 350MB，
  后续命中缓存秒启动；单栋建模+720p 预览预计 2~5 分钟。
  GLB/预览图出 artifact，手动触发可选 commit 回仓库。
  workflow：`.github/workflows/blender.yml`（手动触发选脚本 / push tools/blender/** 自动跑）。

## 为什么用 Blender、边界在哪

- 现状：14 栋建筑由 `scripts/world/campus.gd`+`wb.gd` 程序化生成
  （MultiMesh 合批，数据驱动 `data/campus.json` 真实尺寸），
  半写实 G2 已做墙面/窗框/夜亮窗。程序化优势是尺寸精确、合批省 draw call。
- Blender 增益：立面层次（檐口、雨棚、台阶、柱廊、坡屋顶脊瓦）、
  校门塔楼/看台/石碑等异形地标的真实造型、UV 展开后贴图更自然、
  离线渲染预览图提前看质感（不用进游戏截图迭代）。
- 边界：**不全量替换**。Blender 模型逐栋替换、与程序化版同机位对比，
  用户确认样板再推广；`campus.json` 坐标尺寸不变（1 单位=1 米，
  Blender 场景单位设米、原点对齐建筑中心、导出 GLB 时 -Z 前向对齐 Godot）。
- 室内/碰撞/楼梯/NPC 路网仍走现有程序化逻辑，Blender 只做外观壳体+道具，
  避免破坏可进入与寻路。

## 面数与安卓性能预算

- 单栋建筑 GLB 目标 ≤ 30k 三角面（主楼 ≤ 50k），全校建筑增量 ≤ 300k 面；
  现桌面实测全场图元 1.55~2.32M，增量控制在约 15% 内。
- 材质：每栋 ≤ 4 个材质槽（墙面/玻璃/屋顶/ trim），复用现有半写实
  PBR 贴图与调色，玻璃单独材质保留夜亮窗逻辑（亮窗比例需拆批，见 G0 审计）。
- LOD：Godot 导入自动 LOD + 可视距离沿用现有画质档；远景建筑可保留程序化版。
- 包体：GLB 用 Draco/meshopt 压缩评估，单栋 ≤ 1.5MB，全校增量 ≤ 10MB
  （现双包各约 78MiB，上限 150MB 有余量）。
- 双变体共用同一 GLB；纹理 ETC2/ASTC 回退沿用现有策略。

## 建模流水线（脚本化、可复现）

```
tools/blender/            # 新增目录（脚本入仓，.blend 不入仓或 LFS 评估）
  common.py               # 材质/UV/导出/面数统计公共库
  build_main_building.py  # 读 data/campus.json 参数生成
  build_teaching.py / build_gate.py / build_stand.py ...
  render_preview.py       # 固定机位 EEVEE 预览渲染
assets/models/blender/    # 导出的 GLB（入仓，LICENSES 登记自制）
docs/blender_preview_*.png
```

- 脚本读 `campus.json`（宽/深/层数/颜色），改数据重跑即更新模型，
  与引擎无关数据表原则一致，后续转 UE4 同样可复用 GLB。
- 每栋导出时脚本自动报：三角面数、材质数、包体、包围盒与数据表尺寸偏差，
  超预算直接报错不导出。
- 预览渲染：与 8 机位基线同参数出图，Blender 渲染图 + Godot 实机截图
  两张都给用户看（Blender 渲染≠游戏内效果，如实标注）。

## 替换与回滚策略

- 设置开关「建筑模型：程序化 / Blender」默认程序化，样板确认后改默认；
  程序化生成代码不删，备份即现状本身，回滚零成本。
- 逐栋替换顺序（地标优先）：校门 → 主楼 → 看台 → 教学楼（1 栋样板，
  其余同参数复制）→ 实训楼/宿舍/食堂/艺体楼/党校。
- 每栋替换后回归：headless 校验、8 机位截图、draw call/图元对比、
  碰撞与进出建筑、NPC 路网不受影响。

## 排期（v0.3.1 排队内分批，不阻塞其他需求）

| 阶段 | 内容 | 产出 |
|---|---|---|
| B0 | Blender CLI 落地（apt 或持久 tarball）+ hello 脚本验证导出 GLB 进 Godot | 可复现命令、空场景 GLB 导入验证 |
| B1 | 校门样板：塔楼/竖字/石碑/伸缩门建模 + 预览渲染 + 游戏内替换开关 | 样板对比图，用户确认质感 |
| B2 | 主楼 + 看台 | 同机位对比、面数/包体报告 |
| B3 | 教学楼样板 → 同类建筑参数化推广（实训/宿舍/食堂等） | 全校建筑 GLB |
| B4 | 道具：路灯/长椅/篮球架/旗杆等高频道具（MultiMesh 实例化 GLB） | 道具替换、性能回归 |
| B5 | 审查闭环、文档三件套同步、随版本发布 | Release 说明注明 |

每阶段完成汇报，等用户确认样板再推广下一批（与半写实样板流程一致）。

## 风险

- 内存紧：渲染与多 Agent 并行冲突时排队串行，预览图降分辨率。
- Blender 版本差异：脚本只用稳定 API（bpy.ops.mesh/导出 glTF），
  4.0 与 4.5 LTS 均可跑；导出参数写死在 common.py。
- 质感落差：Blender 渲染好看不等于 Godot Mobile/Compatibility 实时效果，
  以游戏内截图为确认标准，Blender 图仅作造型预览。

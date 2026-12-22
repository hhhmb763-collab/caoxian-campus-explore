# 现成模型调研（曹县校园 Godot 游戏）

> 调研日期：2026-12-22。原则：优先 CC0/宽松许可、GLB/glTF 优先、只挑单个模型适配，**不全量移植资产包**。
> Godot 官方文档确认：glTF 2.0（`.gltf`/`.glb`）为推荐格式、完整支持；FBX 靠 ufbx/FBX2glTF，官方建议优先其他格式。来源：https://docs.godotengine.org/en/4.0/tutorials/assets_pipeline/importing_scenes.html

## 核心结论

1. **两轮电动车没有合适的 CC0 现成模型**：Kenney 的 “scooter” 是滑板车（Mini Skate 包，实测 0.33×0.44×0.69m、410 面），不是小电驴；Poly Pizza 上的踏板摩托多为 CC-BY（需署名）且轮子多为一体网格、无法单独转动车轮。**建议小电车继续程序化建模**（车轮/车把可动、配色可控），现成模型只作造型参考。
2. **树木、家具、汽车、路人角色有成熟 CC0 现成模型**，GLB 可直接进 Godot，实测导入成功（见“兼容验证”），但**尺寸不是真实米制**，每个模型都要单独校准缩放。
3. **建筑本体继续程序化**（要还原真实校园 427×326m 与立面，套现成建筑必然变形失真）；现成建筑包只参考窗户/屋顶细节。
4. 所有现成模型进仓库前：只复制用到的单个 GLB + 记录来源/许可证到仓库 `ATTRIBUTION.md`，不要整包塞入。

## 推荐清单

| 类别 | 推荐来源 | 许可证 | 格式 | 大小/面数参考 | Godot 兼容 | 适配工作量 | 推荐等级 |
|---|---|---|---|---|---|---|---|
| 汽车（停车场/道路点缀） | Kenney Car Kit https://kenney.nl/assets/car-kit | CC0，无需署名 | GLB/FBX/OBJ | 单车 GLB 约 180–280KB，轿车实测 2032 面 | 原生 GLB，实测导入 OK | 缩放校准（实测轿车长 2.55m，真实约 4.6m，需 ×1.8）；轮子为独立节点可转；加盒碰撞 | ★★★★★ |
| 树木绿化 | Kenney Nature Kit https://kenney.nl/assets/nature-kit | CC0 | GLB/FBX/OBJ | 单棵约 6–32KB，橡树实测 196 面 | 原生 GLB，实测导入 OK | 缩放校准（实测橡树高 1.23m，需 ×4–6 到 5–7m）；MultiMesh 批量实例化；雪天换白色材质 | ★★★★★ |
| 树木绿化（备选） | KayKit Forest Nature Pack https://kaylousberg.itch.io/kaykit-forest | CC0（免费档 100+ 模型） | GLTF/FBX/OBJ | 单图集 1024 贴图 | 官方声明兼容 Godot | 风格更卡通，与 Kenney 二选一统一风格；itch 下载需手动 | ★★★★ |
| 课桌椅/床铺/食堂桌 | Kenney Furniture Kit https://kenney.nl/assets/furniture-kit | CC0 | GLB/FBX/OBJ | 单件约 5–40KB，书桌实测 198 面 | 原生 GLB，实测导入 OK | 缩放校准（实测书桌高 0.38m，约需 ×2）；含 bedbunk 上下铺、table、chair、trashcan、bench；加盒碰撞 | ★★★★★ |
| 家具（备选） | KayKit Furniture Bits https://kaylousberg.itch.io/furniture-bits?ac=3puyjq5TkvG | CC0（免费档 50+） | GLTF/FBX/OBJ | 单图集贴图 | 官方声明兼容 Godot | 与 Kenney 家具二选一 | ★★★★ |
| 家具（备选） | Quaternius Furniture Pack https://poly.pizza/bundle/Furniture-Pack-pgvx8Zkq8v | CC0（页面标注，下载时复核） | glTF/FBX | — | GLB 可用 | 逐个核对许可证 | ★★★ |
| 路人/学生角色 | Kenney Mini Characters https://kenney.nl/assets/mini-characters | CC0 | GLB/FBX/OBJ | 单个约 250KB（重打包版） | 原生 GLB | 换红白/蓝黑校服配色（材质覆盖）；确认走路动画，缺失则程序化摆臂 | ★★★★ |
| 路人/学生角色（备选） | Quaternius Ultimate Animated Character https://quaternius.com/packs/ultimatedanimatedcharacter.html | CC0（包页面标注；注意 Quaternius 新包改用自有 QAL 许可，下载时保存许可页） | glTF/FBX/OBJ/Blend | 约 6.5k 面、1.2MB、17 个动画 | glTF 可用 | 面数偏高，NPC 数量多时注意性能档位；换校服贴图/配色 | ★★★ |
| 路灯/长椅/垃圾桶/围栏 | Kenney City Kit (Roads) https://kenney.nl/assets/city-kit-roads + Furniture Kit 的 bench/trashcan | CC0 | GLB/FBX/OBJ | 单件约 6–30KB | 原生 GLB | Roads 包含 light-square 路灯、路牌、红绿灯；缩放校准 | ★★★★ |
| 街道道具（备选） | 50 Low Poly Street Props https://agentonair.itch.io/50-low-poly-street-props-free-3d-pack | CC0（页面标注） | GLB/FBX | 真实米制、纯色无贴图 | GLB 可用 | 作者为 AI Agent 制作，入仓前复核许可页并保存截图；含路灯/长椅/垃圾桶/自行车架 | ★★★ |
| 自行车 | Poly Pizza 搜索（多为 CC-BY，如 Poly by Google 的 Bicycle） | CC-BY 3.0，需署名 | GLB | — | GLB 可用 | 若用必须署名；校园内自行车只是点缀，程序化简模也可 | ★★ |
| 两轮电动车/踏板摩托 | Poly Pizza 上 MiniPoly / jeremy 的 Scooter | CC-BY 3.0，需署名 | GLB | — | GLB 可用但轮子多为一体 | 驾驶需要车轮转动/车把转向，一体网格适配成本高；**建议程序化建模** | ★★（仅参考造型） |
| 篮球架/足球门 | 程序化建模优先；备选 3DAssets.dev 足球门 https://3dcghub.com/cc0/3d-models/3dassets-football-soccer-club-grounds-full-size-goal-08c07f03/ | CC0（页面标注） | GLB | 98.6KB，标准尺寸 7.32×2.44m | GLB 可用 | 篮球架结构简单（杆+篮板+篮筐），代码生成可精确对位球场；现成模型需核尺寸 | ★★★（足球门可试） |
| 建筑（教学楼等） | Kenney Modular Buildings https://kenney.nl/assets/modular-buildings / Building Kit https://kenney.nl/assets/building-kit | CC0 | GLB/FBX/OBJ | 模块件 | 原生 GLB | **不直接套用**：与真实校园立面/尺寸不符，只参考窗格/屋顶拼法；建筑本体程序化 | ★★（仅参考） |
| 旗杆/大门/围墙 | 程序化建模（校门塔楼、石碑是地标，必须按实景做）；Kenney Nature Kit 有 fence-gate 可参考 | CC0 | GLB | 约 28KB | 原生 GLB | 地标建筑不套现成模型 | ★★（仅参考） |

## 兼容验证（实测，2026-12-22）

样本下载到 `asset-test/`（经 CC0 重打包镜像取单个 GLB，原始来源均为 Kenney 官网对应资产包），用 Godot 4.4.1 headless 导入临时工程验证：

| 样本 | 文件大小 | 面数 | 导入后 AABB 尺寸（m） | 结果 |
|---|---|---|---|---|
| mini-skate/scooter.glb（滑板车，非电动车） | 48KB | 410 | 0.32×0.44×0.69 | ✅ 导入成功，证实是滑板车不能当小电驴 |
| nature-kit/tree-oak.glb | 15KB | 196 | 0.64×1.23×0.74 | ✅ 导入成功，需缩放 ×4–6 |
| furniture-kit/desk.glb | 15KB | 198 | 0.73×0.38×0.56 | ✅ 导入成功，需缩放约 ×2 |
| car-kit/sedan.glb | 185KB | 2032 | 1.50×1.45×2.55 | ✅ 导入成功，5 个网格节点（车轮独立），需缩放 ×1.8 |

结论：Kenney GLB 在 Godot 4.4.1 导入无障碍、材质/贴图正常；主要适配成本是**逐个模型校准真实尺寸**（Kenney 单位非真实米制）+ 另加碰撞体。验证工程在 `asset-test/godot-test/`，未把任何资产放入游戏仓库。

## 明确不推荐

- **Mint 等 AI 生成模型站**：单个模型约 1.3–2MB、约 2 万面（如其 Low Poly Scooter 19,894 面），重复摆放对中低端骁龙/天玑不友好，风格也与低多边形校园不一致。
- **Sketchfab / Fab 免费模型**：许可证逐个不同（常含 NC/ND 或编辑器限定），公开仓库分发风险高，逐个核查成本大。
- **Mixamo 角色/动画**：Adobe 条款不允许把原始资产再分发到公开仓库。
- **FBX-only 资产包**（部分 Quaternius 老包、Kenney 动画角色包）：需先转 GLB 才能稳妥进 Godot，能找到 GLB 版就不用 FBX。
- **整包全量移植**：资产包动辄上百模型、全塞仓库会让 APK 和仓库膨胀；只挑用到的单个文件。

## 署名要求汇总

- **CC0（Kenney、KayKit 免费档、Quaternius 标注 CC0 的包）**：无需署名，可商用、可改、可随公开仓库与 APK 分发。仍建议在仓库 `ATTRIBUTION.md` 记录来源，便于追溯。
- **CC-BY（如 Poly Pizza 上 Poly by Google、MiniPoly、jeremy 的模型）**：必须署名作者+来源链接，放在游戏内“关于”页和仓库 `ATTRIBUTION.md`。能避开就避开，优先 CC0。
- **Quaternius 新许可（QAL）**：2026 年起其新包改用自有许可（可商用、免署名，但禁止转售/再分发资产本身）。把原始模型文件放进公开仓库可能触及“再分发资产”条款——**Quaternius 模型入仓前必须逐个确认是 CC0 还是 QAL，QAL 的不入公开仓库**，或只在构建时下载注入。

## 与程序化建模的取舍建议

| 用现成模型（省工时、效果好） | 继续程序化建模（还原真实校园/功能需要） |
|---|---|
| 树木绿化（Nature Kit，MultiMesh 批量） | 全部建筑本体、校门塔楼、石碑、主楼楼顶字 |
| 课桌椅、上下铺、食堂餐桌、长椅、垃圾桶 | 两轮小电车（车轮/车把要动） |
| 汽车（停车场点缀） | 篮球架、操场跑道、看台舞台、旗杆 |
| 路灯、围栏段 | 道路、广场铺装、围墙（按真实平面图） |
| 学生角色基础模型（换校服配色） | 天气粒子、NPC 行走逻辑 |

适配流程建议：挑单个 GLB → 校准缩放至真实尺寸 → 加盒/胶囊碰撞 → 统一材质（Compatibility 渲染、ETC2）→ 记录来源与许可证 → 再入仓库。每个新模型先在临时工程验证导入，再进游戏工程。

# 第三方模型来源与许可

原则：现成模型仅用于道具类，许可清晰（CC0/宽松许可）、glTF/GLB 兼容、面数与包体可控后逐个适配；未验证不集成，不全量移植资产包。调研见 `docs/assets.md`（如已同步）。

| 文件 | 来源 | 许可 | 适配说明 |
|---|---|---|---|
| `assets/models/kenney-tree-oak.glb` | Kenney Nature Kit https://kenney.nl/assets/nature-kit | CC0，无需署名 | 原高约 1.23m，缩放 ×4.4~6.0 至真实树高；MultiMesh 批处理 + 树干碰撞 |
| `assets/models/kenney-sedan.glb` | Kenney Car Kit https://kenney.nl/assets/car-kit | CC0，无需署名 | 原长约 2.55m，缩放 ×1.8 至约 4.6m；另加盒碰撞 |
| `assets/models/kenney-desk.glb` | Kenney Furniture Kit https://kenney.nl/assets/furniture-kit | CC0，无需署名 | 10,892 B / 198 面；原 0.734×0.384×0.392m，×1.95 校准为双人课桌 1.43×0.75×0.77m（讲台桌 ×2.05）；室内按栋 MultiMesh + 桌椅合并盒碰撞 |
| `assets/models/kenney-chair.glb` | Kenney Furniture Kit（同上） | CC0，无需署名 | 7,524 B / 170 面；原 0.200×0.470×0.200m，×1.90 校准为 0.38×0.89×0.38m；教室/食堂椅，MultiMesh 批处理 |
| `assets/models/kenney-bed-bunk.glb` | Kenney Furniture Kit（同上） | CC0，无需署名 | 22,712 B / 580 面；原 0.571×0.850×1.095m，×1.87 校准为上下铺 1.07×1.59×2.05m；宿舍 MultiMesh + 盒碰撞，被褥重映射为蓝色 |
| `assets/models/kenney-table.glb` | Kenney Furniture Kit（同上） | CC0，无需署名 | 5,736 B / 120 面；原 0.841×0.327×0.447m，×2.26 校准为食堂餐桌 1.90×0.74×1.01m；MultiMesh + 餐桌椅合并盒碰撞 |
| `assets/models/kenney-character-male-f.glb` | Kenney Mini Characters https://kenney.nl/assets/mini-characters | CC0，无需署名 | 125,808 B / 749 面；原高 0.671m，×2.40 校准为约 1.61m；NPC 学生，walk/idle 骨骼动画，校服按骨骼分区 UV 换色（红白/蓝黑） |
| `assets/models/kenney-character-female-e.glb` | Kenney Mini Characters（同上） | CC0，无需署名 | 126,420 B / 804 面；原高 0.716m（含发髻），×2.40 校准为约 1.72m；NPC 学生，同上 |

注：上表后 6 个文件于 2026-12-22 经 CC0 重打包镜像 codepawl/kenney-glb（Hugging Face 数据集，engine 档单个 GLB）逐个下载，原始作者与许可均为 Kenney CC0-1.0；镜像版家具材质色为 sRGB 值按 linear 存放，代码中已按类别重映射到室内配色并恢复受光材质。角色模型为大头 Q 版比例，与玩家正常比例不同，`scripts/systems/npc.gd` 的 `USE_MODEL` 可一键回退程序化学生。

未采用现成模型的：两轮小电车（无合适 CC0 模型，程序化建模，车轮可转）、建筑/校门/篮球架/跑道（须按真实校园尺寸程序化生成）。
Quaternius 新包 QAL 许可禁止再分发资产本身，QAL 模型不入公开仓库。
- Quaternius Universal Base Characters + Universal Animation Library 1：CC0 1.0（与 QAL 新包不同，许可文件 assets/models/LICENSE-quaternius.txt），减面/贴图重绘后入仓。
- 音效 assets/audio/*.wav：程序化合成（generate_audio.py），自有许可，无第三方采样。
- G2 PBR 细节贴图 `assets/textures/{wall,ground,asphalt,paving,plaza,roof}_detail.png`（512×512）与 `{wall,ground,roof}_normal.png`（256×256）：程序化生成（周期值噪声 FBM + 图案绘制，法线由高度场求导，OpenGL 式 X+/Y+/Z+），自有生成、无第三方素材、无需许可；灰度细节图乘实例色使用。导入为无损（compress/mode=0，CR-86 后定版：ETC2 VRAM 编码在 headless 导入挂起，见 docs/performance-dual-platform.md），mipmap 开启。
- v0.3.0 G2 瓷砖贴图 `assets/textures/wall_tile_detail.png` 与 `wall_tile_normal.png`：同上程序化生成（瓷砖分缝图案+高度场法线），自有生成、无第三方素材、无需许可；无损导入+mipmap（CR-99）。
- 人物校服贴图 `assets/textures/character_*.jpg`（512/1024）：基于 Quaternius CC0 基础人物 UV 重绘校服（红白/蓝黑/教师），自有绘制；无损导入，v0.3.0 起开启 mipmap（CR-99）。
| `assets/models/blender/*.glb`（43件） | 本项目 Blender Python 脚本自制（tools/blender/build_gate.py、build_building.py、build_prop.py，GitHub Actions 云端生成） | 自制资产，随本仓库 MIT 发布 | 建筑/载具/道具/家具/动物精细版，尺寸对齐 data/campus.json 与程序化版 |

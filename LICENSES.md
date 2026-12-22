# 第三方模型来源与许可

原则：现成模型仅用于道具类，许可清晰（CC0/宽松许可）、glTF/GLB 兼容、面数与包体可控后逐个适配；未验证不集成，不全量移植资产包。调研见 `docs/assets.md`（如已同步）。

| 文件 | 来源 | 许可 | 适配说明 |
|---|---|---|---|
| `assets/models/kenney-tree-oak.glb` | Kenney Nature Kit https://kenney.nl/assets/nature-kit | CC0，无需署名 | 原高约 1.23m，缩放 ×4.4~6.0 至真实树高；MultiMesh 批处理 + 树干碰撞 |
| `assets/models/kenney-sedan.glb` | Kenney Car Kit https://kenney.nl/assets/car-kit | CC0，无需署名 | 原长约 2.55m，缩放 ×1.8 至约 4.6m；另加盒碰撞 |

未采用现成模型的：两轮小电车（无合适 CC0 模型，程序化建模，车轮可转）、建筑/校门/篮球架/跑道（须按真实校园尺寸程序化生成）。
Quaternius 新包 QAL 许可禁止再分发资产本身，QAL 模型不入公开仓库。

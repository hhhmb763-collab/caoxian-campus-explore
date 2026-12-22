# Q 版人物备份（v0.1.0/v0.1.1）

替换真实人物前的完整备份：Kenney Mini Characters 男女模型+贴图、player.gd/npc.gd（含校服配色逻辑）。
双保险：git tag `characters-q-v0.1.1` 与分支 `backup/characters-q`。

## 回滚
1. 设置页人物模型开关切回「Q版」（配置 characters/model=q）重启游戏；或
2. 代码回滚：`git checkout backup/characters-q -- scripts/player/player.gd scripts/systems/npc.gd assets/models/` 后重新构建。

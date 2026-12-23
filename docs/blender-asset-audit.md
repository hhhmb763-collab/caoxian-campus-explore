# Blender 全资产清单审计（2026-12-23 用户：能建模渲染全部不要漏）

状态：✅ 已云端建模+预览图回仓 / 🔄 建模中（Actions 并行） / ⏳ 排队补齐 / ➖ 不适用 Blender（程序化/贴图/粒子更合适，注明原因）

## 建筑（16/16 ✅）
- [x] 主楼 main ✅ / 教学楼1-3 ✅ / 实训楼1-3 ✅
- [x] 党校宿舍/女生宿舍/男生宿舍/职高宿舍 ✅ / 食堂 ✅
- [x] 艺体楼 ✅ / 党校 ✅ / 操场看台（含座椅）✅ / 校门（塔楼/石碑/伸缩门/门卫室/门楣）✅

## 载具 🔄
- [ ] 小电驴 ebike 🔄 / 汽车 car 🔄 / 直升机 helicopter 🔄

## 植被 🔄
- [ ] 圆冠树 tree_round 🔄 / 针叶树 tree_pine 🔄 / 垂枝树 tree_willow 🔄
- [ ] 灌木 shrub ⏳ / 花簇 flower_cluster ⏳
- 草坪/草丛 ➖ 地面材质+面片（MultiMesh 密度性能优先）

## 校园道具 🔄/⏳
- [ ] 路灯 streetlight 🔄 / 篮球架 basketball_hoop 🔄 / 书包 backpack 🔄
- [ ] 长椅 bench ⏳ / 垃圾桶 trash_bin ⏳ / 旗杆红旗 flagpole ⏳
- [ ] 宣传栏 bulletin_board ⏳ / 足球门 soccer_goal ⏳
- [ ] 自行车棚 bike_rack ⏳ / 消防栓 fire_hydrant ⏳ / 雨伞 umbrella ⏳
- 围墙/道路/跑道/球场地面 ➖ 程序化地面系统（尺寸数据驱动+贴图）
- 井盖/雨水篦/路缘 ➖ 地面细节批次（贴地小件，Blender 无增益）

## 室内家具 ⏳
- [ ] 课桌椅 desk_chair ⏳ / 宿舍上下铺 bunk_bed ⏳
- [ ] 食堂餐桌椅 canteen_table ⏳ / 黑板讲台 blackboard ⏳
- 室内墙体/楼梯 ➖ 程序化（碰撞/洞口/通行逻辑，楼梯系统重做中）

## 人物与动物
- 主角/NPC 人物 ➖ Quaternius 真实人物 CC0 已接入（绑骨动画，Blender 重做无增益）
- [ ] 猫 cat ⏳ / 狗 dog ⏳ / 鸟 bird ⏳ / 雪人 snowman ⏳

## 集成口径
- 精细版（设置手动切换重启，默认标准版）启用 Blender 资产；标准版保留程序化回滚。
- 建筑/载具/树木/路灯/篮球架/书包优先接入替换；家具小道具 GLB 生成后按
  MultiMesh/实例化结构可行性逐项接入，未接入项在本清单如实标注，不宣称已替换。
- 每件资产预览图 docs/blender_preview_<slug>.png，最终汇总发用户。

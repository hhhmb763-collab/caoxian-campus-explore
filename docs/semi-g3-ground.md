# G3 道路与地面半写实（全校接线，2026-12-23 接管补完）

> 依据 `docs/semi-realistic-plan.md` G3 与 `docs/semi-realistic-audit.md` §2 G3/§6.3。
> 前任地面组异常中断，本文件记录接管时已落地成果与补完项；未回滚任何未提交改动。
> 只改地面段：`scripts/world/campus.gd` 地面函数、`scripts/world/wb.gd` 地面 kind、
> `scripts/systems/weather.gd` 积雪接线 1 行（紧邻既有 `WB.set_wetness`，协调者集成注意）。
> 不动坐标/尺寸/碰撞/顶面高度（脚陷地注册表隔离，审计 §6.3）。

## 接管时已落地（前任成果，核查确认）

- **零调用问题已解**：`Campus.slab(..., kind)` / `_slab_clipped(..., kind)` 全校传 kind——
  道路/停车场/非机动车道 `asphalt`、人行道/步道/路缘/篮球场基底 `paving`、
  广场/轴线/拼花 `plaza`、草坪 `grass`、跑道 `track`、球场 `court`、
  标线 `marking`、井盖 `metalcyl`、雨水篦 `metal`；圆盘孪生 kind
  `grasscyl/trackcyl/courtcyl` 保证胶囊场地两端与矩形段同材质。
- **wb.gd 地面 PBR 分区**：asphalt rough0.95/uv0.35、paving 0.88/0.50、
  plaza 0.85/0.125、grass 0.97、track 0.93、court 0.78、marking 0.84，
  各带 ground 法线；地面 kind 世界坐标三平面（长薄板不拉丝）；
  `_NO_SHADOW_KINDS` 地面类不投阴影。
- **配色降明度去饱和**（campus.gd `G_*` 常量，不改 campus.json）：
  沥青自然灰、广场石砖、草坪/跑道/球场/标线磨损灰白、路缘石、铸铁。
- **细节件**：沥青修补斑块、中心虚线+边缘实线、斑马线、减速带黄标、
  车位线/无障碍位/出入口箭头、跑道分道线、足球场边线中圈、球场线与磨损斑；
  `_ground_details()` 路缘石高差（顶面 0.20 分段避路口）、井盖（外圈+内盘）、
  雨水篦（框+4 篦缝）、水洼 `puddle`、积雪斑 `snowpatch`。
- **雨天湿润分区**：`WB.set_wetness` 按 kind 降粗糙度至 wet_rough 下限
  （沥青/广场 0.30、球场 0.28、草坪 0.58 只压暗不发亮）、压暗 wet_dark、
  水洼 alpha 随湿润度 0→0.82；weather 每帧调用（既有接线）。
- **脚陷地**：slab 登记视觉偏移注册表，校外南路 ground_base=-0.05 修正
  （偏移 0.19 而非 0.14）；player/npc/vehicle/helicopter 均已消费。

## 本次补完（接管增量）

1. **积雪斑接线**：`WB.set_snow_cover` 此前零调用、积雪斑 alpha 恒 0；
   weather `_apply` 在 `set_wetness` 旁同步 `set_snow_cover(snow_amt)`。
   积雪斑贴各区域视觉顶面，补旧整校覆盖层（y=0.10）被路面/广场/跑道遮挡。
2. **细节越界修正**：井盖/雨水篦/水洼按全长等距散布会落到路外
   （中央路 z<-123、横路 z=80 x>125、z=128 x>90 处悬空/埋没）；
   新增数据驱动 `_on_road()` 守卫，越界不生成（metalcyl 152→138、puddle 60→57）。
3. **埋没/悬空修正**：广场水洼原散布压在轴线（0.21）/绿化带（0.24）下，
   改落两侧石砖区（0.18）；篮球场积雪原顶面 0.18 埋在球场面（0.24）下、
   水洼落场间铺装悬空，改贴球场中心顶面 0.24；北排草坪积雪避纵路口与楼体；
   路口斑马线顶面 0.17→0.14 贴路面（鞋底不再陷漆面 3cm）；
   校外水面入 `flatcyl` 地面批次（不投阴影、湿润分区一致）。

## 脚陷地逐区域核（视觉顶面 vs 碰撞面，副本断言 fails=0）

碰撞基面校内 0 / 校外 -0.05；`ground_visual_offset` 实测=视觉顶面-基面：

| 区域 | 视觉顶面 | 偏移 | 区域 | 视觉顶面 | 偏移 |
|---|---|---|---|---|---|
| 道路（校内） | 0.14 | 0.14 | 停车场 | 0.16 | 0.16 |
| 校门路 (-39,129) | 0.14 | 0.14 | 跑道环 | 0.20 | 0.20 |
| 校外南路 | 0.14 | 0.19 | 足球场 | 0.30 | 0.30 |
| 人行道 | 0.17 | 0.17 | 篮球场 | 0.24 | 0.24 |
| 路缘石 | 0.20 | 0.20 | 球场间铺装 | 0.18 | 0.18 |
| 非机动车道 | 0.16 | 0.16 | 校内基底铺装 | 0.06 | 0.06 |
| 广场石砖 | 0.18 | 0.18 | 绿化带草坪/步道 | 0.17/0.20 | 同左 |
| 广场轴线 | 0.21 | 0.21 | 北排草坪带 | 0.17 | 0.17 |
| 广场绿化带 | 0.24 | 0.24 | 校外田块分隔 | 0.02 | 0.07 |

室内不查注册表：首层地面=基座顶面 0.35（碰撞面即视觉面），
player 室内饰面补偿 0.03/0.012（player.gd `_ground_offset_target`），未动。

## 验证（副本 `~/workspace/.semi-g3-copy`，Godot 4.4.1，标准版 Compatibility）

- headless import + 运行 240 帧无脚本错误（TLS 报错为更新检查联网，与地面无关）。
- 批次：asphalt=128、paving=53、plaza=62、metal=715（含 G2 金属小件）、
  grass=36、track=2+trackcyl=2、court=48+courtcyl=36、marking=1026、
  metalcyl=138、puddle=57、snowpatch=63；总实例 62,878、est_draw_calls=94。
- 断言脚本（副本临时 g3audit 模式）：上表 19 点偏移全对；
  wet=1 时沥青 rough 0.95→0.30、草坪→0.58、水洼 alpha=0.82、积雪 alpha=0.92；
  dry 恢复 rough 0.95/alpha 0。fails=0。
- 截图（Xvfb/llvmpipe 1280×720、白天晴，雨/雪等过渡完成；多 Agent 抢 CPU
  下全画质帧时过长，副本截图临时降载：关阴影/MSAA、渲染缩放 0.6、
  隐藏 NPC 与 inbox/trim/glow 批次——地面材质/配色/湿润积雪不受影响，
  阴影与建筑小件观感不以此图为准）：
  `docs/semi_g3_road.png`（西干道 -82,125 朝北）、`docs/semi_g3_plaza.png`
  （广场 -46,92 朝北）、`docs/semi_g3_playground.png`（82,47 朝东）、
  `docs/semi_g3_rain.png`、`docs/semi_g3_snow.png`（同广场机位）。
- 未验证：HQ Vulkan 观感、Ace 5 真机帧率/脚贴地手感（待真机）；
  建筑入口硬化/接触裙边仍 flat（G2 段，未动）；植被路缘 queue_curb_run
  顶面 0.30 未登记脚底偏移（G4 段，踩上鞋底陷约 13cm，协调者转 G4 核）。

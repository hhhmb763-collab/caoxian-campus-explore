# 联机客户端集成说明

本目录 + `scripts/ui/multiplayer_panel.gd` 为联机客户端，**已于 v0.3.0 集成进游戏**
（CR-95）：主界面/暂停「联机」按钮、main 挂载面板与每帧状态上报、模态/返回键
互斥、进房自动切游戏、重连 toast 转发均已接线；下文保留为接口说明。

| 文件 | 类 | 职责 |
|---|---|---|
| `scripts/net/multiplayer_client.gd` | `MultiplayerClient extends Node` | HTTP 建房/查房 + WebSocket 同步、10Hz 状态限频、15s 心跳/35s 超时判定、断线退避持续重连（带 token）、切后台回来自动恢复、昵称校验 |
| `scripts/net/remote_player.gd` | `RemotePlayer extends Node3D` | 远程玩家真实人物模型+校服贴图+头顶名牌/气泡、快照插值缓冲+外推、UAL1 动画 |
| `scripts/ui/multiplayer_panel.gd` | `MultiplayerPanel extends CanvasLayer` | 联机大厅/房间/聊天界面、远程玩家生成回收、自己名牌、重连倒计时/立即重试按钮、信号转发 |

## 1. 服务器地址配置

`MultiplayerClient.DEFAULT_SERVER_URL` 目前是占位符
`wss://godot.700370.xyz`，部署后二选一：

- 改常量里的 `<account>` 为真实 Cloudflare 账号子域（推荐，全体玩家开箱即用）；
- 运行时调用 `panel.set_server_url("wss://...")`，会持久化到
  `user://multiplayer.cfg` 的 `[server] url`，下次启动自动读取。

地址仍含 `<...>` 时，建房/加入/刷新列表会直接报错提示「服务器尚未配置」，
不会发无效请求。本地调试可用 `ws://127.0.0.1:8787`（HTTP 接口自动换算为 `http://`）。

## 2. main_menu 加「联机」按钮

`scripts/ui/main_menu.gd` 改动点（集成方做）：

1. 新增信号 `signal multiplayer_requested`（风格同现有 `settings_requested`）；
2. `_build_menu_box()` 的按钮列在「开始游戏」后加
   `_make_big_button("联机", false, _on_multiplayer_pressed)`，
   回调先发 `ui_clicked`、再发 `multiplayer_requested`，**不隐藏菜单**
   （联机面板 layer=18 盖在主菜单 15 之上，关面板自动回菜单，同设置面板模式）；
3. 暂停菜单是否加「联机」可选；加的话同法在 `_build_pause_box()` 加按钮。

## 3. main.gd 挂载面板与状态上报

```gdscript
# main.gd 成员区新增
var _multiplayer: MultiplayerPanel
var _last_report_yaw: float = PI # 模型 +Z 世界 yaw，静止时保持上次朝向

# _ready() 里（_player/_menu 建好之后）
_multiplayer = MultiplayerPanel.new()
add_child(_multiplayer)
_multiplayer.set_remote_parent(self)        # 远程玩家挂世界根（不设默认挂当前场景）
_multiplayer.set_local_player(_player)     # 自己名牌挂玩家头顶
_menu.multiplayer_requested.connect(func() -> void: _multiplayer.show_panel())
_multiplayer.ui_clicked.connect(_play_ui_click)  # 若有点击音函数，名字按实际
_multiplayer.room_entered.connect(func(code: String, _id: String) -> void:
    print("已进入联机房间 ", code))
_multiplayer.room_left.connect(func() -> void: print("已离开联机房间"))
```

每帧上报（放 `main._process` 末尾，面板内部 10Hz 限频，不在房间自动忽略；
注意主界面暂停树时 `_process` 提前 return 的分支不要上报）：

```gdscript
func _report_multiplayer_state() -> void:
    if _multiplayer == null or not _multiplayer.is_in_room():
        return
    var kind := _driving_kind() # "" / bike / car / heli（main 已有）
    var pos := _player.global_position
    var speed := Vector2(_player.velocity.x, _player.velocity.z).length()
    var veh_yaw := 0.0
    if not kind.is_empty():
        var vehicle: CharacterBody3D = _bike if kind == "bike" \
            else (_heli if kind == "heli" else _active_car())
        if vehicle != null:
            pos = vehicle.global_position
            speed = Vector2(vehicle.velocity.x, vehicle.velocity.z).length()
            veh_yaw = vehicle.rotation.y
    if speed > 0.35 and kind.is_empty():
        # 模型 +Z 世界 yaw（与 Player._avatar_yaw 同约定，私有变量不直读，
        # 移动方向即模型朝向；静止保持上次值）
        _last_report_yaw = atan2(_player.velocity.x, _player.velocity.z)
    var anim := "idle"
    if _player.flying or not _player.is_on_floor():
        anim = "fly"
    elif speed > 6.2:
        anim = "sprint"
    elif speed > 2.4:
        anim = "run"
    elif speed > 0.35:
        anim = "walk"
    _multiplayer.report_local_state({
        "pos": pos,                 # 或协议字段 "p": [pos.x, pos.y, pos.z]
        "yaw": _last_report_yaw,    # 弧度
        "anim": anim,               # idle/walk/run/sprint/fly（也可留空按 speed 推导）
        "speed": speed,             # m/s，远程端步频缩放+外推用
        "veh": kind,                # 非空时远程端播坐姿/驾驶动画
        "veh_yaw": veh_yaw,         # 弧度
        "flying": _player.flying,
    })
```

注意：`_player._uniform`（0 红白 1 蓝黑）是私有变量，联机外观由大厅里的
校服/性别选项决定并持久化，与单机换装互不影响；若想与单机校服同步，
集成时给 Player 加公开 getter 后在打开面板前同步选项（面板暂无此接口，见未集成清单）。

模态互斥：`main._process` 的 `modal_open` 判断应加上
`or _multiplayer.is_open() or _multiplayer.is_typing()`，
否则打字聊天时 WASD 还会驱动玩家。安卓返回键链里先问
`_multiplayer.handle_back()`（面板打开时收起并消费）。
第一人称时可调 `_multiplayer.set_self_nameplate_visible(false)` 临时藏自己名牌，
切回第三人称传 `true`（不影响大厅里的持久化开关）。

## 4. 昵称与名牌规则（已实现）

- **进房间必须设置昵称**：创建/加入前强制校验——必填、2–12 字、
  基础敏感词子串拦截（忽略大小写/空格，词表见
  `MultiplayerClient.NICKNAME_BLOCKED_WORDS`，服务器应再做权威校验）。
  不合法禁止进入，状态行提示原因并聚焦昵称框。客户端层
  `create_room/join_room` 同样拦截（双保险）。
- 上次昵称存 `user://multiplayer.cfg` `[player] nickname` 并预填；
  首次使用随机学生名（姓氏+名字组合），大厅有「随机」按钮。
- **头顶名牌**：远程玩家 Label3D billboard 始终朝向相机；
  距相机 45m 起淡出、60m 外隐藏（名牌+气泡一起，0.2s 节流检测）。
- **自己名牌**：大厅勾选「显示自己头顶名字（第三人称）」，默认开，
  持久化 `[player] show_self_nameplate`；淡绿色与他人白色区分。
- **地图队友点位**：`RemotePlayer` 节点在 group `"remote_players"`，
  meta `"nickname"`=最终昵称、`"player_id"`=id，昵称变更同步更新 meta；
  地图模块遍历该 group 读 `global_position`+meta 绘制点位与昵称，
  玩家离线节点移除即不显示。
- **重名后缀**：服务器下发最终昵称（welcome 的 `name`/`nickname`/`self.name`
  或 players 中自己那条）后以服务器为准，自动同步玩家列表、自己名牌、
  昵称输入框与本地保存；他人昵称以 join/chat 下发为准同步其名牌与列表。

## 5. 协议与 HTTP 约定（与服务器对齐点）

WebSocket JSON（客户端已按此实现）：

```text
发 {t:"state",p:[x,y,z],yaw,anim,speed,veh,veh_yaw}   10Hz
发 {t:"chat",text}                                     ≤120 字
发 {t:"ping"}                                          15s 心跳（35s 无任何消息判定断线重连）
收 {t:"welcome",id,token,room,players:[{id,name,uniform,sex,...}],name?}
收 {t:"join",player:{id,name,uniform,sex}}
收 {t:"leave",id}
收 {t:"state",id,p,yaw,anim,speed,veh,veh_yaw}
收 {t:"chat",id,name,text}
收 {t:"pong"} / {t:"error",message}
```

HTTP / 连接 URL（客户端假设，服务器若不同需改 `multiplayer_client.gd` 对应处）：

```text
POST {https}/rooms   body {name,player_name,uniform,sex,public:true}
                     -> {code|room_code|room|id,...}（字段名容错，拿到后自动加入）
GET  {https}/rooms   -> {rooms:[{code,players(数或数组),max_players,host/name}]}
                        或裸数组
WS   {wss}/rooms/{code}/ws?name=&player_name=&uniform=&sex=&token=
```

行为约定：welcome 前收到 `error` 包视为加入被拒（房间不存在/满员），
客户端主动断开且不自动重连（面板保留「立即重试」按原房间码重新加入）；
意外断线指数退避 1/2/4/8/16s 封顶**持续重试**，直至成功或用户主动
退出/取消重连，带 welcome 下发的 `token` 恢复房间/玩家 id/最终昵称，
重连成功再次发 `connected`（面板按 welcome 列表全量重建远程玩家并
立即补报当前位置，`room_entered` 不重复发）。
聊天服务器可回显也可不回显给发送者：面板本地先上屏，3 秒内同文案回显去重。

## 6. 稳定性机制（心跳/重连/切后台/弱网插值）

- **心跳保活**：每 15 秒发 `{t:"ping"}`；任意消息（pong/状态/聊天）
  都刷新存活时刻，**35 秒无任何消息判定半开断线**，主动关连接触发
  重连（容忍丢一包 pong）。建连/welcome 另有 10 秒超时，弱网下卡住
  的握手尽快放弃换新连接。
- **断线自动重连**：退避 1/2/4/8/16 秒封顶、持续重试至成功或用户
  主动退出；面板状态行实时显示「第几次 + 倒计时」，面板收起时游戏内
  浮字常驻提示，并转发 `reconnecting(attempt, delay_sec)` 信号供
  集成方做游戏内提示。凭 token 恢复房间/玩家 id/最终昵称（重连 URL
  带 token 且昵称用服务器确认的最终昵称），恢复后立即上报断线期间
  缓存的最新位置，远程玩家以 welcome 列表全量重建。
- **手动重试**：重连中/失败时面板显示「立即重试」+「取消重连」按钮；
  立即重试重置退避马上重连（客户端 `retry_now()`），取消即主动退出
  持续重试。
- **切后台回来自动恢复**：客户端 `_notification` 监听
  `NOTIFICATION_APPLICATION_FOCUS_IN` / `NOTIFICATION_APPLICATION_RESUMED`，
  回来立即检查：退避等待中/连接已死/心跳超时马上重连（重置退避等待），
  连接健康只发一次 ping 探活不拆连接。
- **弱网插值平滑**：远程玩家快照插值缓冲（渲染落后实时 0.15 秒，
  两快照间插值吸收抖动）；断包时按最近两包实际速度外推、**上限
  0.5 秒**后停住等包；目标跳变 **>8 米**且按间隔/速度不可能走完
  （传送/重生）才瞬移校正，长间隔大位移按真实时间跨度滑行不瞬移。
- **服务器席位保留宽限期（现 30 秒）与退避的关系**：快速检测到的
  断线（收到关闭帧/连接被拒），退避尝试约落在断线后 1/3/7/15 秒，
  30 秒宽限内至少重试 3 次（实际约 4 次），够用。但两种情况 30 秒
  偏紧：① 半开断线（飞行模式/信号消失无关闭帧）客户端要等 35 秒
  心跳超时才发现——若服务器席位计时从网络实际中断起算，席位可能
  先于客户端重连过期（若从服务器检测到断开起算则无此问题，取决于
  服务器实现）；② 切后台超过 30 秒回来，席位已释放，需重新入座
  （token/最终昵称仍尽量恢复同一身份，但玩家 id 可能变化）。
  **建议服务器把席位宽限延长到 60–90 秒**，覆盖心跳超时判定 +
  切后台 1 分钟回来的常见场景；客户端退避封顶 16 秒无需改。

### 稳定性测试（真机未测，待集成后逐项执行）

前置：双机（或真机+桌面）同房互见、能聊天，面板可打开看状态行。
以下预期均为设计预期，**尚未真机验证**，实测结果回填本节。

1. **模拟断网 10 秒**：进房间后开飞行模式（或关 WiFi）10 秒再恢复。
   预期：期间面板状态行出现「连接中断，X.X 秒后第 N 次重连…」+
   「立即重试」按钮，面板收起时游戏内浮字提示重连中；网络恢复后
   自动重连成功（最迟下一轮退避，≤16 秒），状态行「已重新连接
   房间」，远程玩家按 welcome 重建、自己位置立即上报，对方看到
   我回到当前位置；不退出房间、不重复 `room_entered`。
2. **模拟断网 60 秒**：飞行模式 60 秒再恢复。预期：退避升至 16 秒
   封顶持续重试不放弃；恢复后自动重连成功。注意席位宽限 30 秒已
   过期，可能以新玩家 id 重新入座（昵称尽量保持最终昵称），对方
   看到我短暂离开又加入属预期；若服务器延长宽限至 60–90 秒则应
   保持原 id。
3. **切后台 1 分钟回来**：进房间后切到桌面/其他 App，1 分钟后切回。
   预期：切回瞬间立即检查连接——连接已被系统掐断/超时则不等退避
   马上重连（状态行/浮字短暂显示重连中），数秒内恢复；连接仍健康
   则只 ping 探活、无感知。恢复后远程玩家重建、位置补报；席位
   30 秒宽限已过期时同第 2 项（建议延长宽限后复测应保持原 id）。
4. **服务器重启**：本地 `wrangler dev` 起服务器、客户端连本地地址
   进房间，重启 wrangler dev。预期：客户端检测断线进入退避重连，
   服务器起来后自动恢复（≤16 秒一轮）；房间数据若服务器未持久化
   可能收到加入被拒 `error`，此时不无限重试，面板显示失败原因+
   「立即重试」，点按可重新加入/建房。
5. **弱网限速**：路由器/抓包工具限速或加延迟（如 200kbps、延迟
   300ms、丢包 5%）下双机移动。预期：远程玩家移动平滑不瞬移、
   不走走停停（插值缓冲 0.15 秒吸收抖动），断包时外推≤0.5 秒后
   停住、包到后滑行追上；传送/重生（跳变 >8 米）才瞬移校正；
   心跳不误判（35 秒超时容忍丢 pong），不频繁重连。

## 7. 未集成点清单

- [x] `main_menu.gd` 加「联机」按钮 + `multiplayer_requested` 信号（v0.3.0 CR-95）
- [x] `main.gd` 挂载面板、每帧上报、模态互斥、返回键链（v0.3.0 CR-95）
- [x] 服务器已部署 godot.700370.xyz，`DEFAULT_SERVER_URL` 已写入真实地址
- [x] 服务器 HTTP/WS 路径与字段已核对（线上双客户端建房/加入/state/chat 验证，见 docs/multiplayer-plan.md §9）
- [ ] 单机校服（`Player._uniform`）与大厅校服选项同步（需 Player 公开 getter）
- [ ] 载具本体同步：当前只同步玩家坐姿+位置朝向，远程端看不到电车/汽车/直升机模型
- [ ] 远程玩家书包/接触暗角未做（NPC 有，远程玩家只有模型+头发+名牌）
- [x] AGENTS/REQUIREMENTS/IMPLEMENTED 三文件已同步（v0.3.0）
- [ ] 真机验证：双机同房互见、名牌淡出、聊天、安卓软键盘顶起面板布局
- [ ] 稳定性真机验证：第 6 节五项（断网 10s/60s、切后台 1 分钟、服务器重启、弱网限速）均未测
- [ ] 服务器席位宽限建议由 30 秒延长到 60–90 秒（理由见第 6 节），待服务器侧确认

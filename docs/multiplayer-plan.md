# 联机房间功能规划（Cloudflare Workers + Durable Objects）

> 状态：v0.3.0 已集成发布——服务器部署 godot.700370.xyz（状态页上线），
> 客户端主界面入口+main 同步接线完成（CR-95）；双人真机验证待用户实测。

## 1. 架构

```
Godot 客户端 (WebSocketPeer, wss)
   │  HTTPS POST /rooms        创建房间 -> 6 位房间码
   │  HTTPS GET  /rooms        公开房间列表
   │  WSS /rooms/:code/join    加入房间（长连接）
   ▼
Cloudflare Worker（server/src/index.js，路由/校验）
   ├─ Lobby Durable Object（单例）：公开房间注册表（心跳注册/注销/过期清理）
   └─ Room Durable Object（每房间一个，idFromName(房间码)）：
      WebSocket Hibernation API 管理连接，转发状态/聊天，不做物理模拟
```

- 客户端权威：校园探索无竞技对抗，服务器只做房间管理、转发、限频与范围校验；
  作弊只能影响自己画面，不做反作弊（明确边界）。
- 安卓兼容：Godot `WebSocketPeer` + `HTTPRequest` 均为引擎内置，Compatibility/HQ
  双变体通用；需 INTERNET 权限（现有导出已开，游戏内更新在用）。

## 2. 房间规则

| 项 | 定版 |
|---|---|
| 房间码 | 6 位大写字母数字（去 0/O/1/I 等易混字符），创建时生成 |
| 人数上限 | 16 人/房（`MAX_PLAYERS` 可调） |
| 房主 | 首个加入者；房主离开自动转移给最早加入者 |
| 断线重连 | 断线保留席位 30 秒，凭 welcome 下发的 token 重连恢复原 id |
| 心跳 | 客户端 15 秒 ping，服务器 pong；60 秒无消息判定掉线 |
| 房间清理 | 空房 5 分钟后 DO alarm 自清理并从 Lobby 注销 |
| 公开列表 | 房间创建/人数变化时向 Lobby 注册，列表只显示未满、未过期房间 |

## 3. 协议（JSON，单消息 ≤2KB）

客户端 → 服务器：

| t | 字段 | 说明 |
|---|---|---|
| `state` | `p:[x,y,z]`, `yaw`, `anim`, `speed`, `veh`, `veh_yaw` | 10Hz 上报；anim ∈ idle/walk/run/jump/fall/fly/sit；veh ∈ null/ebike/car/heli |
| `chat` | `text`（≤80 字） | 限频 1 条/秒 |
| `ping` | — | 心跳 |

服务器 → 客户端：

| t | 字段 | 说明 |
|---|---|---|
| `welcome` | `id`, `token`, `room`, `players[]` | 加入成功，players 含各自 info 与最近 state |
| `join` / `leave` | `player` / `id` | 成员进出 |
| `state` | `id` + state 字段 | 转发（不回发给发送者） |
| `chat` | `id`, `name`, `text` | 聊天广播（含发送者，统一走气泡） |
| `host` | `id` | 房主变更 |
| `pong` / `error` | — / `message` | 心跳应答 / 错误（满员、房间不存在等） |

服务器校验：state 频率 >30Hz 丢弃、坐标超出校园 ±300m 丢弃、超长消息断开。

## 4. 带宽与免费额度估算

- state 约 120B × 10Hz = 1.2KB/s 上行/人；16 人房下行约 18KB/s/人，移动网络可接受。
- Workers 免费计划（2026-12 官方文档核实）：Workers 10 万请求/日；
  Durable Objects 仅 SQLite 后端可用，10 万请求/日（入站 WebSocket 消息 20 条计 1 请求）、
  13,000 GB-s/日 duration（休眠不计费）。
- 换算：满员 16 人房 1 小时 ≈ 57.6 万条入站消息 ≈ 2.9 万 DO 请求；
  免费额度约够每天 3 个多小时满员房、或 4 人小房约 14 小时。
  结论：朋友联机测试免费档足够；公开运营需升 Workers Paid（$5/月起）。
- 降耗手段已预留：state 频率可降 8Hz、静止时降频到 2Hz（客户端实现）。

## 5. 客户端模块（独立文件，集成点见 scripts/net/README.md）

- `scripts/net/multiplayer_client.gd`：连接/房间/重连/限频上报，信号驱动。
- `scripts/net/remote_player.gd`：真实人物模型 + 校服 + 名牌 + 聊天气泡 + 插值。
- `scripts/ui/multiplayer_panel.gd`：昵称/创建/输码加入/房间列表/玩家列表/聊天/退出。
- 集成（由主线协调 Agent 在半写实合并时做，本模块不改共享文件）：
  主界面加「联机」按钮打开面板；main.gd 挂载面板、每帧组装本地 state 上报、
  指定远程玩家挂载父节点。

## 6. 部署条件（需用户）

本机当前无 Cloudflare 登录态与 API Token，无法直接部署。需要用户二选一，
**不要把密码/Token 发聊天**，走 Muse 安全入口或用户自己终端执行：

1. 用户自己部署（推荐，最快）：注册/登录 Cloudflare（免费）→ 本地
   `cd server && npm i && npx wrangler login && npx wrangler deploy`，
   把输出的 `https://caoxian-campus-multiplayer.<子域>.workers.dev` 发回，
   客户端填入服务器地址即可（面板内可改地址并持久化）。
2. 授权本机部署：通过安全入口提供 Cloudflare API Token
   （权限：Workers Scripts Edit + Durable Objects 相关），存入安全存储后由 Agent 部署；
   Token 不入库、不进聊天。

本地验证不依赖账号：`cd server && npm test`（纯逻辑单测）；
装 wrangler 后 `npx wrangler dev` 可本地起服务联调（客户端地址填 ws://局域网IP:8787，
安卓真机需同一 Wi-Fi 且注意明文 ws 仅限本地调试，正式必须 wss）。

## 7. 排期评估

- 与半写实同版本：服务器部署依赖用户账号授权，且真机双人联调未做；
  **建议联机排下一版**，本版只合入独立模块代码（默认入口可隐藏/标注测试中），
  不拖半写实发版。若用户本版前完成部署且双人真机联调通过，可随本版开放入口。

## 8. 昵称与名牌（用户补充）

- 进入房间必须设置昵称：创建/加入前强制填写，长度 2–12 字，基础敏感词校验，
  本地保存上次昵称预填；服务器二次校验，同房间重名自动加后缀（如 小明#2），
  以服务器下发的最终昵称为准。
- 头顶名牌：远程玩家 Label3D billboard 朝向相机，>60m 淡出隐藏；
  自己名牌可开关（持久化）；玩家列表同步最终昵称。

## 9. 部署记录（2026-12-23）

- Cloudflare CLI OAuth 设备授权登录成功，Workers 已部署并绑定自定义域名
  **godot.700370.xyz**（客户端 `wss://godot.700370.xyz`，workers.dev 路由已随自定义域名部署关闭）。
- 线上验证通过：`GET /health` ok；`POST /rooms` 建房返回房间码；
  双 WebSocket 客户端同房加入（重名自动后缀 小明/小明#2）、state 转发、chat 广播、
  公开房间列表均正常。测试房 5SGZCE 空置后自动清理。
- 游戏内集成连线已完成（v0.3.0 CR-95：主界面/暂停联机入口、main 每帧上报、
  进房自动切游戏、模态/返回键互斥、重连提示）；待验证：双人真机联调、断线重连真机场景。
- 状态页已上线：`GET https://godot.700370.xyz/` 返回 HTML 状态界面（游戏名、在线状态、
  当前房间数/在线玩家数/单房上限、游戏与服务器版本、运行信息、公开房间列表、健康检查，
  每 5 秒拉取 `/api/status` 自动刷新）；`GET /api/status` 返回同内容 JSON；
  `GET /health` 保留原 JSON 字段并补充版本信息，兼容客户端。私有房间只计入聚合总数，
  不公开房间码与名称。线上验证 `/`、`/api/status`、`/health`、`/rooms` 均 200。

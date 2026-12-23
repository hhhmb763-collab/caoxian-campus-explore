# 曹县校园探索 — 联机房间服务器

Cloudflare Workers + Durable Objects 实现的联机房间服务器，纯 JavaScript
（ES module）、零第三方运行时依赖。每个房间是一个 Room Durable Object
（`idFromName(房间码)`），全局一个 Lobby Durable Object 维护公开房间列表。
服务器只校验+转发，不模拟物理（客户端权威；校园探索无竞技无经济，
防作弊边界见 `src/logic.js` 文件头注释）。

## 功能一览

- 6 位房间码（大写字母+数字，去易混字符 `0/O/1/I/L`），公开房间列表
- 单房间上限 16 人（`wrangler.toml` 的 `MAX_PLAYERS` 可调）
- **进房昵称必填**：为空 / 超过 12 字 / 命中基础敏感词拒绝进房
  （`{t:"error",code,message}` 帧 + WebSocket close 1008）；
  同房间重名自动加后缀（`小明#2`），`welcome`/`join`/`players`/`chat`
  下发的都是最终昵称，客户端应以 `welcome.you.name` 为准显示自己
- 玩家状态转发：位置/朝向/动画/速度/载具，限频 30Hz、单条 ≤2KB、
  坐标范围校验（校园 ±300m）
- 聊天广播：≤80 字，限频 1 条/秒
- 断线保留 30 秒重连窗口（`welcome` 下发 `token`，重连带上恢复原 id/出生点）
- 房主离开自动转移给在线最久者；房间空置 5 分钟自动清理并从列表注销
- WebSocket Hibernation API：无人发消息时 DO 休眠，不产生时长费用

## 部署

前置：Node.js 18+、一个 Cloudflare 账号（免费计划即可）。

```bash
cd server
npm install            # 只装 wrangler（devDependency）
npx wrangler login     # 浏览器授权登录 Cloudflare
npm run deploy         # = wrangler deploy
```

部署成功后得到地址形如
`https://caoxian-campus-multiplayer.<你的子域>.workers.dev`，
客户端 HTTP 用 `https://`、WebSocket 用 `wss://` 连同一主机名。

验证：

```bash
curl https://caoxian-campus-multiplayer.<你的子域>.workers.dev/health
curl -X POST https://.../rooms -H 'content-type: application/json' \
     -d '{"name":"一起逛校园","public":true}'
curl https://.../rooms
```

本地开发（DO 状态存本地 `.wrangler/`，不连线上）：

```bash
npm run dev            # = wrangler dev，默认 http://localhost:8787
npm test               # = node --test，纯逻辑单测，零依赖
```

> 注意：`wrangler.toml` 里的 `[[migrations]] new_sqlite_classes` 是
> SQLite-backed Durable Objects，免费计划可用。以后新增 DO 类时追加
> 新的 migration（tag 递增），不要修改已部署的 v1。

## 免费额度说明

以下为 Cloudflare 免费计划的量级（**以官网当前公布为准**，
<https://developers.cloudflare.com/workers/platform/limits/> 与
<https://developers.cloudflare.com/durable-objects/platform/pricing/>）：

| 资源 | 免费额度（约） | 本服务的消耗方式 |
|---|---|---|
| Workers 请求 | 10 万次/日 | 建房/列表/WS 升级各算 1 次，很省 |
| Durable Objects 请求 | 10 万次/日 | 主要是房间内 WS 消息（入站消息按约 20:1 折算请求数） |
| DO 时长 | 约 1.3 万 GB·秒/日 | Hibernation 下空闲不计，只算处理消息的瞬间 |
| DO SQLite 存储 | 约 5 GB 总量 | 每房间只存几 KB 元信息，可忽略 |

粗算一个满员房间的 DO 请求消耗：16 人 × state 10Hz = 160 条入站/秒，
按 20:1 折算 ≈ 8 请求/秒 ≈ 2.9 万请求/小时。也就是说免费额度大约够
**每天 3 个多小时的满员房间**（人少/低频发送时成比例更久）。日常
同学间联机完全够用；若将来长期满员运营，升级 Workers Paid（约
5 美元/月）额度会宽裕很多。省额度的客户端做法：state 只在移动/状态
变化时发、静止时降到 1Hz 心跳、默认发送频率 10Hz 不要拉满 30Hz。

## HTTP 接口

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/health` | 健康检查 → `{ok, service, maxPlayers, time}` |
| POST | `/rooms` | 创建房间。body 可选 `{name, public}` → `201 {code, name, public, maxPlayers, joinPath}` |
| GET | `/rooms` | 公开房间列表（只含未满、未过期）→ `{rooms:[{code,name,players,maxPlayers,createdAt}]}` |
| WS | `/rooms/:code/join?name=&uniform=&sex=&token=` | 加入房间（见下） |

加入参数：`name` 昵称**必填**（≤12 字）；`uniform` 校服款式、`sex`
为客户端自解释的短标签；`token` 仅断线重连时带（`welcome` 下发）。
房间不存在返回 `404 {error:"room_not_found"}`，满员
`403 {error:"room_full"}`；昵称不合法则升级 WS 后发 error 帧并以
1008 关闭（Godot 拿不到握手失败响应体，但能收到帧和关闭原因）。

## WebSocket 协议

JSON 文本帧，`t` 为消息类型。

客户端 → 服务器：

| t | 字段 | 说明 |
|---|---|---|
| `state` | `p:[x,y,z]`, `yaw`, `anim`, `speed`, `veh`, `veh_yaw` | 建议 10Hz，上限 30Hz；`anim` ∈ idle/walk/run/jump/fall/fly/sit；`veh` ∈ null/ebike/car/heli；坐标 x/z ∈ ±300m |
| `chat` | `text` | ≤80 字，1 条/秒 |
| `ping` | `ts` | 心跳，`ts` 原样回带（也可发裸字符串 `ping`，服务器自动回 `pong` 且不唤醒 DO） |

服务器 → 客户端：

| t | 字段 | 说明 |
|---|---|---|
| `welcome` | `code, you, token, host, spawn, players, maxPlayers, reconnected` | 进房成功后第一条；保存 `token` 用于重连；`you.name` 为最终昵称 |
| `join` | `player` | 有人加入（不发给加入者本人） |
| `leave` | `id` | 有人离开/断线 |
| `players` | `players, host` | 全量名单（进出/房主变化时广播），以它为权威名单 |
| `state` | `id, p, yaw, anim, speed, veh, veh_yaw` | 他人状态转发（不回发本人），客户端做插值平滑 |
| `chat` | `id, name, text, ts` | 聊天广播（含本人，以服务器回显统一排序） |
| `pong` | `ts, server_ts` | 心跳回应 |
| `host` | `id` | 房主变更 |
| `error` | `code, message` | 错误提示：`name_required`/`name_too_long`/`name_sensitive`（随后关闭）或 `bad_chat`/`chat_too_fast`（不断开） |

`player` 对象：`{id, name, uniform, sex, spawn, joinedAt, host}`。
`spawn` 为出生点序号 0~15，客户端按序号在校园出生点表里取坐标，
避免多人叠在同一点。

## 带宽估算

一条 `state` 约 120 字节。满员 16 人、每人 10Hz 发送时：

- 每人上行：120B × 10Hz ≈ **1.2 KB/s**
- 每人下行：120B × 10Hz × 15 人 ≈ **18 KB/s**（约 65 MB/小时，移动数据需留意）
- 房间总下行：16 × 18 KB/s ≈ 288 KB/s ≈ 2.3 Mbps（Cloudflare 侧无压力）

客户端优化建议：静止/无状态变化时不发或降频、坐标保留 2 位小数、
`yaw` 保留 3 位小数，都能明显减小包体与流量。

## 目录结构

```
server/
├── wrangler.toml          # Worker 名/DO 绑定/SQLite migration/MAX_PLAYERS
├── package.json           # scripts: dev/deploy/test；devDependency: wrangler ^4
├── src/
│   ├── index.js           # Worker 入口：路由 /health、/rooms、WS 转发
│   ├── room.js            # Room DO：进出/转发/限频/重连/房主/空置清理
│   ├── lobby.js           # Lobby DO：公开房间注册表（心跳注册/注销）
│   └── logic.js           # 纯逻辑：房间码/昵称/校验/限频/人数判定（可单测）
└── test/
    └── room_logic.test.mjs  # node:test 单测（32 个用例）
```

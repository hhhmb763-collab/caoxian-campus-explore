// room.js — Room Durable Object：一个房间 = 一个 DO 实例（idFromName(房间码)）
// ---------------------------------------------------------------------------
// 职责：WebSocket 接入（Hibernation API）、玩家进出/房主转移、state 与 chat
// 的校验+限频+转发、断线 30s 重连保留、空置 5 分钟自清理并向 Lobby 注销。
//
// 服务器只转发不模拟（客户端权威）：state 经过格式/范围/频率校验后原样
// （清洗后）广播给其他人，服务器不裁决位置真伪。防作弊边界见 logic.js
// 文件头——校园探索无竞技无经济，校验目的是防刷屏/防带宽滥用/防越界
// 坐标带偏其他客户端，不是防作弊。
//
// 协议（JSON 文本帧，字段 t 为消息类型）：
//   客户端 -> 服务器
//     {t:"state", p:[x,y,z], yaw, anim, speed, veh, veh_yaw}  建议 10Hz
//     {t:"chat", text}                                         ≤80 字，1 条/秒
//     {t:"ping", ts}                                           ts 原样回带
//   服务器 -> 客户端
//     {t:"welcome", code, you:{...}, token, host, spawn, players:[...]}
//     {t:"join", player}            有人加入（不发给加入者本人）
//     {t:"leave", id}               有人离开/断线
//     {t:"players", players, host}  全量名单（进出/房主变化时广播）
//     {t:"state", id, p, yaw, anim, speed, veh, veh_yaw}   转发，不回发本人
//     {t:"chat", id, name, text, ts}
//     {t:"pong", ts, server_ts}
//     {t:"host", id}                房主变更（同时也会广播 players）
//     {t:"error", code, message}    非致命错误提示（如 chat 超长/太频繁）
//
// player 对象：{id, name, uniform, sex, spawn, joinedAt, host:boolean}
// 昵称规则：join 时 name 必填，空/超 12 字/命中敏感词拒绝（error 帧+1008）；
// 同房间重名自动加后缀（小明#2），welcome/join/players/chat 均为最终昵称。
//
// 状态存放（Hibernation 下 DO 内存会被回收，必须分清）：
//   - 每条连接的身份 -> ws.serializeAttachment()（随 socket 存活，唤醒可读）
//   - 房间元信息/房主/nextId/断线保留表 -> DO storage
//   - 限频器 -> 内存 Map（丢了也只是限频窗口重置一次，可接受；活跃发包
//     期间 DO 不会休眠，刷包者无法靠休眠重置窗口）
// ---------------------------------------------------------------------------

import {
  CHAT_MIN_INTERVAL_MS,
  HEARTBEAT_INTERVAL_MS,
  MAX_PLAYERS_DEFAULT,
  RECONNECT_GRACE_MS,
  ROOM_EMPTY_TTL_MS,
  STATE_MAX_HZ,
  RateLimiter,
  canJoin,
  dedupeNickname,
  generateToken,
  isOversizedMessage,
  normalizeRoomCode,
  pickNextHost,
  pickSpawnIndex,
  sanitizeName,
  sanitizeTag,
  validateChat,
  validateNickname,
  validateState,
} from "./logic.js";

const META_KEY = "meta"; // {code,name,public,maxPlayers,createdAt,hostId,nextId,emptySince}
const RETAINED_KEY = "retained"; // {token: {player, disconnectedAt}}

export class Room {
  constructor(ctx, env) {
    this.ctx = ctx;
    this.env = env;
    // 限频器按玩家 id 存内存。DO 休眠唤醒后为空，惰性重建。
    this.stateLimiters = new Map();
    this.chatLimiters = new Map();
    // 原生 ping/pong 自动响应：客户端发裸字符串 "ping" 时不唤醒 DO 直接回
    // "pong"（省请求数）。JSON {t:"ping"} 仍走 webSocketMessage 正常处理。
    try {
      this.ctx.setWebSocketAutoResponse(
        new WebSocketRequestResponsePair("ping", "pong"),
      );
    } catch {
      // 本地旧版运行时不支持时忽略，不影响 JSON 心跳。
    }
  }

  get maxPlayers() {
    const fromEnv = Number.parseInt(this.env.MAX_PLAYERS, 10);
    return Number.isFinite(fromEnv) && fromEnv > 0
      ? fromEnv
      : MAX_PLAYERS_DEFAULT;
  }

  // -------------------------------------------------------------------------
  // HTTP 入口：/init（Worker 建房时调用）、/join（WS 升级，Worker 转发过来）
  // -------------------------------------------------------------------------
  async fetch(request) {
    const url = new URL(request.url);

    if (request.method === "POST" && url.pathname === "/init") {
      return this.#handleInit(request);
    }
    if (url.pathname === "/join") {
      return this.#handleJoin(request, url);
    }
    return json({ error: "not_found" }, 404);
  }

  async #handleInit(request) {
    const body = await request.json().catch(() => ({}));
    const code = normalizeRoomCode(body.code);
    if (!code) return json({ error: "bad_code" }, 400);

    const existing = await this.ctx.storage.get(META_KEY);
    const now = Date.now();
    if (existing && existing.code === code && !this.#isRoomDead(existing, now)) {
      // 同码房间还活着（极小概率撞码或重复 init）：告诉 Worker 换码重试，
      // 不能把别人正在玩的房间覆盖掉。
      return json({ error: "code_in_use", code }, 409);
    }

    const meta = {
      code,
      name: sanitizeName(body.name, `${code} 的校园`),
      public: body.public !== false,
      maxPlayers: this.maxPlayers,
      createdAt: now,
      hostId: null,
      nextId: 1,
      // 建房即开始空置计时：没人加入的话 5 分钟后自动清理。
      emptySince: now,
    };
    await this.ctx.storage.put(META_KEY, meta);
    await this.ctx.storage.put(RETAINED_KEY, {});
    await this.#scheduleAlarm(now + HEARTBEAT_INTERVAL_MS);
    return json({ ok: true, code, name: meta.name, maxPlayers: meta.maxPlayers });
  }

  async #handleJoin(request, url) {
    if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") {
      return json({ error: "expected_websocket" }, 426);
    }
    const code = normalizeRoomCode(url.searchParams.get("code"));
    if (!code) return json({ error: "bad_code" }, 400);

    // 昵称必填：为空 / 超过 12 字 / 命中敏感词一律拒绝进房。
    // 用 WS error 帧 + close(1008) 返回而不是 HTTP 错误体——Godot 的
    // WebSocketPeer 拿不到握手失败的响应体，但能收到帧与关闭原因，
    // 客户端可直接把 message 弹给用户改昵称。
    const nickname = validateNickname(url.searchParams.get("name"));
    if (!nickname.ok) {
      return this.#rejectJoin(nickname.error, nickname.message);
    }

    const now = Date.now();
    let meta = await this.ctx.storage.get(META_KEY);
    if (!meta || meta.code !== code) {
      // 房间不存在：不自动创建——输错房间码应该明确报错，而不是进一个空房。
      // （建房走 POST /rooms，保证房间先在 Lobby 注册、元信息齐全。）
      return json({ error: "room_not_found", code }, 404);
    }

    const retained = (await this.ctx.storage.get(RETAINED_KEY)) ?? {};
    this.#pruneRetained(retained, now);

    const tokenParam = url.searchParams.get("token") ?? "";
    const retainedEntry = tokenParam ? retained[tokenParam] : undefined;
    // 半开连接场景：旧连接还没被服务器察觉断开，客户端已带 token 重连。
    // 此时旧 socket 还在线，找到它并在新连接建立后踢掉，身份照常恢复，
    // 而不是给同一个人分配第二个 id。
    let replacedWs = null;
    let replacedPlayer = null;
    if (tokenParam && !retainedEntry) {
      for (const ws of this.ctx.getWebSockets()) {
        const att = ws.deserializeAttachment();
        if (att?.token === tokenParam && att.player) {
          replacedWs = ws;
          replacedPlayer = att.player;
          break;
        }
      }
    }
    const isReconnect = Boolean(retainedEntry || replacedPlayer);

    const connected = this.#connectedPlayers();
    if (
      !canJoin(connected.length, Object.keys(retained).length, meta.maxPlayers, isReconnect)
    ) {
      return json({ error: "room_full", code, maxPlayers: meta.maxPlayers }, 403);
    }

    // 房间内现有昵称（在线 + 断线保留），供重名加后缀用；
    // 排除重连者自己（旧连接/保留条目），否则自己和自己重名会被加 #2。
    const existingNames = [
      ...connected
        .filter((p) => !replacedPlayer || p.id !== replacedPlayer.id)
        .map((p) => p.name),
      ...Object.entries(retained)
        .filter(([t]) => t !== tokenParam)
        .map(([, e]) => e.player.name),
    ];

    // ---- 组装玩家身份：重连恢复原 id/出生点，新玩家分配新 id/出生点 ----
    let player;
    let token;
    if (isReconnect) {
      player = retainedEntry ? retainedEntry.player : replacedPlayer;
      token = tokenParam;
      delete retained[tokenParam];
      // 重连时允许更新昵称/校服（换装后重连），id 与出生点不变。
      // 昵称仍必填且过校验；与他人重名同样加后缀（不含自己旧昵称）。
      player.name = dedupeNickname(nickname.name, existingNames);
      player.uniform = sanitizeTag(url.searchParams.get("uniform")) || player.uniform;
      player.sex = sanitizeTag(url.searchParams.get("sex"), 16) || player.sex;
    } else {
      const usedSpawns = [
        ...connected.map((p) => p.spawn),
        ...Object.values(retained).map((e) => e.player.spawn),
      ];
      player = {
        id: meta.nextId++,
        name: dedupeNickname(nickname.name, existingNames),
        uniform: sanitizeTag(url.searchParams.get("uniform")),
        sex: sanitizeTag(url.searchParams.get("sex"), 16),
        spawn: pickSpawnIndex(usedSpawns, meta.maxPlayers),
        joinedAt: now,
      };
      token = generateToken();
    }

    // 房主：房间没房主（首位玩家 / 上任房主离开后无人接任）时由加入者担任。
    // 重连玩家不自动夺回房主——断线时已转移给在线者，避免房主来回跳。
    if (meta.hostId === null) meta.hostId = player.id;
    meta.emptySince = null;

    await this.ctx.storage.put(META_KEY, meta);
    await this.ctx.storage.put(RETAINED_KEY, retained);
    await this.#scheduleAlarm(now + HEARTBEAT_INTERVAL_MS);

    // ---- 升级 WebSocket（Hibernation API）----
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    this.ctx.acceptWebSocket(server);
    server.serializeAttachment({ player, token });
    if (replacedWs) {
      try {
        replacedWs.close(1000, "replaced by reconnect");
      } catch {
        // 旧连接已断，忽略；其 close 回调会因同 id 新连接在线而跳过保留流程。
      }
    }

    const players = this.#publicPlayers(meta);
    this.#send(server, {
      t: "welcome",
      code,
      you: this.#publicPlayer(player, meta),
      token, // 客户端保存，断线 30s 内带 ?token= 重连恢复身份
      host: meta.hostId,
      spawn: player.spawn,
      players,
      maxPlayers: meta.maxPlayers,
      reconnected: isReconnect,
    });
    // 通知其他人：join 事件 + 全量名单（名单是权威状态，join 只是动画提示）。
    this.#broadcast({ t: "join", player: this.#publicPlayer(player, meta) }, player.id);
    this.#broadcast({ t: "players", players, host: meta.hostId });
    await this.#reportToLobby(meta);

    return new Response(null, { status: 101, webSocket: client });
  }

  /**
   * 拒绝进房：接受 WS 后发 {t:"error",code,message} 并以 1008 关闭。
   * 不写 attachment，close 回调会因无玩家身份直接跳过，不污染房间状态。
   */
  #rejectJoin(error, message) {
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    this.ctx.acceptWebSocket(server);
    this.#send(server, { t: "error", code: error, message });
    try {
      server.close(1008, error);
    } catch {
      // 对端已断开，忽略。
    }
    return new Response(null, { status: 101, webSocket: client });
  }

  // -------------------------------------------------------------------------
  // WebSocket 消息
  // -------------------------------------------------------------------------
  async webSocketMessage(ws, message) {
    const attachment = ws.deserializeAttachment();
    if (!attachment?.player) return;
    const { player } = attachment;

    // 二进制帧协议未定义，直接丢弃；文本帧超 2KB 丢弃（防带宽滥用）。
    if (typeof message !== "string") return;
    if (isOversizedMessage(message)) return;

    let msg;
    try {
      msg = JSON.parse(message);
    } catch {
      return; // 非 JSON 丢弃，不断开连接（容忍客户端偶发脏数据）
    }
    if (!msg || typeof msg.t !== "string") return;

    const now = Date.now();
    switch (msg.t) {
      case "state": {
        // 限频：单连接 >30Hz 的部分直接丢弃，不回错误（回错误本身也是流量）。
        if (!this.#limiter(this.stateLimiters, player.id, STATE_MAX_HZ, 1000).tryAcquire(now)) {
          return;
        }
        const state = validateState(msg);
        if (!state) return;
        // 转发给其他所有人，不回发本人（本人位置以本地模拟为准）。
        this.#broadcast({ t: "state", id: player.id, ...state }, player.id);
        break;
      }

      case "chat": {
        const text = validateChat(msg);
        if (text === null) {
          this.#send(ws, {
            t: "error",
            code: "bad_chat",
            message: "消息为空或超过 80 字",
          });
          return;
        }
        if (
          !this.#limiter(this.chatLimiters, player.id, 1, CHAT_MIN_INTERVAL_MS).tryAcquire(now)
        ) {
          this.#send(ws, {
            t: "error",
            code: "chat_too_fast",
            message: "发得太快了，稍等一下",
          });
          return;
        }
        // chat 广播给所有人含本人，客户端以服务器回显为准统一排序。
        this.#broadcast({
          t: "chat",
          id: player.id,
          name: player.name,
          text,
          ts: now,
        });
        break;
      }

      case "ping": {
        this.#send(ws, {
          t: "pong",
          ts: typeof msg.ts === "number" ? msg.ts : null,
          server_ts: now,
        });
        break;
      }

      default:
        // 未知类型忽略：协议向前兼容，新客户端的新消息不会让旧服务器报错。
        break;
    }
  }

  async webSocketClose(ws) {
    await this.#handleDisconnect(ws);
  }

  async webSocketError(ws) {
    await this.#handleDisconnect(ws);
  }

  /**
   * 断线处理：保留 30s 重连窗口（占名额与出生点），广播 leave，
   * 房主断线立即转移给在线最久者；房间无人在线时开始空置计时。
   */
  async #handleDisconnect(ws) {
    const attachment = ws.deserializeAttachment();
    if (!attachment?.player) return;
    const { player, token } = attachment;
    const now = Date.now();

    const meta = await this.ctx.storage.get(META_KEY);
    if (!meta) return;

    // 同一玩家可能已用新连接重连（旧连接随后才触发 close）：若已有同 id
    // 的其他在线连接，说明这是被替换的旧连接，不要把在线玩家踢进保留表。
    const stillConnected = this.#connectedPlayers(ws).some(
      (p) => p.id === player.id,
    );
    if (stillConnected) return;

    const retained = (await this.ctx.storage.get(RETAINED_KEY)) ?? {};
    retained[token] = { player, disconnectedAt: now };
    this.#pruneRetained(retained, now);
    await this.ctx.storage.put(RETAINED_KEY, retained);

    this.stateLimiters.delete(player.id);
    this.chatLimiters.delete(player.id);

    const connected = this.#connectedPlayers(ws);
    let hostChanged = false;
    if (meta.hostId === player.id) {
      meta.hostId = pickNextHost(connected);
      hostChanged = true;
    }
    if (connected.length === 0 && meta.emptySince === null) {
      meta.emptySince = now;
    }
    await this.ctx.storage.put(META_KEY, meta);
    await this.#scheduleAlarm(now + HEARTBEAT_INTERVAL_MS);

    this.#broadcast({ t: "leave", id: player.id });
    if (hostChanged && meta.hostId !== null) {
      this.#broadcast({ t: "host", id: meta.hostId });
    }
    this.#broadcast({
      t: "players",
      players: this.#publicPlayers(meta, connected),
      host: meta.hostId,
    });
    await this.#reportToLobby(meta);
  }

  // -------------------------------------------------------------------------
  // Alarm：心跳上报 Lobby + 过期保留清理 + 空置 5 分钟自清理
  // -------------------------------------------------------------------------
  async alarm() {
    const now = Date.now();
    const meta = await this.ctx.storage.get(META_KEY);
    if (!meta) return; // 已清理过，什么都不做

    const retained = (await this.ctx.storage.get(RETAINED_KEY)) ?? {};
    const pruned = this.#pruneRetained(retained, now);
    if (pruned) await this.ctx.storage.put(RETAINED_KEY, retained);

    const connectedCount = this.ctx.getWebSockets().length;

    if (connectedCount === 0) {
      if (meta.emptySince === null) {
        meta.emptySince = now;
        await this.ctx.storage.put(META_KEY, meta);
      }
      if (now - meta.emptySince >= ROOM_EMPTY_TTL_MS) {
        // 空置满 5 分钟：从 Lobby 注销 + 清空自身存储。
        // 之后同码可被新房间复用（init 会重新写入 meta）。
        await this.#unregisterFromLobby(meta.code);
        await this.ctx.storage.deleteAll();
        this.stateLimiters.clear();
        this.chatLimiters.clear();
        return; // 不再排 alarm，DO 彻底休眠
      }
    } else {
      // 有人在线：向 Lobby 心跳（人数 + 续命），否则列表 120s 后会过滤掉本房。
      await this.#reportToLobby(meta);
    }

    await this.#scheduleAlarm(now + HEARTBEAT_INTERVAL_MS);
  }

  // -------------------------------------------------------------------------
  // 内部工具
  // -------------------------------------------------------------------------

  #isRoomDead(meta, now) {
    return (
      this.ctx.getWebSockets().length === 0 &&
      meta.emptySince !== null &&
      now - meta.emptySince >= ROOM_EMPTY_TTL_MS
    );
  }

  /** 清掉超过 30s 重连窗口的保留条目。返回是否有删除。 */
  #pruneRetained(retained, now) {
    let changed = false;
    for (const [token, entry] of Object.entries(retained)) {
      if (now - entry.disconnectedAt > RECONNECT_GRACE_MS) {
        delete retained[token];
        changed = true;
      }
    }
    return changed;
  }

  /** 当前在线玩家（从各 socket 的 attachment 读，休眠唤醒后依然准确）。 */
  #connectedPlayers(excludeWs = null) {
    const players = [];
    for (const ws of this.ctx.getWebSockets()) {
      // close/error 回调里正在关闭的 socket 可能还在列表中，必须排除自身，
      // 否则会误判「该玩家还在线」而永不进入断线保留/房主转移流程。
      if (ws === excludeWs) continue;
      const attachment = ws.deserializeAttachment();
      if (attachment?.player) players.push(attachment.player);
    }
    return players;
  }

  #publicPlayer(player, meta) {
    return {
      id: player.id,
      name: player.name,
      uniform: player.uniform,
      sex: player.sex,
      spawn: player.spawn,
      joinedAt: player.joinedAt,
      host: meta.hostId === player.id,
    };
  }

  #publicPlayers(meta, playersOverride = null) {
    return (playersOverride ?? this.#connectedPlayers())
      .map((p) => this.#publicPlayer(p, meta))
      .sort((a, b) => a.id - b.id);
  }

  #limiter(map, playerId, maxEvents, windowMs) {
    let limiter = map.get(playerId);
    if (!limiter) {
      limiter = new RateLimiter(maxEvents, windowMs);
      map.set(playerId, limiter);
    }
    return limiter;
  }

  #send(ws, data) {
    try {
      ws.send(JSON.stringify(data));
    } catch {
      // 对端已断开但 close 事件还没到：忽略，close 处理会收尾。
    }
  }

  /** 广播给所有在线连接；exceptId 不为空时跳过该玩家（state/join 用）。 */
  #broadcast(data, exceptId = null) {
    const text = JSON.stringify(data);
    for (const ws of this.ctx.getWebSockets()) {
      if (exceptId !== null) {
        const attachment = ws.deserializeAttachment();
        if (attachment?.player?.id === exceptId) continue;
      }
      try {
        ws.send(text);
      } catch {
        // 同 #send，忽略已断开连接。
      }
    }
  }

  async #scheduleAlarm(when) {
    const existing = await this.ctx.storage.getAlarm();
    // 已有更早的 alarm 就不推迟，保证心跳/清理不被 join 事件饿死。
    if (existing === null || when < existing) {
      await this.ctx.storage.setAlarm(when);
    }
  }

  #lobbyStub() {
    return this.env.LOBBY.get(this.env.LOBBY.idFromName("lobby"));
  }

  /** 向 Lobby 上报人数。条目不存在时（过期被清）重新 register 自愈。 */
  async #reportToLobby(meta) {
    try {
      const players = this.ctx.getWebSockets().length;
      const res = await this.#lobbyStub().fetch("https://lobby/heartbeat", {
        method: "POST",
        body: JSON.stringify({
          code: meta.code,
          players,
          maxPlayers: meta.maxPlayers,
        }),
      });
      const data = await res.json().catch(() => null);
      if (data && data.known === false) {
        await this.#lobbyStub().fetch("https://lobby/register", {
          method: "POST",
          body: JSON.stringify({
            code: meta.code,
            name: meta.name,
            public: meta.public,
            players,
            maxPlayers: meta.maxPlayers,
            createdAt: meta.createdAt,
          }),
        });
      }
    } catch {
      // Lobby 上报失败不影响房间内游戏；下次心跳会重试。
    }
  }

  async #unregisterFromLobby(code) {
    try {
      await this.#lobbyStub().fetch("https://lobby/unregister", {
        method: "POST",
        body: JSON.stringify({ code }),
      });
    } catch {
      // 注销失败也没关系：Lobby 列表按 120s 心跳过期自动过滤。
    }
  }
}

function json(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json; charset=utf-8" },
  });
}

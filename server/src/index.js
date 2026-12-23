// index.js — Worker 入口：HTTP 路由 + WebSocket 转发
// ---------------------------------------------------------------------------
// 路由表：
//   GET  /                             服务器状态页（HTML，自动刷新）
//   GET  /api/status                   状态页 JSON（房间/玩家/版本/健康状态）
//   GET  /health                       健康检查 -> {ok:true,...}
//   POST /rooms                        创建房间 -> {code,name,maxPlayers,join}
//        body 可选 JSON：{name:"房间名", public:true|false}
//   GET  /rooms                        公开房间列表（未满、未过期）
//   WS   /rooms/:code/join?name=&uniform=&sex=&token=
//        升级 WebSocket，转发到 idFromName(code) 的 Room DO。
//        token 仅断线重连时带（welcome 消息下发，30s 内有效）。
//
// 架构：Worker 本身无状态，只做路由；房间状态在 Room DO（每房一个），
// 公开列表在 Lobby DO（全局一个注册表）。详见 room.js / lobby.js。
// ---------------------------------------------------------------------------

import {
  MAX_PLAYERS_DEFAULT,
  generateRoomCode,
  normalizeRoomCode,
  sanitizeName,
} from "./logic.js";
import {
  GAME_NAME,
  GAME_VERSION,
  SERVER_VERSION,
  renderStatusPage,
} from "./status.js";

// Durable Object 类必须从 Worker 入口导出，wrangler 才能绑定。
export { Room } from "./room.js";
export { Lobby } from "./lobby.js";

const JOIN_PATH_RE = /^\/rooms\/([^/]+)\/join$/;

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const { pathname } = url;

    // CORS：Godot 安卓客户端不受 CORS 限制，但浏览器调试/网页版需要。
    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: corsHeaders() });
    }

    if (request.method === "GET" && pathname === "/health") {
      return json({
        ok: true,
        service: "caoxian-campus-multiplayer",
        gameName: GAME_NAME,
        gameVersion: GAME_VERSION,
        serverVersion: SERVER_VERSION,
        maxPlayers: maxPlayers(env),
        time: Date.now(),
      });
    }

    if (request.method === "GET" && pathname === "/api/status") {
      return json(await serverStatus(request, env));
    }

    if (request.method === "GET" && pathname === "/") {
      const status = await serverStatus(request, env);
      return new Response(renderStatusPage(status), {
        headers: {
          "content-type": "text/html; charset=utf-8",
          "cache-control": "no-store",
          "content-security-policy":
            "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'",
          "x-content-type-options": "nosniff",
        },
      });
    }

    if (request.method === "POST" && pathname === "/rooms") {
      return createRoom(request, env, url);
    }

    if (request.method === "GET" && pathname === "/rooms") {
      const lobby = lobbyStub(env);
      const res = await lobby.fetch("https://lobby/list");
      const data = await res.json().catch(() => ({ rooms: [] }));
      return json(data);
    }

    const joinMatch = pathname.match(JOIN_PATH_RE);
    if (joinMatch) {
      const code = normalizeRoomCode(decodeURIComponent(joinMatch[1]));
      if (!code) return json({ error: "bad_code" }, 400);
      if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") {
        return json({ error: "expected_websocket" }, 426);
      }
      // 把房间码塞进 query 一并转发，Room DO 校验 meta.code 与之匹配，
      // 防止「房间已清理、码被复用」时串房。
      const forwardUrl = new URL(request.url);
      forwardUrl.pathname = "/join";
      forwardUrl.searchParams.set("code", code);
      const room = env.ROOM.get(env.ROOM.idFromName(code));
      return room.fetch(new Request(forwardUrl, request));
    }

    return json({ error: "not_found" }, 404);
  },
};

/**
 * 聚合状态页数据。Lobby 异常时仍返回可渲染的降级状态，健康字段标异常，
 * 避免状态页本身因为统计接口失败而完全打不开。
 */
async function serverStatus(request, env) {
  const limit = maxPlayers(env);
  const base = {
    service: "caoxian-campus-multiplayer",
    gameName: GAME_NAME,
    gameVersion: GAME_VERSION,
    serverVersion: SERVER_VERSION,
    runtime: "Cloudflare Workers + Durable Objects",
    colo: request.cf?.colo ?? null,
    maxPlayersPerRoom: limit,
    time: Date.now(),
  };
  try {
    const lobby = lobbyStub(env);
    const res = await lobby.fetch(
      `https://lobby/stats?maxPlayers=${encodeURIComponent(limit)}`,
    );
    if (!res.ok) throw new Error(`lobby stats ${res.status}`);
    const stats = await res.json();
    return {
      ...base,
      ...stats,
      ok: true,
      status: "online",
      health: { ok: true, checkedAt: base.time },
    };
  } catch {
    return {
      ...base,
      ok: false,
      status: "degraded",
      roomCount: 0,
      publicRoomCount: 0,
      onlinePlayers: 0,
      roomCapacity: 0,
      publicRooms: [],
      health: { ok: false, checkedAt: base.time },
    };
  }
}

/**
 * 创建房间：生成房间码 -> Room DO /init 初始化 -> Lobby 注册。
 * 撞码（Lobby 已有未过期条目，或 Room 返回 409）时换码重试，最多 5 次。
 * 31^6 ≈ 8.9 亿组合，撞码概率极低，重试只是防御。
 */
async function createRoom(request, env, url) {
  const body = await request.json().catch(() => ({}));
  const name = sanitizeName(body?.name, "校园探索");
  const isPublic = body?.public !== false;
  const lobby = lobbyStub(env);

  for (let attempt = 0; attempt < 5; attempt++) {
    const code = generateRoomCode();

    const existsRes = await lobby.fetch(
      `https://lobby/exists?code=${encodeURIComponent(code)}`,
    );
    const { exists } = await existsRes.json().catch(() => ({ exists: false }));
    if (exists) continue;

    const room = env.ROOM.get(env.ROOM.idFromName(code));
    const initRes = await room.fetch("https://room/init", {
      method: "POST",
      body: JSON.stringify({ code, name, public: isPublic }),
    });
    if (initRes.status === 409) continue; // 同码房间还活着，换码
    if (!initRes.ok) {
      return json({ error: "create_failed" }, 502);
    }

    await lobby.fetch("https://lobby/register", {
      method: "POST",
      body: JSON.stringify({
        code,
        name,
        public: isPublic,
        players: 0,
        maxPlayers: maxPlayers(env),
        createdAt: Date.now(),
      }),
    });

    return json(
      {
        code,
        name,
        public: isPublic,
        maxPlayers: maxPlayers(env),
        // 客户端拼 wss://<host>/rooms/<code>/join?name=... 即可加入。
        joinPath: `/rooms/${code}/join`,
      },
      201,
    );
  }

  return json({ error: "code_collision" }, 503);
}

function lobbyStub(env) {
  return env.LOBBY.get(env.LOBBY.idFromName("lobby"));
}

function maxPlayers(env) {
  const fromEnv = Number.parseInt(env.MAX_PLAYERS, 10);
  return Number.isFinite(fromEnv) && fromEnv > 0
    ? fromEnv
    : MAX_PLAYERS_DEFAULT;
}

function corsHeaders() {
  return {
    "access-control-allow-origin": "*",
    "access-control-allow-methods": "GET, POST, OPTIONS",
    "access-control-allow-headers": "content-type",
  };
}

function json(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      ...corsHeaders(),
    },
  });
}

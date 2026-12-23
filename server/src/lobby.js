// lobby.js — Lobby Durable Object：公开房间注册表
// ---------------------------------------------------------------------------
// 全局只有一个 Lobby 实例（idFromName("lobby")），维护「有哪些房间」的列表。
// 房间创建时 register，存活期间每 30s heartbeat 上报人数，空置清理时
// unregister。列表接口只返回公开、未满、未过期（120s 无心跳）的房间——
// 这样即使某个 Room DO 异常死亡没来得及注销，列表也会自动把它过滤掉。
//
// 注册表存在 DO 的 SQLite-backed storage 里（免费计划可用），单个 key
// "rooms" 存整个对象。房间数量级是几十个，整表读写完全够用，不需要建表。
//
// 内部接口（只被 Worker / Room DO 通过 stub.fetch 调用，不对公网暴露）：
//   POST /register    {code,name,public,players,maxPlayers,createdAt}
//   POST /heartbeat   {code,players,maxPlayers}   （条目不存在则忽略）
//   POST /unregister  {code}
//   GET  /list        -> {rooms:[...]}（已过滤）
//   GET  /exists?code=XXXXXX -> {exists:boolean}（建房时查重房间码）
// ---------------------------------------------------------------------------

import {
  filterPublicRooms,
  isEntryExpired,
  normalizeRoomCode,
} from "./logic.js";
import { summarizeRooms } from "./status.js";

const REGISTRY_KEY = "rooms";

export class Lobby {
  constructor(ctx, env) {
    this.ctx = ctx;
    this.env = env;
  }

  async #loadRegistry() {
    return (await this.ctx.storage.get(REGISTRY_KEY)) ?? {};
  }

  async #saveRegistry(registry) {
    await this.ctx.storage.put(REGISTRY_KEY, registry);
  }

  async fetch(request) {
    const url = new URL(request.url);
    const now = Date.now();

    switch (`${request.method} ${url.pathname}`) {
      case "POST /register": {
        const body = await request.json().catch(() => null);
        const code = normalizeRoomCode(body?.code);
        if (!code) return json({ error: "bad_code" }, 400);
        const registry = await this.#loadRegistry();
        registry[code] = {
          code,
          name: typeof body.name === "string" ? body.name.slice(0, 32) : "",
          public: body.public !== false,
          players: intOr(body.players, 0),
          maxPlayers: intOr(body.maxPlayers, 16),
          createdAt: intOr(body.createdAt, now),
          lastSeen: now,
        };
        await this.#saveRegistry(registry);
        return json({ ok: true });
      }

      case "POST /heartbeat": {
        const body = await request.json().catch(() => null);
        const code = normalizeRoomCode(body?.code);
        if (!code) return json({ error: "bad_code" }, 400);
        const registry = await this.#loadRegistry();
        const entry = registry[code];
        if (entry) {
          entry.players = intOr(body.players, entry.players);
          entry.maxPlayers = intOr(body.maxPlayers, entry.maxPlayers);
          entry.lastSeen = now;
          await this.#saveRegistry(registry);
        }
        // 条目不存在（已被清理/过期）时静默成功：Room 不需要为此报错，
        // 它下次 join/leave 事件或重建时会重新 register。
        return json({ ok: true, known: Boolean(entry) });
      }

      case "POST /unregister": {
        const body = await request.json().catch(() => null);
        const code = normalizeRoomCode(body?.code);
        if (!code) return json({ error: "bad_code" }, 400);
        const registry = await this.#loadRegistry();
        if (delete registry[code]) await this.#saveRegistry(registry);
        return json({ ok: true });
      }

      case "GET /list": {
        const registry = await this.#loadRegistry();
        // 顺手清掉过期条目，避免注册表无限膨胀（写回只在有删除时发生）。
        let pruned = false;
        for (const [code, entry] of Object.entries(registry)) {
          if (isEntryExpired(entry, now)) {
            delete registry[code];
            pruned = true;
          }
        }
        if (pruned) await this.#saveRegistry(registry);
        return json({
          rooms: filterPublicRooms(Object.values(registry), now),
        });
      }

      case "GET /stats": {
        const registry = await this.#loadRegistry();
        let pruned = false;
        for (const [code, entry] of Object.entries(registry)) {
          if (isEntryExpired(entry, now)) {
            delete registry[code];
            pruned = true;
          }
        }
        if (pruned) await this.#saveRegistry(registry);
        const maxPlayers = Number.parseInt(url.searchParams.get("maxPlayers"), 10);
        return json(
          summarizeRooms(
            Object.values(registry),
            now,
            Number.isFinite(maxPlayers) && maxPlayers > 0 ? maxPlayers : 16,
          ),
        );
      }

      case "GET /exists": {
        const code = normalizeRoomCode(url.searchParams.get("code"));
        if (!code) return json({ exists: false });
        const registry = await this.#loadRegistry();
        const entry = registry[code];
        // 过期条目视为不存在，房间码可以复用。
        return json({ exists: Boolean(entry) && !isEntryExpired(entry, now) });
      }

      default:
        return json({ error: "not_found" }, 404);
    }
  }
}

function intOr(value, fallback) {
  return Number.isFinite(value) ? Math.trunc(value) : fallback;
}

function json(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json; charset=utf-8" },
  });
}

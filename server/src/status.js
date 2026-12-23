// status.js — 服务器状态聚合与状态页 HTML
// ---------------------------------------------------------------------------
// 状态页只展示公开信息：公开房间列表与全服聚合计数。私有房间只计入
// 房间总数/在线人数，不展示房间码、房间名或玩家昵称。
// ---------------------------------------------------------------------------

import { filterPublicRooms, isEntryExpired } from "./logic.js";

export const GAME_NAME = "曹县校园探索";
export const GAME_VERSION = "0.3.0";
export const SERVER_VERSION = "0.1.0";

/**
 * 从 Lobby 注册表生成状态聚合。
 * @param {Array<object>} entries Lobby 注册表条目
 * @param {number} now 当前时间戳 ms
 * @param {number} maxPlayersPerRoom 单房人数上限
 */
export function summarizeRooms(entries, now, maxPlayersPerRoom) {
  const active = (entries ?? []).filter((e) => e && !isEntryExpired(e, now));
  const onlinePlayers = active.reduce(
    (sum, e) => sum + Math.max(0, Math.trunc(e.players) || 0),
    0,
  );
  return {
    roomCount: active.length,
    publicRoomCount: active.filter((e) => e.public !== false).length,
    onlinePlayers,
    maxPlayersPerRoom,
    // 当前已创建房间的总席位；没有房间时为 0，不代表服务器容量上限。
    roomCapacity: active.length * maxPlayersPerRoom,
    publicRooms: filterPublicRooms(active, now),
  };
}

export function escapeHtml(value) {
  return String(value ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

function formatTime(ms) {
  if (!Number.isFinite(ms)) return "—";
  return new Date(ms).toISOString().replace("T", " ").slice(0, 19) + " UTC";
}

function roomRows(rooms) {
  if (!rooms?.length) {
    return '<tr><td colspan="4" class="empty">当前没有公开房间，打开游戏创建一个吧。</td></tr>';
  }
  return rooms
    .map(
      (room) => `<tr>
        <td><code>${escapeHtml(room.code)}</code></td>
        <td>${escapeHtml(room.name || "校园探索")}</td>
        <td>${escapeHtml(room.players)} / ${escapeHtml(room.maxPlayers)}</td>
        <td>${escapeHtml(formatTime(room.createdAt))}</td>
      </tr>`,
    )
    .join("");
}

/** 渲染状态页。页面每 5 秒拉取 /api/status 刷新，不依赖外部资源。 */
export function renderStatusPage(status) {
  const online = status?.ok !== false;
  const healthText = online ? "健康检查通过" : "健康检查异常";
  return `<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="refresh" content="30">
<title>${GAME_NAME} · 联机服务器状态</title>
<style>
  :root{color-scheme:light;--ink:#17324f;--muted:#64748b;--line:#dbe7f3;--blue:#1769aa;--green:#16834a;--bg:#eef6fb;--card:#fff}
  *{box-sizing:border-box} body{margin:0;font-family:system-ui,-apple-system,"Segoe UI","Microsoft YaHei",sans-serif;color:var(--ink);background:linear-gradient(180deg,#dff1fc 0,#eef6fb 260px,#f7fafc 100%)}
  main{width:min(1040px,calc(100% - 32px));margin:0 auto;padding:42px 0 56px}
  .hero{display:flex;justify-content:space-between;gap:24px;align-items:flex-end;margin-bottom:24px}
  h1{margin:0;font-size:clamp(32px,6vw,56px);letter-spacing:.02em} .subtitle{margin:10px 0 0;color:var(--muted);font-size:17px}
  .badge{display:inline-flex;align-items:center;gap:9px;background:#e8f7ee;color:var(--green);border:1px solid #bfe8cf;border-radius:999px;padding:10px 16px;font-weight:700;white-space:nowrap}
  .dot{width:11px;height:11px;border-radius:50%;background:#22c55e;box-shadow:0 0 0 5px rgba(34,197,94,.16)}
  .grid{display:grid;grid-template-columns:repeat(4,1fr);gap:16px;margin:22px 0}
  .card{background:var(--card);border:1px solid var(--line);border-radius:20px;padding:22px;box-shadow:0 12px 32px rgba(23,50,79,.07)}
  .label{color:var(--muted);font-size:14px}.value{font-size:38px;font-weight:800;margin-top:8px}.hint{color:var(--muted);font-size:13px;margin-top:6px}
  .panel{background:var(--card);border:1px solid var(--line);border-radius:20px;padding:24px;box-shadow:0 12px 32px rgba(23,50,79,.07);margin-top:16px}
  h2{margin:0 0 16px;font-size:22px}.meta{display:grid;grid-template-columns:repeat(2,1fr);gap:12px 28px}.meta div{display:flex;justify-content:space-between;gap:16px;border-bottom:1px solid #edf3f8;padding:10px 0}.meta span{color:var(--muted)}
  table{width:100%;border-collapse:collapse}th,td{text-align:left;padding:13px 10px;border-bottom:1px solid #edf3f8}th{color:var(--muted);font-size:13px}code{font-weight:800;color:var(--blue);letter-spacing:.08em}.empty{text-align:center;color:var(--muted);padding:28px}
  footer{color:var(--muted);font-size:13px;margin-top:20px;line-height:1.8} a{color:var(--blue)}
  @media(max-width:760px){.hero{align-items:flex-start;flex-direction:column}.grid{grid-template-columns:repeat(2,1fr)}.meta{grid-template-columns:1fr}th:nth-child(4),td:nth-child(4){display:none}}
</style>
</head>
<body>
<main>
  <section class="hero">
    <div>
      <h1>${GAME_NAME}</h1>
      <p class="subtitle">联机房间服务器状态 · Cloudflare Workers + Durable Objects</p>
    </div>
    <div class="badge"><span class="dot"></span><span id="statusText">${online ? "服务器在线" : "服务器异常"}</span></div>
  </section>

  <section class="grid" aria-label="服务器概览">
    <article class="card"><div class="label">当前房间</div><div class="value" id="roomCount">${escapeHtml(status.roomCount ?? 0)}</div><div class="hint">公开房间 <span id="publicRoomCount">${escapeHtml(status.publicRoomCount ?? 0)}</span> 个</div></article>
    <article class="card"><div class="label">在线玩家</div><div class="value" id="onlinePlayers">${escapeHtml(status.onlinePlayers ?? 0)}</div><div class="hint">所有房间合计</div></article>
    <article class="card"><div class="label">单房上限</div><div class="value" id="maxPlayers">${escapeHtml(status.maxPlayersPerRoom ?? 16)}</div><div class="hint">每房间最多人数</div></article>
    <article class="card"><div class="label">健康检查</div><div class="value" id="healthValue" style="font-size:28px;padding-top:8px">${online ? "正常" : "异常"}</div><div class="hint" id="healthText">${healthText}</div></article>
  </section>

  <section class="panel">
    <h2>运行信息</h2>
    <div class="meta">
      <div><span>游戏版本</span><strong id="gameVersion">${escapeHtml(status.gameVersion)}</strong></div>
      <div><span>服务器版本</span><strong id="serverVersion">${escapeHtml(status.serverVersion)}</strong></div>
      <div><span>服务状态</span><strong id="serviceStatus">${online ? "运行中" : "异常"}</strong></div>
      <div><span>边缘节点</span><strong id="colo">${escapeHtml(status.colo || "Cloudflare")}</strong></div>
      <div><span>最后更新</span><strong id="updatedAt">${escapeHtml(formatTime(status.time))}</strong></div>
      <div><span>自动刷新</span><strong>每 5 秒</strong></div>
    </div>
  </section>

  <section class="panel">
    <h2>公开房间</h2>
    <table>
      <thead><tr><th>房间码</th><th>房间名</th><th>人数</th><th>创建时间</th></tr></thead>
      <tbody id="roomsBody">${roomRows(status.publicRooms)}</tbody>
    </table>
  </section>

  <footer>
    接口：<a href="/api/status">/api/status</a> · <a href="/health">/health</a> · <a href="/rooms">/rooms</a><br>
    私有房间只计入总数，不公开房间码与名称。
  </footer>
</main>
<script>
const $ = (id) => document.getElementById(id);
function setText(id, value) { const el = $(id); if (el) el.textContent = value ?? "—"; }
function fmtTime(ms) { return Number.isFinite(ms) ? new Date(ms).toLocaleString("zh-CN", {hour12:false}) : "—"; }
function renderRooms(rooms) {
  const body = $("roomsBody");
  body.replaceChildren();
  if (!rooms || rooms.length === 0) {
    const row = document.createElement("tr");
    const cell = document.createElement("td");
    cell.colSpan = 4; cell.className = "empty";
    cell.textContent = "当前没有公开房间，打开游戏创建一个吧。";
    row.append(cell); body.append(row); return;
  }
  for (const room of rooms) {
    const row = document.createElement("tr");
    const values = [room.code, room.name || "校园探索", room.players + " / " + room.maxPlayers, fmtTime(room.createdAt)];
    values.forEach((value, index) => {
      const cell = document.createElement("td");
      if (index === 0) { const code = document.createElement("code"); code.textContent = value; cell.append(code); }
      else cell.textContent = value;
      row.append(cell);
    });
    body.append(row);
  }
}
async function refresh() {
  try {
    const res = await fetch("/api/status", {cache:"no-store"});
    if (!res.ok) throw new Error("status " + res.status);
    const s = await res.json();
    setText("statusText", s.ok ? "服务器在线" : "服务器异常");
    setText("roomCount", s.roomCount);
    setText("publicRoomCount", s.publicRoomCount);
    setText("onlinePlayers", s.onlinePlayers);
    setText("maxPlayers", s.maxPlayersPerRoom);
    setText("healthValue", s.ok ? "正常" : "异常");
    setText("healthText", s.health?.ok ? "健康检查通过" : "健康检查异常");
    setText("gameVersion", s.gameVersion);
    setText("serverVersion", s.serverVersion);
    setText("serviceStatus", s.ok ? "运行中" : "异常");
    setText("colo", s.colo || "Cloudflare");
    setText("updatedAt", fmtTime(s.time));
    renderRooms(s.publicRooms);
  } catch (error) {
    setText("statusText", "状态刷新失败");
    setText("healthValue", "异常");
    setText("healthText", "无法读取 /api/status");
  }
}
refresh();
setInterval(refresh, 5000);
</script>
</body>
</html>`;
}

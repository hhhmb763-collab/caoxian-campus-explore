import assert from "node:assert/strict";
import test from "node:test";

import {
  escapeHtml,
  renderStatusPage,
  summarizeRooms,
} from "../src/status.js";

const NOW = 1_800_000_000_000;

test("summarizeRooms 聚合公开与私有房间且只公开列出公开房间", () => {
  const stats = summarizeRooms(
    [
      {
        code: "ABC234",
        name: "公开房",
        public: true,
        players: 3,
        maxPlayers: 16,
        createdAt: NOW - 1000,
        lastSeen: NOW,
      },
      {
        code: "XYZ789",
        name: "私有房",
        public: false,
        players: 2,
        maxPlayers: 16,
        createdAt: NOW - 2000,
        lastSeen: NOW,
      },
      {
        code: "OLD234",
        name: "过期房",
        public: true,
        players: 9,
        maxPlayers: 16,
        createdAt: NOW - 999_000,
        lastSeen: NOW - 999_000,
      },
    ],
    NOW,
    16,
  );

  assert.equal(stats.roomCount, 2);
  assert.equal(stats.publicRoomCount, 1);
  assert.equal(stats.onlinePlayers, 5);
  assert.equal(stats.roomCapacity, 32);
  assert.deepEqual(
    stats.publicRooms.map((room) => room.code),
    ["ABC234"],
  );
});

test("renderStatusPage 包含游戏名、状态、自动刷新并转义房间名", () => {
  const html = renderStatusPage({
    ok: true,
    gameVersion: "0.2.0",
    serverVersion: "0.1.0",
    roomCount: 1,
    publicRoomCount: 1,
    onlinePlayers: 2,
    maxPlayersPerRoom: 16,
    colo: "HKG",
    time: NOW,
    publicRooms: [
      {
        code: "ABC234",
        name: '<script>alert("x")</script>',
        players: 2,
        maxPlayers: 16,
        createdAt: NOW,
      },
    ],
  });

  assert.match(html, /曹县校园探索/);
  assert.match(html, /服务器在线/);
  assert.match(html, /\/api\/status/);
  assert.match(html, /setInterval\(refresh, 5000\)/);
  assert.doesNotMatch(html, /<script>alert/);
  assert.match(html, /&lt;script&gt;alert/);
});

test("escapeHtml 转义 HTML 特殊字符", () => {
  assert.equal(escapeHtml(`<a href="x">'&`), "&lt;a href=&quot;x&quot;&gt;&#39;&amp;");
});

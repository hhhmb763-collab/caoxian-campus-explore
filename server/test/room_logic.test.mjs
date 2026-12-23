// room_logic.test.mjs — logic.js 纯逻辑单测（node:test，零依赖）
// 运行：cd server && node --test test/   （或 npm test）

import assert from "node:assert/strict";
import { describe, it } from "node:test";

import {
  CHAT_MAX_LENGTH,
  MAX_MESSAGE_BYTES,
  NICKNAME_MAX_LENGTH,
  ROOM_CODE_ALPHABET,
  RateLimiter,
  canJoin,
  containsSensitiveWord,
  dedupeNickname,
  filterPublicRooms,
  generateRoomCode,
  generateToken,
  isOversizedMessage,
  isValidRoomCode,
  normalizeAngle,
  normalizeRoomCode,
  pickNextHost,
  pickSpawnIndex,
  sanitizeName,
  sanitizeTag,
  validateChat,
  validateNickname,
  validateState,
} from "../src/logic.js";

describe("房间码生成", () => {
  it("长度为 6，只含去易混字符集", () => {
    for (let i = 0; i < 200; i++) {
      const code = generateRoomCode();
      assert.equal(code.length, 6);
      for (const ch of code) assert.ok(ROOM_CODE_ALPHABET.includes(ch), ch);
      assert.ok(!/[01ILO]/.test(code), `含易混字符: ${code}`);
    }
  });

  it("注入确定随机数时结果可复现", () => {
    assert.equal(generateRoomCode(() => 0), "AAAAAA");
    assert.equal(
      generateRoomCode(() => 0.999999),
      ROOM_CODE_ALPHABET.at(-1).repeat(6),
    );
  });

  it("校验与规范化：小写可接受，易混字符/长度错误拒绝", () => {
    assert.equal(normalizeRoomCode(" abc234 "), "ABC234");
    assert.ok(isValidRoomCode("xyz789"));
    assert.equal(normalizeRoomCode("ABC10O"), null); // 含 1/0/O
    assert.equal(normalizeRoomCode("ABC23"), null); // 太短
    assert.equal(normalizeRoomCode("ABC2345"), null); // 太长
    assert.equal(normalizeRoomCode(""), null);
    assert.equal(normalizeRoomCode(null), null);
  });
});

describe("重连 token", () => {
  it("32 位十六进制", () => {
    assert.match(generateToken(), /^[0-9a-f]{32}$/);
  });
  it("注入字节时可复现", () => {
    assert.equal(
      generateToken((n) => new Uint8Array(n).fill(0xab)),
      "ab".repeat(16),
    );
  });
});

describe("限频 RateLimiter", () => {
  it("state 30Hz：1 秒窗口内前 30 条放行，第 31 条丢弃", () => {
    const limiter = new RateLimiter(30, 1000);
    for (let i = 0; i < 30; i++) assert.ok(limiter.tryAcquire(1000 + i));
    assert.equal(limiter.tryAcquire(1030), false);
    // 窗口滑过后恢复
    assert.ok(limiter.tryAcquire(2001));
  });

  it("chat 1 条/秒", () => {
    const limiter = new RateLimiter(1, 1000);
    assert.ok(limiter.tryAcquire(0));
    assert.equal(limiter.tryAcquire(500), false);
    assert.equal(limiter.tryAcquire(999), false);
    assert.ok(limiter.tryAcquire(1001));
  });

  it("超限的包不记账，不会把窗口撑死", () => {
    const limiter = new RateLimiter(1, 1000);
    assert.ok(limiter.tryAcquire(0));
    for (let t = 100; t < 1000; t += 100) {
      assert.equal(limiter.tryAcquire(t), false);
    }
    assert.ok(limiter.tryAcquire(1001));
  });
});

describe("人数上限 canJoin", () => {
  it("未满可进，满员拒绝", () => {
    assert.ok(canJoin(0, 0, 16));
    assert.ok(canJoin(15, 0, 16));
    assert.equal(canJoin(16, 0, 16), false);
  });
  it("断线保留名额也占位", () => {
    assert.equal(canJoin(15, 1, 16), false);
    assert.ok(canJoin(14, 1, 16));
  });
  it("重连不占新名额，满员也允许", () => {
    assert.ok(canJoin(16, 0, 16, true));
  });
});

describe("出生点与房主", () => {
  it("取最小未占用序号", () => {
    assert.equal(pickSpawnIndex([], 16), 0);
    assert.equal(pickSpawnIndex([0, 1, 3], 16), 2);
    assert.equal(pickSpawnIndex([0, 1, 2, 3], 4), -1);
  });
  it("房主转移给在线最久者，无人返回 null", () => {
    assert.equal(pickNextHost([]), null);
    assert.equal(
      pickNextHost([
        { id: 3, joinedAt: 300 },
        { id: 2, joinedAt: 200 },
        { id: 4, joinedAt: 400 },
      ]),
      2,
    );
  });
});

describe("昵称必填校验 validateNickname", () => {
  it("正常昵称通过并清洗空白", () => {
    assert.deepEqual(validateNickname("小明"), { ok: true, name: "小明" });
    assert.deepEqual(validateNickname("  小  明 "), {
      ok: true,
      name: "小 明",
    });
  });

  it("为空拒绝（缺失/空串/纯空格/纯控制字符）", () => {
    for (const raw of [undefined, null, "", "   ", "\u0000\u0001"]) {
      const r = validateNickname(raw);
      assert.equal(r.ok, false, String(raw));
      assert.equal(r.error, "name_required");
    }
  });

  it("超过 12 字拒绝，恰好 12 字通过（按码点计）", () => {
    assert.ok(validateNickname("一二三四五六七八九十甲乙").ok);
    const r = validateNickname("一二三四五六七八九十甲乙丙");
    assert.equal(r.ok, false);
    assert.equal(r.error, "name_too_long");
    assert.equal(NICKNAME_MAX_LENGTH, 12);
  });

  it("敏感词拒绝（含空格分隔绕过与冒充官方）", () => {
    for (const raw of ["傻逼", "fuck", "F U C K", "管理员", "我是官方", "Admin"]) {
      const r = validateNickname(raw);
      assert.equal(r.ok, false, raw);
      assert.equal(r.error, "name_sensitive", raw);
    }
    assert.equal(containsSensitiveWord("小明同学"), false);
    assert.equal(containsSensitiveWord(""), false);
  });
});

describe("重名后缀 dedupeNickname", () => {
  it("不重名原样返回", () => {
    assert.equal(dedupeNickname("小明", ["小红", "小刚"]), "小明");
    assert.equal(dedupeNickname("小明", []), "小明");
  });

  it("重名依次加 #2、#3", () => {
    assert.equal(dedupeNickname("小明", ["小明"]), "小明#2");
    assert.equal(dedupeNickname("小明", ["小明", "小明#2"]), "小明#3");
  });

  it("大小写不敏感", () => {
    assert.equal(dedupeNickname("tom", ["Tom"]), "tom#2");
  });

  it("加后缀后总长仍 ≤12 字（截断原名尾部）", () => {
    const name = "一二三四五六七八九十甲乙"; // 12 字
    const final = dedupeNickname(name, [name]);
    assert.equal(Array.from(final).length, 12);
    assert.ok(final.endsWith("#2"));
  });
});

describe("state 消息校验 validateState", () => {
  const good = {
    t: "state",
    p: [10, 1.7, -20],
    yaw: 1.2,
    anim: "run",
    speed: 5.5,
    veh: null,
    veh_yaw: 0,
  };

  it("合法消息通过，多余字段被剥掉", () => {
    const r = validateState({ ...good, hp: 9999, admin: true });
    assert.deepEqual(Object.keys(r).sort(), [
      "anim",
      "p",
      "speed",
      "veh",
      "veh_yaw",
      "yaw",
    ]);
    assert.deepEqual(r.p, [10, 1.7, -20]);
  });

  it("坐标越界（校园 ±300m）拒绝", () => {
    assert.equal(validateState({ ...good, p: [301, 0, 0] }), null);
    assert.equal(validateState({ ...good, p: [0, 0, -301] }), null);
    assert.equal(validateState({ ...good, p: [0, 301, 0] }), null);
    assert.equal(validateState({ ...good, p: [0, -51, 0] }), null);
    assert.ok(validateState({ ...good, p: [300, 300, -300] }));
  });

  it("非法动画/载具/数值拒绝", () => {
    assert.equal(validateState({ ...good, anim: "dance" }), null);
    assert.equal(validateState({ ...good, veh: "tank" }), null);
    assert.equal(validateState({ ...good, p: [NaN, 0, 0] }), null);
    assert.equal(validateState({ ...good, p: [0, 0] }), null);
    assert.equal(validateState({ ...good, yaw: Infinity }), null);
    assert.equal(validateState({ ...good, speed: -1 }), null);
    assert.equal(validateState({ ...good, speed: 9999 }), null);
    assert.equal(validateState(null), null);
  });

  it("载具与省略字段：veh 合法值、speed/veh_yaw 可省略", () => {
    for (const veh of ["ebike", "car", "heli"]) {
      assert.equal(validateState({ ...good, veh }).veh, veh);
    }
    const minimal = validateState({
      p: [0, 0, 0],
      yaw: 0,
      anim: "idle",
    });
    assert.equal(minimal.speed, 0);
    assert.equal(minimal.veh, null);
    assert.equal(minimal.veh_yaw, 0);
  });

  it("yaw 规范化到 [-π, π]", () => {
    assert.ok(Math.abs(Math.abs(normalizeAngle(Math.PI * 3)) - Math.PI) < 1e-9); // 3π ≡ π（等价角）
    assert.ok(Math.abs(normalizeAngle(0.5) - 0.5) < 1e-9);
    const r = validateState({ ...good, yaw: Math.PI * 5 });
    assert.ok(r.yaw >= -Math.PI && r.yaw <= Math.PI);
  });
});

describe("chat 消息校验 validateChat", () => {
  it("正常文本通过并去首尾空白/控制字符", () => {
    assert.equal(validateChat({ text: "  你好\u0007世界 " }), "你好世界");
  });
  it("空/超长拒绝", () => {
    assert.equal(validateChat({ text: "" }), null);
    assert.equal(validateChat({ text: "   " }), null);
    assert.equal(validateChat({ text: "字".repeat(CHAT_MAX_LENGTH + 1) }), null);
    assert.equal(validateChat({}), null);
    assert.equal(validateChat(null), null);
    assert.equal(
      validateChat({ text: "字".repeat(CHAT_MAX_LENGTH) }).length,
      CHAT_MAX_LENGTH,
    );
  });
});

describe("消息大小上限", () => {
  it(">2KB 丢弃判定（按 UTF-8 字节）", () => {
    assert.equal(isOversizedMessage("a".repeat(MAX_MESSAGE_BYTES)), false);
    assert.equal(isOversizedMessage("a".repeat(MAX_MESSAGE_BYTES + 1)), true);
    // 中文每字 3 字节：683 字 = 2049 字节 > 2048
    assert.equal(isOversizedMessage("字".repeat(683)), true);
    assert.equal(isOversizedMessage("字".repeat(682)), false);
    assert.equal(isOversizedMessage('{"t":"ping"}'), false);
  });
});

describe("文本清洗", () => {
  it("sanitizeName：房间名清洗与兜底", () => {
    assert.equal(sanitizeName("  我的  房间 "), "我的 房间");
    assert.equal(sanitizeName(""), "同学");
    assert.equal(sanitizeName(null, "校园探索"), "校园探索");
  });
  it("sanitizeTag：只留字母数字下划线连字符", () => {
    assert.equal(sanitizeTag("red-white_1"), "red-white_1");
    assert.equal(sanitizeTag("a b<script>"), "abscript");
    assert.equal(sanitizeTag(null), "");
  });
});

describe("公开房间列表过滤 filterPublicRooms", () => {
  const now = 1_000_000;
  const entry = (over) => ({
    code: "ABC234",
    name: "房间",
    public: true,
    players: 3,
    maxPlayers: 16,
    createdAt: now - 1000,
    lastSeen: now - 1000,
    ...over,
  });

  it("只返回公开、未满、未过期，按创建时间倒序", () => {
    const rooms = filterPublicRooms(
      [
        entry({ code: "OLD234", createdAt: now - 5000 }),
        entry({ code: "NEW234", createdAt: now - 100 }),
        entry({ code: "FUL234", players: 16 }),
        entry({ code: "PRI234", public: false }),
        entry({ code: "EXP234", lastSeen: now - 121_000 }),
      ],
      now,
    );
    assert.deepEqual(
      rooms.map((r) => r.code),
      ["NEW234", "OLD234"],
    );
    // 内部字段 lastSeen 不外泄
    assert.equal(rooms[0].lastSeen, undefined);
  });
});

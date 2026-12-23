// logic.js — 纯逻辑层（无 Cloudflare / 无第三方依赖）
// ---------------------------------------------------------------------------
// 这里只放可被 node:test 直接测试的纯函数与小类：房间码生成、消息校验、
// 限频、人数上限判定、出生点分配、房主转移、公开房间列表过滤等。
// Worker 入口（index.js）与 Durable Object（room.js / lobby.js）都从这里
// 取常量与校验规则，保证「校验规则只有一份」。
//
// 防作弊边界（重要，先说清）：
//   本服务器是「客户端权威」转发服务器——只做格式/范围/频率校验后转发，
//   不模拟物理、不裁决位置真伪。校园探索是无竞技、无排行榜、无经济系统
//   的合作场景，作弊收益≈0，因此不值得为它引入服务端模拟的成本与延迟。
//   校验的作用是防崩溃、防刷屏、防带宽滥用、防明显越界坐标把其他客户端
//   的插值/渲染带偏，而不是防作弊。若将来加入竞技玩法，必须另行设计
//   服务端权威模拟，不能只靠这里的校验。
// ---------------------------------------------------------------------------

/** 房间人数上限（可被 wrangler.toml 的 [vars] MAX_PLAYERS 覆盖，见 index.js）。 */
export const MAX_PLAYERS_DEFAULT = 16;

/** 单条 WebSocket 消息字节上限，超过直接丢弃（state 正常约 120B，2KB 很宽裕）。 */
export const MAX_MESSAGE_BYTES = 2048;

/** 单连接 state 消息频率上限（Hz）。客户端建议 10Hz 发送，30Hz 是硬顶。 */
export const STATE_MAX_HZ = 30;

/** chat 限频：每连接每秒最多 1 条。 */
export const CHAT_MIN_INTERVAL_MS = 1000;

/** chat 文本最大长度（按 Unicode 码点计）。 */
export const CHAT_MAX_LENGTH = 80;

/** 校园坐标范围：x/z 在 ±300m 内（校园约 427×326m，留足余量）；y 单独放宽给直升机。 */
export const COORD_LIMIT_XZ = 300;
export const COORD_MIN_Y = -50;
export const COORD_MAX_Y = 300;

/** 速度上限（m/s）。直升机巡航也远低于此；只拦明显异常值。 */
export const SPEED_MAX = 120;

/** 断线保留窗口：30 秒内同 token 重连恢复原 id / 出生点。 */
export const RECONNECT_GRACE_MS = 30_000;

/** 房间空置多久后清理并从 Lobby 注销：5 分钟。 */
export const ROOM_EMPTY_TTL_MS = 5 * 60_000;

/** Lobby 注册表条目过期时间：房间每 30s 心跳一次，120s 没心跳视为已死。 */
export const LOBBY_ENTRY_TTL_MS = 120_000;

/** 房间心跳间隔（Room DO 用 alarm 周期性向 Lobby 上报人数）。 */
export const HEARTBEAT_INTERVAL_MS = 30_000;

/** 合法动画名。客户端发未知动画名时整条 state 丢弃，避免污染其他客户端状态机。 */
export const ANIM_NAMES = Object.freeze([
  "idle",
  "walk",
  "run",
  "jump",
  "fall",
  "fly",
  "sit",
]);

/** 合法载具名；null 表示步行。 */
export const VEHICLE_NAMES = Object.freeze(["ebike", "car", "heli"]);

// ---------------------------------------------------------------------------
// 房间码
// ---------------------------------------------------------------------------

/**
 * 房间码字母表：大写字母 + 数字，去掉易混字符 0/O、1/I/L。
 * 共 31 个字符，6 位组合数 31^6 ≈ 8.9 亿，足够且不易被猜中枚举。
 */
export const ROOM_CODE_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";
export const ROOM_CODE_LENGTH = 6;

const ROOM_CODE_RE = new RegExp(
  `^[${ROOM_CODE_ALPHABET}]{${ROOM_CODE_LENGTH}}$`,
);

/**
 * 生成 6 位房间码。
 * @param {() => number} [random] 返回 [0,1) 的随机函数，测试时可注入确定值；
 *   生产环境默认 Math.random（房间码不是密钥，真正的重连凭证是 token）。
 */
export function generateRoomCode(random = Math.random) {
  let code = "";
  for (let i = 0; i < ROOM_CODE_LENGTH; i++) {
    const idx = Math.floor(random() * ROOM_CODE_ALPHABET.length);
    // 防 random() 恰好返回 1 的极端实现导致越界。
    code += ROOM_CODE_ALPHABET[Math.min(idx, ROOM_CODE_ALPHABET.length - 1)];
  }
  return code;
}

/** 校验房间码格式（先转大写再比对，允许用户小写输入）。 */
export function isValidRoomCode(code) {
  return typeof code === "string" && ROOM_CODE_RE.test(code.toUpperCase());
}

/** 规范化房间码：去空白、转大写。非法返回 null。 */
export function normalizeRoomCode(code) {
  if (typeof code !== "string") return null;
  const normalized = code.trim().toUpperCase();
  return ROOM_CODE_RE.test(normalized) ? normalized : null;
}

/**
 * 生成重连 token（32 位十六进制 = 128 bit）。
 * 这是「恢复身份」的唯一凭证，按密钥对待：用 crypto.getRandomValues。
 * @param {(n:number)=>Uint8Array} [randomBytes] 测试可注入。
 */
export function generateToken(randomBytes) {
  let bytes;
  if (randomBytes) {
    bytes = randomBytes(16);
  } else if (globalThis.crypto?.getRandomValues) {
    bytes = globalThis.crypto.getRandomValues(new Uint8Array(16));
  } else {
    // 极端兜底（理论上 Workers / Node 18+ 都有 crypto）。
    bytes = Uint8Array.from({ length: 16 }, () =>
      Math.floor(Math.random() * 256),
    );
  }
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
}

// ---------------------------------------------------------------------------
// 限频
// ---------------------------------------------------------------------------

/**
 * 滑动窗口限频器：窗口内最多 maxEvents 次。
 * state 用 (30, 1000ms)，chat 用 (1, 1000ms)。
 * 时间由调用方传入（Date.now()），便于测试且不依赖定时器。
 */
export class RateLimiter {
  constructor(maxEvents, windowMs) {
    this.maxEvents = maxEvents;
    this.windowMs = windowMs;
    this.timestamps = [];
  }

  /**
   * 尝试记录一次事件。允许返回 true 并记账；超限返回 false 且不记账
   * （超限的包不该把窗口继续撑满，否则正常流量永远恢复不了）。
   */
  tryAcquire(now) {
    const cutoff = now - this.windowMs;
    // 丢弃窗口外的旧时间戳（数组按时间递增，从头删）。
    let drop = 0;
    while (
      drop < this.timestamps.length &&
      this.timestamps[drop] <= cutoff
    ) {
      drop++;
    }
    if (drop > 0) this.timestamps.splice(0, drop);

    if (this.timestamps.length >= this.maxEvents) return false;
    this.timestamps.push(now);
    return true;
  }

  reset() {
    this.timestamps.length = 0;
  }
}

// ---------------------------------------------------------------------------
// 人数 / 出生点 / 房主
// ---------------------------------------------------------------------------

/**
 * 人数上限判定。
 * @param {number} connectedCount 当前在线连接数
 * @param {number} retainedCount 断线保留（30s 重连窗口内）占用的名额数
 * @param {number} maxPlayers 上限
 * @param {boolean} isReconnect 是否为保留名额的重连（重连不占新名额，恒允许）
 */
export function canJoin(connectedCount, retainedCount, maxPlayers, isReconnect = false) {
  if (isReconnect) return true;
  return connectedCount + retainedCount < maxPlayers;
}

/**
 * 分配出生点序号：取 0..maxPlayers-1 中最小的未占用序号。
 * 客户端按序号在校园出生点表里取坐标，避免多人叠在同一点。
 * 全部占用返回 -1（理论上 canJoin 已拦住，这里是防御）。
 */
export function pickSpawnIndex(usedIndexes, maxPlayers = MAX_PLAYERS_DEFAULT) {
  const used = new Set(usedIndexes);
  for (let i = 0; i < maxPlayers; i++) {
    if (!used.has(i)) return i;
  }
  return -1;
}

/**
 * 房主转移：从在线玩家里选加入最早（joinedAt 最小）的一个。
 * @param {Array<{id:number, joinedAt:number}>} connectedPlayers
 * @returns {number|null} 新房主 id；没人在线返回 null（下个加入者自动成房主）
 */
export function pickNextHost(connectedPlayers) {
  if (!connectedPlayers || connectedPlayers.length === 0) return null;
  let best = connectedPlayers[0];
  for (const p of connectedPlayers) {
    if (p.joinedAt < best.joinedAt) best = p;
  }
  return best.id;
}

// ---------------------------------------------------------------------------
// 文本清洗
// ---------------------------------------------------------------------------

/** 去掉控制字符（保留普通空格），防止日志/渲染注入奇怪字符。 */
export function stripControlChars(text) {
  // eslint-disable-next-line no-control-regex
  return text.replace(/[\u0000-\u001F\u007F]/g, "");
}

/**
 * 清洗玩家昵称：去控制字符、压缩空白、截断到 16 码点；空则用默认名。
 */
export function sanitizeName(raw, fallback = "同学") {
  if (typeof raw !== "string") return fallback;
  const cleaned = stripControlChars(raw).replace(/\s+/g, " ").trim();
  if (!cleaned) return fallback;
  return Array.from(cleaned).slice(0, 16).join("");
}

/**
 * 清洗短枚举类字段（uniform 校服款式 / sex 等）：只留字母数字下划线连字符，
 * 截断到 maxLength。客户端用它选模型/贴图，服务器不解释其含义。
 */
export function sanitizeTag(raw, maxLength = 32) {
  if (typeof raw !== "string") return "";
  return raw.replace(/[^A-Za-z0-9_-]/g, "").slice(0, maxLength);
}

// ---------------------------------------------------------------------------
// 消息校验
// ---------------------------------------------------------------------------

const textEncoder = new TextEncoder();

/** 字符串的 UTF-8 字节数（消息大小上限按字节计，不是字符数）。 */
export function byteLength(text) {
  return textEncoder.encode(text).length;
}

/** 消息是否超过大小上限。先用字符数粗筛，省一次编码。 */
export function isOversizedMessage(text, maxBytes = MAX_MESSAGE_BYTES) {
  // UTF-8 每字符至少 1 字节：字符数已超限则字节数必然超限。
  if (text.length > maxBytes) return true;
  // 纯 ASCII 时字节数 == 字符数，无需编码；含非 ASCII 才精确算。
  // eslint-disable-next-line no-control-regex
  if (!/[^\u0000-\u007F]/.test(text)) return false;
  return byteLength(text) > maxBytes;
}

function isFiniteNumber(v) {
  return typeof v === "number" && Number.isFinite(v);
}

/** 把角度规范化到 [-π, π]，避免客户端发 1e9 这种值让插值发疯。 */
export function normalizeAngle(rad) {
  const twoPi = Math.PI * 2;
  let a = rad % twoPi;
  if (a > Math.PI) a -= twoPi;
  if (a < -Math.PI) a += twoPi;
  return a;
}

/**
 * 校验并清洗一条 state 消息。合法返回清洗后的对象（只含协议字段，
 * 多余字段一律剥掉，防止客户端塞任意数据借服务器广播），非法返回 null。
 *
 * 协议字段：
 *   p:       [x, y, z] 位置（米，校园坐标系，x/z ∈ ±300，y ∈ [-50, 300]）
 *   yaw:     朝向角（弧度）
 *   anim:    idle|walk|run|jump|fall|fly|sit
 *   speed:   速度 m/s（≥0）
 *   veh:     null | "ebike" | "car" | "heli"
 *   veh_yaw: 载具朝向角（弧度，步行时可省略/为 0）
 */
export function validateState(msg) {
  if (!msg || typeof msg !== "object") return null;

  const p = msg.p;
  if (!Array.isArray(p) || p.length !== 3) return null;
  const [x, y, z] = p;
  if (!isFiniteNumber(x) || !isFiniteNumber(y) || !isFiniteNumber(z)) {
    return null;
  }
  if (Math.abs(x) > COORD_LIMIT_XZ || Math.abs(z) > COORD_LIMIT_XZ) {
    return null;
  }
  if (y < COORD_MIN_Y || y > COORD_MAX_Y) return null;

  if (!isFiniteNumber(msg.yaw)) return null;
  if (!ANIM_NAMES.includes(msg.anim)) return null;

  const speed = msg.speed === undefined ? 0 : msg.speed;
  if (!isFiniteNumber(speed) || speed < 0 || speed > SPEED_MAX) return null;

  const veh = msg.veh === undefined ? null : msg.veh;
  if (veh !== null && !VEHICLE_NAMES.includes(veh)) return null;

  const vehYaw = msg.veh_yaw === undefined ? 0 : msg.veh_yaw;
  if (!isFiniteNumber(vehYaw)) return null;

  return {
    p: [x, y, z],
    yaw: normalizeAngle(msg.yaw),
    anim: msg.anim,
    speed,
    veh,
    veh_yaw: normalizeAngle(vehYaw),
  };
}

/**
 * 校验并清洗一条 chat 消息。合法返回清洗后文本，非法（空/超长）返回 null。
 * 超长直接拒绝而不是截断：让客户端知道自己的输入有问题，也避免半截话。
 */
export function validateChat(msg) {
  if (!msg || typeof msg !== "object" || typeof msg.text !== "string") {
    return null;
  }
  const text = stripControlChars(msg.text).trim();
  if (!text) return null;
  if (Array.from(text).length > CHAT_MAX_LENGTH) return null;
  return text;
}

// ---------------------------------------------------------------------------
// Lobby 公开房间列表过滤
// ---------------------------------------------------------------------------

/**
 * 从注册表条目中筛出可展示的公开房间：公开、未满、未过期。
 * @param {Array<object>} entries 注册表条目
 * @param {number} now 当前时间戳 ms
 * @param {number} [ttlMs] 心跳过期阈值
 * @returns 按创建时间倒序（新房间在前）的列表，已剥掉内部字段 lastSeen。
 */
export function filterPublicRooms(entries, now, ttlMs = LOBBY_ENTRY_TTL_MS) {
  return entries
    .filter(
      (e) =>
        e &&
        e.public !== false &&
        e.players < e.maxPlayers &&
        now - e.lastSeen <= ttlMs,
    )
    .sort((a, b) => b.createdAt - a.createdAt)
    .map((e) => ({
      code: e.code,
      name: e.name,
      players: e.players,
      maxPlayers: e.maxPlayers,
      createdAt: e.createdAt,
    }));
}

/** 条目是否已过期（供 Lobby 清理注册表用）。 */
export function isEntryExpired(entry, now, ttlMs = LOBBY_ENTRY_TTL_MS) {
  return !entry || now - entry.lastSeen > ttlMs;
}

// ---------------------------------------------------------------------------
// 昵称（进房必填）
// ---------------------------------------------------------------------------

/** 昵称最大长度（Unicode 码点）。重名后缀 #2 也计入此上限（见 dedupeNickname）。 */
export const NICKNAME_MAX_LENGTH = 12;

/**
 * 基础敏感词表（小词表，只拦最常见的辱骂词与冒充官方/系统的名字）。
 * 这不是内容审核系统：校园探索是熟人小圈子，词表目的是挡住明显不当昵称，
 * 漏检可接受；不要往里堆大词表（误伤正常昵称的代价更高）。
 * 英文词按小写匹配，匹配前会去掉空格与符号，防 "f u c k" 式绕过。
 */
export const SENSITIVE_WORDS = Object.freeze([
  // 辱骂
  "傻逼",
  "操你",
  "草泥马",
  "他妈的",
  "fuck",
  "shit",
  "bitch",
  // 冒充官方/系统
  "管理员",
  "系统公告",
  "官方",
  "admin",
  "administrator",
  "system",
  "official",
]);

/** 敏感词匹配前的规范化：小写 + 只留字母/数字/汉字，去掉空格符号分隔绕过。 */
function normalizeForSensitiveCheck(text) {
  return text.toLowerCase().replace(/[^a-z0-9\u4e00-\u9fff]/g, "");
}

/** 昵称是否命中敏感词表。 */
export function containsSensitiveWord(name) {
  if (typeof name !== "string") return false;
  const normalized = normalizeForSensitiveCheck(name);
  if (!normalized) return false;
  return SENSITIVE_WORDS.some((word) =>
    normalized.includes(normalizeForSensitiveCheck(word)),
  );
}

/**
 * 校验进房昵称（必填）。
 * @returns {{ok:true, name:string} | {ok:false, error:string, message:string}}
 *   error 取值：name_required（为空）/ name_too_long（>12 字）/
 *   name_sensitive（命中敏感词）。超长直接拒绝不截断，让用户自己改。
 */
export function validateNickname(raw) {
  if (typeof raw !== "string") {
    return { ok: false, error: "name_required", message: "请先设置昵称" };
  }
  const name = stripControlChars(raw).replace(/\s+/g, " ").trim();
  if (!name) {
    return { ok: false, error: "name_required", message: "请先设置昵称" };
  }
  if (Array.from(name).length > NICKNAME_MAX_LENGTH) {
    return {
      ok: false,
      error: "name_too_long",
      message: `昵称最多 ${NICKNAME_MAX_LENGTH} 个字`,
    };
  }
  if (containsSensitiveWord(name)) {
    return {
      ok: false,
      error: "name_sensitive",
      message: "昵称包含不合适的词，请换一个",
    };
  }
  return { ok: true, name };
}

/**
 * 同房间重名处理：自动加后缀（小明 -> 小明#2 -> 小明#3 ...），不拒绝进房。
 * 比较大小写不敏感（Tom 与 tom 视为重名）。加后缀后总长仍 ≤12 字：
 * 必要时截断原名尾部给后缀留位置。
 * @param {string} name 已通过 validateNickname 的昵称
 * @param {Iterable<string>} existingNames 房间内现有昵称（在线+断线保留，
 *   不含重连者自己的旧昵称）
 * @returns {string} 最终昵称
 */
export function dedupeNickname(name, existingNames) {
  const taken = new Set(
    Array.from(existingNames ?? [], (n) => String(n).toLowerCase()),
  );
  if (!taken.has(name.toLowerCase())) return name;
  for (let n = 2; ; n++) {
    const suffix = `#${n}`;
    const base = Array.from(name)
      .slice(0, NICKNAME_MAX_LENGTH - suffix.length)
      .join("");
    const candidate = base + suffix;
    if (!taken.has(candidate.toLowerCase())) return candidate;
  }
}

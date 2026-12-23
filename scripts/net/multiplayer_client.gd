class_name MultiplayerClient
extends Node
## 联机客户端（纯网络层，不碰 UI / 玩家 / 远程模型）。
## 传输：HTTP 建房/查房 + WebSocketPeer 长连接同步，JSON 协议与服务器一致：
##   发 {t:"state",p:[x,y,z],yaw,anim,speed,veh,veh_yaw} / {t:"chat",text} / {t:"ping"}
##   收 {t:"welcome",id,token,room,players:[...]} / {t:"join",player} /
##      {t:"leave",id} / {t:"state",id,...} / {t:"chat",id,name,text} /
##      {t:"pong"} / {t:"error",message}
## HTTP 约定（与服务器 Agent 对齐点，见 scripts/net/README.md）：
##   POST {https}/rooms        body {name,player_name,uniform,sex,public}
##                             -> {code|room_code|room|id, ...} 后自动 join
##   GET  {https}/rooms        -> {rooms:[{code,players,max_players,...}]} 或裸数组
##   WS   {wss}/rooms/{code}/ws?name=&player_name=&uniform=&sex=&token=
## 服务器地址：DEFAULT_SERVER_URL 为正式域名 wss://godot.700370.xyz，
## set_server_url() 覆盖并持久化到 user://multiplayer.cfg [server] url。
## 状态上报内部 10Hz 限频（send_state 可每帧调，只发最新一份）；
## 心跳：15 秒 ping，35 秒无任何消息（pong/状态/聊天都算）判定半开断线；
## 意外断线指数退避 1/2/4/8/16 秒封顶、持续重试至成功或用户主动离开，
## 重连带 welcome 下发的 token 恢复房间/玩家 id/最终昵称，恢复后立即
## 上报断线期间缓存的最新位置，重连成功会再次发 connected
## （集成方按 players 全量重建远程玩家即可）。切后台回来
## （FOCUS_IN/RESUMED）立即检查连接：已断/超时马上重连（不等退避），
## 健康连接只发一次 ping 探活。retry_now() 供面板「立即重试」按钮用。
## uniform：0=红白 1=蓝黑（与 Player._uniform 一致）；sex：0=男 1=女（与 NPC 一致）。

signal connected(room_code: String, self_id: String, players: Array) ## welcome 到达（含重连成功）
signal player_joined(info: Dictionary) ## 他人加入，info 至少含 id/name/uniform/sex
signal player_left(id: String)
signal state_received(id: String, state: Dictionary) ## 他人状态包（原样透传，含 p/yaw/anim/speed/veh/veh_yaw）
signal chat_received(id: String, player_name: String, text: String)
signal disconnected(reason: String) ## 主动离开 / 加入被拒时发一次（意外断线只发 reconnecting，持续重试不发此信号）
signal error(message: String) ## 可恢复错误提示（HTTP 失败、服务器 error 包等）
signal room_list_received(rooms: Array) ## fetch_room_list() 结果，每项为 Dictionary
signal reconnecting(attempt: int, delay_sec: float) ## 意外断线后排定重连时发
signal self_name_updated(player_name: String) ## 服务器下发最终昵称（重名加后缀）时发

const DEFAULT_SERVER_URL := "wss://godot.700370.xyz"
const CONFIG_PATH := "user://multiplayer.cfg"
const STATE_INTERVAL := 0.1 ## 状态上报限频：10Hz
const PING_INTERVAL := 15.0 ## 心跳间隔（秒），防中间层掐空闲连接
const HEARTBEAT_TIMEOUT := 35.0 ## 超过此秒数无任何消息判定半开断线（>2 个 ping 周期，容忍丢一包 pong）
const CONNECT_TIMEOUT := 10.0 ## 建连/welcome 超时（秒）：弱网下卡住的握手尽快放弃换新连接，保席位宽限期内多试几次
const RECONNECT_BASE_DELAY := 1.0 ## 退避 1/2/4/8/16 秒
const RECONNECT_MAX_DELAY := 16.0 ## 退避封顶（秒），之后每 16 秒持续重试至成功或用户主动离开
const MAX_CHAT_LENGTH := 120
const HTTP_TIMEOUT := 10.0
const NICKNAME_MIN_LENGTH := 2
const NICKNAME_MAX_LENGTH := 12
# 基础敏感词（子串匹配、忽略大小写与空格）：只做客户端第一道拦截，
# 服务器应再做权威校验；词表保持短小，避免误伤正常昵称。
const NICKNAME_BLOCKED_WORDS: Array[String] = [
	"管理员", "系统", "官方", "客服", "admin", "gm", "root",
	"傻逼", "操你", "草泥马", "妈的", "fuck", "shit", "bitch",
	"习近平", "共产党", "法轮功", "台独", "港独", "藏独",
]

var _server_url: String = DEFAULT_SERVER_URL
var _ws: WebSocketPeer
var _http_create: HTTPRequest
var _http_list: HTTPRequest

var _room_code: String = ""
var _self_id: String = ""
var _token: String = ""
var _players: Dictionary = {} # id(String) -> info(Dictionary)，含自己（若 welcome 带）
var _player_name: String = ""
var _self_name: String = "" # 服务器确认的最终昵称（可能带重名后缀）
var _uniform: int = 0
var _sex: int = 0

var _welcomed: bool = false # 本条连接已收到 welcome
var _intentional_close: bool = false # leave_room / 加入被拒主动关，不重连
var _join_failed: bool = false # welcome 前收到 error 包：加入被拒，不重连
var _reconnect_attempt: int = 0
var _reconnect_timer: float = -1.0 # >=0 时倒计时重连
var _ever_connected: bool = false # 本房间至少 welcome 过一次（区分首连失败与断线重连）

var _pending_state: Dictionary = {}
var _has_pending_state: bool = false
var _last_state: Dictionary = {} # 最近一次上报状态（含断线期间），重连恢复后立即补报当前位置
var _has_last_state: bool = false
var _state_cooldown: float = 0.0
var _ping_cooldown: float = PING_INTERVAL
var _last_message_msec: int = 0 # 最近收到任意消息的时刻（心跳超时判定，用真实时钟防后台暂停 delta 失真）
var _connect_started_msec: int = 0 # 本条连接发起时刻（建连/welcome 超时判定）

func _init() -> void:
	_load_config()

func _ready() -> void:
	_http_create = _make_http(_on_create_completed)
	_http_list = _make_http(_on_list_completed)

func _process(delta: float) -> void:
	if _state_cooldown > 0.0:
		_state_cooldown -= delta
	if _has_pending_state and _state_cooldown <= 0.0:
		_flush_state()
	if _reconnect_timer >= 0.0:
		_reconnect_timer -= delta
		if _reconnect_timer < 0.0:
			_open_socket()
	if _ws == null:
		return
	_ws.poll()
	var state := _ws.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		while _ws.get_available_packet_count() > 0:
			_handle_packet(_ws.get_packet())
		if _ws == null:
			return # 收包处理中可能已关连接（加入被拒）
		_ping_cooldown -= delta
		if _ping_cooldown <= 0.0:
			_ping_cooldown = PING_INTERVAL
			_send_json({"t": "ping"})
		_check_timeouts()
	elif state == WebSocketPeer.STATE_CONNECTING:
		_check_timeouts()
	elif state == WebSocketPeer.STATE_CLOSED:
		var code := _ws.get_close_code()
		var reason := _ws.get_close_reason()
		_ws = null
		_on_socket_closed(code, reason)

## 切后台回来自动恢复：安卓切后台后进程可能被暂停/连接被系统掐断，
## 回来立即检查——退避等待中或连接已死/超时就马上重连（重置退避），
## 连接看似健康只发 ping 探活（真死了由 35 秒心跳超时兜底判定）。
## FOCUS_IN 与 RESUMED 可能连发，靠「刚发起连接不重复拆」防抖。
func _notification(what: int) -> void:
	if what != NOTIFICATION_APPLICATION_FOCUS_IN \
			and what != NOTIFICATION_APPLICATION_RESUMED:
		return
	if _room_code.is_empty() or _intentional_close or _join_failed:
		return
	if _reconnect_timer >= 0.0 or _ws == null:
		retry_now() # 退避等待中/无连接：不等倒计时，立即重连
		return
	var now := Time.get_ticks_msec()
	if _ws.get_ready_state() == WebSocketPeer.STATE_OPEN and _welcomed \
			and now - _last_message_msec < int(HEARTBEAT_TIMEOUT * 1000.0):
		_ping_cooldown = PING_INTERVAL
		_send_json({"t": "ping"}) # 健康连接探活，不拆
	elif now - _connect_started_msec < 2000:
		pass # 刚发起的连接（双通知连发/手动重试后切回），等它出结果
	else:
		retry_now() # 已关闭/半开超时/久无 welcome：立即重连

## 心跳与建连超时判定（真实时钟，防后台暂停后 delta 不可信）：
## welcome 前 CONNECT_TIMEOUT 内没完成建连、welcome 后 HEARTBEAT_TIMEOUT
## 内无任何消息，都主动关连接走退避重连（半开连接 STATE_OPEN 看不出来）。
func _check_timeouts() -> void:
	if _ws == null or _intentional_close or _join_failed:
		return
	var now := Time.get_ticks_msec()
	if not _welcomed:
		if now - _connect_started_msec > int(CONNECT_TIMEOUT * 1000.0):
			_force_close_for_reconnect("连接超时，正在重试")
	elif now - _last_message_msec > int(HEARTBEAT_TIMEOUT * 1000.0):
		_force_close_for_reconnect("心跳超时，连接已断开")

func _force_close_for_reconnect(reason: String) -> void:
	if _ws != null:
		_ws.close()
		_ws = null
	_on_socket_closed(-1, reason)

# ---------- 公开 API ----------

## 覆盖服务器地址（wss:// 或 ws://，尾部斜杠自动去掉）并持久化。
## 传空字符串恢复默认占位地址。已在房间时只影响下次连接/重连。
func set_server_url(url: String) -> void:
	var cleaned := url.strip_edges().trim_suffix("/")
	_server_url = cleaned if not cleaned.is_empty() else DEFAULT_SERVER_URL
	var cfg := ConfigFile.new()
	cfg.load(CONFIG_PATH) # 保留昵称等其它段，加载失败即新建
	cfg.set_value("server", "url", _server_url)
	cfg.save(CONFIG_PATH)

func get_server_url() -> String:
	return _server_url

## 服务器地址是否仍是未部署的占位符（含 <account>）。
func is_server_configured() -> bool:
	return not _server_url.contains("<") and not _server_url.contains(">")

func is_in_room() -> bool:
	return _welcomed and not _room_code.is_empty()

## 是否处于断线重连流程（退避等待中，或重连连接正在建连/waiting welcome）。
func is_reconnecting() -> bool:
	return not _room_code.is_empty() and not _intentional_close \
		and not _join_failed and not _welcomed

## 是否可手动立即重试（面板「立即重试」按钮显隐/可用判断）。
func can_retry() -> bool:
	return is_reconnecting()

## 当前退避轮次（0=尚未断线/已恢复，>=1 为第几次重连）。
func get_reconnect_attempt() -> int:
	return _reconnect_attempt

## 距下一次自动重连的剩余秒数；不在退避等待（正在建连/已连接）时返回 -1。
func get_reconnect_delay_left() -> float:
	return _reconnect_timer

## 手动立即重试：重置退避（轮次清零）马上重连，不等倒计时。
## 已连接/不在房间/加入被拒时无操作返回 false。
func retry_now() -> bool:
	if not can_retry():
		return false
	_reconnect_attempt = 0
	_reconnect_timer = -1.0
	_close_socket_silently()
	_open_socket()
	return true

func get_room_code() -> String:
	return _room_code

func get_self_id() -> String:
	return _self_id

## 服务器确认的最终昵称（重名自动加后缀后以此为准）；未连接时为本地填写值。
func get_self_name() -> String:
	return _self_name if not _self_name.is_empty() else _player_name

## 昵称校验：返回空字符串表示通过，否则返回给用户看的拦截原因。
## 规则：必填、2-12 字、基础敏感词子串拦截（忽略大小写/空格）。
static func validate_nickname(player_name: String) -> String:
	var cleaned := player_name.strip_edges()
	if cleaned.is_empty():
		return "进入房间前请先设置昵称"
	if cleaned.length() < NICKNAME_MIN_LENGTH or cleaned.length() > NICKNAME_MAX_LENGTH:
		return "昵称长度需为 %d-%d 个字" % [NICKNAME_MIN_LENGTH, NICKNAME_MAX_LENGTH]
	var probe := cleaned.to_lower().replace(" ", "").replace("\u3000", "")
	for word: String in NICKNAME_BLOCKED_WORDS:
		if probe.contains(word):
			return "昵称包含不允许的词语，请换一个"
	return ""

## 当前房间玩家表副本（id -> info，含自己若服务器 welcome 带了自己）。
func get_players() -> Dictionary:
	return _players.duplicate(true)

## 创建公开房间：POST /rooms 拿到房间码后自动 join_room。
## 结果经 connected / error 信号返回。
func create_room(player_name: String, uniform: int, sex: int) -> void:
	if not _check_server_ready():
		return
	if not _remember_identity(player_name, uniform, sex):
		return
	if _http_create.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		error.emit("正在创建房间，请稍候")
		return
	var body := JSON.stringify({
		"name": _player_name,
		"player_name": _player_name,
		"uniform": _uniform,
		"sex": _sex,
		"public": true,
	})
	var err := _http_create.request(_http_base() + "/rooms",
		PackedStringArray(["Content-Type: application/json"]),
		HTTPClient.METHOD_POST, body)
	if err != OK:
		error.emit("创建房间请求失败（错误码 %d）" % err)

## 加入已有房间（房间码大小写不敏感，内部转大写）。
func join_room(code: String, player_name: String, uniform: int, sex: int) -> void:
	if not _check_server_ready():
		return
	var cleaned := code.strip_edges().to_upper()
	if cleaned.is_empty():
		error.emit("请输入房间码")
		return
	if not _remember_identity(player_name, uniform, sex):
		return
	# 换房间/首次加入：旧 token 只对原房间有效，清掉防串房恢复；
	# 旧最终昵称/缓存位置同理（新房间以填写昵称为准重新走重名后缀）
	if cleaned != _room_code:
		_token = ""
		_self_name = ""
		_has_last_state = false
		_ever_connected = false
	_room_code = cleaned
	_reconnect_attempt = 0
	_reconnect_timer = -1.0
	_intentional_close = false
	_join_failed = false
	_close_socket_silently()
	_open_socket()

## 主动离开房间：关连接、清身份，发 disconnected("left")。不在房间时无操作。
func leave_room() -> void:
	if _room_code.is_empty() and _ws == null:
		return
	_intentional_close = true
	_reconnect_timer = -1.0
	_has_pending_state = false
	_has_last_state = false
	if _ws != null:
		_ws.close(1000, "leave")
		_ws = null
	_reset_room_state()
	disconnected.emit("left")

## 上报本地状态（可每帧调用，内部 10Hz 限频只发最新）。
## state 可用协议字段 {p:[x,y,z],yaw,anim,speed,veh,veh_yaw}，
## 也可用便捷字段 {pos:Vector3, yaw:float, anim:String, speed:float,
## veh:String, veh_yaw:float, flying:bool}，内部统一组装协议包。
## yaw/veh_yaw 为弧度（模型 +Z 朝向的世界 yaw，与 Player._avatar_yaw 同约定）。
func send_state(state: Dictionary) -> void:
	# 断线重连期间也缓存最新一份：恢复后立即补报当前位置，
	# 不等集成方下一帧上报（不在任何房间时不缓存，防陈旧位置串房）
	if not _room_code.is_empty():
		_last_state = state.duplicate()
		_has_last_state = true
	if not is_in_room():
		return
	_pending_state = state.duplicate()
	_has_pending_state = true
	if _state_cooldown <= 0.0:
		_flush_state()

## 发送聊天（自动去空白、截断到 120 字）。服务器是否回显给发送者由服务器决定。
func send_chat(text: String) -> void:
	var cleaned := text.strip_edges()
	if cleaned.is_empty() or not is_in_room():
		return
	if cleaned.length() > MAX_CHAT_LENGTH:
		cleaned = cleaned.substr(0, MAX_CHAT_LENGTH)
	_send_json({"t": "chat", "text": cleaned})

## 拉取公开房间列表，结果经 room_list_received / error 返回。
func fetch_room_list() -> void:
	if not _check_server_ready():
		return
	if _http_list.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return # 上一次还没回来，不叠发
	var err := _http_list.request(_http_base() + "/rooms")
	if err != OK:
		error.emit("获取房间列表失败（错误码 %d）" % err)

# ---------- 连接内部 ----------

func _load_config() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) == OK:
		var saved := str(cfg.get_value("server", "url", "")).strip_edges().trim_suffix("/")
		if not saved.is_empty():
			_server_url = saved

func _check_server_ready() -> bool:
	if not is_server_configured():
		error.emit("联机服务器尚未配置（地址仍是占位符），请先部署服务器并设置地址")
		return false
	return true

## 校验并记住身份；昵称不合法时发 error 并返回 false（调用方中止建房/加入）。
func _remember_identity(player_name: String, uniform: int, sex: int) -> bool:
	var problem := validate_nickname(player_name)
	if not problem.is_empty():
		error.emit(problem)
		return false
	_player_name = player_name.strip_edges()
	_uniform = clampi(uniform, 0, 1)
	_sex = clampi(sex, 0, 1)
	return true

func _http_base() -> String:
	if _server_url.begins_with("wss://"):
		return "https://" + _server_url.substr(6)
	if _server_url.begins_with("ws://"):
		return "http://" + _server_url.substr(5)
	return _server_url

func _make_http(handler: Callable) -> HTTPRequest:
	var http := HTTPRequest.new()
	http.timeout = HTTP_TIMEOUT
	http.request_completed.connect(handler)
	add_child(http)
	return http

func _open_socket() -> void:
	if _room_code.is_empty():
		return
	_welcomed = false
	_join_failed = false
	_ping_cooldown = PING_INTERVAL
	_connect_started_msec = Time.get_ticks_msec()
	_last_message_msec = _connect_started_msec
	# 重连带 token 恢复身份；昵称用服务器确认的最终昵称（含重名后缀），
	# 席位宽限已过期需重新入座时也尽量恢复同一最终昵称而非再加一层后缀
	var connect_name := _self_name if not _self_name.is_empty() else _player_name
	var url := "%s/rooms/%s/ws?name=%s&player_name=%s&uniform=%d&sex=%d" % [
		_server_url, _room_code.uri_encode(),
		connect_name.uri_encode(), connect_name.uri_encode(), _uniform, _sex]
	if not _token.is_empty():
		url += "&token=" + _token.uri_encode()
	_ws = WebSocketPeer.new()
	var err := _ws.connect_to_url(url)
	if err != OK:
		_ws = null
		_on_socket_closed(-1, "connect_to_url 失败（错误码 %d）" % err)

func _close_socket_silently() -> void:
	if _ws != null:
		_ws.close()
		_ws = null

func _on_socket_closed(_code: int, reason: String) -> void:
	_welcomed = false
	_has_pending_state = false
	if _intentional_close or _join_failed:
		# 主动离开已在 leave_room 发过 disconnected；加入被拒在此补发
		if _join_failed and not _intentional_close:
			_reset_room_state()
			disconnected.emit(reason if not reason.is_empty() else "加入房间被拒绝")
		return
	if _room_code.is_empty():
		return
	# 意外断线（含首连就失败）：指数退避 1/2/4/8/16 秒封顶持续重试，
	# 直至成功或用户主动离开（leave_room）；带 token 恢复身份。
	# 服务器席位保留宽限 30 秒内，快速失败时约在 1/3/7/15 秒各试一次。
	var delay := minf(RECONNECT_MAX_DELAY,
		RECONNECT_BASE_DELAY * pow(2.0, float(mini(_reconnect_attempt, 4))))
	_reconnect_attempt += 1
	_reconnect_timer = delay
	reconnecting.emit(_reconnect_attempt, delay)

func _reset_room_state() -> void:
	_room_code = ""
	_self_id = ""
	_token = ""
	_self_name = ""
	_players.clear()
	_welcomed = false
	_ever_connected = false
	_reconnect_attempt = 0
	_reconnect_timer = -1.0
	_has_pending_state = false
	_has_last_state = false

func _send_json(payload: Dictionary) -> void:
	if _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(JSON.stringify(payload))

func _flush_state() -> void:
	if not _has_pending_state:
		return
	_has_pending_state = false
	_state_cooldown = STATE_INTERVAL
	var s := _pending_state
	var p: Array = [0.0, 0.0, 0.0]
	if s.get("p") is Array and (s["p"] as Array).size() >= 3:
		var arr := s["p"] as Array
		p = [float(arr[0]), float(arr[1]), float(arr[2])]
	elif s.get("pos") is Vector3:
		var pos := s["pos"] as Vector3
		p = [pos.x, pos.y, pos.z]
	elif s.get("position") is Vector3:
		var pos := s["position"] as Vector3
		p = [pos.x, pos.y, pos.z]
	var anim := str(s.get("anim", ""))
	if anim.is_empty() and bool(s.get("flying", false)):
		anim = "fly"
	_send_json({
		"t": "state",
		"p": p,
		"yaw": float(s.get("yaw", 0.0)),
		"anim": anim,
		"speed": float(s.get("speed", 0.0)),
		"veh": str(s.get("veh", "")),
		"veh_yaw": float(s.get("veh_yaw", 0.0)),
	})

# ---------- 收包 ----------

func _handle_packet(packet: PackedByteArray) -> void:
	_last_message_msec = Time.get_ticks_msec() # 任意消息都算心跳存活证据
	var parsed: Variant = JSON.parse_string(packet.get_string_from_utf8())
	if not (parsed is Dictionary):
		return
	var msg := parsed as Dictionary
	match str(msg.get("t", "")):
		"welcome":
			_on_welcome(msg)
		"join":
			var info := _normalize_info(msg.get("player"))
			if not info.is_empty():
				_players[str(info["id"])] = info
				if str(info["id"]) == _self_id and str(info["name"]) != _self_name:
					_self_name = str(info["name"])
					self_name_updated.emit(_self_name)
				player_joined.emit(info)
		"leave":
			var id := str(msg.get("id", ""))
			if not id.is_empty():
				_players.erase(id)
				player_left.emit(id)
		"state":
			var id := str(msg.get("id", ""))
			if not id.is_empty() and id != _self_id:
				state_received.emit(id, msg)
		"chat":
			chat_received.emit(str(msg.get("id", "")),
				str(msg.get("name", "玩家")), str(msg.get("text", "")))
		"pong":
			pass # 心跳应答：存活时刻已在 _handle_packet 入口刷新，超时判定见 _check_timeouts
		"error":
			var message := str(msg.get("message", "服务器返回错误"))
			error.emit(message)
			if not _welcomed:
				# welcome 前的 error = 加入被拒（房间不存在/满员等），
				# 主动关连接且不重连，避免对着不存在的房间无限退避重试
				_join_failed = true
				_close_socket_silently()
				_on_socket_closed(1000, message)

func _on_welcome(msg: Dictionary) -> void:
	_self_id = str(msg.get("id", ""))
	var token := str(msg.get("token", ""))
	if not token.is_empty():
		_token = token
	# room 可能是房间码字符串，也可能是 {code:...} 对象，两种都认
	var room_value: Variant = msg.get("room", "")
	if room_value is Dictionary:
		var code := str((room_value as Dictionary).get("code", ""))
		if not code.is_empty():
			_room_code = code.to_upper()
	elif not str(room_value).is_empty():
		_room_code = str(room_value).to_upper()
	_players.clear()
	var players: Array = []
	if msg.get("players") is Array:
		for entry: Variant in msg["players"] as Array:
			var info := _normalize_info(entry)
			if not info.is_empty():
				_players[str(info["id"])] = info
				players.append(info)
	# 服务器最终昵称：welcome.name / nickname / self.name / players 中自己那条，
	# 任一存在即以服务器为准（重名加后缀），同步给面板更新列表与名牌
	var server_name := str(msg.get("name", msg.get("nickname", "")))
	if server_name.is_empty() and msg.get("self") is Dictionary:
		server_name = str((msg["self"] as Dictionary).get("name", ""))
	if server_name.is_empty() and _players.has(_self_id):
		server_name = str((_players[_self_id] as Dictionary).get("name", ""))
	if not server_name.is_empty() and server_name != _self_name:
		_self_name = server_name
		self_name_updated.emit(_self_name)
	var was_reconnect := _ever_connected
	_welcomed = true
	_ever_connected = true
	_reconnect_attempt = 0
	_reconnect_timer = -1.0
	_last_message_msec = Time.get_ticks_msec()
	if was_reconnect and _has_last_state:
		# 恢复后立即上报当前位置（断线期间缓存的最新一份），
		# 让其他玩家马上看到我在哪，而不是等下一帧上报+限频
		_pending_state = _last_state.duplicate()
		_has_pending_state = true
		_state_cooldown = 0.0
		_flush_state()
	connected.emit(_room_code, _self_id, players)

## 玩家 info 归一化：id 统一转 String（服务器可能发 int），补齐缺省字段。
func _normalize_info(value: Variant) -> Dictionary:
	if not (value is Dictionary):
		return {}
	var info := (value as Dictionary).duplicate()
	if not info.has("id"):
		return {}
	info["id"] = str(info["id"])
	if not info.has("name"):
		info["name"] = str(info.get("player_name", "玩家"))
	info["uniform"] = clampi(int(info.get("uniform", 0)), 0, 1)
	info["sex"] = clampi(int(info.get("sex", 0)), 0, 1)
	return info

# ---------- HTTP 回调 ----------

func _on_create_completed(result: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray) -> void:
	var data := _parse_http_json(result, response_code, body, "创建房间")
	if data.is_empty():
		return
	# 房间码字段名容错：code / room_code / room(字符串或对象) / id
	var code := str(data.get("code", data.get("room_code", "")))
	if code.is_empty() and data.get("room") is Dictionary:
		code = str((data["room"] as Dictionary).get("code", ""))
	if code.is_empty() and data.get("room") is String:
		code = str(data["room"])
	if code.is_empty():
		code = str(data.get("id", ""))
	if code.is_empty():
		error.emit("创建房间失败：服务器未返回房间码")
		return
	join_room(code, _player_name, _uniform, _sex)

func _on_list_completed(result: int, response_code: int,
		_headers: PackedStringArray, body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or response_code < 200 or response_code >= 300:
		error.emit("获取房间列表失败（HTTP %d）" % response_code)
		return
	var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
	var rooms: Array = []
	if parsed is Array:
		rooms = parsed as Array
	elif parsed is Dictionary and (parsed as Dictionary).get("rooms") is Array:
		rooms = (parsed as Dictionary)["rooms"] as Array
	var normalized: Array = []
	for entry: Variant in rooms:
		if entry is Dictionary:
			normalized.append(entry)
	room_list_received.emit(normalized)

func _parse_http_json(result: int, response_code: int,
		body: PackedByteArray, action: String) -> Dictionary:
	if result != HTTPRequest.RESULT_SUCCESS:
		error.emit("%s失败：网络错误（result %d）" % [action, result])
		return {}
	var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
	if response_code < 200 or response_code >= 300:
		var message := ""
		if parsed is Dictionary:
			message = str((parsed as Dictionary).get("message",
				(parsed as Dictionary).get("error", "")))
		error.emit("%s失败（HTTP %d）%s" % [action, response_code,
			"：" + message if not message.is_empty() else ""])
		return {}
	if parsed is Dictionary:
		return parsed as Dictionary
	error.emit("%s失败：服务器返回格式异常" % action)
	return {}

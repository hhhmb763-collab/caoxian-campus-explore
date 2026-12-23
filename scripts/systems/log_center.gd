extends Node
## LogCenter — 日志中心上报（Autoload 单例，注册名 LogCenter）。
##
## 来源：用户自建日志中心官方 GDScript SDK
##   https://log.700370.xyz/sdk/LogCenter.gd （2026-12-22 下载审查，文件无版本号，
##   User-Agent 自称 LogCenter-SDK/1.0；接口文档 https://log.700370.xyz/docs）
## 官方原版审查结论（不合格处已在本文件适配修正）：
##   1. 示例要求把应用密钥写死在代码 init("lc_app_…")——公开仓库必泄漏。
##      改：密钥只从构建注入的 res://log_config.cfg 读取（CI 用 GitHub Secrets
##      LOG_CENTER_KEY 生成，该文件已加 .gitignore）；本地无此文件自动禁用、静默不报错。
##      注意：打进 APK 的客户端密钥仍可被解包提取（CR-16），服务端须把该密钥限定为
##      仅 ingest、做限流/异常检测并可轮换吊销，客户端无法根治。
##      环境变量 LOG_CENTER_KEY 可覆盖密钥——仅供本地调试保留（导出包一般无此变量，
##      能设置进程环境变量者本就能控制该进程）；覆盖时打印提示（不打印密钥值）。
##   2. 每条日志新建一个 HTTPRequest 节点、无超时（默认 0=永不超时）、不查
##      request() 返回值与响应码、失败直接丢弃——无队列/重试/离线缓存/批量。
##      改：单 HTTPRequest 复用 + 10s 超时 + 本地队列 user:// 持久化 + 批量
##      （≤100 条且 ≤480KB，服务端上限 100 条/512KB）+ 指数退避重试，
##      无网下次启动补传；队列限量 500 条/256KB 防爆。
##   3. device_id = OS.get_unique_id() 的 md5 截断——硬件唯一标识衍生值，隐私差，
##      且部分平台返回空串。改：随机安装 ID 存 user://，上报其 SHA-256 哈希前 16 位，
##      不传任何硬件标识/账号/手机号等隐私。注意该哈希跨会话稳定、可关联同一安装
##      （卸载重装即变），设置页文案已如实说明（CR-15）。
##   4. session_id 仅 32 位 randi()，易碰撞。改：Crypto 随机 16 字节 hex。
##   5. 无错误自动捕获（文档称多数字带崩溃转发，GD 版没有）、无去重/限流，
##      错误刷屏可瞬间打满服务端 1200 条/分钟/应用限流。
##      改：Godot 4.5+ 用 OS.add_logger/Logger 自动捕获 error/warn（本地文档
##      4.5 tutorials/scripting/logging.rst 确认 4.5 起支持，4.4 无此 API）；
##      因本地校验为 4.4.1，Logger 子类用运行时动态脚本生成、ClassDB 探测，
##      4.4 上自动降级为 report_error() 包装（push_error + 手动上报）；
##      相同错误 60 秒内合并计数，单会话自动错误上限 100 条（去重后计数）。
##   6. os 只报 OS.get_name() 无版本、无 ts。改：带 OS.get_version() 与毫秒时间戳。
## 代码审查（CODE_REVIEW.md）修复：CR-13 在途按条目 id 记账/裁剪跳过在途；
##   CR-14 手动反馈绑定条目 id、失败路径立即回执；CR-15 关开关清队列；
##   CR-16 URL 强制 https + 域名白名单；CR-37 去重用 unix 时间、键含 tag；
##   CR-39 队列原子持久化/损坏备份/extra 限长/4xx 分类/3xx 停发/429 读 Retry-After；
##   CR-42 退避不被新错误或手动刷新绕过、最小发送间隔、退避抖动；
##   CR-43 body_size_limit 64KB、max_redirects=0。
## 保留官方 API 兼容：init(key, version) / debug/info/warn/error/fatal(tag, msg[, stack])，
## 另加 log_msg(level, tag, msg, stack, extra)、upload_feedback()、flush_now()。
##
## 接线点（协调者）：project.godot [autoload] LogCenter；main.gd 可选设置
##   LogCenter.context_provider = func() -> Dictionary: return {...}
## 提供玩家坐标/画质/天气等上下文；未设置时用占位回退（见 _collect_context）。
## 设置页开关/上传按钮在 settings_panel.gd 直接调本单例并监听 upload_finished。

signal upload_finished(success: bool, detail: String)
signal queue_changed(pending: int)

const DEFAULT_URL := "https://log.700370.xyz/api/v1/ingest"
const ALLOWED_HOST := "log.700370.xyz" # CR-16：只允许 https + 此域名，否则整模块禁用
const CONFIG_PATH := "res://log_config.cfg" # CI 注入，勿入库（.gitignore 已忽略）
const QUEUE_PATH := "user://log_queue.json"
const QUEUE_TMP_PATH := "user://log_queue.json.tmp" # CR-39：先写临时文件再 rename
const QUEUE_BACKUP_PATH := "user://log_queue.corrupt.json" # CR-39：损坏队列改名保留
const PREFS_PATH := "user://log_center.cfg"
const DEVICE_ID_PATH := "user://log_device_id.txt"
const MAX_QUEUE_ENTRIES := 500
const MAX_QUEUE_BYTES := 256 * 1024
const MAX_BATCH_ENTRIES := 100 # 服务端上限
const MAX_BATCH_BYTES := 480 * 1024 # 服务端 512KB，留余量
const MAX_MESSAGE_CHARS := 4096
const MAX_STACK_CHARS := 8192
const MAX_EXTRA_KEYS := 32 # CR-39：extra 限长，防单条撑爆队列/批次
const MAX_EXTRA_KEY_CHARS := 64
const MAX_EXTRA_VALUE_CHARS := 512
const MAX_EXTRA_BYTES := 8 * 1024
const MAX_AUTO_ERRORS_PER_SESSION := 100
const DEDUP_WINDOW_MSEC := 60_000
const FLUSH_TICK_SEC := 1.0 # 1 秒 tick 只做门控检查，实际发送受最小间隔/退避约束
const MIN_FLUSH_INTERVAL_MSEC := 2_000 # CR-42：两次发送最小间隔，手动刷新也不能突破
const HTTP_TIMEOUT_SEC := 10.0
const HTTP_BODY_SIZE_LIMIT := 64 * 1024 # CR-43
const LEVELS: Array[String] = ["verbose", "debug", "info", "warn", "error", "fatal"]

## 协调者注入的上下文回调：返回 Dictionary（玩家坐标/画质/天气等），可为空。
var context_provider: Callable

var _api_key := ""
var _url := DEFAULT_URL
var _url_valid := true
var _app_version := ""
var _session_id := ""
var _device_id_hash := ""
var _error_reporting := true # 设置页开关，默认开，持久化 user://log_center.cfg
var _queue: Array[Dictionary] = []
var _http: HTTPRequest
var _in_flight_ids: Array[String] = [] # CR-13：在途批次的条目 id 集合，完成时按 id 删除
var _batch_entry_cap := MAX_BATCH_ENTRIES # CR-39：413 后逐级减半降级（本会话内保持）
var _retry_delay_sec := 5.0
var _next_flush_msec := 0 # 计划发送时刻（合并连发/批间隔）；退避另有 _backoff_until_msec
var _backoff_until_msec := 0 # CR-42：退避截止时刻，新错误/手动刷新都不能提前
var _last_flush_msec := 0
var _auth_failed := false # 401/403 后本会话停发，避免刷请求；队列保留待下次启动
var _stopped_reason := "" # 404/3xx 等本会话停发原因（空 = 未停发）
var _auto_error_count := 0
var _logger: RefCounted # 4.5+ Logger 实例（动态脚本），须持有引用防回收
var _last_reported_msg := ""
var _last_reported_full := "" # report_error 的 push_error 全文，供 Logger 精确去重（CR-37）
var _last_reported_msec := 0
var _manual_entry_id := "" # CR-14：手动反馈绑定的条目 id，空 = 无待回执的手动上传
var _entry_seq := 0
var _lifecycle_last_msec := {} # 生命周期事件节流：event -> 上次入队 tick（防通知栏反复拉下刷屏）

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_session_id = _random_hex(16)
	_load_prefs()
	_load_config()
	_device_id_hash = _load_or_create_device_id_hash()
	_http = HTTPRequest.new()
	_http.timeout = HTTP_TIMEOUT_SEC
	_http.body_size_limit = HTTP_BODY_SIZE_LIMIT # CR-43：响应体上限，防异常服务端耗内存
	_http.max_redirects = 0 # CR-43：不跟随重定向（3xx 按停发处理，Authorization 不转发）
	_http.request_completed.connect(_on_request_completed)
	add_child(_http)
	var timer := Timer.new()
	timer.wait_time = FLUSH_TICK_SEC
	timer.timeout.connect(_on_flush_tick)
	add_child(timer)
	timer.start()
	if not is_configured():
		# 无密钥或 URL 不合规（本地开发/未注入 Secrets）：完全禁用，不报错、不写队列、不装 Logger。
		print("[LogCenter] 未配置应用密钥或 URL 不合规（%s），日志上报已禁用" % CONFIG_PATH)
		return
	_load_queue() # 离线缓存补传：上次未发出的先入队
	if not _error_reporting:
		_clear_queue(false) # CR-15：开关关着时积压队列直接清除，启动零请求
	_install_engine_logger()
	if _error_reporting:
		info("app", "游戏启动", {"startup": true})
	# 延迟首刷：给网络就绪时间，启动日志与离线补传合并成一批
	_next_flush_msec = Time.get_ticks_msec() + 2500

## 官方 SDK 兼容入口：手动注入密钥/版本（正常走 log_config.cfg，不必调用）。
## URL 仍须通过 https + 域名白名单校验，否则 is_configured() 为 false（CR-16）。
func init(key: String, version := "") -> void:
	_api_key = key.strip_edges()
	if version != "":
		_app_version = version
	if is_configured() and _logger == null:
		_load_queue()
		if not _error_reporting:
			_clear_queue(false)
		_install_engine_logger()

func is_configured() -> bool:
	return _url_valid and _api_key.begins_with("lc_app_") and _api_key.length() > 16

func is_error_reporting_enabled() -> bool:
	return _error_reporting

func pending_count() -> int:
	return _queue.size()

func session_id() -> String:
	return _session_id

## 设置页开关：关后停止一切自动上报并清除尚未发送的队列（CR-15；
## 已在途的一批无法撤回，完成/失败后不再续发）。手动「上传日志」属显式操作，仍可发。
func set_error_reporting(on: bool) -> void:
	_error_reporting = on
	var cfg := ConfigFile.new()
	cfg.set_value("log_center", "error_reporting", on)
	cfg.save(PREFS_PATH)
	if not on:
		_clear_queue(true) # 保留在途条目记账，其余全清；手动条目被清则立即回执失败

# ---------- 官方 SDK 兼容 API ----------

func debug(tag: String, msg: String) -> bool: return log_msg("debug", tag, msg)
func info(tag: String, msg: String, extra: Dictionary = {}) -> bool: return log_msg("info", tag, msg, "", extra)
func warn(tag: String, msg: String) -> bool: return log_msg("warn", tag, msg)

func error(tag: String, msg: String, stack := "") -> bool:
	if stack == "":
		stack = _current_stack()
	return log_msg("error", tag, msg, stack)

func fatal(tag: String, msg: String, stack := "") -> bool:
	if stack == "":
		stack = _current_stack()
	return log_msg("fatal", tag, msg, stack)

## 4.4 降级路径的统一错误入口：本地 push_error + 上报。
## 4.5+ 上 push_error 也会被 Logger 捕获，靠 _last_reported_full 精确去重防双报。
func report_error(tag: String, msg: String) -> void:
	_last_reported_msg = msg
	_last_reported_full = "[%s] %s" % [tag, msg]
	_last_reported_msec = Time.get_ticks_msec()
	push_error(_last_reported_full)
	error(tag, msg)

## 生命周期事件上报（v0.2.1 切后台黑屏/进程被杀排查）：LifecycleManager 调用。
## event 白名单外的直接拒绝；extra 只应传标量（后台时长/渲染方法/存档年龄等），
## 清洗与限长复用 _make_entry/_clean_extra。无密钥/上报开关关时 log_msg 静默
## 返回 false，绝不崩；入队即落盘（_enqueue 内 _persist_queue），切后台时
## 发不出去的 app_paused 会在恢复前台或下次启动补传，正好能区分
## 「切后台后正常恢复」与「后台被杀、下次启动才补传」两条链。
## 同名事件 1.5 秒内节流（通知栏反复拉下/分屏焦点抖动防刷屏）；
## session_restored/process_restart_suspected 是关键诊断事件，不节流。
## 返回 true = 新条目已入队；false = 未配置/开关关/节流/非法事件/被 60 秒去重合并。
const LIFECYCLE_EVENTS := [
	"app_paused", "app_resumed", "app_focus_out", "app_focus_in",
	"session_restored", "process_restart_suspected",
]

func report_lifecycle_event(event_name: String, extra: Dictionary = {}) -> bool:
	if event_name not in LIFECYCLE_EVENTS:
		return false
	if event_name != "session_restored" \
			and event_name != "process_restart_suspected":
		var now := Time.get_ticks_msec()
		if now - int(_lifecycle_last_msec.get(event_name, -100000)) < 1500:
			return false
		_lifecycle_last_msec[event_name] = now
	var merged := {"event": event_name}
	for k: Variant in extra.keys():
		merged[str(k)] = extra[k]
	var level := "warn" if event_name == "process_restart_suspected" else "info"
	# message 用事件名本身：60 秒去重按 message 合并 repeat_count，
	# extra.event 供日志中心按事件筛选，两处口径一致。
	return log_msg(level, "lifecycle", event_name, "", merged)

## 返回 true = 新条目入队；false = 未配置/开关关闭/被去重合并（CR-37 上限按去重后计）。
func log_msg(level: String, tag: String, message: String, stack := "", extra: Dictionary = {}) -> bool:
	if not is_configured():
		return false
	if level not in LEVELS:
		level = "info"
	if not _error_reporting:
		return false # CR-15：关开关后一切自动日志（含 info/debug）都不入队、不发送
	var result := _enqueue(_make_entry(level, tag, message, stack, extra))
	if level == "error" or level == "fatal":
		# 错误尽快发，但合并 2 秒内的连发成一批；退避/最小间隔门控在 _try_flush，
		# 这里提前 _next_flush 也绕不过退避（CR-42）。
		var candidate := Time.get_ticks_msec() + 2000
		if _next_flush_msec == 0 or candidate < _next_flush_msec:
			_next_flush_msec = candidate
	return not bool(result[1])

## 设置页「上传日志/反馈问题」：附上下文（坐标/画质/帧率/天气/设备/版本/session）。
## 显式操作不受错误上报开关限制；会一并发送队列中待传条目（设置页文案已提示条数）。
## 返回 true = 反馈条目已入队（可能已送达/在途/缓存待补传，结论以 upload_finished 为准）；
## 未配置时返回 false 并发 upload_finished 说明。所有失败路径都立即发信号清标记（CR-14），
## 成功只在反馈条目本身确认被服务端接收（按 id 删除）后才发，不假报。
func upload_feedback(note := "") -> bool:
	if not is_configured():
		upload_finished.emit(false, "未配置日志密钥，此版本不上报")
		return false
	if _manual_entry_id != "":
		return true # 已有一次手动上传待回执，重复点击不重复入队，等那次结论
	var extra := _collect_context()
	extra["manual_feedback"] = true
	var entry := _make_entry("info", "feedback",
		note if note != "" else "玩家手动上传日志/反馈问题", "", extra)
	_manual_entry_id = str(entry["_id"]) # 先绑定，入队裁剪误删时能立即回执
	var result := _enqueue(entry, true)
	_manual_entry_id = str(result[0]) if _manual_entry_id != "" else ""
	if _manual_entry_id == "":
		return false # 入队即被裁剪丢弃，_trim_queue 已发失败回执
	if _is_stopped():
		_fail_manual("%s，反馈已缓存，下次启动重试" % _stop_detail())
		return true
	if _in_flight_ids.is_empty() and _backoff_until_msec > Time.get_ticks_msec():
		# 退避中手动也不能绕过（CR-42）：立即给明确回执，条目留队自动补传
		var wait_sec := int(ceil(float(_backoff_until_msec - Time.get_ticks_msec()) / 1000.0))
		_fail_manual("网络暂不可用，反馈已缓存，约 %d 秒后自动补传" % wait_sec)
		return true
	flush_now()
	return true

## 立即尝试发送队列。受退避/最小间隔/在途约束时不强发，等 tick 到期再发（CR-42）；
## 若有手动反馈待回执且本会话已停发，立即发失败回执清标记（CR-14）。
func flush_now() -> void:
	_next_flush_msec = 0
	if _is_stopped():
		if _manual_entry_id != "":
			_fail_manual("%s，反馈已缓存，下次启动重试" % _stop_detail())
		return
	_try_flush()

# ---------- 条目构建 ----------

func _make_entry(level: String, tag: String, message: String, stack: String, extra: Dictionary) -> Dictionary:
	_entry_seq += 1
	var entry := {
		"_id": "%s-%d" % [_session_id.substr(0, 8), _entry_seq], # CR-13 唯一 id（内部字段，不上报）
		"level": level,
		"tag": tag.substr(0, 64),
		"message": message.substr(0, MAX_MESSAGE_CHARS),
		"app_version": _app_version,
		"session_id": _session_id,
		"device_id": _device_id_hash,
		"device_model": _device_model(),
		"os": _os_string(),
		"ts": int(Time.get_unix_time_from_system() * 1000.0),
	}
	if stack != "":
		entry["stack"] = stack.substr(0, MAX_STACK_CHARS)
	var merged := {"engine": "Godot " + str(Engine.get_version_info().get("string", ""))}
	for k: Variant in extra.keys():
		merged[str(k)] = extra[k]
	entry["extra"] = _clean_extra(merged)
	entry["_bytes"] = _entry_bytes(entry)
	return entry

## CR-39：extra 限长——键数/键长/值长/总字节四重上限，超限先丢非关键键。
func _clean_extra(extra: Dictionary) -> Dictionary:
	var out := {}
	for k: Variant in extra.keys():
		if out.size() >= MAX_EXTRA_KEYS:
			break
		out[str(k).substr(0, MAX_EXTRA_KEY_CHARS)] = _sanitize(extra[k])
	var essential := ["engine", "manual_feedback", "repeat_count", "startup"]
	while JSON.stringify(out).to_utf8_buffer().size() > MAX_EXTRA_BYTES and out.size() > 1:
		var removed := false
		var keys := out.keys()
		for i: int in range(keys.size() - 1, -1, -1):
			if str(keys[i]) not in essential:
				out.erase(keys[i])
				removed = true
				break
		if not removed:
			break
	return out

func _sanitize(value: Variant) -> Variant:
	match typeof(value):
		TYPE_NIL:
			return null
		TYPE_STRING:
			return (value as String).substr(0, MAX_EXTRA_VALUE_CHARS)
		TYPE_VECTOR3:
			var v := value as Vector3
			return [snappedf(v.x, 0.1), snappedf(v.y, 0.1), snappedf(v.z, 0.1)]
		TYPE_VECTOR2:
			var v2 := value as Vector2
			return [snappedf(v2.x, 0.1), snappedf(v2.y, 0.1)]
		TYPE_BOOL, TYPE_INT, TYPE_FLOAT:
			return value
		_:
			return str(value).substr(0, MAX_EXTRA_VALUE_CHARS)

func _device_model() -> String:
	var model := OS.get_model_name()
	return model if model != "" else OS.get_processor_name()

func _os_string() -> String:
	var version := OS.get_version()
	return OS.get_name() + (" " + version if version != "" else "")

func _current_stack() -> String:
	# get_stack() 仅调试构建有数据，release 返回空数组——属预期，不报错。
	var lines: Array[String] = []
	for frame: Dictionary in get_stack():
		lines.append("%s:%d %s" % [str(frame.get("source", "")), int(frame.get("line", 0)), str(frame.get("function", ""))])
	return "\n".join(lines)

## 上下文：优先协调者 context_provider；未接线时占位回退——帧率必有，
## 玩家坐标/画质/天气尝试从当前场景的 _player/_settings/_weather 鸭子类型读取
## （main.gd 现有成员名），读不到就缺省，不报错。正式接线后删回退亦可。
func _collect_context() -> Dictionary:
	var ctx := {
		"fps": int(round(Engine.get_frames_per_second())),
		"session_id": _session_id,
		"app_version": _app_version,
		"device_model": _device_model(),
		"os": _os_string(),
	}
	if context_provider.is_valid():
		var provided: Variant = context_provider.call()
		if provided is Dictionary:
			for k: Variant in (provided as Dictionary).keys():
				ctx[str(k)] = (provided as Dictionary)[k]
		return ctx
	var scene := get_tree().current_scene if get_tree() != null else null
	if scene != null:
		var player: Variant = _safe_get(scene, "_player")
		if player is Node3D:
			ctx["player_pos"] = (player as Node3D).global_position
		var settings: Variant = _safe_get(scene, "_settings")
		if settings != null:
			ctx["quality_mode"] = _safe_get(settings, "quality_mode")
			ctx["fps_tier"] = _safe_get(settings, "fps")
			ctx["weather"] = _safe_get(settings, "weather")
		var weather: Variant = _safe_get(scene, "_weather")
		if weather != null and not ctx.has("weather"):
			ctx["weather"] = _safe_get(weather, "current")
	return ctx

func _safe_get(obj: Object, prop: String) -> Variant:
	for p: Dictionary in obj.get_property_list():
		if str(p.get("name", "")) == prop:
			return obj.get(prop)
	return null

# ---------- 队列与离线缓存 ----------

## 入队并去重。返回 [条目 id, 是否被去重合并]。
## 去重键 = level+tag+message+stack（CR-37），窗口按 unix 时间（落盘跨会话仍正确）；
## 在途条目不参与合并（已序列化，repeat_count 增量会丢，CR-13），重复错误另起一条。
func _enqueue(entry: Dictionary, force := false) -> Array:
	var now_unix_msec := int(Time.get_unix_time_from_system() * 1000.0)
	for i: int in range(_queue.size() - 1, -1, -1):
		var old: Dictionary = _queue[i]
		if str(old.get("_id", "")) in _in_flight_ids:
			continue
		if str(old.get("level", "")) == str(entry["level"]) \
				and str(old.get("tag", "")) == str(entry["tag"]) \
				and str(old.get("message", "")) == str(entry["message"]) \
				and str(old.get("stack", "")) == str(entry.get("stack", "")) \
				and now_unix_msec - int(old.get("_enqueued_unix_msec", 0)) <= DEDUP_WINDOW_MSEC \
				and now_unix_msec >= int(old.get("_enqueued_unix_msec", 0)):
			var extra: Dictionary = old.get("extra", {})
			extra["repeat_count"] = int(extra.get("repeat_count", 1)) + 1
			old["extra"] = _clean_extra(extra)
			old["_bytes"] = _entry_bytes(old)
			_queue[i] = old
			_persist_queue()
			return [str(old["_id"]), true]
	entry["_enqueued_unix_msec"] = now_unix_msec
	entry["_bytes"] = _entry_bytes(entry)
	_queue.append(entry)
	_trim_queue()
	_persist_queue()
	queue_changed.emit(_queue.size())
	if force:
		flush_now()
	return [str(entry["_id"]), false]

## 限量防爆：超条数/字节丢最旧的非 error/fatal，再超丢最旧；一律跳过在途条目（CR-13）。
## 手动反馈条目被裁掉时立即发失败回执（CR-14）。
func _trim_queue() -> void:
	while _queue.size() > MAX_QUEUE_ENTRIES or _queue_total_bytes() > MAX_QUEUE_BYTES:
		var drop := -1
		for i: int in range(_queue.size()):
			if str(_queue[i].get("_id", "")) in _in_flight_ids:
				continue
			if str(_queue[i].get("level", "")) not in ["error", "fatal"]:
				drop = i
				break
		if drop < 0:
			for i: int in range(_queue.size()):
				if str(_queue[i].get("_id", "")) not in _in_flight_ids:
					drop = i
					break
		if drop < 0:
			break # 全部在途（不可能超限太多），等完成回调再裁
		var dropped_id := str(_queue[drop].get("_id", ""))
		_queue.remove_at(drop)
		if dropped_id != "" and dropped_id == _manual_entry_id:
			_fail_manual("队列已满，反馈条目已被丢弃，未上传")

func _queue_total_bytes() -> int:
	var total := 0
	for entry: Dictionary in _queue:
		total += int(entry.get("_bytes", 0))
	return total

func _entry_bytes(entry: Dictionary) -> int:
	return JSON.stringify(entry).to_utf8_buffer().size() + 1

## CR-39 原子持久化：写临时文件后 rename 覆盖，进程被杀于写一半不损坏原队列。
func _persist_queue() -> void:
	var text := JSON.stringify(_queue)
	var f := FileAccess.open(QUEUE_TMP_PATH, FileAccess.WRITE)
	if f == null:
		print("[LogCenter] 队列临时文件打开失败，落盘跳过")
		return
	f.store_string(text)
	f.flush()
	f.close()
	var tmp_abs := ProjectSettings.globalize_path(QUEUE_TMP_PATH)
	var queue_abs := ProjectSettings.globalize_path(QUEUE_PATH)
	if DirAccess.rename_absolute(tmp_abs, queue_abs) != OK:
		# 个别平台 rename 不覆盖已存在目标：删目标再 rename（退化为非原子，仅兜底）
		DirAccess.remove_absolute(queue_abs)
		if DirAccess.rename_absolute(tmp_abs, queue_abs) != OK:
			print("[LogCenter] 队列文件 rename 失败，落盘未生效")

## 加载离线队列：解析失败/格式不对时把损坏文件改名保留备份再从空队列开始（CR-39）；
## 条目逐项校验清洗；旧版 _enqueued_msec（开机 tick）丢弃，改用 ts 推导 unix 入队时间（CR-37）。
func _load_queue() -> void:
	if not _queue.is_empty() or not FileAccess.file_exists(QUEUE_PATH):
		return
	var text := FileAccess.get_file_as_string(QUEUE_PATH)
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Array):
		var backup := QUEUE_BACKUP_PATH
		if FileAccess.file_exists(backup):
			backup = "user://log_queue.corrupt.%d.json" % int(Time.get_unix_time_from_system())
		DirAccess.rename_absolute(
			ProjectSettings.globalize_path(QUEUE_PATH),
			ProjectSettings.globalize_path(backup))
		print("[LogCenter] 队列文件损坏，已改名保留为 %s，本次从空队列开始" % backup)
		return
	var seen_ids := {}
	for item: Variant in parsed as Array:
		if not (item is Dictionary):
			continue
		var raw := item as Dictionary
		var message := str(raw.get("message", ""))
		if message == "":
			continue
		var level := str(raw.get("level", "info"))
		if level not in LEVELS:
			level = "info"
		var entry := {
			"level": level,
			"tag": str(raw.get("tag", "")).substr(0, 64),
			"message": message.substr(0, MAX_MESSAGE_CHARS),
			"app_version": str(raw.get("app_version", "")),
			"session_id": str(raw.get("session_id", "")),
			"device_id": str(raw.get("device_id", "")),
			"device_model": str(raw.get("device_model", "")),
			"os": str(raw.get("os", "")),
			"ts": int(raw.get("ts", 0)),
		}
		var stack := str(raw.get("stack", ""))
		if stack != "":
			entry["stack"] = stack.substr(0, MAX_STACK_CHARS)
		var extra: Variant = raw.get("extra", {})
		entry["extra"] = _clean_extra(extra as Dictionary) if extra is Dictionary else {}
		var id := str(raw.get("_id", ""))
		if id == "" or seen_ids.has(id):
			_entry_seq += 1
			id = "%s-loaded-%d" % [_session_id.substr(0, 8), _entry_seq]
		seen_ids[id] = true
		entry["_id"] = id
		# 旧版只有开机 tick 的 _enqueued_msec，跨会话无意义；用 ts（unix 毫秒）代替，
		# 无 ts 则记 0，旧条目不会与新错误误合并。
		entry["_enqueued_unix_msec"] = int(raw.get("_enqueued_unix_msec", entry["ts"]))
		entry["_bytes"] = _entry_bytes(entry)
		_queue.append(entry)
	_trim_queue()

## 清空队列（CR-15）。keep_in_flight 时保留在途条目记账；手动条目被清则立即回执失败。
func _clear_queue(keep_in_flight: bool) -> void:
	var manual_cleared := false
	var kept: Array[Dictionary] = []
	for entry: Dictionary in _queue:
		var id := str(entry.get("_id", ""))
		if keep_in_flight and id in _in_flight_ids:
			kept.append(entry)
		elif id != "" and id == _manual_entry_id:
			manual_cleared = true
	_queue = kept
	_persist_queue()
	queue_changed.emit(_queue.size())
	if manual_cleared:
		_fail_manual("自动上报已关闭，待传队列已清除，反馈未上传")

func _remove_entries_by_ids(ids: Array[String]) -> Array[String]:
	var removed: Array[String] = []
	for i: int in range(_queue.size() - 1, -1, -1):
		var id := str(_queue[i].get("_id", ""))
		if id in ids:
			removed.append(id)
			_queue.remove_at(i)
	return removed

func _queue_has_id(id: String) -> bool:
	for entry: Dictionary in _queue:
		if str(entry.get("_id", "")) == id:
			return true
	return false

# ---------- 手动反馈回执（CR-14） ----------

func _fail_manual(detail: String) -> void:
	if _manual_entry_id == "":
		return
	_manual_entry_id = "" # 先清标记再发信号，监听方回调里再点上传不会被旧标记挡住
	upload_finished.emit(false, detail)

func _is_stopped() -> bool:
	return _auth_failed or _stopped_reason != ""

func _stop_detail() -> String:
	if _auth_failed:
		return "日志密钥无效，本会话已停发"
	return _stopped_reason

# ---------- 发送 ----------

func _on_flush_tick() -> void:
	_try_flush()

## 尝试发送一批。门控：已配置/无在途/队列非空/未停发/到计划时刻/退避已过/最小间隔已过。
## 开关关闭时只发手动反馈条目本身（显式操作），其余条目不发（CR-15）。
func _try_flush() -> bool:
	if not is_configured() or not _in_flight_ids.is_empty() or _queue.is_empty() or _is_stopped():
		return false
	var now := Time.get_ticks_msec()
	if now < _next_flush_msec or now < _backoff_until_msec:
		return false
	if _last_flush_msec > 0 and now - _last_flush_msec < MIN_FLUSH_INTERVAL_MSEC:
		return false
	if not _error_reporting and _manual_entry_id == "":
		return false
	# 组批：≤批上限（413 降级后更小）且序列化 ≤480KB（服务端 100 条/512KB）
	var batch: Array[Dictionary] = []
	var batch_ids: Array[String] = []
	var bytes := 16 # {"logs":[]} 外壳余量
	for entry: Dictionary in _queue:
		if batch.size() >= _batch_entry_cap:
			break
		var id := str(entry.get("_id", ""))
		if not _error_reporting and id != _manual_entry_id:
			continue
		var clean := {}
		for k: Variant in entry.keys():
			if not str(k).begins_with("_"): # 内部字段（_id/_enqueued_unix_msec/_bytes）不上报
				clean[k] = entry[k]
		var size := JSON.stringify(clean).to_utf8_buffer().size() + 1
		if not batch.is_empty() and bytes + size > MAX_BATCH_BYTES:
			break
		bytes += size
		batch.append(clean)
		batch_ids.append(id)
	if batch.is_empty():
		return false
	var body := JSON.stringify({"logs": batch})
	var headers := PackedStringArray([
		"Authorization: Bearer " + _api_key,
		"Content-Type: application/json",
		"User-Agent: LogCenter-SDK/1.0 (Godot; adapted)",
	])
	_in_flight_ids = batch_ids
	_last_flush_msec = now
	var err := _http.request(_url, headers, HTTPClient.METHOD_POST, body)
	if err != OK:
		# CR-14：request() 失败也要立即回执清标记，不能让 UI 永久「正在上传」
		_in_flight_ids = []
		_schedule_retry()
		_fail_manual("上传请求发起失败，日志已缓存，联网后自动补传")
		return false
	return true

func _on_request_completed(result: int, response_code: int, headers: PackedStringArray, _body: PackedByteArray) -> void:
	var sent_ids := _in_flight_ids
	_in_flight_ids = []
	var ok := result == HTTPRequest.RESULT_SUCCESS
	if ok and response_code >= 200 and response_code < 300:
		var removed := _remove_entries_by_ids(sent_ids) # CR-13：按 id 删，不误删发送期间新入队条目
		_retry_delay_sec = 5.0
		_persist_queue()
		queue_changed.emit(_queue.size())
		if _manual_entry_id != "":
			if _manual_entry_id in removed:
				_manual_entry_id = ""
				upload_finished.emit(true, "日志已上传，感谢反馈")
			elif not _queue_has_id(_manual_entry_id):
				_fail_manual("反馈条目已不在队列，未确认送达")
			# 反馈还在后续批次：保持待回执，下一批确认后再报成功（CR-14 不假报）
		if not _queue.is_empty():
			# 批间最小间隔（CR-42），tick 到期自动续发下一批
			_next_flush_msec = Time.get_ticks_msec() + MIN_FLUSH_INTERVAL_MSEC
		return
	if response_code == 401 or response_code == 403:
		_auth_failed = true # 密钥无效：本会话停发，队列保留待下次启动（开关关时清队列）
		_on_retained_failure("日志密钥无效，已保留待下次启动重试")
		return
	if ok and response_code >= 300 and response_code < 400:
		# CR-39/43：不跟随重定向，3xx 视为服务端配置异常，本会话停发防队首永久阻塞
		_stopped_reason = "日志服务返回重定向（%d），本会话已停发" % response_code
		_on_retained_failure("%s，队列已保留" % _stopped_reason)
		return
	if ok and response_code == 404:
		_stopped_reason = "日志服务地址不存在（404），本会话已停发"
		_on_retained_failure("%s，队列已保留" % _stopped_reason)
		return
	if ok and response_code == 413:
		# CR-39：批次过大逐级降级——多条时减半重试，单条仍 413 才丢该条
		if sent_ids.size() > 1:
			_batch_entry_cap = maxi(1, sent_ids.size() / 2)
			_next_flush_msec = Time.get_ticks_msec() + MIN_FLUSH_INTERVAL_MSEC
			return # 手动反馈仍在队，降级重试后确认再回执
		var removed413 := _remove_entries_by_ids(sent_ids)
		_persist_queue()
		queue_changed.emit(_queue.size())
		if _manual_entry_id != "" and _manual_entry_id in removed413:
			_fail_manual("单条日志过大，服务端拒绝（413），未上传")
		elif not _queue.is_empty():
			_next_flush_msec = Time.get_ticks_msec() + MIN_FLUSH_INTERVAL_MSEC
		return
	if ok and response_code >= 400 and response_code < 500 and response_code != 429:
		# 其余 4xx：请求本身不合法（毒丸批次），按 id 丢弃该批防无限重试
		var removed4xx := _remove_entries_by_ids(sent_ids)
		_persist_queue()
		queue_changed.emit(_queue.size())
		if _manual_entry_id != "" and _manual_entry_id in removed4xx:
			_fail_manual("服务端拒绝该批日志（%d），反馈未上传" % response_code)
		elif not _queue.is_empty():
			_next_flush_msec = Time.get_ticks_msec() + MIN_FLUSH_INTERVAL_MSEC
		return
	# 无网/超时/429/5xx：保留队列，指数退避 + 抖动（CR-42），下次启动亦补传
	if ok and response_code == 429:
		_schedule_retry_after(_parse_retry_after_sec(headers))
		_on_retained_failure("服务端限流（429），日志已缓存，稍后自动补传")
	else:
		_schedule_retry()
		_on_retained_failure("当前无网络，日志已缓存，联网后自动补传")

## 保留队列的失败收尾：手动回执立即发（CR-14）；开关已关时按 CR-15 清队列并如实改文案。
func _on_retained_failure(cached_detail: String) -> void:
	if not _error_reporting:
		_clear_queue(false) # 在途已结束；手动条目被清时 _clear_queue 会发回执
		_fail_manual("上传失败且自动上报已关闭，队列已清除")
		return
	_fail_manual(cached_detail)

func _parse_retry_after_sec(headers: PackedStringArray) -> float:
	for h: String in headers:
		var lower := h.to_lower()
		if lower.begins_with("retry-after:"):
			var value := h.substr(h.find(":") + 1).strip_edges()
			if value.is_valid_int():
				return float(value)
			return -1.0 # HTTP 日期格式不解析，走默认退避
	return -1.0

## 指数退避（5→15→45→60 秒封顶）+ ±25% 抖动（CR-42）。
func _schedule_retry() -> void:
	var delay_sec := _retry_delay_sec * randf_range(0.75, 1.25)
	delay_sec = maxf(delay_sec, float(MIN_FLUSH_INTERVAL_MSEC) / 1000.0)
	_backoff_until_msec = Time.get_ticks_msec() + int(delay_sec * 1000.0)
	_next_flush_msec = _backoff_until_msec
	_retry_delay_sec = minf(_retry_delay_sec * 3.0, 60.0)

## CR-39：429 按 Retry-After 退避（为下限，再加 0~10% 抖动；封顶 600 秒防异常值）。
func _schedule_retry_after(retry_after_sec: float) -> void:
	if retry_after_sec < 0.0:
		_schedule_retry()
		return
	var delay_sec := clampf(retry_after_sec, float(MIN_FLUSH_INTERVAL_MSEC) / 1000.0, 600.0)
	delay_sec *= randf_range(1.0, 1.1)
	_backoff_until_msec = Time.get_ticks_msec() + int(delay_sec * 1000.0)
	_next_flush_msec = _backoff_until_msec
	_retry_delay_sec = clampf(delay_sec, 5.0, 60.0)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_EXIT_TREE:
		_persist_queue() # 退出前落盘；未发出的下次启动补传

# ---------- 引擎错误自动捕获（4.5+ Logger，4.4 降级） ----------

func _install_engine_logger() -> void:
	if _logger != null:
		return
	if not ClassDB.class_exists("Logger") or not OS.has_method("add_logger"):
		# Godot 4.4 及更早：无 Logger API，靠 report_error() 包装 + 手动上报。
		print("[LogCenter] 当前引擎无 Logger API（需 4.5+），错误自动捕获降级为手动 report_error")
		return
	# 动态脚本：静态 extends Logger 会让 4.4.1 解析失败，故运行时生成。
	# 回调可能来自非主线程，一律 call_deferred 回主线程处理（官方文档要求线程安全）。
	var src := "\n".join([
		"extends Logger",
		"var target: Object",
		"func _log_message(message: String, is_error: bool) -> void:",
		"\tif is_error and target != null:",
		"\t\ttarget.call_deferred(\"_on_engine_log_message\", message)",
		"func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, script_backtraces: Array) -> void:",
		"\tif target == null:",
		"\t\treturn",
		"\tvar stack := \"\"",
		"\tfor bt in script_backtraces:",
		"\t\tstack += str(bt) + \"\\n\"",
		"\tif stack == \"\" and file != \"\":",
		"\t\tstack = file + \":\" + str(line) + \" \" + function",
		"\ttarget.call_deferred(\"_on_engine_log_error\", rationale if rationale != \"\" else code, stack, error_type)",
	])
	var script := GDScript.new()
	script.source_code = src
	if script.reload() != OK:
		print("[LogCenter] Logger 动态脚本加载失败，降级为手动 report_error")
		return
	_logger = script.new() as RefCounted
	_logger.set("target", self)
	OS.call("add_logger", _logger)

func _on_engine_log_message(message: String) -> void:
	_handle_auto_error(message.strip_edges(), "", "error")

func _on_engine_log_error(message: String, stack: String, error_type: int) -> void:
	# Logger.ErrorType: 0 ERROR / 1 WARNING / 2 SCRIPT / 3 SHADER
	var level := "warn" if error_type == 1 else "error"
	_handle_auto_error(message.strip_edges(), stack, level)

func _handle_auto_error(message: String, stack: String, level: String) -> void:
	if message == "" or "[LogCenter]" in message:
		return # 防自引用循环
	if not _error_reporting or not is_configured():
		return
	# report_error() 已上报过的同一条（push_error 被 Logger 再捕获）跳过：
	# 精确匹配全文，不用子串，避免误杀包含相同片段的不同错误（CR-37）。
	if _last_reported_full != "" and message == _last_reported_full \
			and Time.get_ticks_msec() - _last_reported_msec < 2000:
		return
	if _auto_error_count >= MAX_AUTO_ERRORS_PER_SESSION:
		return
	# CR-37：上限按去重后计——被合并的重复错误不消耗配额
	if log_msg(level, "engine", message, stack):
		_auto_error_count += 1

# ---------- 配置 / 标识 ----------

func _load_config() -> void:
	_app_version = str(ProjectSettings.get_setting("application/config/version", ""))
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) == OK:
		_api_key = str(cfg.get_value("log_center", "key", "")).strip_edges()
		_url = str(cfg.get_value("log_center", "url", DEFAULT_URL)).strip_edges()
		var version := str(cfg.get_value("log_center", "app_version", ""))
		if version != "":
			_app_version = version
	# 环境变量覆盖密钥：仅本地调试保留（CR-16 注明）。导出包一般无此变量；
	# 能设置进程环境变量者本就能控制该进程，不构成新的泄漏面，但覆盖时打印提示。
	var env_key := OS.get_environment("LOG_CENTER_KEY").strip_edges()
	if env_key != "":
		_api_key = env_key
		print("[LogCenter] 密钥由环境变量 LOG_CENTER_KEY 覆盖（仅本地调试）")
	_url_valid = _is_allowed_url(_url)
	if not _url_valid:
		print("[LogCenter] URL 不合规（须 https://%s/…），日志上报已禁用" % ALLOWED_HOST)
	if _app_version == "":
		_app_version = "dev" # 协调者应在 project.godot 设 application/config/version

## CR-16：只允许 https + 白名单域名（可带 443 端口），防 cfg 被改成明文/第三方地址泄漏 Bearer。
func _is_allowed_url(url: String) -> bool:
	if url != url.strip_edges() or " " in url or "\t" in url:
		return false
	var lower := url.to_lower()
	if not lower.begins_with("https://"):
		return false
	var authority := url.substr("https://".length())
	var slash := authority.find("/")
	if slash >= 0:
		authority = authority.substr(0, slash)
	if authority == "" or "@" in authority:
		return false # 空主机或 userinfo 一律拒绝
	var host := authority
	var colon := authority.rfind(":")
	if colon >= 0:
		host = authority.substr(0, colon)
		if authority.substr(colon + 1) != "443":
			return false
	return host.to_lower() == ALLOWED_HOST

func _load_prefs() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PREFS_PATH) == OK:
		_error_reporting = bool(cfg.get_value("log_center", "error_reporting", true))

func _load_or_create_device_id_hash() -> String:
	var raw := ""
	if FileAccess.file_exists(DEVICE_ID_PATH):
		raw = FileAccess.get_file_as_string(DEVICE_ID_PATH).strip_edges()
	if raw.length() < 16:
		raw = _random_hex(16) # 随机安装 ID，与硬件无关；卸载重装即变
		var f := FileAccess.open(DEVICE_ID_PATH, FileAccess.WRITE)
		if f != null:
			f.store_string(raw)
			f.close()
	return raw.sha256_text().substr(0, 16)

func _random_hex(bytes: int) -> String:
	return Crypto.new().generate_random_bytes(bytes).hex_encode()

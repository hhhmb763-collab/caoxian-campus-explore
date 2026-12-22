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
##      亦可环境变量 LOG_CENTER_KEY 覆盖（本地调试用，导出包一般无此变量）。
##   2. 每条日志新建一个 HTTPRequest 节点、无超时（默认 0=永不超时）、不查
##      request() 返回值与响应码、失败直接丢弃——无队列/重试/离线缓存/批量。
##      改：单 HTTPRequest 复用 + 10s 超时 + 本地队列 user:// 持久化 + 批量
##      （≤100 条且 ≤480KB，服务端上限 100 条/512KB）+ 指数退避重试，
##      无网下次启动补传；队列限量 500 条/256KB 防爆。
##   3. device_id = OS.get_unique_id() 的 md5 截断——硬件唯一标识衍生值，隐私差，
##      且部分平台返回空串。改：随机安装 ID 存 user://，上报其 SHA-256 哈希前 16 位，
##      不传任何硬件标识/账号/手机号等隐私。
##   4. session_id 仅 32 位 randi()，易碰撞。改：Crypto 随机 16 字节 hex。
##   5. 无错误自动捕获（文档称多数字带崩溃转发，GD 版没有）、无去重/限流，
##      错误刷屏可瞬间打满服务端 1200 条/分钟/应用限流。
##      改：Godot 4.5+ 用 OS.add_logger/Logger 自动捕获 error/warn（本地文档
##      4.5 tutorials/scripting/logging.rst 确认 4.5 起支持，4.4 无此 API）；
##      因本地校验为 4.4.1，Logger 子类用运行时动态脚本生成、ClassDB 探测，
##      4.4 上自动降级为 report_error() 包装（push_error + 手动上报）；
##      相同错误 60 秒内合并计数，单会话自动错误上限 100 条。
##   6. os 只报 OS.get_name() 无版本、无 ts。改：带 OS.get_version() 与毫秒时间戳。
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
const CONFIG_PATH := "res://log_config.cfg" # CI 注入，勿入库（.gitignore 已忽略）
const QUEUE_PATH := "user://log_queue.json"
const PREFS_PATH := "user://log_center.cfg"
const DEVICE_ID_PATH := "user://log_device_id.txt"
const MAX_QUEUE_ENTRIES := 500
const MAX_QUEUE_BYTES := 256 * 1024
const MAX_BATCH_ENTRIES := 100 # 服务端上限
const MAX_BATCH_BYTES := 480 * 1024 # 服务端 512KB，留余量
const MAX_MESSAGE_CHARS := 4096
const MAX_STACK_CHARS := 8192
const MAX_AUTO_ERRORS_PER_SESSION := 100
const DEDUP_WINDOW_MSEC := 60_000
const FLUSH_INTERVAL_SEC := 5.0
const HTTP_TIMEOUT_SEC := 10.0
const LEVELS: Array[String] = ["verbose", "debug", "info", "warn", "error", "fatal"]

## 协调者注入的上下文回调：返回 Dictionary（玩家坐标/画质/天气等），可为空。
var context_provider: Callable

var _api_key := ""
var _url := DEFAULT_URL
var _app_version := ""
var _session_id := ""
var _device_id_hash := ""
var _error_reporting := true # 设置页开关，默认开，持久化 user://log_center.cfg
var _queue: Array[Dictionary] = []
var _http: HTTPRequest
var _in_flight := 0 # 正在发送的批大小（队列头部）
var _retry_delay_sec := 5.0
var _next_flush_msec := 0
var _auth_failed := false # 401/403 后本会话停发，避免刷请求；队列保留待下次启动
var _auto_error_count := 0
var _logger: RefCounted # 4.5+ Logger 实例（动态脚本），须持有引用防回收
var _last_reported_msg := ""
var _last_reported_msec := 0
var _manual_flush_pending := false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_session_id = _random_hex(16)
	_load_prefs()
	_load_config()
	_device_id_hash = _load_or_create_device_id_hash()
	_http = HTTPRequest.new()
	_http.timeout = HTTP_TIMEOUT_SEC
	_http.request_completed.connect(_on_request_completed)
	add_child(_http)
	var timer := Timer.new()
	timer.wait_time = FLUSH_INTERVAL_SEC
	timer.timeout.connect(_on_flush_tick)
	add_child(timer)
	timer.start()
	if not is_configured():
		# 无密钥（本地开发/未注入 Secrets）：完全禁用，不报错、不写队列、不装 Logger。
		print("[LogCenter] 未配置应用密钥（%s 不存在），日志上报已禁用" % CONFIG_PATH)
		return
	_load_queue() # 离线缓存补传：上次未发出的先入队
	_install_engine_logger()
	if _error_reporting:
		info("app", "游戏启动", {"startup": true})
	# 延迟首刷：给网络就绪时间，启动日志与离线补传合并成一批
	_next_flush_msec = Time.get_ticks_msec() + 2500

## 官方 SDK 兼容入口：手动注入密钥/版本（正常走 log_config.cfg，不必调用）。
func init(key: String, version := "") -> void:
	_api_key = key.strip_edges()
	if version != "":
		_app_version = version
	if is_configured() and _logger == null:
		_load_queue()
		_install_engine_logger()

func is_configured() -> bool:
	return _api_key.begins_with("lc_app_") and _api_key.length() > 16

func is_error_reporting_enabled() -> bool:
	return _error_reporting

func pending_count() -> int:
	return _queue.size()

func session_id() -> String:
	return _session_id

## 设置页开关：关后停止自动错误/启动日志上报（手动「上传日志」属显式操作，仍可发）。
func set_error_reporting(on: bool) -> void:
	_error_reporting = on
	var cfg := ConfigFile.new()
	cfg.set_value("log_center", "error_reporting", on)
	cfg.save(PREFS_PATH)

# ---------- 官方 SDK 兼容 API ----------

func debug(tag: String, msg: String) -> void: log_msg("debug", tag, msg)
func info(tag: String, msg: String, extra: Dictionary = {}) -> void: log_msg("info", tag, msg, "", extra)
func warn(tag: String, msg: String) -> void: log_msg("warn", tag, msg)

func error(tag: String, msg: String, stack := "") -> void:
	if stack == "":
		stack = _current_stack()
	log_msg("error", tag, msg, stack)

func fatal(tag: String, msg: String, stack := "") -> void:
	if stack == "":
		stack = _current_stack()
	log_msg("fatal", tag, msg, stack)

## 4.4 降级路径的统一错误入口：本地 push_error + 上报。
## 4.5+ 上 push_error 也会被 Logger 捕获，靠 _last_reported_msg 去重防双报。
func report_error(tag: String, msg: String) -> void:
	_last_reported_msg = msg
	_last_reported_msec = Time.get_ticks_msec()
	push_error("[%s] %s" % [tag, msg])
	error(tag, msg)

func log_msg(level: String, tag: String, message: String, stack := "", extra: Dictionary = {}) -> void:
	if not is_configured():
		return
	if level not in LEVELS:
		level = "info"
	if (level == "error" or level == "fatal" or level == "warn") and not _error_reporting:
		return
	_enqueue(_make_entry(level, tag, message, stack, extra))
	if level == "error" or level == "fatal":
		# 错误尽快发，但合并 2 秒内的连发成一批
		_next_flush_msec = mini(_next_flush_msec, Time.get_ticks_msec() + 2000) \
			if _next_flush_msec > 0 else Time.get_ticks_msec() + 2000

## 设置页「上传日志/反馈问题」：附上下文（坐标/画质/帧率/天气/设备/版本/session）。
## 显式操作不受错误上报开关限制；无密钥时返回 false 并发 upload_finished 说明。
func upload_feedback(note := "") -> bool:
	if not is_configured():
		upload_finished.emit(false, "未配置日志密钥，此版本不上报")
		return false
	var extra := _collect_context()
	extra["manual_feedback"] = true
	_enqueue(_make_entry("info", "feedback",
		note if note != "" else "玩家手动上传日志/反馈问题", "", extra), true)
	_manual_flush_pending = true
	flush_now()
	return true

## 立即尝试发送队列（受退避/在途约束时排队等 tick）。
func flush_now() -> void:
	_next_flush_msec = 0
	_try_flush()

# ---------- 条目构建 ----------

func _make_entry(level: String, tag: String, message: String, stack: String, extra: Dictionary) -> Dictionary:
	var entry := {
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
		merged[str(k)] = _sanitize(extra[k])
	entry["extra"] = merged
	return entry

func _sanitize(value: Variant) -> Variant:
	match typeof(value):
		TYPE_STRING:
			return (value as String).substr(0, 512)
		TYPE_VECTOR3:
			var v := value as Vector3
			return [snappedf(v.x, 0.1), snappedf(v.y, 0.1), snappedf(v.z, 0.1)]
		TYPE_VECTOR2:
			var v2 := value as Vector2
			return [snappedf(v2.x, 0.1), snappedf(v2.y, 0.1)]
		TYPE_BOOL, TYPE_INT, TYPE_FLOAT:
			return value
		_:
			return str(value).substr(0, 512)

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

func _enqueue(entry: Dictionary, force := false) -> void:
	# 相同 level+message 60 秒内合并计数，防错误刷屏打满限流/队列
	var now := Time.get_ticks_msec()
	for i: int in range(_queue.size() - 1, -1, -1):
		var old: Dictionary = _queue[i]
		if str(old.get("level", "")) == str(entry["level"]) \
				and str(old.get("message", "")) == str(entry["message"]) \
				and now - int(old.get("_enqueued_msec", 0)) <= DEDUP_WINDOW_MSEC:
			var extra: Dictionary = old.get("extra", {})
			extra["repeat_count"] = int(extra.get("repeat_count", 1)) + 1
			old["extra"] = extra
			_queue[i] = old
			_persist_queue()
			return
	entry["_enqueued_msec"] = now
	_queue.append(entry)
	# 限量防爆：超条数丢最旧的非 error/fatal，再超则丢最旧
	while _queue.size() > MAX_QUEUE_ENTRIES:
		var drop := 0
		for i: int in range(_queue.size()):
			if str(_queue[i].get("level", "")) not in ["error", "fatal"]:
				drop = i
				break
		_queue.remove_at(drop)
	_persist_queue()
	queue_changed.emit(_queue.size())
	if force:
		flush_now()

func _persist_queue() -> void:
	# 大小上限：序列化超限时从头部裁剪（保留较新的）
	var text := JSON.stringify(_queue)
	while text.to_utf8_buffer().size() > MAX_QUEUE_BYTES and _queue.size() > 1:
		_queue.remove_at(0)
		text = JSON.stringify(_queue)
	var f := FileAccess.open(QUEUE_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()

func _load_queue() -> void:
	if not _queue.is_empty() or not FileAccess.file_exists(QUEUE_PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(QUEUE_PATH))
	if parsed is Array:
		for item: Variant in parsed as Array:
			if item is Dictionary and str((item as Dictionary).get("message", "")) != "":
				_queue.append(item)
		while _queue.size() > MAX_QUEUE_ENTRIES:
			_queue.remove_at(0)

# ---------- 发送 ----------

func _on_flush_tick() -> void:
	_try_flush()

func _try_flush() -> void:
	if not is_configured() or _in_flight > 0 or _queue.is_empty() or _auth_failed:
		return
	if Time.get_ticks_msec() < _next_flush_msec:
		return
	# 组批：≤100 条且序列化 ≤480KB（服务端 100 条/512KB）
	var batch: Array[Dictionary] = []
	var bytes := 16 # {"logs":[]} 外壳余量
	for entry: Dictionary in _queue:
		if batch.size() >= MAX_BATCH_ENTRIES:
			break
		var clean := entry.duplicate()
		clean.erase("_enqueued_msec")
		var size := JSON.stringify(clean).to_utf8_buffer().size() + 1
		if not batch.is_empty() and bytes + size > MAX_BATCH_BYTES:
			break
		bytes += size
		batch.append(clean)
	if batch.is_empty():
		return
	var body := JSON.stringify({"logs": batch})
	var headers := PackedStringArray([
		"Authorization: Bearer " + _api_key,
		"Content-Type: application/json",
		"User-Agent: LogCenter-SDK/1.0 (Godot; adapted)",
	])
	var err := _http.request(_url, headers, HTTPClient.METHOD_POST, body)
	if err != OK:
		_schedule_retry()
		return
	_in_flight = batch.size()

func _on_request_completed(result: int, response_code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	var sent := _in_flight
	_in_flight = 0
	if result == HTTPRequest.RESULT_SUCCESS and response_code >= 200 and response_code < 300:
		for i: int in range(mini(sent, _queue.size())):
			_queue.remove_at(0)
		_retry_delay_sec = 5.0
		_persist_queue()
		queue_changed.emit(_queue.size())
		if _manual_flush_pending:
			_manual_flush_pending = false
			upload_finished.emit(true, "日志已上传，感谢反馈")
		_try_flush() # 队列还有则继续下一批（受 5 秒 tick 与批上限约束，不打爆限流）
		return
	if response_code == 401 or response_code == 403:
		_auth_failed = true # 密钥无效：本会话停发，队列保留
		if _manual_flush_pending:
			_manual_flush_pending = false
			upload_finished.emit(false, "日志密钥无效，已保留待下次启动重试")
		return
	if result == HTTPRequest.RESULT_SUCCESS and response_code >= 400 and response_code < 500 and response_code != 429:
		# 请求本身不合法（毒丸批次）：丢弃防无限重试
		for i: int in range(mini(sent, _queue.size())):
			_queue.remove_at(0)
		_persist_queue()
		queue_changed.emit(_queue.size())
		if _manual_flush_pending:
			_manual_flush_pending = false
			upload_finished.emit(false, "服务端拒绝该批日志（%d）" % response_code)
		return
	# 无网/超时/429/5xx：保留队列，指数退避（5→15→45→60 秒封顶），下次启动亦补传
	_schedule_retry()
	if _manual_flush_pending:
		_manual_flush_pending = false
		upload_finished.emit(false, "当前无网络，日志已缓存，联网后自动补传")

func _schedule_retry() -> void:
	_next_flush_msec = Time.get_ticks_msec() + int(_retry_delay_sec * 1000.0)
	_retry_delay_sec = minf(_retry_delay_sec * 3.0, 60.0)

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
	# report_error() 已上报过的同一条（push_error 被 Logger 再捕获）跳过
	if _last_reported_msg != "" and _last_reported_msg in message \
			and Time.get_ticks_msec() - _last_reported_msec < 2000:
		return
	if _auto_error_count >= MAX_AUTO_ERRORS_PER_SESSION:
		return
	_auto_error_count += 1
	log_msg(level, "engine", message, stack)

# ---------- 配置 / 标识 ----------

func _load_config() -> void:
	_app_version = str(ProjectSettings.get_setting("application/config/version", ""))
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) == OK:
		_api_key = str(cfg.get_value("log_center", "key", "")).strip_edges()
		_url = str(cfg.get_value("log_center", "url", DEFAULT_URL))
		var version := str(cfg.get_value("log_center", "app_version", ""))
		if version != "":
			_app_version = version
	var env_key := OS.get_environment("LOG_CENTER_KEY").strip_edges()
	if env_key != "":
		_api_key = env_key
	if _app_version == "":
		_app_version = "dev" # 协调者应在 project.godot 设 application/config/version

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

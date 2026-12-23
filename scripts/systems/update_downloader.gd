class_name UpdateDownloader
extends Node
## 游戏内更新多线程分片下载器（v0.2.1，需求 65）。
##
## 策略（与 update_checker.gd 的单线程加速源链配合）：
## 1. 探针：对全部候选源（gh-proxy.com → ghfast.top →
##    mirror.ghproxy.com → GitHub 直连）并行发 Range: bytes=0-0 请求，
##    只有返回 206 + Content-Range 且总大小与 Release 资产大小一致
##    （资产大小未知时以探针总大小为准）的源才算支持 Range。
##    无一支持 / 文件太小 / 探针全失败 → download_failed(can_fallback=true)，
##    调用方回退原单线程加速源链，不比旧版更差。
## 2. 分片：文件切成 2MB 分片（>128MB 用 4MB，控制分片文件数），
##    专用 Thread 起 N 个 worker（按大小自适应 2~6，默认 4，见
##    thread_count_for_size；不用 WorkerThreadPool，避免与游戏任务
##    抢池且池线程数受核数限制），worker 从分片队列动态取活（快慢源
##    自动负载均衡，不预先均分）。每个 worker 独占一个 HTTPClient
##    连接流式写自己的分片文件，内存只占一个读块，绝不整包载入。
## 3. 多源：worker 起始源按编号错开轮转，多源可用时分片并发分配到
##    不同加速源；只有一个源支持 Range 时同源多连接。分片失败
##    （超时/断流/5xx/源忽略 Range 返回 200 等）换下一个源重试，
##    单分片最多 MAX_CHUNK_ATTEMPTS 次；返回 200/gzip 的源标记为
##    不可用，后续分片避开（无其他源时才再试）。
## 4. 断点续传：分片文件 user://updates/<包名>.parts/NNNNNN.part，
##    已写字节数以分片文件实际长度为准（分片内偏移续传），元数据
##    <包名>.download.json 记录版本/总大小/分片大小/期望 SHA256，
##    不匹配（换版本等）自动清掉重下。取消/切后台/进程被杀后，
##    再次 start 同版本即从已下分片+偏移继续。
## 5. 合并：全部分片齐后在 worker 线程流式合并到目标 .tmp 再改名，
##    随后删分片与状态文件；SHA256 校验由调用方沿用原逻辑。
##
## 线程安全：worker 只碰自己独占的 HTTPClient/FileAccess 与
## Mutex 保护的共享计数/队列，不碰节点树/UI；完成/失败/状态都经
## call_deferred 回主线程发信号。HTTPRequest 探针在主线程发起
## （use_threads=true，引擎内部线程收发，回调在主线程）。
## 切后台（NOTIFICATION_APPLICATION_PAUSED）置停止标志，worker 在
## 读块间隙退出并落盘断点；回前台自动续下，不崩不丢进度。

signal status_changed(text: String) ## 探针/合并等阶段文案（""=进入正常进度显示）
signal download_completed(path: String)
signal download_failed(reason: String, can_fallback: bool)
signal download_cancelled(resume_bytes: int)

const MIN_MULTI_BYTES := 8 * 1024 * 1024 ## 小于此走单线程（分片收益抵不过开销）
const CHUNK_BYTES := 2 * 1024 * 1024
const CHUNK_BYTES_LARGE := 4 * 1024 * 1024
const LARGE_FILE_BYTES := 128 * 1024 * 1024
const MAX_CHUNK_ATTEMPTS := 5
const MAX_REDIRECTS := 8
const PROBE_TIMEOUT_SEC := 15.0
const CONNECT_TIMEOUT_SEC := 20.0
const STALL_TIMEOUT_SEC := 30.0 ## 无任何字节到达判定断流，换源重试
const READ_CHUNK_BYTES := 256 * 1024
const MERGE_CHUNK_BYTES := 256 * 1024

# ---- 主线程状态 ----
var _active: bool = false
var _phase: String = "idle" ## idle/probing/downloading/merging
var _sources: Array[String] = []
var _source_names: Array[String] = []
var _expected_total: int = 0
var _dest_path: String = ""
var _version: String = ""
var _expected_sha256: String = ""
var _user_agent: String = ""
var _options: Dictionary = {}
var _probe_nodes: Array[HTTPRequest] = []
var _probe_results: Dictionary = {} ## idx -> total（0=不支持/失败）
var _probe_pending: int = 0
var _ok_sources: Array[int] = [] ## 支持 Range 的源下标（原顺序）
var _total: int = 0
var _chunk_size: int = CHUNK_BYTES
var _chunk_count: int = 0
var _thread_count: int = 0
var _threads: Array[Thread] = []
var _merge_thread: Thread = null
var _cancelled: bool = false
var _paused_by_bg: bool = false
var _last_persist_msec: int = 0

# ---- Mutex 保护的共享状态（worker 读写） ----
var _mutex := Mutex.new()
var _stop: bool = false
var _downloaded: int = 0
var _pending: Array[int] = [] ## 待下分片队列（worker 动态取活）
var _attempts: Array[int] = [] ## 每分片已尝试次数
var _bad_sources: Dictionary = {} ## idx -> true（忽略 Range/gzip 等）
var _fatal_reason: String = ""
var _worker_source: Dictionary = {} ## worker_id -> 源下标（进度文案用）

# ---------------------------------------------------------------- 纯函数（可自测）
## 线程数自适应：<16MB 2 线程，16~48MB 4 线程，>=48MB 6 线程。
## 当前 APK 约 78MB → 6 线程；加速源单连接限速时多连接收益最大，
## 6 以上对手机网络/闪存写入收益递减且更易触发源站限流，故封顶 6。
static func thread_count_for_size(total: int) -> int:
	if total < 16 * 1024 * 1024:
		return 2
	if total < 48 * 1024 * 1024:
		return 4
	return 6

static func chunk_size_for_size(total: int) -> int:
	return CHUNK_BYTES_LARGE if total > LARGE_FILE_BYTES else CHUNK_BYTES

static func chunk_count_for(total: int, chunk_size: int) -> int:
	if total <= 0 or chunk_size <= 0:
		return 0
	return int((total + chunk_size - 1) / chunk_size)

## 分片 [start, end]（闭区间）与长度。
static func chunk_range(total: int, chunk_size: int, idx: int) -> Vector2i:
	var start := idx * chunk_size
	var end := mini(start + chunk_size, total) - 1
	return Vector2i(start, end)

## 解析 Content-Range: bytes <start>-<end>/<total>，失败返回 (-1,-1,-1)。
static func parse_content_range(value: String) -> Vector3i:
	var v := value.strip_edges().to_lower()
	if not v.begins_with("bytes "):
		return Vector3i(-1, -1, -1)
	v = v.substr(6).strip_edges()
	var slash := v.find("/")
	var dash := v.find("-")
	if slash < 0 or dash < 0 or dash > slash:
		return Vector3i(-1, -1, -1)
	var s := v.substr(0, dash).strip_edges()
	var e := v.substr(dash + 1, slash - dash - 1).strip_edges()
	var t := v.substr(slash + 1).strip_edges()
	if not s.is_valid_int() or not e.is_valid_int() or not t.is_valid_int():
		return Vector3i(-1, -1, -1)
	return Vector3i(int(s), int(e), int(t))

static func header_value(headers: PackedStringArray, name: String) -> String:
	var want := name.to_lower() + ":"
	for h in headers:
		if h.to_lower().begins_with(want):
			return h.substr(want.length()).strip_edges()
	return ""

## 拆 URL 为 {scheme,host,port,path}；path 含 query。失败返回空字典。
static func parse_url(url: String) -> Dictionary:
	var sep := url.find("://")
	if sep < 0:
		return {}
	var scheme := url.substr(0, sep).to_lower()
	if scheme != "http" and scheme != "https":
		return {}
	var rest := url.substr(sep + 3)
	var slash := rest.find("/")
	var authority := rest if slash < 0 else rest.substr(0, slash)
	var path := "/" if slash < 0 else rest.substr(slash)
	if path.is_empty():
		path = "/"
	var at := authority.rfind("@")
	if at >= 0:
		authority = authority.substr(at + 1)
	var host := authority
	var port := 443 if scheme == "https" else 80
	if authority.begins_with("["): # IPv6 字面量
		var close_b := authority.find("]")
		if close_b < 0:
			return {}
		host = authority.substr(0, close_b + 1)
		if authority.length() > close_b + 2 and authority[close_b + 1] == ":":
			var p := authority.substr(close_b + 2)
			if not p.is_valid_int():
				return {}
			port = int(p)
	else:
		var colon := authority.rfind(":")
		if colon >= 0:
			var p2 := authority.substr(colon + 1)
			if not p2.is_valid_int():
				return {}
			host = authority.substr(0, colon)
			port = int(p2)
	if host.is_empty():
		return {}
	return {"scheme": scheme, "host": host, "port": port, "path": path}

## 重定向 Location 解析（绝对/协议相对/根相对/相对路径）。
static func resolve_redirect(base_url: String, location: String) -> String:
	var loc := location.strip_edges()
	if loc.is_empty():
		return ""
	if loc.begins_with("http://") or loc.begins_with("https://"):
		return loc
	var base := parse_url(base_url)
	if base.is_empty():
		return ""
	var origin := "%s://%s" % [base["scheme"], base["host"]]
	var default_port := 443 if str(base["scheme"]) == "https" else 80
	if int(base["port"]) != default_port:
		origin += ":%d" % int(base["port"])
	if loc.begins_with("//"):
		return str(base["scheme"]) + ":" + loc
	if loc.begins_with("/"):
		return origin + loc
	var base_path := str(base["path"]).split("?")[0]
	var dir := base_path.substr(0, base_path.rfind("/") + 1)
	return origin + dir + loc

static func parts_dir_for(dest_path: String) -> String:
	return dest_path + ".parts"

static func state_path_for(dest_path: String) -> String:
	return dest_path + ".download.json"

static func chunk_path_for(dest_path: String, idx: int) -> String:
	return "%s/%06d.part" % [parts_dir_for(dest_path), idx]

## 已保留的断点字节数（状态文件存在且分片齐全性可读时），供 UI 提示。
static func peek_resume_bytes(dest_path: String) -> int:
	var state := _read_state(dest_path)
	if state.is_empty():
		return 0
	var total := int(state.get("total", 0))
	var cs := int(state.get("chunk_size", 0))
	if total <= 0 or cs <= 0:
		return 0
	var sum := 0
	for i in chunk_count_for(total, cs):
		var p := chunk_path_for(dest_path, i)
		if FileAccess.file_exists(p):
			var r := chunk_range(total, cs, i)
			sum += clampi(_file_length(p), 0, r.y - r.x + 1)
	return sum

## 清除断点（分片+状态），校验失败/换版本时用。
static func clear_resume(dest_path: String) -> void:
	var dir := parts_dir_for(dest_path)
	if DirAccess.dir_exists_absolute(dir):
		for f in DirAccess.get_files_at(dir):
			DirAccess.remove_absolute(dir + "/" + f)
		DirAccess.remove_absolute(dir)
	var sp := state_path_for(dest_path)
	if FileAccess.file_exists(sp):
		DirAccess.remove_absolute(sp)

static func _file_length(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return 0
	var n := int(f.get_length())
	f.close()
	return n

static func _read_state(dest_path: String) -> Dictionary:
	var sp := state_path_for(dest_path)
	if not FileAccess.file_exists(sp):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(sp))
	return parsed as Dictionary if parsed is Dictionary else {}

# ---------------------------------------------------------------- 公开接口
func is_active() -> bool:
	return _active

func get_downloaded_bytes() -> int:
	_mutex.lock()
	var n := _downloaded
	_mutex.unlock()
	return n

func get_total_bytes() -> int:
	return _total if _total > 0 else _expected_total

func get_thread_count() -> int:
	return _thread_count

## 当前各 worker 正在用的源名（去重），进度文案展示多源并发。
func active_source_names() -> Array[String]:
	var out: Array[String] = []
	_mutex.lock()
	var seen: Dictionary = {}
	for wid in _worker_source:
		var idx := int(_worker_source[wid])
		if idx >= 0 and idx < _source_names.size() and not seen.has(idx):
			seen[idx] = true
			out.append(_source_names[idx])
	_mutex.unlock()
	return out

## 开始多线程下载。options 可选：force_multi(bool)/chunk_size(int)/
## threads(int)/stall_timeout(float)，自测与调参用，正式调用不传。
## 返回 false 表示参数不合法（调用方直接走单线程）。
func start(sources: Array[String], source_names: Array[String],
		expected_total: int, dest_path: String, version: String,
		expected_sha256: String, user_agent: String,
		options: Dictionary = {}) -> bool:
	if _active or sources.is_empty() or dest_path.is_empty():
		return false
	_sources = sources.duplicate()
	_source_names = source_names.duplicate()
	_expected_total = expected_total
	_dest_path = dest_path
	_version = version
	_expected_sha256 = expected_sha256.to_lower()
	_user_agent = user_agent
	_options = options.duplicate()
	_cancelled = false
	_paused_by_bg = false
	_ok_sources.clear()
	_total = 0
	_thread_count = 0
	_mutex.lock()
	_stop = false
	_downloaded = 0
	_pending.clear()
	_attempts.clear()
	_bad_sources.clear()
	_fatal_reason = ""
	_worker_source.clear()
	_mutex.unlock()
	_active = true
	_phase = "probing"
	DirAccess.make_dir_recursive_absolute(_dest_path.get_base_dir())
	_start_probe()
	return true

## 取消：停探针/worker，保留分片断点（再次 start 同版本续传）。
func cancel() -> void:
	if not _active:
		return
	_cancelled = true
	_mutex.lock()
	_stop = true
	_mutex.unlock()
	for n in _probe_nodes:
		if is_instance_valid(n):
			n.cancel_request()
			n.queue_free()
	_probe_nodes.clear()
	_persist_state()
	if _phase == "probing":
		_finish_cancelled.call_deferred()
	# worker 任务在 _process 中回收后发 download_cancelled；
	# 探针阶段无 worker 任务则下一帧直接收尾（见 _process）。

func _ready() -> void:
	set_process(true)

func _exit_tree() -> void:
	# 节点销毁前停 worker 并等其退出：worker 在读块/轮询间隙查
	# _stop，退出有界（最长一个读块/一次 poll），避免任务引用已
	# 释放的 self。断点已落盘，重启可续。
	_mutex.lock()
	_stop = true
	_mutex.unlock()
	_persist_state()
	for t in _threads:
		t.wait_to_finish()
	_threads.clear()
	if _merge_thread != null:
		_merge_thread.wait_to_finish()
		_merge_thread = null

func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED:
			# 切后台：停 worker 落盘断点，回前台自动续下。安卓后台
			# 进程可能被杀，分片文件本身即断点，不依赖本次通知。
			if _active and _phase == "downloading":
				_paused_by_bg = true
				_mutex.lock()
				_stop = true
				_mutex.unlock()
				_persist_state()
		NOTIFICATION_APPLICATION_RESUMED:
			if _active and _paused_by_bg and not _cancelled:
				_paused_by_bg = false
				_reap_worker_tasks(true)
				if _phase == "downloading":
					_launch_workers()

# ---------------------------------------------------------------- 探针
func _start_probe() -> void:
	status_changed.emit("检测下载源多线程支持…")
	_probe_results.clear()
	_probe_pending = _sources.size()
	for idx in _sources.size():
		var http := HTTPRequest.new()
		http.timeout = float(_options.get("probe_timeout", PROBE_TIMEOUT_SEC))
		http.use_threads = true
		http.accept_gzip = false # Range 字节必须与文件字节一一对应
		http.request_completed.connect(_on_probe_completed.bind(idx))
		add_child(http)
		_probe_nodes.append(http)
		var headers := PackedStringArray([
			"User-Agent: " + _user_agent,
			"Range: bytes=0-0",
			"Accept-Encoding: identity",
		])
		if http.request(_sources[idx], headers) != OK:
			# 发起失败直接记结果；request_completed 不会再来
			_probe_results[idx] = 0
			_probe_pending -= 1
	if _probe_pending <= 0:
		_finish_probe()

func _on_probe_completed(result: int, code: int, headers: PackedStringArray,
		_body: PackedByteArray, idx: int) -> void:
	if not _active or _phase != "probing" or _probe_results.has(idx):
		return
	var total := 0
	if result == HTTPRequest.RESULT_SUCCESS and code == 206:
		var cr := parse_content_range(header_value(headers, "Content-Range"))
		# 必须精确回 bytes 0-0/<total>，且与 Release 资产大小一致
		# （大小已知时），否则该源内容不可信（错误页/旧缓存等）。
		if cr.x == 0 and cr.y == 0 and cr.z > 0 \
				and (_expected_total <= 0 or cr.z == _expected_total):
			total = cr.z
	_probe_results[idx] = total
	_probe_pending -= 1
	if _probe_pending <= 0:
		_finish_probe()

func _finish_probe() -> void:
	if not _active or _phase != "probing":
		return
	for n in _probe_nodes:
		if is_instance_valid(n):
			n.queue_free()
	_probe_nodes.clear()
	if _cancelled:
		_finish_cancelled()
		return
	_ok_sources.clear()
	for idx in _sources.size():
		if int(_probe_results.get(idx, 0)) > 0:
			_ok_sources.append(idx)
	if _ok_sources.is_empty():
		_finish_failed("所有下载源均不支持 Range 分片", true)
		return
	_total = _expected_total if _expected_total > 0 \
			else int(_probe_results[_ok_sources[0]])
	var force := bool(_options.get("force_multi", false))
	if _total < MIN_MULTI_BYTES and not force:
		_finish_failed("文件较小，单线程下载即可", true)
		return
	_chunk_size = int(_options.get("chunk_size", chunk_size_for_size(_total)))
	_chunk_count = chunk_count_for(_total, _chunk_size)
	_thread_count = clampi(int(_options.get("threads",
			thread_count_for_size(_total))), 1, 8)
	_thread_count = mini(_thread_count, _chunk_count)
	if not _prepare_chunks():
		_finish_failed("无法创建分片文件（存储空间不足？）", true)
		return
	_phase = "downloading"
	status_changed.emit("")
	_launch_workers()

# ---------------------------------------------------------------- 分片准备/断点
func _prepare_chunks() -> bool:
	# 状态不匹配（换版本/大小/分片规格/校验值）→ 旧断点作废
	var state := _read_state(_dest_path)
	var resumable := not state.is_empty() \
			and str(state.get("version", "")) == _version \
			and int(state.get("total", 0)) == _total \
			and int(state.get("chunk_size", 0)) == _chunk_size \
			and (str(state.get("sha256", "")).is_empty() \
				or _expected_sha256.is_empty() \
				or str(state.get("sha256", "")) == _expected_sha256)
	if not resumable:
		clear_resume(_dest_path)
	if DirAccess.make_dir_recursive_absolute(parts_dir_for(_dest_path)) != OK \
			and not DirAccess.dir_exists_absolute(parts_dir_for(_dest_path)):
		return false
	_mutex.lock()
	_pending.clear()
	_attempts.clear()
	_attempts.resize(_chunk_count)
	_downloaded = 0
	for i in _chunk_count:
		var r := chunk_range(_total, _chunk_size, i)
		var want := r.y - r.x + 1
		var p := chunk_path_for(_dest_path, i)
		var have := _file_length(p) if FileAccess.file_exists(p) else 0
		if have > want: # 分片文件异常（多写/串文件），整片重下
			DirAccess.remove_absolute(p)
			have = 0
		_downloaded += have
		if have < want:
			_pending.append(i)
	_mutex.unlock()
	_persist_state()
	return true

func _persist_state() -> void:
	if _dest_path.is_empty() or _total <= 0 or _chunk_size <= 0:
		return
	var state := {
		"version": _version,
		"apk_name": _dest_path.get_file(),
		"total": _total,
		"chunk_size": _chunk_size,
		"chunk_count": _chunk_count,
		"sha256": _expected_sha256,
		"downloaded": get_downloaded_bytes(),
		"updated_unix": int(Time.get_unix_time_from_system()),
	}
	var f := FileAccess.open(state_path_for(_dest_path), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(state))
		f.close()
	_last_persist_msec = Time.get_ticks_msec()

func _persist_state_throttled() -> void:
	# worker 经 call_deferred 调到主线程；分片完成时落盘，限频 1 秒
	if Time.get_ticks_msec() - _last_persist_msec >= 1000:
		_persist_state()

# ---------------------------------------------------------------- worker 池
func _launch_workers() -> void:
	_mutex.lock()
	_stop = false
	var pending_n := _pending.size()
	_mutex.unlock()
	if pending_n == 0:
		_start_merge()
		return
	_threads.clear()
	for wid in _thread_count:
		var t := Thread.new()
		t.start(Callable(self, "_worker_main").bind(wid),
				Thread.PRIORITY_NORMAL)
		_threads.append(t)

func _reap_worker_tasks(wait_all: bool) -> bool:
	# 返回 true 表示全部 worker 线程已回收（wait_to_finish 必须在
	# 主线程调用，且每线程只能调一次，故回收后即从数组移除）
	var remaining: Array[Thread] = []
	for t in _threads:
		if wait_all or not t.is_alive():
			t.wait_to_finish()
		else:
			remaining.append(t)
	_threads = remaining
	return _threads.is_empty()

func _process(_delta: float) -> void:
	if not _active:
		return
	if _phase == "probing":
		if _cancelled and _probe_pending <= 0:
			_finish_cancelled()
		return
	if _phase == "downloading":
		if _threads.is_empty():
			return # 切后台暂停中，等 RESUMED 拉起
		if not _reap_worker_tasks(false):
			return
		# 全部 worker 已退出
		_mutex.lock()
		var fatal := _fatal_reason
		var pending_n := _pending.size()
		var stopped := _stop
		_mutex.unlock()
		if _cancelled:
			_finish_cancelled()
		elif not fatal.is_empty():
			_finish_failed(fatal, true)
		elif pending_n == 0:
			_start_merge()
		elif stopped and _paused_by_bg:
			pass # 等回前台续下
		else:
			# worker 异常退出但还有分片：重新拉起（断点在分片文件里）
			_launch_workers()
	elif _phase == "merging":
		if _merge_thread != null and not _merge_thread.is_alive():
			_merge_thread.wait_to_finish()
			_merge_thread = null
			_finish_merge()

func _worker_main(worker_id: int) -> void:
	while true:
		_mutex.lock()
		var stopped := _stop
		var fatal := _fatal_reason
		var chunk_idx := -1
		if not stopped and fatal.is_empty() and not _pending.is_empty():
			chunk_idx = int(_pending[0])
			_pending.remove_at(0)
		_mutex.unlock()
		if chunk_idx < 0:
			break
		var outcome := _download_chunk(worker_id, chunk_idx)
		if outcome == 0: # 完成
			call_deferred("_persist_state_throttled")
			continue
		if outcome == 3: # 有进展的短段/断流：不计失败次数，续传剩余偏移
			_mutex.lock()
			_pending.append(chunk_idx)
			_mutex.unlock()
			continue
		if outcome == 2: # 取消/暂停：分片部分保留，下次续传
			_mutex.lock()
			_pending.push_front(chunk_idx)
			_mutex.unlock()
			break
		# 失败：换源重试，超上限置 fatal（主线程回退单线程）
		_mutex.lock()
		_attempts[chunk_idx] += 1
		var attempts := _attempts[chunk_idx]
		if attempts >= MAX_CHUNK_ATTEMPTS and _fatal_reason.is_empty():
			_fatal_reason = "分片 %d 多次下载失败" % (chunk_idx + 1)
		elif _fatal_reason.is_empty():
			_pending.append(chunk_idx)
		_mutex.unlock()
		if attempts < MAX_CHUNK_ATTEMPTS:
			OS.delay_msec(mini(400 * attempts, 2000)) # 退避，防源站限流雪崩
	_mutex.lock()
	_worker_source.erase(worker_id)
	_mutex.unlock()

## 下载单个分片的剩余部分。返回 0=完成 1=失败 2=被停止 3=部分进展。
func _download_chunk(worker_id: int, chunk_idx: int) -> int:
	var r := chunk_range(_total, _chunk_size, chunk_idx)
	var want := r.y - r.x + 1
	var path := chunk_path_for(_dest_path, chunk_idx)
	var have := _file_length(path) if FileAccess.file_exists(path) else 0
	if have >= want:
		return 0
	# 源选择：按 (分片号+尝试次数+worker号) 轮转错开，多源并发；
	# 跳过已标记不可用的源（除非全部不可用）。
	_mutex.lock()
	var attempt := _attempts[chunk_idx]
	var bad := _bad_sources.duplicate()
	_mutex.unlock()
	var order: Array[int] = []
	for k in _ok_sources.size():
		var cand: int = _ok_sources[(chunk_idx + attempt + worker_id + k) \
				% _ok_sources.size()]
		if not bad.has(cand):
			order.append(cand)
	if order.is_empty():
		order = _ok_sources.duplicate()
	var src_idx: int = order[0]
	_mutex.lock()
	_worker_source[worker_id] = src_idx
	_mutex.unlock()
	return _download_range(src_idx, r.x + have, r.y, path, want - have)

## 从指定源下载 [req_start, req_end] 追加写入分片文件（流式）。
## 返回 0=写满 1=失败 2=被停止 3=部分进展。写了多少以文件长度为准，
## 全局计数同步增减，失败不回滚已写字节（断点偏移续传）。
func _download_range(src_idx: int, req_start: int, req_end: int,
		path: String, expect_bytes: int) -> int:
	var url := _sources[src_idx]
	var written := 0
	for redirect in MAX_REDIRECTS + 1:
		var parsed := parse_url(url)
		if parsed.is_empty():
			return 1
		var client := HTTPClient.new()
		client.read_chunk_size = READ_CHUNK_BYTES
		var scheme := str(parsed["scheme"])
		var host := str(parsed["host"])
		var port := int(parsed["port"])
		var tls: TLSOptions = TLSOptions.client() if scheme == "https" else null
		if client.connect_to_host(scheme + "://" + host, port, tls) != OK:
			return 1
		# 等连接（可被停止打断）
		var deadline := Time.get_ticks_msec() + int(CONNECT_TIMEOUT_SEC * 1000.0)
		while client.get_status() == HTTPClient.STATUS_RESOLVING \
				or client.get_status() == HTTPClient.STATUS_CONNECTING:
			if _is_stopped():
				client.close()
				return 2
			if Time.get_ticks_msec() > deadline:
				client.close()
				return 1
			client.poll()
			OS.delay_msec(5)
		if client.get_status() != HTTPClient.STATUS_CONNECTED:
			client.close()
			return 1
		var host_header := host
		var default_port := 443 if scheme == "https" else 80
		if port != default_port:
			host_header += ":%d" % port
		var headers := PackedStringArray([
			"Host: " + host_header,
			"User-Agent: " + _user_agent,
			"Range: bytes=%d-%d" % [req_start + written, req_end],
			"Accept: */*",
			"Accept-Encoding: identity",
			"Connection: close",
		])
		if client.request(HTTPClient.METHOD_GET, str(parsed["path"]),
				headers) != OK:
			client.close()
			return 1
		deadline = Time.get_ticks_msec() + int(CONNECT_TIMEOUT_SEC * 1000.0)
		while client.get_status() == HTTPClient.STATUS_REQUESTING:
			if _is_stopped():
				client.close()
				return 2
			if Time.get_ticks_msec() > deadline:
				client.close()
				return 1
			client.poll()
			OS.delay_msec(5)
		if not client.has_response():
			client.close()
			return 1
		var code := client.get_response_code()
		var resp_headers := client.get_response_headers()
		if code in [301, 302, 303, 307, 308]:
			var loc := header_value(resp_headers, "Location")
			client.close()
			if loc.is_empty() or redirect >= MAX_REDIRECTS:
				return 1
			url = resolve_redirect(url, loc)
			if url.is_empty():
				return 1
			continue
		if code == 200:
			# 源忽略 Range 返回整包：字节偏移不可信，标记该源不可用
			_mark_bad_source(src_idx)
			client.close()
			return 1
		if code != 206:
			client.close()
			return 1
		var encoding := header_value(resp_headers, "Content-Encoding").to_lower()
		if not encoding.is_empty() and encoding != "identity":
			_mark_bad_source(src_idx) # 压缩字节与文件字节不一致
			client.close()
			return 1
		var cr := parse_content_range(header_value(resp_headers, "Content-Range"))
		if cr.x != req_start + written or cr.y < cr.x or cr.y > req_end \
				or (_total > 0 and cr.z != _total):
			client.close()
			return 1
		var seg_expect := mini(cr.y - cr.x + 1, expect_bytes - written)
		var body_len := client.get_response_body_length()
		if body_len >= 0:
			seg_expect = mini(seg_expect, body_len)
		# 打开分片文件追加写（不存在先建空文件，READ_WRITE 不截断）
		if not FileAccess.file_exists(path):
			var create := FileAccess.open(path, FileAccess.WRITE)
			if create == null:
				client.close()
				return 1
			create.close()
		var file := FileAccess.open(path, FileAccess.READ_WRITE)
		if file == null:
			client.close()
			return 1
		file.seek_end()
		var seg_written := 0
		var stall_ms := int(float(_options.get("stall_timeout",
				STALL_TIMEOUT_SEC)) * 1000.0)
		var last_data := Time.get_ticks_msec()
		var outcome := 1
		while seg_written < seg_expect:
			if _is_stopped():
				outcome = 2
				break
			client.poll()
			var chunk := client.read_response_body_chunk()
			if chunk.size() > 0:
				var take := mini(chunk.size(), seg_expect - seg_written)
				if take < chunk.size():
					chunk = chunk.slice(0, take)
				file.store_buffer(chunk)
				seg_written += take
				written += take
				last_data = Time.get_ticks_msec()
				_mutex.lock()
				_downloaded += take
				_mutex.unlock()
			else:
				if client.get_status() != HTTPClient.STATUS_BODY:
					break # 连接结束（可能提前断流，靠长度判定）
				if Time.get_ticks_msec() - last_data > stall_ms:
					break # 断流超时，换源续传剩余偏移
				OS.delay_msec(2)
		file.flush()
		file.close()
		client.close()
		if outcome == 2:
			return 2
		if written >= expect_bytes:
			return 0
		# 服务器回了更短的段（Content-Range 提前结束）或断流：
		# 已写部分保留，从新偏移续传；有进展不计失败次数。
		return 3 if written > 0 else 1
	return 1

func _is_stopped() -> bool:
	_mutex.lock()
	var s := _stop
	_mutex.unlock()
	return s

func _mark_bad_source(src_idx: int) -> void:
	_mutex.lock()
	_bad_sources[src_idx] = true
	_mutex.unlock()

# ---------------------------------------------------------------- 合并/收尾
func _start_merge() -> void:
	_phase = "merging"
	status_changed.emit("合并分片…")
	_merge_thread = Thread.new()
	_merge_thread.start(Callable(self, "_merge_main"))

var _merge_ok: bool = false

func _merge_main() -> void:
	_merge_ok = false
	var tmp_path := _dest_path + ".tmp"
	if FileAccess.file_exists(tmp_path):
		DirAccess.remove_absolute(tmp_path)
	var out := FileAccess.open(tmp_path, FileAccess.WRITE)
	if out == null:
		return
	var total_written := 0
	for i in _chunk_count:
		var r := chunk_range(_total, _chunk_size, i)
		var want := r.y - r.x + 1
		var p := chunk_path_for(_dest_path, i)
		var f := FileAccess.open(p, FileAccess.READ)
		if f == null or int(f.get_length()) != want:
			if f != null:
				f.close()
			out.close()
			DirAccess.remove_absolute(tmp_path)
			return
		var left := want
		while left > 0:
			var buf := f.get_buffer(mini(MERGE_CHUNK_BYTES, left))
			if buf.is_empty():
				break
			out.store_buffer(buf)
			left -= buf.size()
			total_written += buf.size()
		f.close()
		if left != 0:
			out.close()
			DirAccess.remove_absolute(tmp_path)
			return
	out.flush()
	out.close()
	if total_written != _total:
		DirAccess.remove_absolute(tmp_path)
		return
	if FileAccess.file_exists(_dest_path):
		DirAccess.remove_absolute(_dest_path)
	if DirAccess.rename_absolute(tmp_path, _dest_path) != OK:
		return
	_merge_ok = true

func _finish_merge() -> void:
	if _cancelled:
		_finish_cancelled()
		return
	if not _merge_ok:
		_finish_failed("分片合并失败", true)
		return
	clear_resume(_dest_path)
	_active = false
	_phase = "idle"
	status_changed.emit("")
	download_completed.emit(_dest_path)

func _finish_failed(reason: String, can_fallback: bool) -> void:
	_persist_state() # 断点保留：回退单线程失败后重试仍可续多线程
	_active = false
	_phase = "idle"
	status_changed.emit("")
	download_failed.emit(reason, can_fallback)

func _finish_cancelled() -> void:
	if not _dest_path.is_empty() and FileAccess.file_exists(_dest_path + ".tmp"):
		DirAccess.remove_absolute(_dest_path + ".tmp")
	_persist_state()
	_active = false
	_phase = "idle"
	status_changed.emit("")
	download_cancelled.emit(peek_resume_bytes(_dest_path))

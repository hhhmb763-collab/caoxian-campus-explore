class_name UpdateChecker
extends CanvasLayer
## 游戏内更新检测（v0.1.2，v0.2.1 多线程）：请求 GitHub Releases
## 最新版，有新版弹窗完整显示 Release 更新说明（可滚动）+ 版本号；
## 「立即下载」先走多线程分片（update_downloader.gd：四源并行探针
## Range、2~6 线程多源并发分片、断点续传、取消保留断点），源不
## 支持 Range/分片失败自动回退原单线程加速源链 gh-proxy.com →
## ghfast.top → mirror.ghproxy.com → 直连逐个 fallback；带进度/
## 速度/剩余时间/取消；下载后按 Release 的 SHA256SUMS 校验，
## 不一致自动换源重下；校验通过调起系统安装器（安卓 JavaClassWrapper +
## AndroidRuntime + FileProvider，见 _install_apk 注释的导出配置需求）。
## 无网/失败：自动检查静默，手动检查弹窗提示。
## 双变体（v0.2.0，规划 §1）：Release 并列标准版（-arm64.apk）与高画质版
## （-arm64-hq.apk），按当前实际渲染方法选包——mobile 选 -hq，其余选标准；
## 高画质包在 Vulkan 不支持设备上回退 OpenGL 时实际方法非 mobile，
## 更新会自动切回标准版（期望的回退）。旧版单 APK Release 无 -hq 时
## 回退选唯一 arm64 包。SHA256 按所选包名在 SHA256SUMS 中匹配（双行）。
##
## 集成：var uc := UpdateChecker.new(); add_child(uc)
##   uc.check_update(false)  # 启动自动（或 uc.start_auto_check(2.0) 延迟）
##   uc.check_update(true)   # 设置页「检查更新」手动入口
## 设置页也可不持有引用：get_tree().get_first_node_in_group("update_checker")
## 更新日志列表数据：UpdateChecker.changelog_entries() 读 data/changelog.json。
## 信号：update_available(info)/up_to_date(manual)/check_failed(reason,manual)/
## download_progress(ratio,bytes,total,speed_bps)/download_finished(path)/
## download_failed(reason)/dialog_opened/dialog_closed（集成方模态互斥用）。

signal update_available(info: Dictionary)
signal up_to_date(manual: bool)
signal check_failed(reason: String, manual: bool)
signal download_progress(ratio: float, downloaded: int, total: int, speed_bps: float)
signal download_finished(path: String)
signal download_failed(reason: String)
signal dialog_opened
signal dialog_closed

const REPO := "hhhmb763-collab/caoxian-campus-explore"
const API_URL := "https://api.github.com/repos/" + REPO + "/releases/latest"
const MIRRORS: Array[String] = [
	"https://gh-proxy.com/",
	"https://ghfast.top/",
	"https://mirror.ghproxy.com/",
	"", # 直连
]
const CHANGELOG_PATH := "res://data/changelog.json"
const DOWNLOAD_DIR := "user://updates"

var _api_http: HTTPRequest
var _dl_http: HTTPRequest
var _downloader: UpdateDownloader
var _overlay: ColorRect
var _title: Label
var _subtitle: Label
var _body: RichTextLabel
var _progress_bar: ProgressBar
var _progress_label: Label
var _btn_primary: Button
var _btn_secondary: Button

var _state: String = "idle" ## idle/checking/available/downloading/done/info/error
var _manual: bool = false
var _info: Dictionary = {} ## {version,tag,name,body,apk_name,apk_url,apk_size,sums_url,html_url}
var _sources: Array[String] = []
var _source_idx: int = 0
var _expected_sha256: String = ""
var _sums_tried: bool = false
var _download_path: String = ""
var _cancelled: bool = false
var _multi_tried: bool = false ## 本次下载是否已试过多线程（防回退循环）
var _multi_active: bool = false ## 当前是否多线程下载中（进度口径切换）
var _phase_text: String = "" ## 探针/合并阶段文案（空=显示进度数字）
var _last_bytes: int = 0
var _last_time: float = 0.0
var _speed_bps: float = 0.0
var _note: String = "" ## 附加提示（未校验/需授权安装等），拼在正文上方

func _init() -> void:
	layer = 40
	add_to_group("update_checker")
	_build_ui()
	_overlay.visible = false

func _ready() -> void:
	_api_http = HTTPRequest.new()
	_api_http.timeout = 20.0
	_api_http.request_completed.connect(_on_api_completed)
	add_child(_api_http)
	_dl_http = HTTPRequest.new()
	_dl_http.timeout = 0.0 # 大文件下载不设总超时，靠用户取消/换源
	_dl_http.use_threads = true
	_dl_http.request_completed.connect(_on_download_completed)
	add_child(_dl_http)
	_downloader = UpdateDownloader.new()
	_downloader.status_changed.connect(_on_downloader_status)
	_downloader.download_completed.connect(_on_multi_completed)
	_downloader.download_failed.connect(_on_multi_failed)
	add_child(_downloader)
	set_process(false)

# ---------------------------------------------------------------- 公开接口
## 当前版本号（project.godot application/config/version）。
static func current_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", "0.0.0"))

## 当前是否为高画质变体：实际渲染方法 mobile（Mobile Vulkan）才算，
## 读实际生效值而非项目设置（官方文档 class_renderingserver
## get_current_rendering_method；Vulkan 回退 OpenGL 时返回 gl_compatibility）。
static func is_hq_variant() -> bool:
	return RenderingServer.get_current_rendering_method() == "mobile"

## 当前变体显示名（设置页/弹窗用）。
static func variant_name() -> String:
	return "高画质版" if is_hq_variant() else "标准版"

## Release 资产选包评分：变体匹配最高，arm64 次之，与资产顺序无关。
## 高画质版资产名含 -hq；标准版为不含 -hq 的 arm64 包。
static func _asset_score(asset_name: String, want_hq: bool) -> int:
	var n := asset_name.to_lower()
	if not n.ends_with(".apk"):
		return -1
	var score := 0
	if n.contains("arm64"):
		score += 2
	if n.contains("-hq") == want_hq:
		score += 4
	return score

## 版本比较：a>b 返回 1，相等 0，a<b 返回 -1（忽略 v 前缀与 -后缀）。
static func compare_versions(a: String, b: String) -> int:
	var pa := _version_parts(a)
	var pb := _version_parts(b)
	for i in maxi(pa.size(), pb.size()):
		var va: int = pa[i] if i < pa.size() else 0
		var vb: int = pb[i] if i < pb.size() else 0
		if va != vb:
			return 1 if va > vb else -1
	return 0

static func _version_parts(v: String) -> Array[int]:
	var clean := v.strip_edges().trim_prefix("v").trim_prefix("V")
	clean = clean.split("-")[0].split("+")[0]
	var out: Array[int] = []
	for part in clean.split("."):
		out.append(int(part) if part.is_valid_int() else 0)
	return out

## 更新日志条目（设置页列表用）：[{version,date,content}]，新版在前。
static func changelog_entries() -> Array:
	var text := FileAccess.get_file_as_string(CHANGELOG_PATH)
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		return (parsed as Dictionary).get("releases", [])
	if parsed is Array:
		return parsed
	return []

func is_busy() -> bool:
	return _state == "checking" or _state == "downloading"

func is_dialog_open() -> bool:
	return _overlay != null and _overlay.visible

## 关闭弹窗（下载中不关，防误触丢进度；取消走弹窗按钮）。
func close_dialog() -> void:
	if _state != "downloading":
		_hide_dialog()

func latest_info() -> Dictionary:
	return _info.duplicate()

## 启动后延迟自动检查（无网静默）。
func start_auto_check(delay_sec: float = 2.0) -> void:
	get_tree().create_timer(delay_sec).timeout.connect(
			func() -> void: check_update(false))

## 检查更新。manual=true 为设置页手动触发：无新版/失败都弹窗提示；
## manual=false 自动触发：仅有新版才弹窗，其余静默（只发信号）。
func check_update(manual: bool) -> void:
	if is_busy():
		if manual:
			_show_info("正在检查更新", "请稍候…")
		return
	_manual = manual
	_state = "checking"
	var headers := PackedStringArray([
		"Accept: application/vnd.github+json",
		"User-Agent: CaoxianCampusExplore/" + current_version(),
	])
	var err := _api_http.request(API_URL, headers)
	if err != OK:
		_state = "idle"
		_fail_check("无法发起请求（错误 %d）" % err)

## 开始下载最新版 APK（弹窗「立即下载」同入口，设置页也可直接调）。
func start_download() -> void:
	if _state == "downloading" or _info.is_empty():
		return
	_cancelled = false
	_multi_tried = false
	_multi_active = false
	_phase_text = ""
	_note = ""
	_expected_sha256 = ""
	_sums_tried = false
	DirAccess.make_dir_recursive_absolute(DOWNLOAD_DIR)
	_download_path = DOWNLOAD_DIR + "/" + str(_info.get("apk_name", "update.apk"))
	_show_dialog()
	_state = "downloading"
	_set_buttons("取消下载", "", true, false)
	_progress_bar.visible = true
	_progress_label.visible = true
	_progress_bar.value = 0.0
	_progress_label.text = "准备下载…"
	# 先取 SHA256SUMS（同样走加速源 fallback），再下 APK
	if str(_info.get("sums_url", "")).is_empty():
		_sums_tried = true
		_begin_apk_download(0)
	else:
		_fetch_sums(0)

func cancel_download() -> void:
	if _state != "downloading":
		return
	_cancelled = true
	_downloader.cancel() # 多线程分片断点保留，再次下载续传
	_dl_http.cancel_request()
	_api_http.cancel_request()
	_delete_partial() # 单线程半包无法续传，删除；分片断点不动
	_multi_active = false
	_state = "available"
	set_process(false)
	_progress_bar.visible = false
	_progress_label.visible = false
	var resume := UpdateDownloader.peek_resume_bytes(_download_path)
	_note = "下载已取消，已下载 %.1f MB 已保留，再次下载将断点续传。" \
			% (resume / 1048576.0) if resume > 0 else "下载已取消。"
	_refresh_available_dialog()

# ---------------------------------------------------------------- 检查流程
func _fail_check(reason: String) -> void:
	_state = "idle"
	check_failed.emit(reason, _manual)
	if _manual:
		_show_info("检查更新失败", reason + "\n\n请确认网络后重试。")

func _on_api_completed(result: int, code: int, _headers: PackedStringArray,
		body: PackedByteArray) -> void:
	# SHA256SUMS 拉取与版本检查共用此 HTTPRequest，靠状态区分
	if _state == "downloading" and not _sums_tried:
		_on_sums_completed(result, code, body)
		return
	if _state != "checking":
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_fail_check("网络请求失败（result=%d, HTTP %d）" % [result, code])
		return
	var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
	if not (parsed is Dictionary):
		_fail_check("服务器返回数据无法解析")
		return
	var rel := parsed as Dictionary
	var tag := str(rel.get("tag_name", ""))
	var version := tag.trim_prefix("v").trim_prefix("V")
	if version.is_empty():
		_fail_check("最新 Release 没有版本号")
		return
	_info = {
		"version": version,
		"tag": tag,
		"name": str(rel.get("name", tag)),
		"body": str(rel.get("body", "")),
		"html_url": str(rel.get("html_url", "")),
		"published_at": str(rel.get("published_at", "")),
		"apk_name": "", "apk_url": "", "apk_size": 0, "sums_url": "",
		"variant": variant_name(),
	}
	# 按当前变体选包：mobile 选 -hq 资产，否则标准版；评分制保证
	# 双 APK 并列时不被资产顺序带偏，旧单包 Release 回退唯一包。
	var want_hq := is_hq_variant()
	var best_score := -1
	for asset_v in rel.get("assets", []):
		var asset := asset_v as Dictionary
		var aname := str(asset.get("name", ""))
		var aurl := str(asset.get("browser_download_url", ""))
		var score := _asset_score(aname, want_hq)
		if score > best_score:
			best_score = score
			_info["apk_name"] = aname
			_info["apk_url"] = aurl
			_info["apk_size"] = int(asset.get("size", 0))
		elif aname == "SHA256SUMS":
			_info["sums_url"] = aurl
	if compare_versions(version, current_version()) <= 0:
		_state = "idle"
		up_to_date.emit(_manual)
		if _manual:
			_show_info("已是最新版本",
					"当前版本 v%s，最新版本 v%s。" % [current_version(), version])
		return
	_state = "available"
	update_available.emit(_info.duplicate())
	_note = ""
	_refresh_available_dialog()
	_show_dialog()

# ---------------------------------------------------------------- 下载流程
func _source_urls(url: String) -> Array[String]:
	var out: Array[String] = []
	for prefix in MIRRORS:
		out.append(prefix + url)
	return out

func _source_name(idx: int) -> String:
	return ["gh-proxy.com", "ghfast.top", "mirror.ghproxy.com", "GitHub 直连"][idx]

func _fetch_sums(idx: int) -> void:
	var urls := _source_urls(str(_info["sums_url"]))
	if idx >= urls.size():
		# 校验文件取不到：继续下载但明确标注未校验（Release 正常带 SHA256SUMS）
		_sums_tried = true
		_note = "未能取得 SHA256SUMS，本次下载将不做哈希校验。"
		_begin_apk_download(0)
		return
	_source_idx = idx
	_progress_label.text = "获取校验文件（%s）…" % _source_name(idx)
	var err := _api_http.request(urls[idx],
			PackedStringArray(["User-Agent: CaoxianCampusExplore/" + current_version()]))
	if err != OK:
		_fetch_sums(idx + 1)

func _on_sums_completed(result: int, code: int, body: PackedByteArray) -> void:
	if _cancelled:
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_fetch_sums(_source_idx + 1)
		return
	var apk_name := str(_info["apk_name"])
	for line in body.get_string_from_utf8().split("\n"):
		var parts := line.strip_edges().split(" ", false)
		if parts.size() >= 2 and parts[1].trim_prefix("*").get_file() == apk_name \
				and parts[0].length() == 64:
			_expected_sha256 = parts[0].to_lower()
			break
	_sums_tried = true
	if _expected_sha256.is_empty():
		_note = "SHA256SUMS 中没有该安装包的校验值，本次下载将不做哈希校验。"
	_begin_apk_download(0)

## 下载入口：先多线程分片（探针不支持/失败自动回退），
## 回退或换源时走原单线程加速源链 _begin_single_download。
func _begin_apk_download(idx: int) -> void:
	if _cancelled:
		return
	if idx == 0 and not _multi_tried:
		_multi_tried = true
		_sources = _source_urls(str(_info["apk_url"]))
		var names: Array[String] = []
		for i in _sources.size():
			names.append(_source_name(i))
		var resume := UpdateDownloader.peek_resume_bytes(_download_path)
		if resume > 0:
			_progress_label.text = "发现断点 %.1f MB，准备续传…" % (resume / 1048576.0)
		if _downloader.start(_sources, names,
				int(_info.get("apk_size", 0)), _download_path,
				str(_info.get("version", "")), _expected_sha256,
				"CaoxianCampusExplore/" + current_version()):
			_multi_active = true
			_last_bytes = _downloader.get_downloaded_bytes()
			_last_time = Time.get_ticks_msec() / 1000.0
			_speed_bps = 0.0
			set_process(true)
			return
		_multi_active = false
	_begin_single_download(idx)

func _on_downloader_status(text: String) -> void:
	_phase_text = text
	if _state == "downloading" and not text.is_empty():
		_progress_label.text = text

func _on_multi_completed(path: String) -> void:
	if _cancelled or _state != "downloading":
		return
	_multi_active = false
	set_process(false)
	_verify_and_install(path, true)

func _on_multi_failed(reason: String, can_fallback: bool) -> void:
	if _cancelled or _state != "downloading":
		return
	_multi_active = false
	if can_fallback:
		# 源不支持 Range/分片多次失败：回退原单线程加速源链，
		# 分片断点保留（单线程也失败时下次重试仍可续多线程）。
		_note = "多线程下载不可用（%s），已自动切换单线程下载。" % reason
		_begin_single_download(0)
	else:
		_fail_download(reason)

func _begin_single_download(idx: int) -> void:
	if _cancelled:
		return
	_sources = _source_urls(str(_info["apk_url"]))
	if idx >= _sources.size():
		_fail_download("所有下载源均失败，请稍后重试或到 GitHub 手动下载。")
		return
	_source_idx = idx
	_multi_active = false
	_phase_text = ""
	_delete_partial()
	_dl_http.download_file = _download_path
	_last_bytes = 0
	_last_time = Time.get_ticks_msec() / 1000.0
	_speed_bps = 0.0
	_progress_label.text = "连接 %s…" % _source_name(idx)
	var err := _dl_http.request(_sources[idx],
			PackedStringArray(["User-Agent: CaoxianCampusExplore/" + current_version()]))
	if err != OK:
		_begin_single_download(idx + 1)
		return
	set_process(true)

func _process(_delta: float) -> void:
	if _state != "downloading":
		return
	var bytes := _downloader.get_downloaded_bytes() if _multi_active \
			else _dl_http.get_downloaded_bytes()
	var total := _downloader.get_total_bytes() if _multi_active \
			else int(_info.get("apk_size", 0))
	var now := Time.get_ticks_msec() / 1000.0
	var dt := now - _last_time
	if dt >= 0.25:
		var inst := float(maxi(bytes - _last_bytes, 0)) / dt
		_speed_bps = inst if _speed_bps <= 0.0 else lerpf(_speed_bps, inst, 0.35)
		_last_bytes = bytes
		_last_time = now
	var ratio := clampf(float(bytes) / float(total), 0.0, 1.0) if total > 0 else 0.0
	_progress_bar.value = ratio * 100.0
	if not _phase_text.is_empty():
		_progress_label.text = _phase_text
	else:
		var eta := ""
		if _speed_bps > 1024.0 and total > bytes:
			var secs := int(float(total - bytes) / _speed_bps)
			eta = " · 剩余约 %d:%02d" % [secs / 60, secs % 60] \
					if secs < 3600 else " · 剩余约 %d 小时" % (secs / 3600)
		var mode := _source_name(_source_idx)
		if _multi_active:
			var active := _downloader.active_source_names()
			mode = "多线程×%d%s" % [_downloader.get_thread_count(),
					"（" + "+".join(active) + "）" if not active.is_empty() else ""]
		_progress_label.text = "%s · %.1f / %.1f MB · %.2f MB/s · %d%%%s" % [
			mode, bytes / 1048576.0, total / 1048576.0,
			_speed_bps / 1048576.0, int(ratio * 100.0), eta]
	download_progress.emit(ratio, bytes, total, _speed_bps)

func _on_download_completed(result: int, code: int, _headers: PackedStringArray,
		_body: PackedByteArray) -> void:
	set_process(false)
	if _cancelled or _state != "downloading":
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200 \
			or not FileAccess.file_exists(_download_path):
		_delete_partial()
		_begin_single_download(_source_idx + 1) # 换源
		return
	_verify_and_install(_download_path, false)

## SHA256 校验（流式读文件）+ 调起安装器，单/多线程共用。
## 多线程校验不一致：清分片断点后回退单线程链重下（只回退一次，
## _multi_tried 已置位不会再进多线程）；单线程不一致换下一个源。
func _verify_and_install(path: String, from_multi: bool) -> void:
	_progress_label.text = "下载完成，正在校验 SHA256…"
	if not _expected_sha256.is_empty():
		var actual := _sha256_of_file(path)
		if actual != _expected_sha256:
			_delete_partial()
			if from_multi:
				UpdateDownloader.clear_resume(_download_path)
				_note = "多线程下载的文件校验不一致，已清除断点并切换单线程重下。"
				_begin_single_download(0)
			else:
				_note = "%s 下载的文件校验不一致，已自动换源重下。" % _source_name(_source_idx)
				_begin_single_download(_source_idx + 1)
			return
	_state = "done"
	_progress_bar.value = 100.0
	_progress_label.text = "校验通过，正在打开系统安装器…" \
			if not _expected_sha256.is_empty() else "下载完成（未校验），正在打开系统安装器…"
	_set_buttons("立即安装", "稍后", true, true)
	download_finished.emit(_download_path)
	_install_apk(_download_path)

func _fail_download(reason: String) -> void:
	_state = "available"
	set_process(false)
	_progress_bar.visible = false
	_progress_label.visible = false
	_note = reason
	download_failed.emit(reason)
	_refresh_available_dialog()
	_show_dialog()

func _delete_partial() -> void:
	if not _download_path.is_empty() and FileAccess.file_exists(_download_path):
		DirAccess.remove_absolute(_download_path)

static func _sha256_of_file(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	while not file.eof_reached():
		var chunk := file.get_buffer(1024 * 1024)
		if chunk.is_empty():
			break
		ctx.update(chunk)
	return ctx.finish().hex_encode()

# ---------------------------------------------------------------- 安装
## 调起系统安装器。安卓走官方文档的 JavaClassWrapper + AndroidRuntime
## （godot-docs tutorials/platform/android/javaclasswrapper_and_androidruntimeplugin：
## AndroidRuntime 单例取 Activity/Context，JavaClassWrapper.wrap 调 Java 类）：
## FileProvider.getUriForFile 生成 content:// URI + ACTION_VIEW + APK MIME +
## FLAG_GRANT_READ_URI_PERMISSION + FLAG_ACTIVITY_NEW_TASK。
## 导出配置已由 CI 落地（v0.2.0，双变体都带）：preset custom_permissions
## 声明 REQUEST_INSTALL_PACKAGES；CI 给 Gradle 模板
## android/build/src/main/AndroidManifest.xml 注入
## androidx.core.content.FileProvider（authorities=<包名>.fileprovider，
## exported=false，grantUriPermissions=true，meta-data
## android.support.FILE_PROVIDER_PATHS -> @xml/file_paths），
## file_paths 为 <files-path name="updates" path="updates/"/>
## （user://updates 对应应用 files/updates，与 DOWNLOAD_DIR 一致）；
## CI 断言双包 manifest/权限/dex 类齐全才发布。
## 任一步失败（无单例/未授权先跳设置页/uri 为 null）回退 shell_open
## 与打开 Release 页，保证用户总能手动安装。真机待验证。
func _install_apk(path: String) -> bool:
	var abs_path := ProjectSettings.globalize_path(path)
	if OS.has_feature("android") and Engine.has_singleton("AndroidRuntime"):
		var runtime: Variant = Engine.get_singleton("AndroidRuntime")
		var activity: Variant = runtime.getActivity()
		var context: Variant = runtime.getApplicationContext()
		if activity != null and context != null:
			var pkg := str(activity.getPackageName())
			# 未授权「安装未知应用」先跳系统设置页，回来点「立即安装」重试
			var pm: Variant = activity.getPackageManager()
			if pm != null and not bool(pm.canRequestPackageInstalls()):
				_note = "请在系统设置中允许本应用「安装未知应用」，然后回来点「立即安装」。"
				_refresh_done_dialog()
				var SettingsClass: Variant = JavaClassWrapper.wrap("android.provider.Settings")
				var UriClass: Variant = JavaClassWrapper.wrap("android.net.Uri")
				var IntentClass: Variant = JavaClassWrapper.wrap("android.content.Intent")
				var intent: Variant = IntentClass.Intent(
						SettingsClass.ACTION_MANAGE_UNKNOWN_APP_SOURCES)
				intent.setData(UriClass.parse("package:" + pkg))
				activity.startActivity(intent)
				return false
			var FileClass: Variant = JavaClassWrapper.wrap("java.io.File")
			var ProviderClass: Variant = JavaClassWrapper.wrap(
					"androidx.core.content.FileProvider")
			var IntentClass2: Variant = JavaClassWrapper.wrap("android.content.Intent")
			var uri: Variant = null
			if FileClass != null and ProviderClass != null and IntentClass2 != null:
				var file: Variant = FileClass.File(abs_path)
				# 路径不在 file_paths 覆盖内时 Java 侧抛异常，wrapper 返回 null
				uri = ProviderClass.getUriForFile(
						context, pkg + ".fileprovider", file)
			if uri != null:
				var intent2: Variant = IntentClass2.Intent(IntentClass2.ACTION_VIEW)
				intent2.setDataAndType(uri,
						"application/vnd.android.package-archive")
				intent2.addFlags(IntentClass2.FLAG_GRANT_READ_URI_PERMISSION)
				intent2.addFlags(IntentClass2.FLAG_ACTIVITY_NEW_TASK)
				activity.startActivity(intent2)
				return true
			_note = "系统安装器调起失败，已尝试用文件管理器打开安装包；仍不行可到 Release 页手动下载安装。"
			_refresh_done_dialog()
	if OS.shell_open("file://" + abs_path) == OK:
		return true
	# 最后回退：浏览器打开 Release 页手动下载安装
	var html := str(_info.get("html_url", ""))
	if not html.is_empty():
		OS.shell_open(html)
	return false

# ---------------------------------------------------------------- 弹窗 UI
func _build_ui() -> void:
	_overlay = ColorRect.new()
	_overlay.color = Color(0, 0, 0, 0.55)
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_overlay)
	var panel := PanelContainer.new()
	panel.anchor_left = 0.5
	panel.anchor_top = 0.5
	panel.anchor_right = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -390
	panel.offset_top = -285
	panel.offset_right = 390
	panel.offset_bottom = 285
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.13, 0.97)
	style.corner_radius_top_left = 20
	style.corner_radius_top_right = 20
	style.corner_radius_bottom_left = 20
	style.corner_radius_bottom_right = 20
	style.border_color = Color(1, 1, 1, 0.35)
	style.border_width_left = 2
	style.border_width_top = 2
	style.border_width_right = 2
	style.border_width_bottom = 2
	style.content_margin_left = 28
	style.content_margin_right = 28
	style.content_margin_top = 22
	style.content_margin_bottom = 22
	panel.add_theme_stylebox_override("panel", style)
	_overlay.add_child(panel)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	panel.add_child(vbox)
	_title = _make_label(30, Color.WHITE)
	vbox.add_child(_title)
	_subtitle = _make_label(20, Color(1.0, 0.85, 0.4))
	vbox.add_child(_subtitle)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(scroll)
	_body = RichTextLabel.new()
	_body.bbcode_enabled = false
	_body.selection_enabled = true
	_body.fit_content = true
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_font_override("normal_font", WB.system_font())
	_body.add_theme_font_size_override("normal_font_size", 21)
	_body.add_theme_color_override("default_color", Color(0.92, 0.94, 0.97))
	scroll.add_child(_body)
	_progress_bar = ProgressBar.new()
	_progress_bar.min_value = 0.0
	_progress_bar.max_value = 100.0
	_progress_bar.custom_minimum_size = Vector2(0, 26)
	_progress_bar.visible = false
	vbox.add_child(_progress_bar)
	_progress_label = _make_label(19, Color(0.8, 0.88, 1.0))
	_progress_label.visible = false
	vbox.add_child(_progress_label)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_theme_constant_override("separation", 16)
	vbox.add_child(row)
	_btn_secondary = _make_button("暂不更新")
	_btn_secondary.pressed.connect(_on_secondary_pressed)
	row.add_child(_btn_secondary)
	_btn_primary = _make_button("立即下载")
	_btn_primary.pressed.connect(_on_primary_pressed)
	row.add_child(_btn_primary)

func _make_label(size: int, color: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_override("font", WB.system_font())
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label

func _make_button(text: String) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(190, 60)
	btn.add_theme_font_override("font", WB.system_font())
	btn.add_theme_font_size_override("font_size", 24)
	btn.add_theme_color_override("font_color", Color.WHITE)
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.add_theme_color_override("font_pressed_color", Color.WHITE)
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.16, 0.38, 0.68, 0.95)
	s.corner_radius_top_left = 16
	s.corner_radius_top_right = 16
	s.corner_radius_bottom_left = 16
	s.corner_radius_bottom_right = 16
	btn.add_theme_stylebox_override("normal", s)
	btn.add_theme_stylebox_override("hover", s)
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	return btn

func _set_buttons(primary: String, secondary: String,
		primary_visible: bool, secondary_visible: bool) -> void:
	_btn_primary.text = primary
	_btn_primary.visible = primary_visible
	_btn_secondary.text = secondary
	_btn_secondary.visible = secondary_visible

func _show_dialog() -> void:
	if not _overlay.visible:
		_overlay.visible = true
		dialog_opened.emit()

func _hide_dialog() -> void:
	if _overlay.visible:
		_overlay.visible = false
		dialog_closed.emit()

func _refresh_available_dialog() -> void:
	_title.text = "发现新版本 v" + str(_info.get("version", ""))
	_subtitle.text = "当前版本 v%s（%s）→ 最新版本 v%s（%s）" % [
		current_version(), variant_name(),
		str(_info.get("version", "")), str(_info.get("variant", variant_name()))]
	var body := str(_info.get("body", "")).strip_edges()
	if body.is_empty():
		body = "（该版本没有填写更新说明）"
	_body.text = (_note + "\n\n" if not _note.is_empty() else "") + body
	_set_buttons("立即下载", "暂不更新", true, true)

func _refresh_done_dialog() -> void:
	_title.text = "新版本 v%s 已下载" % str(_info.get("version", ""))
	_subtitle.text = "安装包：" + str(_info.get("apk_name", ""))
	if not _note.is_empty():
		_body.text = _note + "\n\n" + str(_info.get("body", ""))
	_set_buttons("立即安装", "稍后", true, true)

func _show_info(title: String, text: String) -> void:
	_state = "info" if _state != "downloading" else _state
	_title.text = title
	_subtitle.text = "当前版本 v" + current_version()
	_body.text = text
	_progress_bar.visible = false
	_progress_label.visible = false
	_set_buttons("知道了", "", true, false)
	_show_dialog()

func _on_primary_pressed() -> void:
	match _state:
		"available":
			start_download()
		"downloading":
			cancel_download()
		"done":
			_install_apk(_download_path)
		_:
			_hide_dialog()
			if _state == "info":
				_state = "idle"

func _on_secondary_pressed() -> void:
	# 暂不更新/稍后：关弹窗，状态保留（设置页可再次 check_update 唤起）
	_hide_dialog()

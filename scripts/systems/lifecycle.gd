class_name LifecycleManager
extends Node
## 安卓切后台黑屏 / 进程被杀恢复（v0.2.1 优先项，用户反馈：切后台再进
## 黑屏，或进程没了需重进）。
##
## ================= 黑屏 / 被杀排查结论（先说清边界） =================
## 1. 表面重建由引擎处理，应用层重建不了：切后台时安卓销毁窗口表面
##    （Compatibility 的 EGL surface / Mobile 的 Vulkan swapchain），
##    回前台由 Godot 引擎重建并恢复渲染循环。GDScript 没有、也不应
##    自行重建表面；应用层能做且必须做的是回前台后「重申」那些可能
##    被系统重置或与表面状态脱节的东西：当前相机 make_current、
##    帧率档/VSync（安卓可能把刷新率降回 60Hz，见 settings.gd
##    _apply_frame_rate 注释）、画质/环境后期（settings.apply +
##    QualityEnv.apply_quality）、并强制重绘一帧确认表面已出图。
##    本模块 refresh_rendering() 做相机/VSync/force_draw，帧率与环境
##    经 render_refresher 回调交 main 重申（main 现有 RESUMED/FOCUS_IN
##    处理只重申帧率+环境，缺相机重申与存档，本模块补齐并统一去重）。
## 2. 暂停音频与物理，避免恢复瞬间卡死/爆音/穿模：PAUSED 时整树
##    SceneTree.paused=true（官方 pausing_games：物理停、动画/音频/
##    粒子自动暂停、恢复自动继续），同时 AudioManager 显式冻结循环音
##    （失焦未暂停整树时这是唯一防线，见 audio_manager.gd）。不暂停
##    的话，后台大 delta 回前台会让物理步进、NPC/天气过渡、载具速度
##    在一帧内跳变；Engine.max_physics_steps_per_frame 默认 8 只封顶
##    物理步数，封不住 _process 侧的时间跳变。
## 3. 进程被杀无法保活，只能状态恢复：安卓在后台可随时回收进程
##    （官方 handling_quit_requests 明说移动端应用挂起后可被用户或
##    系统随时杀掉，唯一能提前做事的时机是 NOTIFICATION_APPLICATION_
##    PAUSED）。ColorOS 等国产 ROM 后台限制更激进，任何 GDScript
##    手段（前台服务/WakeLock 之类）都不能承诺不被杀，且本项目不引入
##    这类权限。故策略是：PAUSED/FOCUS_OUT 立即同步存会话状态 +
##    前台每 30 秒自动存档，进程重启读档恢复位置/朝向/人称/校服/
##    天气/时段/驾驶种类与载具位置，并 toast 提示用户。
## 4. 内存如实说：被杀概率与内存占用正相关。本游戏程序化全校 +
##    高画质 Mobile Vulkan + MSAA 4x + 600m 可视距离 + 40 NPC 时
##    内存峰值高，后台被回收更常见。按用户规格默认最高画质不自动
##    降级，本模块不偷偷降画质；日志事件带 rendering_method 与
##    静态内存读数，真机复现时可对照标准版/HQ 版被杀率，再由用户
##    决定是否手动降档或给应用开后台/电池白名单（系统设置层面）。
##
## ================= 接口（main 集成，协调者接线） =================
##   var lifecycle := LifecycleManager.new()
##   lifecycle.name = "Lifecycle"
##   add_child(lifecycle) # 必须入树才能收到系统通知；本节点
##                        # PROCESS_MODE_ALWAYS，整树暂停时仍能收恢复通知
##   lifecycle.set_audio_manager(_audio)
##   lifecycle.state_provider = func() -> Dictionary: return {...}
##   lifecycle.render_refresher = func(_reason: String) -> void:
##       _apply_settings() # 内部含帧率/VSync/环境/QualityEnv 重申
##   lifecycle.camera_provider = func() -> Camera3D: return _player.camera
##   # 世界建好后（玩家/天气/载具 setup 完）读档恢复：
##   var result := lifecycle.load_session_state()
##   if result["ok"]:
##       ...按 state 应用（见下方状态表）...
##       _show_toast(result["hint"])
##       lifecycle.mark_session_restored(result)
##   # 正常退出前（返回键确认退出处）：lifecycle.prepare_clean_shutdown()
##
## state_provider 返回的 Dictionary（缺项用默认值，非法值清洗回退）：
##   player_pos: Vector3      玩家位置；驾驶中必须传载具位置
##                            （main 用 _effective_pos()，玩家节点此时
##                            隐藏在上车点，传玩家坐标会恢复错位）
##   player_yaw_deg: float    朝向（Player.yaw_deg()，0 朝北）
##   third_person: bool       人称（main._third_person）
##   uniform: int             校服 0 红白 / 1 蓝黑
##   weather: String          sunny/cloudy/rain/snow/storm
##   hour: float              时段 0~24（main._hour）
##   time_auto: bool          昼夜自动流逝（main._time_auto）
##   flying: bool             飞行中（恢复策略由 main 定，见下）
##   driving_kind: String     ""/bike/car/heli（main._driving_kind()）
##   vehicle_pos: Vector3     载具位置（driving_kind 非空时）
##   vehicle_yaw_deg: float   载具朝向 rad_to_deg(vehicle.rotation.y)
##   car_index: int           汽车在 main._cars 中的下标，非汽车传 -1
##
## 恢复应用建议（main 侧，本模块不直接动玩家/载具节点）：
##   - 人称/校服/天气/时段直接套用并同步 settings 持久化字段；
##   - 玩家 teleport 到 player_pos（驾驶/飞行恢复时 y 压到地面附近，
##     避免空中坠落）；flying 为 true 且 y>2 时可恢复飞行，否则落地；
##   - 不自动进入驾驶状态：bike 用 spawn_beside(player) 在身旁生成，
##     car/heli 把对应节点移到 vehicle_pos（y 压地面）+ rotation.y，
##     velocity 清零 + reset_physics_interpolation，玩家站其旁，
##     用户点「驾驶」重新上车。直升机空中存档同理落回地面停放。
##   - hint 文案已按此策略写（「载具在身旁，可重新驾驶」）。
##
## 通知状态机：PAUSED/RESUMED（安卓/iOS 专有）与 FOCUS_OUT/FOCUS_IN
## （桌面+移动）两组信号到达顺序与组合因 ROM/场景而异（通知栏只失焦、
## 分屏只失焦、切后台两组都来），本模块按标志位去重：任一进入后台/
## 失焦即存档+冻结音频，PAUSED 另暂停整树；RESUMED 解整树暂停，
## 两标志都清才解音频+刷新渲染；任一恢复信号疑似丢失时看门狗
## （0.6s/1.5s）强制收尾，绝不把游戏留在暂停/静音/黑屏状态。
## main 若已在自己的 _notification 里处理 RESUMED/FOCUS_IN 重申帧率，
## 集成后应删掉那段或保留均可（重复 apply 幂等），但不要两边都
## pause 整树；整树暂停所有权归本模块（_tree_paused_by_us 记账，
## 别人先暂停的树本模块不擅自恢复）。
##
## 存档：user://session_state.cfg，带版本号/时间戳/SHA-256 校验和，
## 临时文件+rename 原子写（进程在写一半被杀不损坏旧档）；过期
## （默认 24 小时）、损坏、校验不符、坐标越界一律安全回退出生点
## （load 返回 ok=false + reason + hint，坏档改名 .corrupt 保留诊断）。
## clean_shutdown 标志区分正常退出与疑似被杀：PAUSED/FOCUS_OUT 存档
## 写 false，正常退出 prepare_clean_shutdown()/_exit_tree 写 true；
## 启动读到 false 且未过期 = 疑似后台被杀，上报
## process_restart_suspected。日志事件经 LogCenter.
## report_lifecycle_event 上报（app_paused/app_resumed/app_focus_out/
## app_focus_in/session_restored/process_restart_suspected），无密钥
## 或上报开关关时静默禁用不崩；入队即落盘，后台发不出去的事件
## 恢复/下次启动补传。
##
## 文档依据（本地官方文档 godot-docs 4.5）：classes/class_node.rst
## NOTIFICATION_APPLICATION_PAUSED/RESUMED（2015/2014，安卓/iOS 专有）、
## FOCUS_IN/OUT（2016/2017）；tutorials/inputs/handling_quit_requests.rst
## （移动端挂起后可随时被杀，PAUSED 是唯一提前做事时机）；
## tutorials/scripting/pausing_games.rst（SceneTree.paused 停物理、
## 音频/动画/粒子自动暂停恢复、PROCESS_MODE_ALWAYS）；
## classes/class_camera3d.rst make_current、class_viewport.rst
## get_camera_3d、class_renderingserver.rst force_draw（主线程调用）、
## get_current_rendering_method；class_audiostreamplayer.rst
## stream_paused；class_configfile.rst save/load。

## 进入后台/失焦（去重后每次悬置只发一次）。reason: app_paused/app_focus_out。
signal suspended(reason: String)
## 回到前台且音频/渲染已恢复（去重）。background_sec 为本次悬置时长。
signal resumed(reason: String, background_sec: float)
## 未设 state_provider 时请求 main 同步收集状态并调 save_state()。
signal save_requested(reason: String)
## 回前台请求 main 重申帧率/环境等（render_refresher 的信号版，二选一）。
signal render_refresh_requested(reason: String)
## main 已应用恢复状态并调 mark_session_restored() 后发出。
signal session_restore_applied(state: Dictionary)

const DEFAULT_STATE_PATH := "user://session_state.cfg"
const STATE_VERSION := 1
const WEATHER_KEYS := ["sunny", "cloudy", "rain", "snow", "storm"]
const DRIVING_KINDS := ["", "bike", "car", "heli"]
# 坐标合法范围：校园 427x326m 以原点为中心，飞行/出校门探索留足余量；
# 范围外视为存档损坏（NaN/无穷/天文数字），回退出生点而非把玩家扔进虚空。
const WORLD_XZ_LIMIT := 650.0
const WORLD_Y_MIN := -20.0
const WORLD_Y_MAX := 500.0
const SAVE_THROTTLE_MSEC := 250 # FOCUS_OUT 紧跟 PAUSED 时不重复写盘
const REFRESH_THROTTLE_MSEC := 500 # RESUMED 紧跟 FOCUS_IN 时不重复刷新
const FOCUS_IN_WATCHDOG_SEC := 0.6 # FOCUS_IN 后 RESUMED 疑似丢失的收尾等待
const RESUMED_WATCHDOG_SEC := 1.5 # RESUMED 后 FOCUS_IN 疑似丢失的收尾等待

## 状态收集回调：() -> Dictionary（字段见文件头）。与 save_requested 二选一，
## 优先用回调（同步、返回值即状态，不易漏接）。
var state_provider: Callable
## 渲染重申回调：(reason: String) -> void，main 在此重申帧率/画质/环境。
var render_refresher: Callable
## 相机兜底回调：() -> Camera3D。viewport 当前相机为空（黑屏嫌疑）时用它
## make_current；正常时优先重申 viewport 现有当前相机（驾驶中是载具相机，
## 本模块不依赖载具私有相机字段）。
var camera_provider: Callable

var state_path: String = DEFAULT_STATE_PATH # 可改（自测/多存档槽）
var session_max_age_sec: float = 24.0 * 3600.0 # 存档过期时长，超期回出生点
var autosave_interval_sec: float = 30.0 # 前台自动存档间隔，0=关（防前台被杀丢进度）
var pause_tree_on_background: bool = true # PAUSED 时暂停整树（物理/动画/粒子）
var mark_clean_on_close_request: bool = true # WM_CLOSE 时标记正常退出
var mark_clean_on_exit_tree: bool = true # 节点离树（正常退出）时标记正常退出

var _audio: Node # AudioManager（鸭子类型调 suspend/resume，防循环引用）
var _log_center: Node # 注入优先，未注入时找 /root/LogCenter autoload
var _background_paused: bool = false
var _focus_out: bool = false
var _suspend_announced: bool = false # suspended 信号已发、resumed 未发
var _tree_paused_by_us: bool = false
var _suspend_since_msec: int = 0
var _last_save_msec: int = -100000
var _last_refresh_msec: int = -100000
var _save_seq: int = 0
var _last_saved_state: Dictionary = {}
var _autosave_accum: float = 0.0
var _watchdog_generation: int = 0
var _restart_reported: bool = false


func _init() -> void:
	# 整树暂停时本节点仍须收到 RESUMED 并执行恢复逻辑。
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(delta: float) -> void:
	if autosave_interval_sec <= 0.0 or not state_provider.is_valid():
		return
	if _background_paused or _focus_out:
		return # 后台/失焦时状态已在进入瞬间存过，不重复写盘
	_autosave_accum += delta
	if _autosave_accum >= autosave_interval_sec:
		_autosave_accum = 0.0
		save_now("autosave")


func _notification(what: int) -> void:
	handle_notification(what)


func _exit_tree() -> void:
	# 正常退出（前台 quit/关窗）时把存档标为干净退出，下次启动不误报被杀；
	# 后台被杀进程根本走不到 _exit_tree，标志保持 false 即疑似被杀证据。
	# 此处不调 state_provider（兄弟节点可能已释放），只改写已有存档标志。
	if not mark_clean_on_exit_tree:
		return
	if _background_paused or _focus_out:
		return
	_rewrite_clean_flag()


## 注入 AudioManager（须有 suspend_for_background/resume_from_background）。
func set_audio_manager(audio: Node) -> void:
	_audio = audio


## 注入日志中心（默认自动找 /root/LogCenter autoload；自测可注入假节点）。
func set_log_center(log_center: Node) -> void:
	_log_center = log_center


func is_background_paused() -> bool:
	return _background_paused


func is_focus_out() -> bool:
	return _focus_out


func is_suspended() -> bool:
	return _background_paused or _focus_out


# ---------------------------------------------------------------- 通知状态机
## 系统通知入口（入树后自动收到；main 也可手动转发，状态机去重、重复转发无害）。
func handle_notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED:
			_on_application_paused()
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			_on_focus_out()
		NOTIFICATION_APPLICATION_RESUMED:
			_on_application_resumed()
		NOTIFICATION_APPLICATION_FOCUS_IN:
			_on_focus_in()
		NOTIFICATION_WM_CLOSE_REQUEST:
			if mark_clean_on_close_request:
				prepare_clean_shutdown()
		NOTIFICATION_OS_MEMORY_WARNING:
			# 文档注明仅 iOS 实现；安卓不发。收到即抢存一份，防随后被杀。
			save_now("memory_warning")


func _on_application_paused() -> void:
	if _background_paused:
		return
	_background_paused = true
	_watchdog_generation += 1 # 作废在途看门狗
	_begin_suspend("app_paused")
	# 存档与冻结音频在 _begin_suspend 内先做，最后才暂停整树：
	# 整树暂停后 main 的 _process/_physics_process 停摆，但状态收集
	# 读的是当前值，不受影响；顺序保证 provider 在未暂停时被调用。
	if pause_tree_on_background and is_inside_tree() \
			and not get_tree().paused:
		get_tree().paused = true
		_tree_paused_by_us = true
	_report_event("app_paused", _event_extra())


func _on_focus_out() -> void:
	if _focus_out:
		return
	_focus_out = true
	_watchdog_generation += 1
	# 只失焦不暂停整树：通知栏/分屏时画面仍可见，冻结整树会像卡死；
	# 存档+冻结音频即可，物理继续跑但输入已被 player/hud 自行释放。
	_begin_suspend("app_focus_out")
	_report_event("app_focus_out", _event_extra())


func _begin_suspend(reason: String) -> void:
	var first := not _suspend_announced
	if first:
		_suspend_announced = true
		_suspend_since_msec = Time.get_ticks_msec()
	_collect_and_save(reason, false)
	_suspend_audio()
	if first:
		suspended.emit(reason) # FOCUS_OUT 紧跟 PAUSED 只报第一次悬置


func _on_application_resumed() -> void:
	var was_paused := _background_paused
	_background_paused = false
	_watchdog_generation += 1
	if _tree_paused_by_us and is_inside_tree():
		get_tree().paused = false
		_tree_paused_by_us = false
	var extra := _event_extra()
	extra["background_sec"] = _suspend_duration_sec()
	extra["focus_out"] = _focus_out
	_report_event("app_resumed", extra)
	if _focus_out:
		# 已恢复运行但焦点未回（分屏/焦点信号丢失）：整树已解暂停，
		# 音频与渲染刷新等 FOCUS_IN；看门狗超时则强制收尾防永久静音。
		_start_watchdog("resumed")
		return
	_finish_foreground("app_resumed", was_paused)


func _on_focus_in() -> void:
	var was_focus_out := _focus_out
	_focus_out = false
	_watchdog_generation += 1
	var extra := _event_extra()
	extra["background_paused"] = _background_paused
	_report_event("app_focus_in", extra)
	if _background_paused:
		# 焦点先于 RESUMED 到达（顺序因 ROM 而异）或 RESUMED 丢失：
		# 短等 RESUMED 正常收尾，超时看门狗强制解暂停防冻结黑屏。
		_start_watchdog("focus_in")
		return
	_finish_foreground("app_focus_in", was_focus_out)


func _finish_foreground(reason: String, was_suspended: bool) -> void:
	_resume_audio()
	refresh_rendering(reason)
	if _suspend_announced:
		_suspend_announced = false
		resumed.emit(reason, _suspend_duration_sec())
	elif was_suspended:
		resumed.emit(reason, _suspend_duration_sec())


func _suspend_duration_sec() -> float:
	if _suspend_since_msec <= 0:
		return 0.0
	return snappedf(float(Time.get_ticks_msec() - _suspend_since_msec) / 1000.0, 0.1)


## 恢复信号疑似丢失的收尾看门狗。generation 防旧看门狗误触发：
## 每次通知状态变化都递增，过期看门狗醒来直接放弃。
func _start_watchdog(kind: String) -> void:
	if not is_inside_tree():
		return
	_watchdog_generation += 1
	var generation := _watchdog_generation
	var wait_sec := FOCUS_IN_WATCHDOG_SEC if kind == "focus_in" \
		else RESUMED_WATCHDOG_SEC
	await get_tree().create_timer(wait_sec, true, false, true).timeout
	if generation != _watchdog_generation or not is_inside_tree():
		return
	if kind == "focus_in" and _background_paused and not _focus_out:
		_background_paused = false
		if _tree_paused_by_us:
			get_tree().paused = false
			_tree_paused_by_us = false
		var extra := _event_extra()
		extra["background_sec"] = _suspend_duration_sec()
		extra["watchdog"] = true
		_report_event("app_resumed", extra)
		_finish_foreground("focus_in_watchdog", true)
	elif kind == "resumed" and _focus_out and not _background_paused:
		_focus_out = false
		_finish_foreground("resumed_watchdog", true)


func _suspend_audio() -> void:
	if _audio != null and is_instance_valid(_audio) \
			and _audio.has_method("suspend_for_background"):
		_audio.call("suspend_for_background")


func _resume_audio() -> void:
	if _audio != null and is_instance_valid(_audio) \
			and _audio.has_method("resume_from_background"):
		_audio.call("resume_from_background")


# ---------------------------------------------------------------- 渲染恢复
## 回前台渲染重申：当前相机 make_current + VSync 重申 + main 回调
## （帧率/画质/环境）+ 延迟两帧 force_draw 确认表面出图。
## 表面本身由引擎重建（见文件头结论 1），这里只重申应用层状态。
## 节流 500ms 防 RESUMED+FOCUS_IN 双发重复刷新；force=true 绕过节流。
func refresh_rendering(reason: String, force: bool = false) -> void:
	var now := Time.get_ticks_msec()
	if not force and now - _last_refresh_msec < REFRESH_THROTTLE_MSEC:
		return
	_last_refresh_msec = now
	# 相机：优先重申 viewport 现有当前相机（驾驶中即载具相机）；
	# 为空说明相机注册已丢（黑屏嫌疑），用 main 提供的兜底相机。
	var camera: Camera3D = null
	if is_inside_tree() and get_viewport() != null:
		camera = get_viewport().get_camera_3d()
	if camera == null and camera_provider.is_valid():
		var provided: Variant = camera_provider.call()
		if provided is Camera3D:
			camera = provided
	if camera != null and is_instance_valid(camera) and camera.is_inside_tree():
		camera.make_current()
		camera.reset_physics_interpolation() # 防恢复瞬间插值拉丝/跳帧
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	if render_refresher.is_valid():
		render_refresher.call(reason)
	render_refresh_requested.emit(reason)
	_schedule_force_redraw()


## 表面重建需要一两帧才稳定，立即 force_draw 可能画在旧表面上；
## 等两帧再强制重绘全部 viewport（官方：force_draw 须主线程调用，
## 本回调在主线程）。悬置期间放弃，避免后台无谓绘制。
func _schedule_force_redraw() -> void:
	if not is_inside_tree():
		return
	await get_tree().process_frame
	await get_tree().process_frame
	if not is_inside_tree() or is_suspended():
		return
	RenderingServer.force_draw()


# ---------------------------------------------------------------- 状态存档
## 立即收集并存档（经 state_provider 或 save_requested 信号）。
## reason 仅作存档元数据/诊断：app_paused/app_focus_out/autosave/manual 等。
func save_now(reason: String = "manual") -> bool:
	return _collect_and_save(reason, false)


func _collect_and_save(reason: String, clean_shutdown: bool) -> bool:
	if not clean_shutdown and reason in ["app_paused", "app_focus_out"]:
		if Time.get_ticks_msec() - _last_save_msec < SAVE_THROTTLE_MSEC:
			return true # 刚存过（FOCUS_OUT 紧跟 PAUSED），状态未变不重复写
	if state_provider.is_valid():
		var raw: Variant = state_provider.call()
		if raw is Dictionary:
			return save_state(raw, reason, clean_shutdown)
		return false
	var seq_before := _save_seq
	save_requested.emit(reason) # 处理方须同步调 save_state()
	return _save_seq > seq_before


## 存一份状态（清洗后原子写盘）。player_pos 缺失/越界返回 false 不写盘，
## 避免坏状态覆盖上一份好存档。clean_shutdown=true 表示正常退出存档。
func save_state(raw_state: Dictionary, reason: String = "manual",
		clean_shutdown: bool = false) -> bool:
	var state := sanitize_state(raw_state)
	if state.is_empty():
		return false
	var saved_at := int(Time.get_unix_time_from_system())
	var cfg := ConfigFile.new()
	cfg.set_value("meta", "version", STATE_VERSION)
	cfg.set_value("meta", "saved_at_unix", saved_at)
	cfg.set_value("meta", "clean_shutdown", clean_shutdown)
	cfg.set_value("meta", "reason", reason)
	cfg.set_value("meta", "app_version",
		str(ProjectSettings.get_setting("application/config/version", "")))
	cfg.set_value("meta", "rendering_method",
		RenderingServer.get_current_rendering_method())
	cfg.set_value("meta", "checksum",
		_checksum(state, saved_at, clean_shutdown))
	for key: String in state.keys():
		cfg.set_value("state", key, state[key])
	if not _save_cfg_atomic(cfg):
		return false
	_last_save_msec = Time.get_ticks_msec()
	_save_seq += 1
	_last_saved_state = state.duplicate()
	return true


func _save_cfg_atomic(cfg: ConfigFile) -> bool:
	var tmp_path := state_path + ".tmp"
	if cfg.save(tmp_path) != OK:
		print("[Lifecycle] 会话存档临时文件写失败: ", tmp_path)
		return false
	var tmp_abs := ProjectSettings.globalize_path(tmp_path)
	var final_abs := ProjectSettings.globalize_path(state_path)
	if DirAccess.rename_absolute(tmp_abs, final_abs) != OK:
		# 个别平台 rename 不覆盖已存在目标：删目标再 rename（非原子兜底，
		# 与 log_center 队列落盘同一策略）。
		DirAccess.remove_absolute(final_abs)
		if DirAccess.rename_absolute(tmp_abs, final_abs) != OK:
			print("[Lifecycle] 会话存档 rename 失败，存档未生效")
			return false
	return true


## 清洗/校验一份原始状态：合法返回字段齐全的 Dictionary，
## player_pos 缺失、非 Vector3、NaN/无穷或越界返回 {}（调用方回出生点）。
## 其余字段非法时回退默认值，不整档作废。静态函数供 main/自测复用。
static func sanitize_state(raw: Dictionary) -> Dictionary:
	if raw.is_empty() or not (raw.get("player_pos") is Vector3):
		return {}
	var player_pos := _sanitize_pos(raw["player_pos"])
	if player_pos == Vector3.INF:
		return {}
	var driving_kind := str(raw.get("driving_kind", ""))
	if driving_kind not in DRIVING_KINDS:
		driving_kind = ""
	var vehicle_pos := player_pos
	if raw.get("vehicle_pos") is Vector3:
		var sanitized_vehicle := _sanitize_pos(raw["vehicle_pos"])
		if sanitized_vehicle != Vector3.INF:
			vehicle_pos = sanitized_vehicle
	var weather := str(raw.get("weather", "sunny"))
	if weather not in WEATHER_KEYS:
		weather = "sunny"
	var hour := _as_float(raw.get("hour", 10.0), 10.0)
	if not is_finite(hour):
		hour = 10.0
	return {
		"player_pos": player_pos,
		"player_yaw_deg": _sanitize_yaw(
			_as_float(raw.get("player_yaw_deg", 0.0), 0.0)),
		"third_person": bool(raw.get("third_person", true)),
		"uniform": clampi(_as_int(raw.get("uniform", 0), 0), 0, 1),
		"weather": weather,
		"hour": snappedf(fposmod(hour, 24.0), 0.001),
		"time_auto": bool(raw.get("time_auto", false)),
		"flying": bool(raw.get("flying", false)),
		"driving_kind": driving_kind,
		"vehicle_pos": vehicle_pos,
		"vehicle_yaw_deg": _sanitize_yaw(
			_as_float(raw.get("vehicle_yaw_deg", 0.0), 0.0)),
		"car_index": clampi(_as_int(raw.get("car_index", -1), -1), -1, 63)
			if driving_kind == "car" else -1,
	}


## 存档被篡改成异类型时 float()/int() 直转可能报错，按类型守卫回退默认值。
static func _as_float(value: Variant, fallback: float) -> float:
	return float(value) if value is float or value is int else fallback


static func _as_int(value: Variant, fallback: int) -> int:
	return int(value) if value is int or value is float else fallback


static func _sanitize_pos(pos: Vector3) -> Vector3:
	if not (is_finite(pos.x) and is_finite(pos.y) and is_finite(pos.z)):
		return Vector3.INF
	if absf(pos.x) > WORLD_XZ_LIMIT or absf(pos.z) > WORLD_XZ_LIMIT \
			or pos.y < WORLD_Y_MIN or pos.y > WORLD_Y_MAX:
		return Vector3.INF
	return Vector3(snappedf(pos.x, 0.001), snappedf(pos.y, 0.001),
		snappedf(pos.z, 0.001))


static func _sanitize_yaw(yaw_deg: float) -> float:
	if not is_finite(yaw_deg):
		return 0.0
	return snappedf(wrapf(yaw_deg, -180.0, 180.0), 0.01)


## 校验和：对清洗后状态的规范字符串做 SHA-256。字段顺序与精度固定，
## 存/读两侧都先 sanitize 再算，ConfigFile 浮点往返误差不影响结果。
static func _checksum(state: Dictionary, saved_at: int,
		clean_shutdown: bool) -> String:
	var p: Vector3 = state["player_pos"]
	var v: Vector3 = state["vehicle_pos"]
	var canonical := "|".join([
		str(STATE_VERSION), str(saved_at), str(clean_shutdown),
		"%.3f,%.3f,%.3f" % [p.x, p.y, p.z],
		"%.2f" % float(state["player_yaw_deg"]),
		str(bool(state["third_person"])), str(int(state["uniform"])),
		str(state["weather"]), "%.3f" % float(state["hour"]),
		str(bool(state["time_auto"])), str(bool(state["flying"])),
		str(state["driving_kind"]),
		"%.3f,%.3f,%.3f" % [v.x, v.y, v.z],
		"%.2f" % float(state["vehicle_yaw_deg"]),
		str(int(state["car_index"])),
	])
	return canonical.sha256_text()


## 读会话存档（进程启动、世界建好后调用）。恒返回 Dictionary：
##   ok: bool            true=可恢复（state 有效）
##   reason: String      ok/no_file/expired/corrupt/version_mismatch/
##                       invalid_state/future_timestamp
##   state: Dictionary   清洗后状态（ok=false 时为空，main 回出生点）
##   hint: String        给用户的 toast 文案（no_file 时为空，不打扰首玩）
##   age_sec: float      存档年龄秒
##   suspected_kill: bool 上次疑似后台被杀（非正常退出且未过期）
##   clean_shutdown: bool 上次正常退出
##   saved_at_unix: int / saved_app_version: String /
##   saved_rendering_method: String（对照标准版/HQ 版被杀率）
## 疑似被杀时在此上报 process_restart_suspected（每进程只报一次）；
## session_restored 等 main 真正应用后调 mark_session_restored() 再报。
func load_session_state() -> Dictionary:
	var result := {
		"ok": false, "reason": "no_file", "state": {}, "hint": "",
		"age_sec": 0.0, "suspected_kill": false, "clean_shutdown": false,
		"saved_at_unix": 0, "saved_app_version": "",
		"saved_rendering_method": "",
	}
	if not FileAccess.file_exists(state_path):
		return result
	var cfg := ConfigFile.new()
	if cfg.load(state_path) != OK:
		return _reject_state(result, "corrupt",
			"上次会话存档已损坏，已回到出生点")
	if int(cfg.get_value("meta", "version", -1)) != STATE_VERSION:
		return _reject_state(result, "version_mismatch",
			"上次会话存档版本不兼容，已回到出生点")
	var saved_at := int(cfg.get_value("meta", "saved_at_unix", 0))
	var clean_shutdown := bool(cfg.get_value("meta", "clean_shutdown", false))
	result["saved_at_unix"] = saved_at
	result["clean_shutdown"] = clean_shutdown
	result["saved_app_version"] = str(cfg.get_value("meta", "app_version", ""))
	result["saved_rendering_method"] = str(
		cfg.get_value("meta", "rendering_method", ""))
	var now := int(Time.get_unix_time_from_system())
	if saved_at <= 0 or saved_at > now + 300:
		return _reject_state(result, "future_timestamp",
			"上次会话存档时间异常，已回到出生点")
	var age_sec := float(maxi(now - saved_at, 0))
	result["age_sec"] = age_sec
	if age_sec > session_max_age_sec:
		return _reject_state(result, "expired",
			"上次会话已过期，已回到出生点", false)
	var raw := {}
	for key: String in ["player_pos", "player_yaw_deg", "third_person",
			"uniform", "weather", "hour", "time_auto", "flying",
			"driving_kind", "vehicle_pos", "vehicle_yaw_deg", "car_index"]:
		if cfg.has_section_key("state", key):
			raw[key] = cfg.get_value("state", key)
	var state := sanitize_state(raw)
	if state.is_empty():
		return _reject_state(result, "invalid_state",
			"上次会话存档位置异常，已回到出生点")
	if str(cfg.get_value("meta", "checksum", "")) \
			!= _checksum(state, saved_at, clean_shutdown):
		return _reject_state(result, "corrupt",
			"上次会话存档校验失败，已回到出生点")
	result["ok"] = true
	result["reason"] = "ok"
	result["state"] = state
	result["suspected_kill"] = not clean_shutdown
	result["hint"] = _restore_hint(state, not clean_shutdown)
	if not clean_shutdown and not _restart_reported:
		_restart_reported = true
		var extra := _event_extra()
		extra["age_sec"] = snappedf(age_sec, 1.0)
		extra["driving_kind"] = str(state["driving_kind"])
		extra["weather"] = str(state["weather"])
		extra["saved_rendering_method"] = result["saved_rendering_method"]
		extra["saved_app_version"] = result["saved_app_version"]
		_report_event("process_restart_suspected", extra)
	return result


func _restore_hint(state: Dictionary, suspected_kill: bool) -> String:
	var hint := "检测到上次进程可能被系统回收，已恢复到上次位置" \
		if suspected_kill else "已恢复上次游玩位置"
	if str(state["driving_kind"]) != "":
		hint += "，载具在身旁，可重新驾驶"
	elif bool(state["flying"]):
		hint += "（飞行状态已落地）"
	return hint


## 坏档/过期档处置：过期直接删；损坏类改名 .corrupt 保留一份供诊断，
## 避免每次启动重复回退+重复提示。返回填好 reason/hint 的 result。
func _reject_state(result: Dictionary, reason: String, hint: String,
		keep_backup: bool = true) -> Dictionary:
	result["ok"] = false
	result["reason"] = reason
	result["state"] = {}
	result["hint"] = hint
	var final_abs := ProjectSettings.globalize_path(state_path)
	if keep_backup:
		var backup_abs := ProjectSettings.globalize_path(
			state_path + ".corrupt")
		DirAccess.remove_absolute(backup_abs)
		DirAccess.rename_absolute(final_abs, backup_abs)
	else:
		DirAccess.remove_absolute(final_abs)
	print("[Lifecycle] 会话存档不可恢复（", reason, "），回退出生点")
	return result


## main 应用完恢复状态后调用：上报 session_restored 并刷新存档时间戳
## （经 state_provider 重存当前状态，延长过期窗口；无 provider 时只上报）。
func mark_session_restored(result: Dictionary) -> void:
	var state: Dictionary = result.get("state", {})
	var extra := _event_extra()
	extra["age_sec"] = snappedf(float(result.get("age_sec", 0.0)), 1.0)
	extra["suspected_kill"] = bool(result.get("suspected_kill", false))
	extra["driving_kind"] = str(state.get("driving_kind", ""))
	extra["weather"] = str(state.get("weather", ""))
	_report_event("session_restored", extra)
	session_restore_applied.emit(state)
	if state_provider.is_valid():
		_collect_and_save("session_restored", false)


## 正常退出前调用（返回键确认退出处）：收集当前状态并标记干净退出，
## 下次启动恢复位置但不误报被杀。无 provider/收集失败时改写已有存档标志。
func prepare_clean_shutdown() -> bool:
	if _collect_and_save("clean_shutdown", true):
		return true
	return _rewrite_clean_flag()


func _rewrite_clean_flag() -> bool:
	if not _last_saved_state.is_empty():
		return save_state(_last_saved_state, "clean_shutdown", true)
	if not FileAccess.file_exists(state_path):
		return false
	var cfg := ConfigFile.new()
	if cfg.load(state_path) != OK:
		return false
	var raw := {}
	for key: String in ["player_pos", "player_yaw_deg", "third_person",
			"uniform", "weather", "hour", "time_auto", "flying",
			"driving_kind", "vehicle_pos", "vehicle_yaw_deg", "car_index"]:
		if cfg.has_section_key("state", key):
			raw[key] = cfg.get_value("state", key)
	var state := sanitize_state(raw)
	if state.is_empty():
		return false
	return save_state(state, "clean_shutdown", true)


## 删除会话存档（如复位回出生点后不想下次又恢复旧位置时由 main 调用）。
func clear_session_state() -> bool:
	_last_saved_state = {}
	if not FileAccess.file_exists(state_path):
		return false
	return DirAccess.remove_absolute(
		ProjectSettings.globalize_path(state_path)) == OK


# ---------------------------------------------------------------- 日志上报
func _event_extra() -> Dictionary:
	var rate := DisplayServer.screen_get_refresh_rate()
	return {
		"rendering_method": RenderingServer.get_current_rendering_method(),
		"adapter": RenderingServer.get_video_adapter_name(),
		"fps_tier": Engine.max_fps,
		# 虚拟显示可能返回 NaN，日志里记 -1 未知而非 NaN（JSON 不合法）
		"refresh_rate": snappedf(rate, 1.0) if is_finite(rate) else -1.0,
		"device": DeviceProfile.summary_text(),
		"memory_mb": snappedf(
			Performance.get_monitor(Performance.MEMORY_STATIC)
			/ 1048576.0, 1.0),
		"tree_paused_by_us": _tree_paused_by_us,
	}


## 经 LogCenter 上报生命周期事件；无 autoload/无密钥/开关关时静默跳过不崩。
func _report_event(event_name: String, extra: Dictionary) -> void:
	var target := _log_center
	if target == null or not is_instance_valid(target):
		target = get_node_or_null("/root/LogCenter") if is_inside_tree() \
			else null
	if target != null and is_instance_valid(target) \
			and target.has_method("report_lifecycle_event"):
		target.call("report_lifecycle_event", event_name, extra)

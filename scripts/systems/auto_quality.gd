class_name AutoQualityController
extends Node
## 智能画质「自动」档动态调节（半写实 plan G7+第十章）。
##
## 定版边界（不可违）：默认最高画质不变，自动只是用户手动选的档位；
## 本控制器只在 quality_mode==3（自动）时工作，切到低/中/高/自定义
## 立即停手，绝不偷偷改默认档或用户手动档。
##
## 调节模型：以 DeviceProfile 的 GPU 分档+内存封顶为起点与天花板
## （GameSettings.recommended_quality，未知 GPU 中档起步、天花板高档
## 允许帧时证明后探升），综合采样窗口内的平均帧时/p95 帧时/FPS、
## CPU process+physics 帧时、可用内存、热状态与场景负载（draw calls）
## 升降档。带采样窗口（2 秒）、升/降滞后阈值（降档线明显高于升档线）、
## 连续窗口确认（降 2 窗/升 3 窗，严重热状态 1 窗）与冷却
## （降后 8 秒、升后 20 秒内不再变），防档位跳动。
## 帧时被 VSync 封顶时平均帧时≈预算，无法区分「有余量」与「刚好
## 满载」，故升档额外要求 CPU 帧时 < 预算一半且 FPS 达标、热状态
## 轻微以下、内存不吃紧；升档只恢复到天花板，不无限探高。
##
## 集成（main 协调者接线，本节点默认 pausable，主界面/暂停时树暂停
## 自动停采样，不把菜单帧时算进游戏负载）：
##   var auto_q := AutoQualityController.new()
##   add_child(auto_q)
##   auto_q.setup(_settings, func() -> void: _apply_settings())
## apply_callback 在档位变化后调用，main 在此重申阴影距离/NPC 数/
## 树木密度/相机 far/QualityEnv 后期（_apply_settings 现有逻辑），
## 其中 QualityEnv.apply_quality 第一个参数应传
## _settings.effective_tier()（自动档当前实际档），不要传
## quality_mode=3（那会按静态推荐档开后期，与动态档脱节）。
## 状态文案：_settings.auto_quality_status()（设置页/性能窗显示）。
##
## 决策核心 decide() 为纯函数（状态+采样+当前时刻 -> 新状态），
## headless 自测直接喂合成采样验证滞后/冷却/热降档，不依赖真机。

signal tier_changed(tier: int, reason: String) ## 自动档实际档位变化

const WINDOW_SEC := 2.0 ## 采样窗口（秒）
const DOWNGRADE_WINDOWS := 2 ## 帧时压力连续几窗才降档
const UPGRADE_WINDOWS := 3 ## 余量充足连续几窗才升档
const COOLDOWN_AFTER_DOWNGRADE_SEC := 8.0
const COOLDOWN_AFTER_UPGRADE_SEC := 20.0
const THERMAL_POLL_SEC := 5.0 ## 热状态轮询间隔（Java 调用，不高频）
# 滞后阈值（相对帧预算 budget=1000/min(帧率档,刷新率)）：
const DOWN_AVG_RATIO := 1.15 # 平均帧时超预算 15% 记压力窗
const DOWN_P95_RATIO := 1.60 # p95 超预算 60% 记压力窗（卡顿尖峰）
const UP_FPS_RATIO := 0.98 # FPS 达到目标 98% 才可能升档
const UP_CPU_RATIO := 0.50 # CPU 帧时低于预算一半才算有余量
const MEM_PRESSURE_RATIO := 0.12 # 可用内存低于物理 12% 记内存压力
const DRAW_CALL_HEAVY := 900 # 场景负载重（桌面实测主楼机位约 1300）

var _settings: GameSettings
var _apply_callback: Callable
var _state: Dictionary = {} # decide() 状态（计数/冷却/当前档）
var _frame_ms: Array[float] = []
var _window_accum: float = 0.0
var _thermal: int = DeviceProfile.THERMAL_UNKNOWN
var _thermal_accum: float = THERMAL_POLL_SEC # 首窗即采一次
var _was_auto: bool = false

func setup(settings: GameSettings, apply_callback: Callable) -> void:
	_settings = settings
	_apply_callback = apply_callback
	_reset_state()

func _reset_state() -> void:
	_frame_ms.clear()
	_window_accum = 0.0
	_state = {
		"tier": _settings.effective_tier() if _settings != null else 1,
		"ceiling": GameSettings.auto_ceiling(),
		"down_windows": 0, "up_windows": 0,
		"cooldown_until": 0.0, "last_reason": "按设备推荐起步",
	}

func _process(delta: float) -> void:
	if _settings == null:
		return
	if is_inside_tree() and get_tree().paused:
		# 主界面/暂停（树暂停）不采样：菜单帧时不是游戏负载。
		# 本节点默认 pausable 时根本不会进这里，此守卫防集成方
		# 把它挂到 ALWAYS 节点下时误采。
		_frame_ms.clear()
		_window_accum = 0.0
		return
	var is_auto := _settings.quality_mode == 3
	if is_auto and not _was_auto:
		_reset_state() # 刚切到自动：以推荐档为起点重新计数
	_was_auto = is_auto
	if not is_auto:
		_frame_ms.clear()
		_window_accum = 0.0
		return
	# delta 异常（切后台恢复首帧/调试断点）不入采样，防误判压力窗
	if delta > 0.0 and delta < 0.25:
		_frame_ms.append(delta * 1000.0)
	_window_accum += delta
	_thermal_accum += delta
	if _thermal_accum >= THERMAL_POLL_SEC:
		_thermal_accum = 0.0
		_thermal = DeviceProfile.thermal_status()
	if _window_accum < WINDOW_SEC:
		return
	_window_accum = 0.0
	var sample := _build_sample()
	_frame_ms.clear()
	if sample.is_empty():
		return
	var now := float(Time.get_ticks_msec()) / 1000.0
	var result := decide(_state, sample, now)
	_state = result["state"]
	if bool(result["changed"]):
		var tier := int(result["tier"])
		var reason := str(result["reason"])
		if _settings.set_auto_tier(tier, get_viewport(), reason):
			print("[AutoQuality] 自动档 -> ", GameSettings.QUALITY_NAMES[tier],
				"（", reason, "）")
			if _apply_callback.is_valid():
				_apply_callback.call()
			tier_changed.emit(tier, reason)

func _build_sample() -> Dictionary:
	if _frame_ms.size() < 20:
		return {} # 窗口内帧太少（刚恢复/加载），不裁决
	var sorted := _frame_ms.duplicate()
	sorted.sort()
	var total := 0.0
	for v: float in sorted:
		total += v
	var avg_ms := total / float(sorted.size())
	var p95_ms: float = sorted[clampi(int(float(sorted.size()) * 0.95),
		0, sorted.size() - 1)]
	var profile := DeviceProfile.collect()
	var physical := int(profile.get("memory_physical_bytes", -1))
	var available := int(profile.get("memory_available_bytes", -1))
	return {
		"avg_frame_ms": avg_ms,
		"p95_frame_ms": p95_ms,
		"fps": 1000.0 / maxf(avg_ms, 0.01),
		"target_fps": float(_settings.fps),
		"refresh_rate": float(profile.get("refresh_rate", -1.0)),
		# Performance TIME_* 单位为秒（官方 class_performance.rst）
		"cpu_ms": (Performance.get_monitor(Performance.TIME_PROCESS)
			+ Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0,
		"thermal": _thermal,
		"mem_available_ratio": float(available) / float(physical) \
			if physical > 0 and available >= 0 else -1.0,
		"draw_calls": int(Performance.get_monitor(
			Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
	}

## 纯决策：state{tier,ceiling,down_windows,up_windows,cooldown_until,
## last_reason} + sample{avg_frame_ms,p95_frame_ms,fps,target_fps,
## refresh_rate,cpu_ms,thermal,mem_available_ratio,draw_calls} + now_sec
## -> {state, changed, tier, reason}。不碰引擎状态，自测可直接喂。
static func decide(state: Dictionary, sample: Dictionary,
		now_sec: float) -> Dictionary:
	var tier := clampi(int(state.get("tier", 1)), 0, 2)
	var ceiling := clampi(int(state.get("ceiling", tier)), tier, 2)
	var down_windows := int(state.get("down_windows", 0))
	var up_windows := int(state.get("up_windows", 0))
	var cooldown_until := float(state.get("cooldown_until", 0.0))
	var reason := str(state.get("last_reason", ""))
	var changed := false

	var target := float(sample.get("target_fps", 60.0))
	var refresh := float(sample.get("refresh_rate", -1.0))
	if refresh >= 20.0:
		target = minf(target, refresh) # 档位超刷新率时以刷新率为预算
	target = clampf(target, 15.0, 240.0)
	var budget_ms := 1000.0 / target
	var avg_ms := float(sample.get("avg_frame_ms", budget_ms))
	var p95_ms := float(sample.get("p95_frame_ms", avg_ms))
	var fps := float(sample.get("fps", 0.0))
	var cpu_ms := float(sample.get("cpu_ms", 0.0))
	var thermal := int(sample.get("thermal", DeviceProfile.THERMAL_UNKNOWN))
	var mem_ratio := float(sample.get("mem_available_ratio", -1.0))
	var draw_calls := int(sample.get("draw_calls", 0))

	var frame_pressure := avg_ms > budget_ms * DOWN_AVG_RATIO \
		or p95_ms > budget_ms * DOWN_P95_RATIO
	var mem_pressure := mem_ratio >= 0.0 and mem_ratio < MEM_PRESSURE_RATIO
	var heavy_scene := draw_calls >= DRAW_CALL_HEAVY
	# 热状态：严重(3)+ 立即降档（不等连续窗）；中等(2) 只在已有帧时/
	# 内存压力时加速降档，单独出现不降（防夏季环境温度误降）；
	# 未知(-1) 不参与热裁决。
	var thermal_severe := thermal >= 3
	var thermal_moderate := thermal == 2

	if now_sec < cooldown_until and not thermal_severe:
		# 冷却期内不裁决（严重发热除外，安全优先于防跳动）
		return _result(tier, ceiling, down_windows, up_windows,
			cooldown_until, reason, false)

	if tier > 0 and (thermal_severe or frame_pressure
			or (mem_pressure and avg_ms > budget_ms)
			or (thermal_moderate and frame_pressure)):
		down_windows += 1
		up_windows = 0
		var need := 1 if thermal_severe or (frame_pressure and heavy_scene) \
			else DOWNGRADE_WINDOWS
		if down_windows >= need:
			tier -= 1
			changed = true
			down_windows = 0
			cooldown_until = now_sec + COOLDOWN_AFTER_DOWNGRADE_SEC
			reason = "严重发热降档" if thermal_severe else \
				("内存吃紧降档" if mem_pressure and not frame_pressure
				else "帧时压力降档")
	else:
		down_windows = 0
		# 升档：FPS 达标 + CPU 有余量 + 热轻微以下 + 内存不吃紧 +
		# 未达天花板。热状态未知（桌面/接口不可用）允许升档但多等
		# 2 窗确认，否则降过档的设备永远回不去。平均帧时被 VSync
		# 封顶时靠 CPU 余量区分真余量，GPU 满载但 CPU 低的极端
		# 情形由升后 20 秒冷却+降档 2 窗确认兜底，最多振荡一档。
		var headroom := tier < ceiling and fps >= target * UP_FPS_RATIO \
			and cpu_ms < budget_ms * UP_CPU_RATIO \
			and p95_ms < budget_ms * DOWN_P95_RATIO \
			and thermal <= 1 and not mem_pressure
		if headroom:
			up_windows += 1
			var need_up := UPGRADE_WINDOWS if thermal >= 0 \
				else UPGRADE_WINDOWS + 2
			if up_windows >= need_up:
				tier += 1
				changed = true
				up_windows = 0
				cooldown_until = now_sec + COOLDOWN_AFTER_UPGRADE_SEC
				reason = "帧时余量充足升档"
		else:
			up_windows = 0
	return _result(tier, ceiling, down_windows, up_windows,
		cooldown_until, reason, changed)

static func _result(tier: int, ceiling: int, down_windows: int,
		up_windows: int, cooldown_until: float, reason: String,
		changed: bool) -> Dictionary:
	return {
		"state": {
			"tier": tier, "ceiling": ceiling,
			"down_windows": down_windows, "up_windows": up_windows,
			"cooldown_until": cooldown_until, "last_reason": reason,
		},
		"changed": changed, "tier": tier, "reason": reason,
	}

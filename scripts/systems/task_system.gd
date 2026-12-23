class_name TaskSystem
extends Node3D
## 探索任务系统（子 Agent E）：随机任务池 + 接取/放弃/刷新 + 奖励积分/称号 +
## 导航指引信号 + 打卡联动信号 + 收集物发光标记 + user://tasks.cfg 持久化。
## 本系统只管逻辑与标记，不碰玩家/导航箭头/拍照实现，集成方（main）喂状态：
##
##   var tasks := TaskSystem.new(); add_child(tasks)
##   tasks.setup({
##       # 以下 Callable 全部可选；给了 player/weather/hour/cat 四个 provider
##       # 本系统就 _process 自驱，main 无需逐帧调 update_state（二选一，勿混用）
##       "player_pos_provider": func() -> Vector3: return _effective_pos(),
##       "weather_provider": func() -> String: return _weather.current, # sunny/cloudy/rain/snow/storm
##       "hour_provider": func() -> float: return _hour,                 # 0~24
##       "cat_positions_provider": func() -> Array: return _cat_positions(), # Array[Vector3]，无猫传 []
##       "checkin_provider": func() -> Dictionary: return {"count": _checkin_count(), "total": 10},
##       "max_active": 3,          # 可选，默认 3
##       "offer_count": 6,         # 可选，默认 6（可接任务池大小）
##       # "seed": 12345,          # 可选，仅自测/复现用；不给则每次启动随机种子
##       # "save_path": "user://tasks.cfg", # 可选，自测隔离用
##       # "load_save": true,      # 可选，自测传 false 不读旧档
##   })
##   # 手动喂状态（二选一）：main 每帧或每 0.25s 调一次，delta 为距上次的秒数
##   tasks.update_state(_effective_pos(), _weather.current, _hour, delta, _cat_positions())
##   # 拍照成功后（_take_photo 保存成功处）调一次，判定找猫/地点/天气拍照任务：
##   tasks.notify_photo_taken()
##   # 信号接线：
##   tasks.nav_requested.connect(func(pos, n): _nav_target = pos; _nav_name = n)
##   tasks.nav_cleared.connect(func(): _nav_target = Vector3.INF)
##   tasks.task_completed.connect(func(t): _show_toast("任务完成「%s」+%d 分" % [t.title, t.reward]); _audio.checkin())
##   tasks.toast_requested.connect(_show_toast)          # 阶段推进/超时/等待条件等提示
##   tasks.checkin_link_requested.connect(...)           # 到达类任务命中打卡点名时发出（见下）
##   # 面板：var panel := TaskPanel.new(); add_child(panel); panel.setup(tasks)
##   # 入口按钮（HUD/侧边钮/主菜单）调 panel.show_panel()；模态互斥查 panel.is_open()
##
## 打卡联动：到达/限时/天气到达任务的目标若与 main 的 10 个打卡点同名，完成时发
## checkin_link_requested(点名)，main 可据此补记打卡（玩家已在点位半径内时 main
## 自己的打卡检测通常已先触发，此信号是楼层/半径差异下的兜底）；面板顶部经
## checkin_provider 显示打卡进度。反向：main 打卡成功后可调 notify_checkin(点名)，
## 同名到达类任务直接完成（可选，不调也靠位置判定完成）。
##
## 任务类型（type）：arrive 到达打卡（可含楼层，y 高度判定）/ cat_photo 找猫拍照 /
## lost_found 失物招领送门卫（拾取→门卫室两阶段）/ deliver_books 帮老师搬书
## （取书点→目标楼两阶段）/ photo_place 指定地点拍照 / collect 收集散落书本或
## 校徽碎片（发光标记+拾取判定）/ timed_arrive 限时到达 / weather_special
## 天气限定（雨/雪/夜晚专属到达或拍照，条件不满足标记「等待」不判定进度）。
## 难度 difficulty：0 简单 / 1 普通 / 2 困难，影响目标距离带、时限、收集数量、
## 拍照半径与奖励积分。任务 Dictionary 字段见 _make_task 注释，面板直接读。

signal task_completed(task: Dictionary) ## 任务完成（奖励已入账、已存档）
signal task_failed(task: Dictionary, reason: String) ## 限时超时等失败（已移除并补新任务）
signal task_updated ## 任务池/进度/积分变化，面板据此刷新
signal nav_requested(pos: Vector3, target_name: String) ## 请 main 设导航目标（开关/阶段切换时发）
signal nav_cleared ## 请 main 清导航目标
signal reward_granted(points: int, total_points: int, title: String) ## 发奖（title 为当前称号）
signal toast_requested(text: String) ## 阶段推进/超时/条件满足等提示文案
signal checkin_link_requested(checkin_name: String) ## 到达类任务完成且目标是打卡点

const SAVE_PATH := "user://tasks.cfg"
const CAMPUS_PATH := "res://data/campus.json"
const GUARD_POS := Vector3(-64.6, 0.0, 158.2) ## 门卫室门口（与 guard_easter_egg POST_POS 一致）
const GATE_POS := Vector3(-50.0, 0.0, 138.0) ## 校门打卡点（与 main CHECKIN_POINTS 一致）
const CHECKIN_NAMES: Array[String] = ["校门", "中央广场", "主楼", "400m操场", "篮球场",
	"教学楼1", "实训楼1", "食堂", "艺体楼", "党校"] ## 与 main 打卡点同名才联动
const TYPE_NAMES := {
	"arrive": "到达打卡", "cat_photo": "找猫拍照", "lost_found": "失物招领",
	"deliver_books": "帮老师搬书", "photo_place": "地点拍照", "collect": "收集物品",
	"timed_arrive": "限时到达", "weather_special": "天气限定",
}
const DIFFICULTY_NAMES: Array[String] = ["简单", "普通", "困难"]
## 称号阶梯：[积分门槛, 称号]，积分只增不减
const TITLES := [[0, "新生探索者"], [50, "校园漫步者"], [120, "打卡达人"],
	[250, "探索先锋"], [450, "校园百事通"], [700, "校园传奇"]]
const LOST_ITEMS: Array[String] = ["校园卡", "雨伞", "水杯", "钥匙串", "笔记本", "耳机盒", "校服外套"]
const MAX_HISTORY := 50
const CHECK_INTERVAL := 0.25 ## 位置判定节流（秒），限时倒计时不受此限

var points: int = 0 ## 累计积分
var completed_count: int = 0 ## 累计完成数
var max_active: int = 3 ## 同时可接上限
var offer_count: int = 6 ## 可接任务池大小
var nav_task_id: int = -1 ## 当前导航指引的任务 id，-1 无
var last_player_pos: Vector3 = Vector3(-50, 0, 152) ## 最近一次喂入的玩家位置（面板算距离用）
var last_weather: String = "sunny"
var last_hour: float = 10.0

var _offers: Array = [] ## Array[Dictionary] 可接任务
var _active: Array = [] ## Array[Dictionary] 进行中任务
var _history: Array = [] ## Array[Dictionary] 完成记录（新在前，上限 MAX_HISTORY）
var _next_id: int = 1
var _rng := RandomNumberGenerator.new()
var _locations: Array = [] ## Array[Dictionary] {name,pos:Vector3,kind,floors,floor_height,w,d}
var _ctx: Dictionary = {}
var _save_path: String = SAVE_PATH
var _manual_mode: bool = false ## 调过 update_state 后 _process 不再自驱，防双倍计时
var _check_accum: float = 0.0
var _cat_positions: Array = [] ## Array[Vector3] 最近一次喂入的猫位置
var _markers: Dictionary = {} ## task_id -> Array[Node3D] 收集/拾取发光标记
var _marker_time: float = 0.0
var _book_mesh: BoxMesh
var _badge_mesh: CylinderMesh
var _glow_mats: Dictionary = {} ## kind -> StandardMaterial3D（共享，控 draw call）

# ---------------------------------------------------------------- 集成接口

## context 见文件头注释。须在 add_child 后调用（标记要挂本节点下）。
func setup(context: Dictionary = {}) -> void:
	_ctx = context.duplicate()
	max_active = clampi(int(_ctx.get("max_active", 3)), 1, 6)
	offer_count = clampi(int(_ctx.get("offer_count", 6)), 1, 12)
	_save_path = str(_ctx.get("save_path", SAVE_PATH))
	if _ctx.has("seed"):
		_rng.seed = int(_ctx["seed"])
	else:
		_rng.randomize() # 每次启动不同组合：类型+地点+参数全随机抽
	_build_locations()
	if bool(_ctx.get("load_save", true)):
		_load()
	_refill_offers()
	_rebuild_all_markers()
	task_updated.emit()

## 手动喂状态（与 provider 自驱二选一）。delta 为距上次调用秒数（限时倒计时用），
## cat_positions 为当前猫位置 Array[Vector3]（找猫任务导航/判定用，可传 []）。
func update_state(player_pos: Vector3, weather: String, hour: float,
		delta: float = 0.0, cat_positions: Array = []) -> void:
	_manual_mode = true
	_tick(player_pos, weather, hour, delta, cat_positions)

## 拍照成功事件：判定 cat_photo / photo_place / weather_special(拍照) 任务。
## 不传参用最近一次 update_state/provider 的位置与猫位置。
func notify_photo_taken(player_pos: Vector3 = Vector3.INF, cat_positions: Array = []) -> void:
	var pos: Vector3 = last_player_pos if player_pos == Vector3.INF else player_pos
	var cats: Array = _cat_positions if cat_positions.is_empty() else cat_positions
	for task: Dictionary in _active.duplicate():
		if not _condition_met(task):
			continue
		match str(task["type"]):
			"cat_photo":
				var nearest := _nearest_cat(pos, cats)
				if nearest != Vector3.INF and _flat_dist(pos, nearest) <= float(task["radius"]):
					_complete(task)
				elif nearest != Vector3.INF:
					toast_requested.emit("照片里没拍到猫，离最近的猫还有 %.0fm" % _flat_dist(pos, nearest))
				else:
					toast_requested.emit("附近没有猫，去宿舍/食堂一带找找")
			"photo_place":
				if _flat_dist(pos, task["target_pos"]) <= float(task["radius"]) and pos.y < 6.0:
					_complete(task)
				else:
					toast_requested.emit("还没到「%s」拍照点（%.0fm）" % [task["target_name"],
						_flat_dist(pos, task["target_pos"])])
			"weather_special":
				if str(task.get("action", "arrive")) == "photo" \
						and _flat_dist(pos, task["target_pos"]) <= float(task["radius"]):
					_complete(task)

## main 打卡成功后可选调用：同名到达类任务直接完成（打卡进度联动反向通道）。
func notify_checkin(checkin_name: String) -> void:
	for task: Dictionary in _active.duplicate():
		if str(task["type"]) in ["arrive", "timed_arrive"] \
				and str(task["target_name"]) == checkin_name and int(task.get("floor", 0)) == 0:
			_complete(task)

## 接取可接任务。成功返回 true（进行中已满返回 false）。
func accept_task(task_id: int) -> bool:
	if _active.size() >= max_active:
		toast_requested.emit("同时最多接 %d 个任务，先完成或放弃一个" % max_active)
		return false
	for i in _offers.size():
		if int(_offers[i]["id"]) == task_id:
			var task: Dictionary = _offers[i]
			_offers.remove_at(i)
			task["state"] = "active"
			if float(task.get("time_limit", 0.0)) > 0.0:
				task["time_left"] = float(task["time_limit"]) # 限时从接取起算
			_active.append(task)
			_spawn_markers(task)
			_refill_offers()
			_save()
			task_updated.emit()
			toast_requested.emit("已接取「%s」" % task["title"])
			return true
	return false

## 放弃进行中任务（清理标记，补一个新可接任务）。放弃可接任务等同换一个。
func abandon_task(task_id: int) -> bool:
	for i in _active.size():
		if int(_active[i]["id"]) == task_id:
			var task: Dictionary = _active[i]
			_active.remove_at(i)
			_clear_markers(task_id)
			if nav_task_id == task_id:
				clear_nav()
			_refill_offers()
			_save()
			task_updated.emit()
			toast_requested.emit("已放弃「%s」" % task["title"])
			return true
	return refresh_offer(task_id)

## 刷新全部可接任务（进行中不受影响）。随机种子推进，每次组合不同。
func refresh_offers() -> void:
	_offers.clear()
	_refill_offers()
	_save()
	task_updated.emit()

## 把单个可接任务换成一个新的（面板「换一个」）。
func refresh_offer(task_id: int) -> bool:
	for i in _offers.size():
		if int(_offers[i]["id"]) == task_id:
			_offers.remove_at(i)
			_refill_offers()
			_save()
			task_updated.emit()
			return true
	return false

## 导航指引开关：对进行中任务开启/关闭。开启发 nav_requested(目标, 名称)，
## 阶段推进（拾取完成/收集点变化）时自动再发新目标；关闭发 nav_cleared。
func toggle_nav(task_id: int) -> bool:
	if nav_task_id == task_id:
		clear_nav()
		return false
	return set_nav_task(task_id)

func set_nav_task(task_id: int) -> bool:
	var task := _find_active(task_id)
	if task.is_empty():
		return false
	nav_task_id = task_id
	_emit_nav(task)
	_save()
	task_updated.emit()
	return true

func clear_nav() -> void:
	if nav_task_id == -1:
		return
	nav_task_id = -1
	nav_cleared.emit()
	_save()
	task_updated.emit()

## 当前导航目标 {pos, name, task_id}，无导航返回 {}。找猫任务目标随猫移动，
## main 若要箭头跟猫可每帧轮询本函数覆盖 _nav_target（静态任务不必）。
func get_nav_target() -> Dictionary:
	var task := _find_active(nav_task_id)
	if task.is_empty():
		return {}
	return {"pos": _task_goal_pos(task), "name": _task_goal_name(task), "task_id": nav_task_id}

func get_offers() -> Array:
	return _offers.duplicate(true)

func get_active() -> Array:
	return _active.duplicate(true)

func get_history() -> Array:
	return _history.duplicate(true)

func current_title() -> String:
	var title: String = TITLES[0][1]
	for row: Array in TITLES:
		if points >= int(row[0]):
			title = str(row[1])
	return title

## 下一称号 {title, points_needed}，已满级返回 {}（面板显示用）。
func next_title() -> Dictionary:
	for row: Array in TITLES:
		if points < int(row[0]):
			return {"title": str(row[1]), "points_needed": int(row[0]) - points}
	return {}

## 打卡进度（经 checkin_provider，未提供返回 {}）。
func checkin_progress() -> Dictionary:
	var provider: Variant = _ctx.get("checkin_provider")
	if provider is Callable and (provider as Callable).is_valid():
		var result: Variant = (provider as Callable).call()
		if result is Dictionary:
			return result
	return {}

## 任务当前目标距玩家的水平距离（米）；找猫无猫数据返回 -1。
func task_distance(task: Dictionary, player_pos: Vector3 = Vector3.INF) -> float:
	var pos: Vector3 = last_player_pos if player_pos == Vector3.INF else player_pos
	var goal := _task_goal_pos(task)
	if goal == Vector3.INF:
		return -1.0
	return _flat_dist(pos, goal)

## 任务进度文案（面板用）：阶段/收集数/剩余时间/等待条件。
func task_progress_text(task: Dictionary) -> String:
	if not _condition_met(task):
		return "等待%s（当前不满足，先做别的）" % _condition_name(str(task.get("condition", "")))
	match str(task["type"]):
		"lost_found", "deliver_books":
			return "阶段 %d/2：%s" % [int(task["stage"]) + 1,
				"去拾取" if int(task["stage"]) == 0 else "去送达"]
		"collect":
			return "已收集 %d/%d" % [int(task["progress"]), int(task["need"])]
		"timed_arrive":
			if str(task["state"]) == "active":
				return "剩余 %s" % _format_time(float(task.get("time_left", 0.0)))
			return "时限 %s（接取后计时）" % _format_time(float(task.get("time_limit", 0.0)))
		"cat_photo":
			return "在猫 %.0fm 内拍照" % float(task["radius"])
		"photo_place", "weather_special":
			return "到点后拍照" if str(task.get("action", "")) == "photo" else "到达即完成"
		"arrive":
			var floor_no := int(task.get("floor", 0))
			return "上到 %d 楼（高度判定）" % floor_no if floor_no > 0 else "到达即完成"
	return ""

## 自测/调试：强制生成指定类型+难度的可接任务并返回（不入池时传 add=false）。
func debug_make_task(type: String, difficulty: int = 1) -> Dictionary:
	return _make_task(type, clampi(difficulty, 0, 2))

# ---------------------------------------------------------------- 驱动与判定

func _process(delta: float) -> void:
	_animate_markers(delta)
	if _manual_mode or _ctx.is_empty():
		return
	var pos_provider: Variant = _ctx.get("player_pos_provider")
	if not (pos_provider is Callable and (pos_provider as Callable).is_valid()):
		return
	var pos: Vector3 = (pos_provider as Callable).call()
	var weather := last_weather
	var hour := last_hour
	var cats: Array = _cat_positions
	var wp: Variant = _ctx.get("weather_provider")
	if wp is Callable and (wp as Callable).is_valid():
		weather = str((wp as Callable).call())
	var hp: Variant = _ctx.get("hour_provider")
	if hp is Callable and (hp as Callable).is_valid():
		hour = float((hp as Callable).call())
	var cp: Variant = _ctx.get("cat_positions_provider")
	if cp is Callable and (cp as Callable).is_valid():
		var result: Variant = (cp as Callable).call()
		if result is Array:
			cats = result
	_tick(pos, weather, hour, delta, cats)

func _tick(player_pos: Vector3, weather: String, hour: float, delta: float, cats: Array) -> void:
	var prev_weather := last_weather
	var prev_night := _is_night(last_hour)
	last_player_pos = player_pos
	last_weather = weather
	last_hour = hour
	if not cats.is_empty():
		_cat_positions = cats.duplicate()
	# 天气/昼夜刚满足限定条件时提醒一次（等待中的任务转为可做）
	if weather != prev_weather or _is_night(hour) != prev_night:
		for task: Dictionary in _active:
			if str(task.get("condition", "")) != "" and _condition_met(task):
				toast_requested.emit("条件满足：「%s」现在可以做了" % task["title"])
		task_updated.emit()
	# 限时倒计时逐帧扣（不受位置判定节流影响），超时失败并补新任务
	var changed := false
	for task: Dictionary in _active.duplicate():
		if float(task.get("time_limit", 0.0)) > 0.0 and delta > 0.0:
			task["time_left"] = float(task.get("time_left", 0.0)) - delta
			changed = true
			if float(task["time_left"]) <= 0.0:
				_fail(task, "超时")
	_check_accum += delta
	if _check_accum < CHECK_INTERVAL and delta > 0.0:
		if changed:
			task_updated.emit()
		return
	_check_accum = 0.0
	for task: Dictionary in _active.duplicate():
		if _active.has(task): # 前一任务完成可能已改列表
			_check_task(task, player_pos)
	if changed:
		task_updated.emit()

func _check_task(task: Dictionary, pos: Vector3) -> void:
	if not _condition_met(task):
		return
	match str(task["type"]):
		"arrive", "timed_arrive":
			if _arrived(task, pos):
				_complete(task)
		"weather_special":
			if str(task.get("action", "arrive")) == "arrive" and _arrived(task, pos):
				_complete(task)
		"lost_found", "deliver_books":
			var goal: Vector3 = task["pickup_pos"] if int(task["stage"]) == 0 else task["target_pos"]
			if _flat_dist(pos, goal) <= float(task["radius"]) and pos.y < 4.0:
				if int(task["stage"]) == 0:
					task["stage"] = 1
					_clear_markers(int(task["id"]))
					_save()
					task_updated.emit()
					toast_requested.emit("已拿到「%s」，送到「%s」" % [task["item_name"], task["target_name"]])
					if nav_task_id == int(task["id"]):
						_emit_nav(task)
				else:
					_complete(task)
		"collect":
			var spots: Array = task["collect_points"]
			var got: Array = task["collected"]
			var picked := false
			for i in spots.size():
				if not bool(got[i]) and _flat_dist(pos, spots[i]) <= 2.4 and pos.y < 3.5:
					got[i] = true
					task["progress"] = int(task["progress"]) + 1
					picked = true
					_remove_marker_at(int(task["id"]), i)
					toast_requested.emit("收集到%s %d/%d" % [task["item_name"],
						int(task["progress"]), int(task["need"])])
			if picked:
				_save()
				task_updated.emit()
				if nav_task_id == int(task["id"]):
					_emit_nav(task) # 导航指向下一个未收集点
				if int(task["progress"]) >= int(task["need"]):
					_complete(task)
		# cat_photo / photo_place 只在 notify_photo_taken 判定，不靠走近完成

func _arrived(task: Dictionary, pos: Vector3) -> bool:
	var floor_no := int(task.get("floor", 0))
	if floor_no > 0:
		# 楼层任务：水平在楼体范围内（放宽 2m 容走廊边缘）且高度对应该层
		var target: Vector3 = task["target_pos"]
		var half_w := float(task.get("building_w", 20.0)) * 0.5 + 2.0
		var half_d := float(task.get("building_d", 20.0)) * 0.5 + 2.0
		return absf(pos.x - target.x) <= half_w and absf(pos.z - target.z) <= half_d \
			and absf(pos.y - target.y) <= 1.9
	return _flat_dist(pos, task["target_pos"]) <= float(task["radius"]) and pos.y < 4.0

func _complete(task: Dictionary) -> void:
	if not _active.has(task):
		return
	_active.erase(task)
	_clear_markers(int(task["id"]))
	var was_nav := nav_task_id == int(task["id"])
	if was_nav:
		nav_task_id = -1
	points += int(task["reward"])
	completed_count += 1
	_history.push_front({"type": task["type"], "title": task["title"],
		"reward": int(task["reward"]), "difficulty": int(task["difficulty"]),
		"time": Time.get_datetime_string_from_system()})
	if _history.size() > MAX_HISTORY:
		_history.resize(MAX_HISTORY)
	_refill_offers()
	_save()
	if was_nav:
		nav_cleared.emit()
	reward_granted.emit(int(task["reward"]), points, current_title())
	task_completed.emit(task.duplicate(true))
	if str(task["type"]) in ["arrive", "timed_arrive", "weather_special"] \
			and str(task["target_name"]) in CHECKIN_NAMES:
		checkin_link_requested.emit(str(task["target_name"]))
	task_updated.emit()

func _fail(task: Dictionary, reason: String) -> void:
	if not _active.has(task):
		return
	_active.erase(task)
	_clear_markers(int(task["id"]))
	if nav_task_id == int(task["id"]):
		nav_task_id = -1
		nav_cleared.emit()
	_refill_offers()
	_save()
	toast_requested.emit("任务失败「%s」：%s" % [task["title"], reason])
	task_failed.emit(task.duplicate(true), reason)
	task_updated.emit()

# ---------------------------------------------------------------- 任务生成

func _refill_offers() -> void:
	var guard := 0
	while _offers.size() < offer_count and guard < 60:
		guard += 1
		_offers.append(_make_task(_pick_type(), _pick_difficulty()))

## 类型抽取：同类型在池中最多 2 个、天气限定最多 1 个（等待条件别占满池子），
## 保证每批组合有变化；权重让到达/收集略常见、天气限定较稀有。
func _pick_type() -> String:
	var counts := {}
	for task: Dictionary in _offers + _active:
		counts[task["type"]] = int(counts.get(task["type"], 0)) + 1
	var bag: Array[String] = []
	var weights := {"arrive": 3, "cat_photo": 2, "lost_found": 2, "deliver_books": 2,
		"photo_place": 2, "collect": 3, "timed_arrive": 2, "weather_special": 1}
	for type: String in weights:
		# 天气限定防等待占池；找猫/失物目标固定（校园猫/门卫室），池内各最多 1 个防重复目标
		var cap := 1 if type in ["weather_special", "cat_photo", "lost_found"] else 2
		if int(counts.get(type, 0)) < cap:
			for _i in int(weights[type]):
				bag.append(type)
	if bag.is_empty():
		return "arrive"
	return bag[_rng.randi_range(0, bag.size() - 1)]

func _pick_difficulty() -> int:
	var roll := _rng.randf()
	return 0 if roll < 0.4 else (1 if roll < 0.8 else 2) # 简单40% 普通40% 困难20%

## 生成一个任务。字段：id/type/title/desc/difficulty/reward/state(offer|active)/
## target_name/target_pos/radius/stage(两阶段)/pickup_name/pickup_pos/item_name/
## floor(0=地面)/building_w/d/time_limit/time_left/condition(""|rain|snow|night)/
## action(weather_special 用 arrive|photo)/need/progress/collect_points/collected。
func _make_task(type: String, difficulty: int) -> Dictionary:
	var task := {"id": _next_id, "type": type, "difficulty": difficulty, "state": "offer",
		"stage": 0, "floor": 0, "condition": "", "action": "", "time_limit": 0.0,
		"time_left": 0.0, "need": 0, "progress": 0, "collect_points": [], "collected": [],
		"pickup_name": "", "pickup_pos": Vector3.ZERO, "item_name": "",
		"building_w": 0.0, "building_d": 0.0}
	_next_id += 1
	var base_reward: int = [12, 24, 45][difficulty]
	match type:
		"arrive":
			# 困难档有机会刷楼层打卡（上楼，y 判定），其余地面到达
			var loc := _pick_location(difficulty, difficulty == 2 and _rng.randf() < 0.55)
			_set_target(task, loc)
			if int(task["floor"]) > 0:
				task["title"] = "登高打卡：%s %d 楼" % [loc["name"], int(task["floor"])]
				task["desc"] = "进入%s，上到 %d 楼打卡（楼层按高度判定）。" % [loc["name"], int(task["floor"])]
				base_reward += 10
			else:
				task["title"] = "到达打卡：%s" % loc["name"]
				task["desc"] = "前往%s，到达即完成打卡。" % loc["name"]
			task["radius"] = [9.0, 7.0, 6.0][difficulty]
		"timed_arrive":
			var loc := _pick_location(difficulty, false)
			_set_target(task, loc)
			task["radius"] = 7.0
			# 时限按直线距离/步速估算：简单宽松（可步行），困难要疾跑或骑车
			var dist := _flat_dist(last_player_pos, task["target_pos"])
			var speed: float = [3.2, 4.6, 7.5][difficulty]
			task["time_limit"] = clampf(dist / speed + [45.0, 25.0, 12.0][difficulty], 40.0, 420.0)
			task["title"] = "限时到达：%s" % loc["name"]
			task["desc"] = "在 %s 内赶到%s（约 %.0fm，骑电车更快）。" % [
				_format_time(float(task["time_limit"])), loc["name"], dist]
			base_reward += 8
		"cat_photo":
			task["target_name"] = "校园猫"
			task["target_pos"] = Vector3(-46, 0, -112) # 宿舍/食堂一带猫的活动区（无实时位置时的兜底）
			task["radius"] = [26.0, 18.0, 12.0][difficulty] # 拍照时与猫的最大距离
			task["title"] = "找猫拍照"
			task["desc"] = "校园里的猫多在宿舍/食堂一带活动，找到一只，在 %.0fm 内给它拍照。" % float(task["radius"])
		"lost_found":
			var loc := _pick_location(difficulty, false)
			task["item_name"] = LOST_ITEMS[_rng.randi_range(0, LOST_ITEMS.size() - 1)]
			task["pickup_name"] = loc["name"]
			task["pickup_pos"] = loc["pos"]
			task["target_name"] = "门卫室"
			task["target_pos"] = GUARD_POS
			task["radius"] = 5.0
			task["title"] = "失物招领：%s" % task["item_name"]
			task["desc"] = "有人在%s落下了%s（发光标记），拾起后送到校门旁门卫室。" % [loc["name"], task["item_name"]]
		"deliver_books":
			var from_loc := _pick_location(difficulty, false, ["teaching", "training", "main", "hall"])
			var to_loc := _pick_location(difficulty, false, ["teaching", "training", "main", "hall"],
				str(from_loc["name"]))
			task["item_name"] = "一摞作业本"
			task["pickup_name"] = from_loc["name"]
			task["pickup_pos"] = from_loc["pos"]
			task["target_name"] = to_loc["name"]
			task["target_pos"] = to_loc["pos"]
			task["radius"] = 6.0
			task["title"] = "帮老师搬书：%s → %s" % [from_loc["name"], to_loc["name"]]
			task["desc"] = "到%s门口取%s（发光标记），送到%s门口。" % [from_loc["name"], task["item_name"], to_loc["name"]]
		"photo_place":
			var loc := _pick_location(difficulty, false)
			_set_target(task, loc)
			task["action"] = "photo"
			task["radius"] = [16.0, 12.0, 9.0][difficulty]
			task["title"] = "地点拍照：%s" % loc["name"]
			task["desc"] = "到%s附近 %.0fm 内，拍一张照片留念。" % [loc["name"], float(task["radius"])]
		"collect":
			var is_badge := _rng.randf() < 0.5
			task["item_name"] = "校徽碎片" if is_badge else "散落的书本"
			task["need"] = [3, 5, 7][difficulty]
			var center := _pick_location(difficulty, false)
			task["target_name"] = center["name"]
			task["target_pos"] = center["pos"]
			var spread: float = [45.0, 80.0, 130.0][difficulty] # 困难散布更广
			var spots: Array = []
			var tries := 0
			while spots.size() < int(task["need"]) and tries < 80:
				tries += 1
				var p: Vector3 = center["pos"] + Vector3(
					_rng.randf_range(-spread, spread), 0, _rng.randf_range(-spread, spread))
				p.x = clampf(p.x, -205.0, 205.0)
				p.z = clampf(p.z, -155.0, 160.0)
				if _inside_building(p):
					continue # 不刷进楼体内部（拿不到）
				var too_close := false
				for q: Vector3 in spots:
					if _flat_dist(p, q) < 14.0:
						too_close = true
						break
				if not too_close:
					spots.append(p)
			task["collect_points"] = spots
			task["need"] = spots.size()
			var got: Array = []
			got.resize(spots.size())
			got.fill(false)
			task["collected"] = got
			task["title"] = "收集%s ×%d" % [task["item_name"], int(task["need"])]
			task["desc"] = "%s一带散落着 %d 个%s（发光标记），全部收集齐。" % [
				center["name"], int(task["need"]), task["item_name"]]
			base_reward += int(task["need"]) * 2
		"weather_special":
			var conditions: Array[String] = ["rain", "snow", "night"]
			task["condition"] = conditions[_rng.randi_range(0, 2)]
			task["action"] = "photo" if _rng.randf() < 0.5 else "arrive"
			var loc := _pick_location(difficulty, false)
			_set_target(task, loc)
			task["radius"] = 12.0 if str(task["action"]) == "photo" else 8.0
			var cond_name := _condition_name(str(task["condition"]))
			task["title"] = "%s专属：%s%s" % [cond_name, loc["name"],
				"拍照" if str(task["action"]) == "photo" else "打卡"]
			task["desc"] = "只在%s时可完成：去%s%s。条件不满足时标记等待，不会失败。" % [
				cond_name, loc["name"], "拍一张照片" if str(task["action"]) == "photo" else "到达打卡"]
			base_reward += 12
	task["reward"] = base_reward + _rng.randi_range(0, 5)
	return task

func _set_target(task: Dictionary, loc: Dictionary) -> void:
	task["target_name"] = loc["name"]
	task["target_pos"] = loc["pos"]
	task["building_w"] = float(loc.get("w", 0.0))
	task["building_d"] = float(loc.get("d", 0.0))
	if int(loc.get("floor_pick", 0)) > 0:
		task["floor"] = int(loc["floor_pick"])
		var p: Vector3 = loc["center"]
		p.y = float(int(loc["floor_pick"]) - 1) * float(loc["floor_height"])
		task["target_pos"] = p

## 按难度距离带挑地点：简单偏近、困难偏远；避开池中/进行中已用目标名防重复。
## want_floor 时只挑 3 层以上建筑并随机定层（2 楼起，1 楼不算登高）。
func _pick_location(difficulty: int, want_floor: bool, kinds: Array = [],
		exclude_name: String = "") -> Dictionary:
	var used := {}
	for task: Dictionary in _offers + _active:
		used[str(task.get("target_name", ""))] = true
		used[str(task.get("pickup_name", ""))] = true
	var candidates: Array = []
	for loc: Dictionary in _locations:
		if str(loc["name"]) == exclude_name or used.has(str(loc["name"])):
			continue
		if not kinds.is_empty() and not kinds.has(str(loc["kind"])):
			continue
		if want_floor and int(loc.get("floors", 0)) < 3:
			continue
		candidates.append(loc)
	if candidates.is_empty(): # 池子占满时放宽去重，仍避开 exclude
		for loc: Dictionary in _locations:
			if str(loc["name"]) != exclude_name \
					and (kinds.is_empty() or kinds.has(str(loc["kind"]))) \
					and (not want_floor or int(loc.get("floors", 0)) >= 3):
				candidates.append(loc)
	if candidates.is_empty():
		candidates = _locations.duplicate()
	# 距离带打分：落在带内优先，带外按偏差惩罚，带内随机抖动保多样性
	var bands := [[0.0, 110.0], [60.0, 220.0], [140.0, 999.0]]
	var band: Array = bands[difficulty]
	var best: Dictionary = candidates[0]
	var best_score := -1.0e9
	for loc: Dictionary in candidates:
		var dist := _flat_dist(last_player_pos, loc["pos"])
		var penalty := 0.0
		if dist < float(band[0]):
			penalty = float(band[0]) - dist
		elif dist > float(band[1]):
			penalty = dist - float(band[1])
		var score := -penalty + _rng.randf_range(0.0, 60.0)
		if score > best_score:
			best_score = score
			best = loc
	var result := best.duplicate()
	if want_floor:
		result["floor_pick"] = _rng.randi_range(2, int(best["floors"]))
	return result

## 地点表：campus.json 建筑（南门外空地为到达点）+ 场地 + 校门/门卫室/看台。
func _build_locations() -> void:
	_locations.clear()
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CAMPUS_PATH))
	if parsed is Dictionary:
		var data: Dictionary = parsed
		for b: Dictionary in data.get("buildings", []):
			var center := Vector3(float(b["x"]), 0, float(b["z"]))
			_locations.append({"name": str(b["name"]), "kind": str(b.get("type", "building")),
				"center": center, "pos": center + Vector3(0, 0, float(b["d"]) * 0.5 + 5.0),
				"w": float(b["w"]), "d": float(b["d"]), "floors": int(b.get("floors", 1)),
				"floor_height": float(b.get("floor_height", 3.6))})
		for a: Dictionary in data.get("areas", []):
			var center := Vector3(float(a["x"]), 0, float(a["z"]))
			_locations.append({"name": str(a["name"]), "kind": str(a.get("kind", "area")),
				"center": center, "pos": center, "w": float(a["w"]), "d": float(a["d"]),
				"floors": 0, "floor_height": 0.0})
		if data.has("stand"):
			var s: Dictionary = data["stand"]
			_locations.append({"name": str(s.get("name", "操场看台")), "kind": "stand",
				"center": Vector3(float(s["x"]), 0, float(s["z"])),
				"pos": Vector3(float(s["x"]) - 10.0, 0, float(s["z"])),
				"w": float(s["w"]), "d": float(s["d"]), "floors": 0, "floor_height": 0.0})
	_locations.append({"name": "校门", "kind": "gate", "center": GATE_POS, "pos": GATE_POS,
		"w": 26.0, "d": 4.0, "floors": 0, "floor_height": 0.0})
	# 门卫室不入地点表：它是失物招领的固定送达点（GUARD_POS），入表会被随机抽成
	# 通用目标与失物任务重复目标
	if _locations.size() <= 2: # 数据文件缺失兜底（不崩，任务仍可刷）
		_locations.append({"name": "中央广场", "kind": "plaza",
			"center": Vector3(-46, 0, 58), "pos": Vector3(-46, 0, 58),
			"w": 57.0, "d": 89.0, "floors": 0, "floor_height": 0.0})

func _inside_building(p: Vector3) -> bool:
	for loc: Dictionary in _locations:
		if int(loc.get("floors", 0)) > 0:
			var c: Vector3 = loc["center"]
			if absf(p.x - c.x) < float(loc["w"]) * 0.5 + 1.0 \
					and absf(p.z - c.z) < float(loc["d"]) * 0.5 + 1.0:
				return true
	return false

# ---------------------------------------------------------------- 目标/条件工具

func _task_goal_pos(task: Dictionary) -> Vector3:
	match str(task["type"]):
		"cat_photo":
			return _nearest_cat(last_player_pos, _cat_positions)
		"lost_found", "deliver_books":
			return task["pickup_pos"] if int(task["stage"]) == 0 else task["target_pos"]
		"collect":
			var spots: Array = task["collect_points"]
			var got: Array = task["collected"]
			var best := Vector3.INF
			var best_dist := 1.0e9
			for i in spots.size():
				if not bool(got[i]):
					var d := _flat_dist(last_player_pos, spots[i])
					if d < best_dist:
						best_dist = d
						best = spots[i]
			return best
		_:
			return task["target_pos"]

func _task_goal_name(task: Dictionary) -> String:
	match str(task["type"]):
		"lost_found", "deliver_books":
			return str(task["pickup_name"]) if int(task["stage"]) == 0 else str(task["target_name"])
		"collect":
			return "%s（%d/%d）" % [task["item_name"], int(task["progress"]), int(task["need"])]
		_:
			return str(task["target_name"])

func _emit_nav(task: Dictionary) -> void:
	var goal := _task_goal_pos(task)
	if goal == Vector3.INF: # 找猫但暂无猫位置：先指活动区
		goal = task["target_pos"]
	nav_requested.emit(goal, _task_goal_name(task))

func _find_active(task_id: int) -> Dictionary:
	for task: Dictionary in _active:
		if int(task["id"]) == task_id:
			return task
	return {}

func _condition_met(task: Dictionary) -> bool:
	match str(task.get("condition", "")):
		"rain":
			return last_weather in ["rain", "storm"] # 打雷也算雨天
		"snow":
			return last_weather == "snow"
		"night":
			return _is_night(last_hour)
		_:
			return true

func _condition_name(condition: String) -> String:
	return {"rain": "雨天", "snow": "下雪", "night": "夜晚"}.get(condition, condition)

func _is_night(hour: float) -> bool:
	return hour < 5.5 or hour >= 18.5 # 与 main is_day 口径一致

func _nearest_cat(pos: Vector3, cats: Array) -> Vector3:
	var best := Vector3.INF
	var best_dist := 1.0e9
	for c: Variant in cats:
		if c is Vector3:
			var d := _flat_dist(pos, c)
			if d < best_dist:
				best_dist = d
				best = c
	return best

func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

func _format_time(seconds: float) -> String:
	var s := maxi(0, int(ceil(seconds)))
	return "%d:%02d" % [s / 60, s % 60]

# ---------------------------------------------------------------- 发光标记

## 收集物/拾取物标记：共享 mesh+材质的发光小书本/校徽片 + 上下浮动旋转。
## 数量有限（每任务 ≤7 个），完成/放弃/阶段推进即清理，无光源无碰撞。
func _spawn_markers(task: Dictionary) -> void:
	var task_id := int(task["id"])
	if _markers.has(task_id):
		return
	var nodes: Array = []
	match str(task["type"]):
		"collect":
			var is_badge := str(task["item_name"]) == "校徽碎片"
			var spots: Array = task["collect_points"]
			var got: Array = task["collected"]
			for i in spots.size():
				if not bool(got[i]):
					nodes.append(_make_marker(spots[i], "badge" if is_badge else "book", i))
		"lost_found", "deliver_books":
			if int(task["stage"]) == 0:
				nodes.append(_make_marker(task["pickup_pos"],
					"lost" if str(task["type"]) == "lost_found" else "book", 0))
	if not nodes.is_empty():
		_markers[task_id] = nodes

func _make_marker(pos: Vector3, kind: String, index: int) -> Node3D:
	if _book_mesh == null:
		_book_mesh = BoxMesh.new()
		_book_mesh.size = Vector3(0.42, 0.10, 0.58)
		_badge_mesh = CylinderMesh.new()
		_badge_mesh.top_radius = 0.30
		_badge_mesh.bottom_radius = 0.30
		_badge_mesh.height = 0.07
		_badge_mesh.radial_segments = 20
	if not _glow_mats.has(kind):
		var colors := {"book": Color(0.25, 0.55, 1.0), "badge": Color(1.0, 0.78, 0.15),
			"lost": Color(1.0, 0.45, 0.25)}
		var mat := StandardMaterial3D.new()
		mat.albedo_color = colors[kind]
		mat.emission_enabled = true
		mat.emission = colors[kind]
		mat.emission_energy_multiplier = 1.6
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_glow_mats[kind] = mat
	var root := Node3D.new()
	root.position = pos + Vector3(0, 1.0, 0)
	root.set_meta("base_y", 1.0)
	root.set_meta("phase", float(index) * 0.9)
	var mi := MeshInstance3D.new()
	mi.mesh = _badge_mesh if kind == "badge" else _book_mesh
	if kind == "badge":
		mi.rotation.x = PI * 0.5 # 校徽片立起来转
	mi.material_override = _glow_mats[kind]
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)
	var label := Label3D.new()
	label.text = {"book": "书", "badge": "徽", "lost": "!"}[kind]
	label.font = WB.system_font()
	label.font_size = 96
	label.pixel_size = 0.004
	label.modulate = Color(1, 1, 1)
	label.outline_size = 16
	label.outline_modulate = Color(0, 0, 0, 0.85)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = Vector3(0, 0.55, 0)
	root.add_child(label)
	add_child(root)
	return root

func _animate_markers(delta: float) -> void:
	if _markers.is_empty():
		return
	_marker_time += delta
	for task_id: int in _markers:
		for node: Node3D in _markers[task_id]:
			if is_instance_valid(node):
				node.position.y = float(node.get_meta("base_y")) \
					+ sin(_marker_time * 2.2 + float(node.get_meta("phase"))) * 0.18
				node.rotation.y += delta * 1.6

func _remove_marker_at(task_id: int, index: int) -> void:
	# 标记数组按 collect_points 下标对齐生成顺序不完全一致（已收集的未生成），
	# 故按位置最近匹配删除，避免下标错位删错标记。
	if not _markers.has(task_id):
		return
	var task := _find_active(task_id)
	if task.is_empty():
		return
	var spots: Array = task["collect_points"]
	if index < 0 or index >= spots.size():
		return
	var target: Vector3 = spots[index]
	var nodes: Array = _markers[task_id]
	var best_i := -1
	var best_d := 1.0e9
	for i in nodes.size():
		var d := _flat_dist((nodes[i] as Node3D).position, target)
		if d < best_d:
			best_d = d
			best_i = i
	if best_i >= 0:
		(nodes[best_i] as Node).queue_free()
		nodes.remove_at(best_i)
	if nodes.is_empty():
		_markers.erase(task_id)

func _clear_markers(task_id: int) -> void:
	if _markers.has(task_id):
		for node: Node in _markers[task_id]:
			if is_instance_valid(node):
				node.queue_free()
		_markers.erase(task_id)

func _rebuild_all_markers() -> void:
	for task_id: int in _markers.keys():
		_clear_markers(task_id)
	for task: Dictionary in _active:
		_spawn_markers(task)

# ---------------------------------------------------------------- 持久化

func _save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("progress", "points", points)
	cfg.set_value("progress", "completed_count", completed_count)
	cfg.set_value("progress", "title", current_title())
	cfg.set_value("progress", "next_id", _next_id)
	cfg.set_value("progress", "nav_task_id", nav_task_id)
	cfg.set_value("tasks", "offers", _offers)
	cfg.set_value("tasks", "active", _active)
	cfg.set_value("tasks", "history", _history)
	cfg.save(_save_path)

func _load() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(_save_path) != OK:
		return
	points = int(cfg.get_value("progress", "points", 0))
	completed_count = int(cfg.get_value("progress", "completed_count", 0))
	_next_id = int(cfg.get_value("progress", "next_id", 1))
	nav_task_id = int(cfg.get_value("progress", "nav_task_id", -1))
	var offers: Variant = cfg.get_value("tasks", "offers", [])
	var active: Variant = cfg.get_value("tasks", "active", [])
	var history: Variant = cfg.get_value("tasks", "history", [])
	if offers is Array:
		_offers = offers
	if active is Array:
		_active = active
	if history is Array:
		_history = history
	if _find_active(nav_task_id).is_empty():
		nav_task_id = -1

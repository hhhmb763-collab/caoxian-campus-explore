class_name AudioManager
extends Node3D
## 音效与场景环境音管理器（v0.1.2 新增）。
##
## 职责：音效池播放（2D + 3D 位置音效）、载具循环音、按玩家位置/昼夜/天气/
## 驾驶状态判定场景环境音并平滑淡入淡出、master/sfx/ambient 三档音量+静音
## 持久化到 user://audio.cfg。音频文件全部程序化合成（assets/audio/，
## 生成脚本 generate_audio.py，许可自有），22050Hz 单声道 WAV。
##
## 集成方式（协调方在 main.gd 做，本文件不改 project.godot）：
##   var audio := AudioManager.new()
##   audio.name = "Audio"
##   add_child(audio)
##   audio.warm_up()  # 可选：预加载全部音效，避免首次播放卡顿
## 注意：已用 class_name AudioManager，不要再设同名 autoload（二选一，
## 设 autoload 时需去掉本文件 class_name）。
##
## 环境状态喂入（main 每帧或每 0.25s 调一次即可，内部 0.25s 判定一次区域）：
##   audio.set_environment(_effective_pos(), _weather.current, _hour,
##       "ebike" if driving else "")  # driving 取值 ""/ebike/car/helicopter
## 也可单独写变量：audio.player_position / audio.weather / audio.hour /
## audio.driving_kind。未喂坐标前默认按中央广场白天播环境音。
##
## 触发接口（player/vehicle/npc/hud 调用）：
##   audio.footstep("outdoor")        # surface: outdoor/indoor（别名见实现）
##   audio.ui_click() / audio.jump() / audio.land(1.0)
##   audio.vehicle_loop("ebike", true)   # kind: ebike/car/helicopter
##   audio.set_vehicle_speed("ebike", ratio)  # ratio 0..1 映射电机音高
##   audio.horn() / audio.bell() / audio.dialog() / audio.checkin()
##   audio.thunder() / audio.bird()
##   audio.play("bell", Vector3(...))    # 通用：带 Vector3 走 3D 位置音效池
##
## 音量接口（设置页接）：audio.master_volume / sfx_volume / ambient_volume
## （0..1，赋值即生效并持久化）、audio.muted、audio.toggle_mute()、
## audio.get_volume_state() -> Dictionary、信号 volume_changed。
##
## 3D 音效听者：无 AudioListener3D 时 Godot 默认用当前 Camera3D 作听者，
## 本项目第三/第一人称相机即听者，无需额外节点。
##
## 生命周期（v0.2.1 切后台黑屏/进程被杀恢复）：LifecycleManager 在
## PAUSED/FOCUS_OUT 调 suspend_for_background()、RESUMED/FOCUS_IN 调
## resume_from_background()。暂停时停掉一次性音效池、循环层（环境音/载具/
## 雨雪）stream_paused 冻结，_process 淡入淡出与 play() 一并冻结，防止
## 失焦（通知栏/分屏，SceneTree 未暂停）时后台继续出声或新起循环音；
## 恢复时只解冻循环层，增益目标由 _process 按当前环境重新淡入淡出收敛。
## 与 SceneTree.paused 的关系：官方文档 pausing_games 称暂停时音频节点
## 自动暂停、恢复自动继续，故整树暂停时本接口是双保险；失焦未暂停整树
## 时本接口是唯一防线。两接口幂等，重复调用返回 false 不重复动作。

signal volume_changed(master: float, sfx: float, ambient: float, muted: bool)
signal ambient_changed(zone: String)

const CFG_PATH := "user://audio.cfg"
const BUS_SFX := "SFX"
const BUS_AMBIENT := "Ambient"
const CAMPUS_JSON := "res://data/campus.json"
const AUDIO_DIR := "res://assets/audio/"
const WEATHERS := ["sunny", "cloudy", "rain", "snow", "storm"]
const POOL_2D_SIZE := 12
const POOL_3D_SIZE := 16
const ZONE_EVAL_INTERVAL := 0.25
const FADE_RATE := 1.8 # 环境层淡入淡出指数速率（约 1.5s 基本到位）

const SOUND_NAMES := [
	"footstep_outdoor", "footstep_indoor", "ui_click", "jump", "land",
	"horn", "thunder", "bird_chirp", "bell", "dialog", "checkin",
	"vehicle_ebike_loop", "vehicle_car_loop", "helicopter_loop",
	"rain_loop", "snow_wind_loop",
	"amb_plaza", "amb_playground", "amb_teaching", "amb_canteen",
	"amb_dorm", "amb_rain_eaves", "amb_night", "amb_vehicle_interior",
]
const LOOP_SOUNDS := [
	"vehicle_ebike_loop", "vehicle_car_loop", "helicopter_loop",
	"rain_loop", "snow_wind_loop",
	"amb_plaza", "amb_playground", "amb_teaching", "amb_canteen",
	"amb_dorm", "amb_rain_eaves", "amb_night", "amb_vehicle_interior",
]
const AMBIENT_LAYERS := [
	"amb_plaza", "amb_playground", "amb_teaching", "amb_canteen",
	"amb_dorm", "amb_rain_eaves", "amb_night", "amb_vehicle_interior",
	"rain_loop", "snow_wind_loop",
]
const VEHICLE_LOOPS := {
	"ebike": "vehicle_ebike_loop",
	"car": "vehicle_car_loop",
	"helicopter": "helicopter_loop",
}
const ALIASES := {
	"footstep": "footstep_outdoor", "click": "ui_click", "bird": "bird_chirp",
	"ebike_loop": "vehicle_ebike_loop", "car_loop": "vehicle_car_loop",
	"heli_loop": "helicopter_loop", "rain": "rain_loop",
	"snow_wind": "snow_wind_loop",
}
## 各音效基准增益 dB（文件已做峰值/RMS 归一化，这里只做听感配平）
const SOUND_GAIN_DB := {
	"footstep_outdoor": -4.0, "footstep_indoor": -4.0, "ui_click": -6.0,
	"jump": -5.0, "land": -2.0, "horn": -3.0, "thunder": 0.0,
	"bird_chirp": -7.0, "bell": -3.0, "dialog": -6.0, "checkin": -4.0,
	"vehicle_ebike_loop": -7.0, "vehicle_car_loop": -6.0,
	"helicopter_loop": -4.0,
}
## 3D 位置音效可闻距离 m（未列出的用默认值）
const SOUND_MAX_DISTANCE := {
	"bell": 240.0, "horn": 120.0, "thunder": 400.0, "bird_chirp": 60.0,
	"footstep_outdoor": 25.0, "footstep_indoor": 25.0,
}
const DEFAULT_MAX_DISTANCE := 80.0
const DEFAULT_UNIT_SIZE := 6.0

# ---------------------------------------------------------------- 音量（设置页接口）
var master_volume: float = 0.9:
	set(value):
		master_volume = clampf(value, 0.0, 1.0)
		_on_volume_changed()
var sfx_volume: float = 1.0:
	set(value):
		sfx_volume = clampf(value, 0.0, 1.0)
		_on_volume_changed()
var ambient_volume: float = 0.85:
	set(value):
		ambient_volume = clampf(value, 0.0, 1.0)
		_on_volume_changed()
var muted: bool = false:
	set(value):
		muted = value
		_on_volume_changed()

# ---------------------------------------------------------------- 环境状态输入
var player_position: Vector3 = Vector3(-46.0, 1.7, 58.0) # 默认中央广场
var weather: String = "sunny" # sunny/cloudy/rain/snow/storm（同 WeatherSystem）
var hour: float = 10.0 # 0..24，同 main._hour
var night_factor: float = -1.0 # >=0 时覆盖昼夜判定（0 白天 1 深夜），-1 按 hour 算
var driving_kind: String = "" # ""/ebike/car/helicopter
var indoor_override: int = -1 # -1 按 campus.json 自动判定，0 强制室外，1 强制室内
var ambient_enabled: bool = true

# ---------------------------------------------------------------- 环境判定结果（只读）
var current_zone: String = "" # plaza/playground/teaching/canteen/dorm/outdoor
var current_building: String = ""
var is_indoor: bool = false

var _streams: Dictionary = {} # name -> AudioStream（懒加载缓存）
var _pool_2d: Array[AudioStreamPlayer] = []
var _pool_3d: Array[AudioStreamPlayer3D] = []
var _pool_2d_cursor: int = 0
var _pool_3d_cursor: int = 0
var _ambient_players: Dictionary = {} # layer -> AudioStreamPlayer
var _ambient_gain: Dictionary = {} # layer -> float 当前线性增益
var _ambient_target: Dictionary = {} # layer -> float 目标线性增益
var _vehicle_players: Dictionary = {} # kind -> AudioStreamPlayer
var _vehicle_gain: Dictionary = {}
var _vehicle_target: Dictionary = {}
var _vehicle_pitch: Dictionary = {}
var _buildings: Array = []
var _areas: Array = []
var _zone_timer: float = 0.0
var _save_timer: float = -1.0
var _last_footstep_msec: int = 0
var _warned: Dictionary = {}
var _loading_cfg: bool = false
var _ready_done: bool = false
var _lifecycle_suspended: bool = false # 切后台/失焦冻结中（见 suspend_for_background）


func _ready() -> void:
	_ensure_bus(BUS_SFX)
	_ensure_bus(BUS_AMBIENT)
	_load_campus()
	_load_volumes()
	_apply_volumes()
	for i in POOL_2D_SIZE:
		var p := AudioStreamPlayer.new()
		p.bus = BUS_SFX
		add_child(p)
		_pool_2d.append(p)
	for i in POOL_3D_SIZE:
		var p3 := AudioStreamPlayer3D.new()
		p3.bus = BUS_SFX
		p3.unit_size = DEFAULT_UNIT_SIZE
		p3.max_distance = DEFAULT_MAX_DISTANCE
		add_child(p3)
		_pool_3d.append(p3)
	for layer: String in AMBIENT_LAYERS:
		var ap := AudioStreamPlayer.new()
		ap.bus = BUS_AMBIENT
		ap.volume_db = -80.0
		add_child(ap)
		_ambient_players[layer] = ap
		_ambient_gain[layer] = 0.0
		_ambient_target[layer] = 0.0
	for kind: String in VEHICLE_LOOPS:
		var vp := AudioStreamPlayer.new()
		vp.bus = BUS_SFX
		vp.volume_db = -80.0
		add_child(vp)
		_vehicle_players[kind] = vp
		_vehicle_gain[kind] = 0.0
		_vehicle_target[kind] = 0.0
		_vehicle_pitch[kind] = 1.0
	_ready_done = true
	_evaluate_zone()


func _process(delta: float) -> void:
	if _lifecycle_suspended:
		return # 后台/失焦冻结：不淡入淡出、不新起循环音，恢复后按目标增益收敛
	if _save_timer > 0.0:
		_save_timer -= delta
		if _save_timer <= 0.0:
			_save_volumes()
	_zone_timer -= delta
	if _zone_timer <= 0.0:
		_zone_timer = ZONE_EVAL_INTERVAL
		_evaluate_zone()
	var fade: float = 1.0 - exp(-delta * FADE_RATE)
	for layer: String in AMBIENT_LAYERS:
		var gain: float = lerpf(float(_ambient_gain[layer]),
				float(_ambient_target[layer]), fade)
		if gain < 0.0015 and float(_ambient_target[layer]) <= 0.0:
			gain = 0.0
		_ambient_gain[layer] = gain
		var ap: AudioStreamPlayer = _ambient_players[layer]
		if gain > 0.0:
			if not ap.playing:
				ap.stream = _get_stream(layer)
				ap.play()
			ap.volume_db = linear_to_db(maxf(gain, 0.0001))
		elif ap.playing:
			ap.stop()
	for kind: String in VEHICLE_LOOPS:
		var vgain: float = lerpf(float(_vehicle_gain[kind]),
				float(_vehicle_target[kind]), 1.0 - exp(-delta * 4.0))
		if vgain < 0.0015 and float(_vehicle_target[kind]) <= 0.0:
			vgain = 0.0
		_vehicle_gain[kind] = vgain
		var vp: AudioStreamPlayer = _vehicle_players[kind]
		if vgain > 0.0:
			if not vp.playing:
				vp.stream = _get_stream(str(VEHICLE_LOOPS[kind]))
				vp.play()
			vp.volume_db = float(SOUND_GAIN_DB.get(VEHICLE_LOOPS[kind], 0.0)) \
					+ linear_to_db(maxf(vgain, 0.0001))
			vp.pitch_scale = lerpf(vp.pitch_scale, float(_vehicle_pitch[kind]),
					1.0 - exp(-delta * 3.0))
		elif vp.playing:
			vp.stop()


# ---------------------------------------------------------------- 通用播放
## 播放音效。pos 为 Vector3 时走 3D 位置音效池（距离衰减），否则 2D 池。
## sound_name 见 SOUND_NAMES（另支持 ALIASES 别名）。未知名称返回 false。
func play(sound_name: String, pos: Variant = null, volume_db: float = 0.0,
		pitch: float = 1.0) -> bool:
	if _lifecycle_suspended:
		return false # 后台/失焦期间一次性音效直接丢弃，不排队到恢复时爆音
	var name := _canonical(sound_name)
	if name.is_empty():
		_warn_once("unknown:" + sound_name, "未知音效名: " + sound_name)
		return false
	var stream := _get_stream(name)
	if stream == null:
		return false
	var gain_db: float = float(SOUND_GAIN_DB.get(name, 0.0)) + volume_db
	if pos is Vector3:
		var p3 := _next_3d()
		p3.stream = stream
		p3.global_position = pos
		p3.volume_db = gain_db
		p3.pitch_scale = pitch
		p3.max_distance = float(SOUND_MAX_DISTANCE.get(name, DEFAULT_MAX_DISTANCE))
		p3.unit_size = DEFAULT_UNIT_SIZE if name != "bell" else 18.0
		p3.play()
	else:
		var p := _next_2d()
		p.stream = stream
		p.volume_db = gain_db
		p.pitch_scale = pitch
		p.play()
	return true


func play_at(sound_name: String, pos: Vector3, volume_db: float = 0.0,
		pitch: float = 1.0) -> bool:
	return play(sound_name, pos, volume_db, pitch)


## 预加载全部音效流（避免首次播放时加载卡顿），返回成功加载数量。
func warm_up() -> int:
	var ok := 0
	for sound_name: String in SOUND_NAMES:
		if _get_stream(sound_name) != null:
			ok += 1
	return ok


func stop_all_sfx() -> void:
	for p in _pool_2d:
		p.stop()
	for p3 in _pool_3d:
		p3.stop()
	for kind: String in VEHICLE_LOOPS:
		_vehicle_target[kind] = 0.0


# ---------------------------------------------------------------- 生命周期
## 切后台/失焦冻结（LifecycleManager 在 PAUSED/FOCUS_OUT 调用，幂等）。
## 一次性音效池直接 stop：脚步/雷声这类短音暂停后在恢复时续播只会
## 显得错位，不如丢弃；循环层（环境音/雨雪/载具）stream_paused 冻结
## 播放头，恢复后无缝续播且增益仍由 _process 淡入淡出收敛。
## 返回 true = 本次真正冻结；已冻结时返回 false。
func suspend_for_background() -> bool:
	if _lifecycle_suspended:
		return false
	_lifecycle_suspended = true
	for p in _pool_2d:
		p.stop()
	for p3 in _pool_3d:
		p3.stop()
	for layer: String in _ambient_players.keys():
		(_ambient_players[layer] as AudioStreamPlayer).stream_paused = true
	for kind: String in _vehicle_players.keys():
		(_vehicle_players[kind] as AudioStreamPlayer).stream_paused = true
	return true


## 回前台解冻（RESUMED/FOCUS_IN 调用，幂等）。只解 stream_paused，
## 不改任何目标增益/音量设置；_process 下一帧起按当前环境判定淡入淡出，
## 目标为 0 的层会被正常 stop，不会因为解冻而误响。
## 返回 true = 本次真正解冻；未冻结时返回 false。
func resume_from_background() -> bool:
	if not _lifecycle_suspended:
		return false
	_lifecycle_suspended = false
	for layer: String in _ambient_players.keys():
		(_ambient_players[layer] as AudioStreamPlayer).stream_paused = false
	for kind: String in _vehicle_players.keys():
		(_vehicle_players[kind] as AudioStreamPlayer).stream_paused = false
	return true


func is_lifecycle_suspended() -> bool:
	return _lifecycle_suspended


# ---------------------------------------------------------------- 触发接口
## 脚步声。surface: indoor/concrete/tile/wood -> 室内版；
## outdoor/grass/road/track/plaza -> 室外版。带 0.11s 节流防连发叠音。
func footstep(surface: String = "outdoor", pos: Variant = null) -> void:
	var now := Time.get_ticks_msec()
	if now - _last_footstep_msec < 110:
		return
	_last_footstep_msec = now
	var indoor_surfaces := ["indoor", "concrete", "tile", "wood", "floor"]
	var name := "footstep_indoor" if surface in indoor_surfaces \
			else "footstep_outdoor"
	play(name, pos, randf_range(-1.5, 0.0), randf_range(0.92, 1.08))


func ui_click() -> void:
	if not _lifecycle_suspended:
		play("ui_click", null, 0.0, randf_range(0.97, 1.03))
		return
	# 主界面/暂停菜单借 suspend 冻结环境音时 UI 点击仍要响（前台交互）；
	# 真后台时进程被系统挂起、不会有点击，故绕过冻结标志直接播池内短音。
	var stream := _get_stream("ui_click")
	if stream == null:
		return
	var player := _next_2d()
	player.stream = stream
	player.volume_db = float(SOUND_GAIN_DB.get("ui_click", 0.0))
	player.pitch_scale = randf_range(0.97, 1.03)
	player.play()


func jump() -> void:
	play("jump")


## 落地声，strength 约 0..1.5（落差越大越大声、音高略降）。
func land(strength: float = 1.0) -> void:
	var s := clampf(strength, 0.15, 1.5)
	play("land", null, lerpf(-7.0, 1.5, s / 1.5), lerpf(1.08, 0.9, s / 1.5))


func horn(pos: Variant = null) -> void:
	play("horn", pos)


## 上下课铃。pos 给教学楼方向坐标可做 3D 远近感，不给则全校可闻（2D）。
func bell(pos: Variant = null) -> void:
	play("bell", pos)


func dialog() -> void:
	play("dialog")


func checkin() -> void:
	play("checkin")


## 雷声。注意 WeatherSystem 现有自带程序化雷声，集成时二选一避免叠音：
## 要么 weather 侧关掉自带雷声改调 audio.thunder()，要么不要调本接口。
func thunder(pos: Variant = null) -> void:
	play("thunder", pos, 0.0, randf_range(0.92, 1.05))


func bird(pos: Variant = null) -> void:
	play("bird_chirp", pos, 0.0, randf_range(0.94, 1.1))


# ---------------------------------------------------------------- 载具循环
## 载具循环音开关。kind: ebike/car/helicopter（别名 bike/sedan/heli）。
## 开启时同步 driving_kind（环境音切车内层），关闭时若与当前驾驶一致则清空。
func vehicle_loop(kind: String, on: bool) -> bool:
	var k := _canonical_vehicle(kind)
	if k.is_empty():
		_warn_once("vehicle:" + kind, "未知载具种类: " + kind)
		return false
	_vehicle_target[k] = 1.0 if on else 0.0
	if on:
		driving_kind = k
		_evaluate_zone()
	elif driving_kind == k:
		driving_kind = ""
		_evaluate_zone()
	return true


## 直接设载具循环音高（0.5..2.2），随速度变化时平滑跟随。
func set_vehicle_pitch(kind: String, pitch: float) -> void:
	var k := _canonical_vehicle(kind)
	if not k.is_empty():
		_vehicle_pitch[k] = clampf(pitch, 0.5, 2.2)


## 按速度比 0..1 映射音高：电车电机/汽车引擎/直升机旋翼各自区间。
func set_vehicle_speed(kind: String, ratio: float) -> void:
	var k := _canonical_vehicle(kind)
	if k.is_empty():
		return
	var r := clampf(ratio, 0.0, 1.0)
	match k:
		"ebike":
			_vehicle_pitch[k] = lerpf(0.78, 1.55, r)
		"car":
			_vehicle_pitch[k] = lerpf(0.82, 1.95, r)
		"helicopter":
			_vehicle_pitch[k] = lerpf(0.92, 1.16, r)


# ---------------------------------------------------------------- 环境状态喂入
## main 一次喂齐环境状态（每帧或每 0.25s 均可）。
## driving 取值 ""/ebike/car/helicopter。
func set_environment(pos: Vector3, weather_name: String, hour_value: float,
		driving: String) -> void:
	player_position = pos
	set_weather(weather_name)
	hour = fposmod(hour_value, 24.0)
	driving_kind = _canonical_vehicle(driving) if not driving.is_empty() else ""


func set_player_position(pos: Vector3) -> void:
	player_position = pos


func set_weather(weather_name: String) -> void:
	if weather_name in WEATHERS:
		weather = weather_name
	else:
		_warn_once("weather:" + weather_name, "未知天气: " + weather_name)


func set_hour(hour_value: float) -> void:
	hour = fposmod(hour_value, 24.0)


func set_driving(kind: String) -> void:
	driving_kind = _canonical_vehicle(kind) if not kind.is_empty() else ""
	_evaluate_zone()


func set_ambient_enabled(enabled: bool) -> void:
	ambient_enabled = enabled
	_evaluate_zone()


## 判定某坐标所在区域（campus.json 建筑/场地矩形，建筑含高度判定）。
## 返回 {zone, building, building_type, indoor}，供 main 调试/复用。
func zone_at(pos: Vector3) -> Dictionary:
	if indoor_override != 0:
		for b: Dictionary in _buildings:
			var half_w: float = float(b.get("w", 0.0)) * 0.5
			var half_d: float = float(b.get("d", 0.0)) * 0.5
			var height: float = float(b.get("floors", 1)) \
					* float(b.get("floor_height", 3.6))
			if absf(pos.x - float(b.get("x", 0.0))) <= half_w \
					and absf(pos.z - float(b.get("z", 0.0))) <= half_d \
					and pos.y < height + 1.0:
				var btype := str(b.get("type", ""))
				var zone := "teaching"
				if btype == "canteen":
					zone = "canteen"
				elif btype == "dorm":
					zone = "dorm"
				return {"zone": zone, "building": str(b.get("name", "")),
						"building_type": btype, "indoor": true}
		if indoor_override == 1:
			return {"zone": "teaching", "building": "",
					"building_type": "", "indoor": true}
	for a: Dictionary in _areas:
		if absf(pos.x - float(a.get("x", 0.0))) <= float(a.get("w", 0.0)) * 0.5 \
				and absf(pos.z - float(a.get("z", 0.0))) <= float(a.get("d", 0.0)) * 0.5:
			var kind := str(a.get("kind", ""))
			var zone := "playground" if kind in ["track", "basketball"] else "plaza"
			return {"zone": zone, "building": str(a.get("name", "")),
					"building_type": kind, "indoor": false}
	return {"zone": "outdoor", "building": "", "building_type": "",
			"indoor": false}


# ---------------------------------------------------------------- 音量接口
func set_master_volume(value: float) -> void:
	master_volume = value


func set_sfx_volume(value: float) -> void:
	sfx_volume = value


func set_ambient_volume(value: float) -> void:
	ambient_volume = value


func set_muted(value: bool) -> void:
	muted = value


func toggle_mute() -> bool:
	muted = not muted
	return muted


## 设置页初始化用：{master, sfx, ambient, muted}，均为 0..1 / bool。
func get_volume_state() -> Dictionary:
	return {"master": master_volume, "sfx": sfx_volume,
			"ambient": ambient_volume, "muted": muted}


# ---------------------------------------------------------------- 内部实现
func _evaluate_zone() -> void:
	if not _ready_done:
		return
	var info := zone_at(player_position)
	var zone := str(info["zone"])
	is_indoor = bool(info["indoor"])
	current_building = str(info["building"])
	if zone != current_zone:
		current_zone = zone
		ambient_changed.emit(zone)
	for layer: String in AMBIENT_LAYERS:
		_ambient_target[layer] = 0.0
	if not ambient_enabled:
		return
	var night_f := _night_factor()
	var day_f := 1.0 - night_f
	var wet := weather in ["rain", "storm"]
	var snow := weather == "snow"
	if is_indoor:
		match zone:
			"canteen":
				_ambient_target["amb_canteen"] = 0.85 * lerpf(1.0, 0.45, night_f)
			"dorm":
				_ambient_target["amb_dorm"] = 0.85
			_:
				_ambient_target["amb_teaching"] = 0.85 * lerpf(1.0, 0.4, night_f)
		if wet: # 屋内听雨 + 屋檐滴水，室内人声略压低
			_ambient_target["amb_rain_eaves"] = 0.8 if weather == "rain" else 0.95
			for layer: String in ["amb_canteen", "amb_dorm", "amb_teaching"]:
				_ambient_target[layer] = float(_ambient_target[layer]) * 0.75
		elif snow: # 雪天室内：窗外风声闷响
			_ambient_target["snow_wind_loop"] = 0.16
	else:
		if zone == "playground":
			_ambient_target["amb_playground"] = 0.9 * day_f
		else: # plaza / outdoor 校园空地
			var plaza_gain := 0.8 * day_f
			if weather == "cloudy":
				plaza_gain *= 0.72
			_ambient_target["amb_plaza"] = plaza_gain
		_ambient_target["amb_night"] = 0.8 * night_f
		if wet: # 雨声盖过鸟鸣/操场声，虫鸣退场
			_ambient_target["rain_loop"] = 0.95 if weather == "rain" else 1.0
			_ambient_target["amb_plaza"] = float(_ambient_target["amb_plaza"]) * 0.12
			_ambient_target["amb_playground"] = \
					float(_ambient_target["amb_playground"]) * 0.18
			_ambient_target["amb_night"] = float(_ambient_target["amb_night"]) * 0.25
		elif snow:
			_ambient_target["snow_wind_loop"] = 0.85
			_ambient_target["amb_plaza"] = float(_ambient_target["amb_plaza"]) * 0.35
			_ambient_target["amb_playground"] = \
					float(_ambient_target["amb_playground"]) * 0.3
			_ambient_target["amb_night"] = float(_ambient_target["amb_night"]) * 0.4
	if not driving_kind.is_empty(): # 车内层 + 外界环境压低
		_ambient_target["amb_vehicle_interior"] = \
				0.45 if driving_kind == "helicopter" else 0.8
		for layer: String in AMBIENT_LAYERS:
			if layer != "amb_vehicle_interior":
				_ambient_target[layer] = float(_ambient_target[layer]) * 0.35


## 昼夜因子 0 白天 1 深夜：与 main 的 is_day(5.5..18.5) 对齐并平滑过渡。
func _night_factor() -> float:
	if night_factor >= 0.0:
		return clampf(night_factor, 0.0, 1.0)
	if hour >= 19.0 or hour < 5.0:
		return 1.0
	if hour >= 17.5:
		return smoothstep(17.5, 19.0, hour)
	if hour < 6.5:
		return 1.0 - smoothstep(5.0, 6.5, hour)
	return 0.0


func _canonical(sound_name: String) -> String:
	if sound_name in SOUND_NAMES:
		return sound_name
	return str(ALIASES.get(sound_name, ""))


func _canonical_vehicle(kind: String) -> String:
	match kind:
		"ebike", "bike", "electric", "scooter":
			return "ebike"
		"car", "sedan", "auto":
			return "car"
		"helicopter", "heli", "chopper":
			return "helicopter"
		_:
			return ""


func _get_stream(sound_name: String) -> AudioStream:
	if _streams.has(sound_name):
		return _streams[sound_name]
	var path := AUDIO_DIR + sound_name + ".wav"
	var stream := load(path) as AudioStream
	if stream == null:
		_warn_once("load:" + sound_name, "音效加载失败: " + path)
		return null
	if sound_name in LOOP_SOUNDS and stream is AudioStreamWAV:
		# 文件内嵌 smpl 循环点 + 运行时显式设置双保险（导入设置被改也不丢循环）
		var wav := stream as AudioStreamWAV
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = int(wav.get_length() * float(wav.mix_rate))
	_streams[sound_name] = stream
	return stream


func _next_2d() -> AudioStreamPlayer:
	for p in _pool_2d:
		if not p.playing:
			return p
	_pool_2d_cursor = (_pool_2d_cursor + 1) % _pool_2d.size()
	return _pool_2d[_pool_2d_cursor] # 全忙时轮转抢占最旧一轮


func _next_3d() -> AudioStreamPlayer3D:
	for p3 in _pool_3d:
		if not p3.playing:
			return p3
	_pool_3d_cursor = (_pool_3d_cursor + 1) % _pool_3d.size()
	return _pool_3d[_pool_3d_cursor]


func _ensure_bus(bus_name: String) -> void:
	if AudioServer.get_bus_index(bus_name) >= 0:
		return
	AudioServer.add_bus()
	var idx := AudioServer.bus_count - 1
	AudioServer.set_bus_name(idx, bus_name)
	AudioServer.set_bus_send(idx, "Master")


func _apply_bus(bus_name: String, value: float, force_mute: bool = false) -> void:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx < 0:
		return
	AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(value, 0.0001)))
	AudioServer.set_bus_mute(idx, force_mute or value <= 0.001)


func _apply_volumes() -> void:
	_apply_bus("Master", master_volume, muted)
	_apply_bus(BUS_SFX, sfx_volume)
	_apply_bus(BUS_AMBIENT, ambient_volume)


func _on_volume_changed() -> void:
	if _loading_cfg:
		return
	_apply_volumes()
	volume_changed.emit(master_volume, sfx_volume, ambient_volume, muted)
	_save_timer = 0.35 # 滑杆拖动防抖落盘


func _load_volumes() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CFG_PATH) != OK:
		return
	_loading_cfg = true
	master_volume = float(cfg.get_value("audio", "master_volume",
			cfg.get_value("audio", "master", master_volume)))
	sfx_volume = float(cfg.get_value("audio", "sfx_volume",
			cfg.get_value("audio", "sfx", sfx_volume)))
	ambient_volume = float(cfg.get_value("audio", "ambient_volume",
			cfg.get_value("audio", "ambient", ambient_volume)))
	muted = bool(cfg.get_value("audio", "muted", muted))
	_loading_cfg = false


func _save_volumes() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("audio", "master_volume", master_volume)
	cfg.set_value("audio", "sfx_volume", sfx_volume)
	cfg.set_value("audio", "ambient_volume", ambient_volume)
	cfg.set_value("audio", "muted", muted)
	if cfg.save(CFG_PATH) != OK:
		_warn_once("save", "音量配置保存失败: " + CFG_PATH)


func _load_campus() -> void:
	var text := FileAccess.get_file_as_string(CAMPUS_JSON)
	if text.is_empty():
		_warn_once("campus", "campus.json 读取失败，环境音按室外广场判定")
		return
	var data: Variant = JSON.parse_string(text)
	if data is Dictionary:
		_buildings = (data as Dictionary).get("buildings", [])
		_areas = (data as Dictionary).get("areas", [])


func _warn_once(key: String, message: String) -> void:
	if _warned.has(key):
		return
	_warned[key] = true
	push_warning("[AudioManager] " + message)

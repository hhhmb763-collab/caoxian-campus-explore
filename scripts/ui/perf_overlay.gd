class_name PerfOverlay
extends CanvasLayer
## FPS 性能悬浮窗：默认关，F3 或设置开关切换，状态持久化（GameSettings.perf_overlay）。
## 显示 FPS/平均帧时间/1% low、帧率档位、画质档位、渲染缩放、draw calls、节点数、
## 纹理/缓冲显存、GPU 名称、玩家坐标（MEMORY_STATIC 在 release 恒 0 不用）。0.5s 刷新一次，半透明小窗放右上角不挡摇杆。

var _label: Label
var _player: Node3D
var _settings: GameSettings
var _accum := 0.0
var _frame_ms: Array[float] = []
var _thermal_label: String = "未知"
var _thermal_accum: float = 99.0 # 首刷即采，之后 5 秒一采（Java 调用不高频）

# CR-20 UI 在 _init 建(与其余面板一致),bind 在 add_child 前后调用都安全
func _init() -> void:
	layer = 10
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.position = Vector2(196, 64) # CR-07 移至小地图右侧/位置名下方,避开右上对话按钮与设置/地图钮
	panel.size = Vector2(296, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0.45)
	style.corner_radius_top_left = 10
	style.corner_radius_top_right = 10
	style.corner_radius_bottom_left = 10
	style.corner_radius_bottom_right = 10
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	panel.add_theme_stylebox_override("panel", style)
	add_child(panel)
	_label = Label.new()
	_label.add_theme_font_override("font", WB.system_font())
	_label.add_theme_font_size_override("font_size", 15)
	_label.add_theme_color_override("font_color", Color(0.85, 1.0, 0.85))
	panel.add_child(_label)
	visible = false

func bind(player: Node3D, settings: GameSettings) -> void:
	_player = player
	_settings = settings
	_frame_ms.clear() # CR-20 bind/重开清旧样本
	visible = settings.perf_overlay if settings != null else false # CR-20 settings 判空

func toggle() -> void:
	visible = not visible
	_frame_ms.clear() # CR-20 显示时清样本,不混入隐藏前旧帧
	_accum = 0.0
	if _settings != null:
		_settings.perf_overlay = visible
		_settings.save_settings()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_F3:
		toggle()

func _process(delta: float) -> void:
	if not visible:
		if not _frame_ms.is_empty():
			_frame_ms.clear() # CR-20 隐藏期间不采样且清样本
		return
	_frame_ms.append(delta * 1000.0)
	if _frame_ms.size() > 300:
		_frame_ms.pop_front()
	_accum += delta
	if _accum < 0.5:
		return
	_accum = 0.0
	var avg := 0.0
	for v in _frame_ms:
		avg += v
	avg = avg / maxf(1.0, float(_frame_ms.size()))
	var sorted := _frame_ms.duplicate()
	sorted.sort()
	var low_idx := clampi(int(sorted.size() * 0.99), 0, maxi(0, sorted.size() - 1))
	var low_ms: float = sorted[low_idx] if not sorted.is_empty() else 0.0
	var fps_tier := _settings.fps if _settings != null else Engine.max_fps
	var quality := _settings.quality_label() if _settings != null else "-"
	var scale := get_viewport().scaling_3d_scale
	var pos := _player.global_position if _player != null else Vector3.ZERO
	# 自动档调节状态与热状态（plan：调节范围与当前参数性能窗可见）；
	# 热状态走 DeviceProfile（安卓 PowerManager，桌面未知），0.5s 刷新同频
	var auto_line := ""
	if _settings != null and _settings.quality_mode == 3:
		auto_line = "\n" + _settings.auto_quality_status()
	_thermal_accum += 0.5
	if _thermal_accum >= 5.0:
		_thermal_accum = 0.0
		_thermal_label = DeviceProfile.thermal_label(DeviceProfile.thermal_status())
	var thermal := _thermal_label
	_label.text = "FPS %d  帧时间 %.1fms  1%%low %.0ffps\n档位 %d帧 / 画质%s / 缩放%.2f%s\nDrawCalls %d  对象 %d  节点 %d\n纹理显存 %.0fMB  缓冲显存 %.0fMB · 热状态%s\nGPU %s\n坐标 (%.0f, %.0f, %.0f)" % [
		Engine.get_frames_per_second(), avg, 1000.0 / maxf(low_ms, 0.01),
		fps_tier, quality, scale, auto_line,
		int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)),
		get_tree().get_node_count(),
		Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0,
		Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0,
		thermal,
		RenderingServer.get_video_adapter_name(),
		pos.x, pos.y, pos.z,
	]

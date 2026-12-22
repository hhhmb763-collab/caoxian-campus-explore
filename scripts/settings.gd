class_name GameSettings
extends RefCounted
## 游戏设置：帧率档位 30/45/60/90/120（默认 60）、性能分档低/中/高（默认中）。
## 物理 tick 固定 60 不随帧率变，靠物理插值保证高刷平滑。选择持久化到 user://settings.cfg。
## 设置界面在 M3 集成时接入 HUD，本模块提供数据与应用逻辑。

const FPS_TIERS := [30, 45, 60, 90, 120]
const QUALITY_NAMES := ["低", "中", "高"]
const RENDER_SCALES := [0.6, 0.8, 1.0]
const NPC_COUNTS := [12, 25, 40]
const SAVE_PATH := "user://settings.cfg"

var fps: int = 60
var quality: int = 1 # 0低 1中 2高
var perf_overlay: bool = false # FPS 性能悬浮窗，默认关

func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) == OK:
		fps = int(cfg.get_value("display", "fps", 60))
		quality = clampi(int(cfg.get_value("display", "quality", 1)), 0, 2)
		perf_overlay = bool(cfg.get_value("display", "perf_overlay", false))
	if not FPS_TIERS.has(fps):
		fps = 60

func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("display", "fps", fps)
	cfg.set_value("display", "quality", quality)
	cfg.set_value("display", "perf_overlay", perf_overlay)
	cfg.save(SAVE_PATH)

func set_fps(value: int) -> void:
	if FPS_TIERS.has(value):
		fps = value
		Engine.max_fps = fps
		save_settings()

func set_quality(value: int, viewport: Viewport) -> void:
	quality = clampi(value, 0, 2)
	apply(viewport)
	save_settings()

func apply(viewport: Viewport) -> void:
	Engine.max_fps = fps
	Engine.physics_ticks_per_second = 60
	if viewport != null:
		viewport.scaling_3d_scale = RENDER_SCALES[quality]

func npc_count() -> int:
	return NPC_COUNTS[quality]

func shadows_enabled() -> bool:
	return quality > 0

## 屏幕刷新率提示：120 档仅在 120Hz 屏 + 高性能芯片上有意义，且发热耗电更高。
static func refresh_rate_hint() -> String:
	var rate := DisplayServer.screen_get_refresh_rate()
	if rate <= 0.0:
		return "屏幕刷新率未知；90/120 档需高刷屏才有效，且更发热耗电"
	return "屏幕刷新率约 %dHz；帧率档位超过刷新率无额外效果，90/120 档更发热耗电" % int(round(rate))

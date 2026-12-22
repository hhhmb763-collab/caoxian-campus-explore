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
var quality_auto: bool = true # 画质自动（按 GPU 推荐）；手动选低/中/高后关闭自动

func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) == OK:
		fps = int(cfg.get_value("display", "fps", 60))
		quality = clampi(int(cfg.get_value("display", "quality", 1)), 0, 2)
		perf_overlay = bool(cfg.get_value("display", "perf_overlay", false))
		quality_auto = bool(cfg.get_value("display", "quality_auto", true))
	if not FPS_TIERS.has(fps):
		fps = 60

func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("display", "fps", fps)
	cfg.set_value("display", "quality", quality)
	cfg.set_value("display", "perf_overlay", perf_overlay)
	cfg.set_value("display", "quality_auto", quality_auto)
	cfg.save(SAVE_PATH)

func set_fps(value: int) -> void:
	if FPS_TIERS.has(value):
		fps = value
		Engine.max_fps = fps
		save_settings()

## 手动选档（0低/1中/2高）即时生效并关闭自动；value=-1 表示切回自动。
func set_quality(value: int, viewport: Viewport) -> void:
	if value < 0:
		quality_auto = true
	else:
		quality = clampi(value, 0, 2)
		quality_auto = false
	apply(viewport)
	save_settings()

## 按 GPU 名称推荐档位：骁龙 Adreno 7xx/8xx、天玑 Immortalis/Mali-G7x 为高；
## Adreno 6xx、Mali-G5x/G6x 为中；其余为低。运行时帧时间自适应缩放再兜底。
static func recommended_quality() -> int:
	var gpu := RenderingServer.get_video_adapter_name().to_lower()
	if "adreno (tm) 7" in gpu or "adreno (tm) 8" in gpu or "adreno 7" in gpu or "adreno 8" in gpu \
			or "immortalis" in gpu or "mali-g7" in gpu:
		return 2
	if "adreno" in gpu or "mali-g6" in gpu or "mali-g5" in gpu:
		return 1
	return 0

func effective_quality() -> int:
	return recommended_quality() if quality_auto else quality

## 树木密度系数与可见距离（M4 绿化按此生成/裁剪）
func tree_density() -> float:
	return [0.5, 0.8, 1.0][effective_quality()]

func visibility_range() -> float:
	return [260.0, 420.0, 700.0][effective_quality()]

func apply(viewport: Viewport) -> void:
	Engine.max_fps = fps
	Engine.physics_ticks_per_second = 60
	if viewport != null:
		viewport.scaling_3d_scale = RENDER_SCALES[effective_quality()]
		viewport.msaa_3d = Viewport.MSAA_2X if effective_quality() == 2 else Viewport.MSAA_DISABLED

func npc_count() -> int:
	return NPC_COUNTS[effective_quality()]

func shadows_enabled() -> bool:
	return effective_quality() > 0

## 屏幕刷新率提示：120 档仅在 120Hz 屏 + 高性能芯片上有意义，且发热耗电更高。
static func refresh_rate_hint() -> String:
	var rate := DisplayServer.screen_get_refresh_rate()
	if rate <= 0.0:
		return "屏幕刷新率未知；90/120 档需高刷屏才有效，且更发热耗电"
	return "屏幕刷新率约 %dHz；帧率档位超过刷新率无额外效果，90/120 档更发热耗电" % int(round(rate))

class_name DeviceProfile
extends RefCounted
## 设备识别模块（半写实 plan 第十章双平台适配）：统一采集 GPU 厂商/型号、
## CPU 核数、SoC、Vulkan/GLES 版本与渲染器、内存、分辨率/刷新率、热状态，
## 供画质推荐（settings.gd）/兼容性诊断（compatibility_diagnostics.gd）/
## 性能悬浮窗与自动画质共用，禁止各处再散采一份。
##
## 原则（plan 定版）：不以 SoC 型号推断 GPU 性能，只认实际 GPU 名/驱动/
## 帧时采样；未知 GPU 保守档；任一字段取不到记空串/-1（报告显示「未知」），
## 绝不编造型号、绝不影响启动；不假设骁龙 Adreno 与天玑 Mali 特性一致。
##
## 接口（全部 static）：
## - collect(force_refresh=false) -> Dictionary：硬件字段进程内缓存，
##   内存可用量/刷新率/热状态每次调用刷新（见字段表注释）。
## - thermal_status() -> int：安卓 PowerManager 热状态 0~6，-1 未知
##   （桌面/接口不可用）。自动画质每数秒轮询此函数，勿高频调用。
## - gpu_family_of(gpu_name, vendor) -> String：adreno/mali/immortalis/
##   xclipse/powervr/maleoon/apple/intel/nvidia/amd/software/unknown。
## - gpu_tier_of(gpu_name) -> int：-1 未知/0 低/1 中/2 高（名称分档，
##   只作自动档起点与推荐，实际升降由帧时采样裁决）。
## - texture_format_support(profile={}) -> Dictionary：ASTC/ETC2 支持
##   判断与导入策略（见该函数注释：Godot 无运行时格式查询官方 API，
##   结论分「保证/推断/未知」三级，不冒充实测）。
## - summary_text(profile={}) -> String：一行设备摘要（日志/诊断用）。
##
## 数据来源（本地官方文档 godot-docs 4.5，4.4 同名 API 均存在）：
## - RenderingServer.get_video_adapter_name/vendor/api_version/type、
##   get_current_rendering_method/driver_name（实际生效值，含 Vulkan
##   回退 OpenGL 的结果）；api_version 形如 Vulkan "1.3.0"、
##   OpenGL "OpenGL ES 3.2 V@..."，据此解析 vulkan/gles 版本字段。
## - OS.get_model_name/get_processor_count/get_processor_name（安卓恒空，
##   文档明说）/get_memory_info（physical/free/available 字节，未知 -1）/
##   get_name/get_version/get_version_alias/get_distribution_name。
## - DisplayServer.screen_get_size/screen_get_refresh_rate（失败 -1）。
## - 安卓公开接口经官方 JavaClassWrapper + AndroidRuntime 单例
##   （tutorials/platform/android/javaclasswrapper_and_androidruntimeplugin）：
##   android.os.Build 的 MODEL/MANUFACTURER/BRAND/DEVICE/HARDWARE/BOARD/
##   SOC_MANUFACTURER/SOC_MODEL（API 31+，本项目 minSdk 31）、
##   Build$VERSION 的 SDK_INT/RELEASE、PowerManager.getCurrentThermalStatus
##   （API 29+，0 无/1 轻/2 中/3 重/4 危急/5 紧急/6 关机）。
##   全程 Engine.get_singleton 动态取 + get_exception 检查，桌面/异常
##   一律回退未知（与 main.gd 相册写入、update_checker 安装器同一模式）。

const UNKNOWN := "未知"
## 热状态标签（PowerManager THERMAL_STATUS_*），下标即状态值
const THERMAL_LABELS: Array[String] = ["无", "轻微", "中等", "严重", "危急", "紧急", "关机"]
const THERMAL_UNKNOWN := -1

static var _cache: Dictionary = {} # 硬件静态字段缓存（进程内）

## 采集设备信息。字段：
## platform/os_name/os_version_alias/os_version/distribution/android_sdk(-1未知)/
## device_model/manufacturer/brand/device_codename/hardware/board/
## soc_manufacturer/soc_model（安卓 Build，取不到空串）/
## cpu_name（安卓恒空）/cpu_cores/gpu_name/gpu_vendor/gpu_api_version/
## gpu_type（RenderingDevice.DeviceType int）/gpu_family/gpu_tier/
## memory_physical_bytes/memory_available_bytes/memory_free_bytes/
## screen_width/screen_height/window_width/window_height/refresh_rate(-1未知)/
## requested_method/rendering_method/rendering_driver/
## vulkan_version/gles_version（按实际驱动解析，非当前驱动为空串）/
## thermal_status/thermal_label
static func collect(force_refresh: bool = false) -> Dictionary:
	if force_refresh or _cache.is_empty():
		_cache = _collect_static()
	var info := _cache.duplicate()
	# 动态字段每次刷新：可用内存/刷新率/热状态随运行变化，不进缓存
	var mem := OS.get_memory_info()
	info["memory_physical_bytes"] = int(mem.get("physical", -1))
	info["memory_available_bytes"] = int(mem.get("available", -1))
	info["memory_free_bytes"] = int(mem.get("free", -1))
	var rate := DisplayServer.screen_get_refresh_rate()
	# Xvfb/虚拟显示可能返回 NaN/无穷，比较恒假会漏过范围检查，须先判有限
	info["refresh_rate"] = rate if is_finite(rate) and rate >= 20.0 \
		and rate <= 360.0 else -1.0
	var screen := DisplayServer.screen_get_size()
	info["screen_width"] = screen.x
	info["screen_height"] = screen.y
	var window := DisplayServer.window_get_size()
	info["window_width"] = window.x
	info["window_height"] = window.y
	var thermal := thermal_status()
	info["thermal_status"] = thermal
	info["thermal_label"] = thermal_label(thermal)
	return info

static func _collect_static() -> Dictionary:
	var gpu := RenderingServer.get_video_adapter_name().strip_edges()
	var vendor := RenderingServer.get_video_adapter_vendor().strip_edges()
	var api_version := RenderingServer.get_video_adapter_api_version().strip_edges()
	var method := RenderingServer.get_current_rendering_method()
	var driver := RenderingServer.get_current_rendering_driver_name()
	var android := _collect_android_build()
	var model := _clean_model(OS.get_model_name())
	if model.is_empty():
		model = str(android.get("device_model", ""))
	return {
		"platform": OS.get_name(),
		"os_name": OS.get_name(),
		"os_version_alias": OS.get_version_alias().strip_edges(),
		"os_version": OS.get_version().strip_edges(),
		"distribution": OS.get_distribution_name().strip_edges(),
		"android_sdk": int(android.get("android_sdk", -1)),
		"device_model": model,
		"manufacturer": str(android.get("manufacturer", "")),
		"brand": str(android.get("brand", "")),
		"device_codename": str(android.get("device_codename", "")),
		"hardware": str(android.get("hardware", "")),
		"board": str(android.get("board", "")),
		"soc_manufacturer": str(android.get("soc_manufacturer", "")),
		"soc_model": str(android.get("soc_model", "")),
		"cpu_name": OS.get_processor_name().strip_edges(),
		"cpu_cores": OS.get_processor_count(),
		"gpu_name": gpu,
		"gpu_vendor": vendor,
		"gpu_api_version": api_version,
		"gpu_type": int(RenderingServer.get_video_adapter_type()),
		"gpu_family": gpu_family_of(gpu, vendor),
		"gpu_tier": gpu_tier_of(gpu),
		"requested_method": str(ProjectSettings.get_setting_with_override(
			"rendering/renderer/rendering_method")).strip_edges(),
		"rendering_method": method,
		"rendering_driver": driver,
		"vulkan_version": api_version if driver == "vulkan" else "",
		"gles_version": _parse_gles_version(api_version) \
			if driver.begins_with("opengl") else "",
	}

## 安卓 Build 字段（公开 API）。非安卓/单例缺失/Java 异常一律空字典，
## 调用方字段回退未知；"unknown" 占位值（部分 OEM 的 SOC_MODEL）过滤。
static func _collect_android_build() -> Dictionary:
	var out := {}
	if not OS.has_feature("android"):
		return out
	var wrapper: Variant = Engine.get_singleton("JavaClassWrapper")
	if wrapper == null:
		return out
	var build: Variant = wrapper.wrap("android.os.Build")
	if build == null or wrapper.get_exception() != null:
		return out
	var fields := {
		"device_model": "MODEL", "manufacturer": "MANUFACTURER",
		"brand": "BRAND", "device_codename": "DEVICE",
		"hardware": "HARDWARE", "board": "BOARD",
		"soc_manufacturer": "SOC_MANUFACTURER", "soc_model": "SOC_MODEL",
	}
	for key: String in fields:
		var value: Variant = build.get(str(fields[key]))
		if wrapper.get_exception() != null:
			continue # 该字段不可用（如旧系统无 SOC_*），记未知不中断其余字段
		var text := str(value).strip_edges() if value != null else ""
		out[key] = "" if text.to_lower() == "unknown" else text
	var version: Variant = wrapper.wrap("android.os.Build$VERSION")
	if version != null and wrapper.get_exception() == null:
		var sdk: Variant = version.get("SDK_INT")
		if wrapper.get_exception() == null and sdk != null:
			out["android_sdk"] = int(sdk)
	return out

## 热状态 0~6（PowerManager.getCurrentThermalStatus，API 29+），
## -1 未知：非安卓、无单例、Java 异常、返回值越界全部记未知，
## 自动画质对未知按「不升档也不因热降档」保守处理（见 auto_quality.gd）。
static func thermal_status() -> int:
	if not OS.has_feature("android"):
		return THERMAL_UNKNOWN
	var runtime: Variant = Engine.get_singleton("AndroidRuntime")
	var wrapper: Variant = Engine.get_singleton("JavaClassWrapper")
	if runtime == null or wrapper == null:
		return THERMAL_UNKNOWN
	var context: Variant = runtime.getApplicationContext()
	if context == null or wrapper.get_exception() != null:
		return THERMAL_UNKNOWN
	# Context.POWER_SERVICE = "power"（公开常量值，避免再 wrap Context 类）
	var power: Variant = context.getSystemService("power")
	if power == null or wrapper.get_exception() != null:
		return THERMAL_UNKNOWN
	var status: Variant = power.getCurrentThermalStatus()
	if wrapper.get_exception() != null or status == null:
		return THERMAL_UNKNOWN
	var value := int(status)
	return value if value >= 0 and value <= 6 else THERMAL_UNKNOWN

static func thermal_label(status: int) -> String:
	return THERMAL_LABELS[status] if status >= 0 and status <= 6 else UNKNOWN

## GPU 家族归类（双平台参数分档依据，不推断性能）：
## 骁龙=adreno、天玑=mali/immortalis；其余安卓 GPU 与桌面一并归类。
static func gpu_family_of(gpu_name: String, vendor: String = "") -> String:
	var gpu := (gpu_name + " " + vendor).to_lower()
	if "llvmpipe" in gpu or "swiftshader" in gpu or "software" in gpu:
		return "software"
	if "immortalis" in gpu:
		return "immortalis"
	if "adreno" in gpu:
		return "adreno"
	if "mali" in gpu:
		return "mali"
	if "xclipse" in gpu:
		return "xclipse"
	if "powervr" in gpu or "power vr" in gpu:
		return "powervr"
	if "maleoon" in gpu:
		return "maleoon"
	if "apple" in gpu:
		return "apple"
	if "nvidia" in gpu or "geforce" in gpu or "rtx" in gpu:
		return "nvidia"
	if "radeon" in gpu or "amd" in gpu:
		return "amd"
	if "intel" in gpu or "iris" in gpu or "uhd graphics" in gpu:
		return "intel"
	return "unknown"

## GPU 名称分档：2 高（Adreno 7/8 系、Immortalis、Mali-G7x/G9x、
## Xclipse 9xx、桌面独显/Apple M）、1 中（Adreno 4/5/6 系、Mali-G4x/
## G5x/G6x、Xclipse/PowerVR/Maleoon/核显）、0 低（Adreno 3 系、Mali-T/
## G3x、SGX、软件渲染）、-1 未知（空/无法识别）。
## 新 GPU 未收录落未知：自动档中档起步、帧时采样再升降，不冒充高档。
static func gpu_tier_of(gpu_name: String) -> int:
	var gpu := gpu_name.to_lower().replace("(tm)", "").replace("  ", " ").strip_edges()
	if gpu.is_empty() or gpu == "unknown":
		return -1
	if "immortalis" in gpu or "mali-g7" in gpu or "mali-g9" in gpu \
			or "adreno 7" in gpu or "adreno 8" in gpu or "xclipse 9" in gpu \
			or "geforce" in gpu or "rtx" in gpu or "radeon rx" in gpu \
			or "apple m" in gpu:
		return 2
	if "adreno 3" in gpu or "mali-t" in gpu or "mali-g3" in gpu \
			or "sgx" in gpu or "llvmpipe" in gpu or "swiftshader" in gpu:
		return 0
	if "adreno" in gpu or "mali-g5" in gpu or "mali-g6" in gpu \
			or "mali-g4" in gpu or "xclipse" in gpu or "powervr" in gpu \
			or "maleoon" in gpu or "apple" in gpu or "iris" in gpu \
			or "uhd" in gpu or "radeon" in gpu or "intel" in gpu:
		return 1
	return -1

## ASTC/ETC2 支持判断与导入策略。事实边界（官方文档）：
## - Godot 无 GDScript 运行时纹理格式查询 API，格式在导入期定死：
##   compress/mode=2（VRAM 压缩）+ import_etc2_astc=true 时，安卓
##   etc2.ctex 内含单一格式——high_quality=false 为 ETC2、true 为
##   ASTC 4×4（importing_images.rst：ASTC 仅 Mobile/Forward+，
##   Compatibility 下 high_quality 恒视为关）；双 APK 共用同一份
##   导入产物，运行时无法按设备换格式。
## - ETC2 是 OpenGL ES 3.0 核心格式，标准版（Compatibility GLES3）
##   保证可用；Vulkan 侧 ETC2/ASTC 均为可选 feature，无官方接口
##   可查，只能按 GPU 家族推断（Adreno 5xx+/Mali-G5x+ 世代普遍
##   支持 ASTC LDR，但不保证每台驱动都暴露）。
## 故策略（不丢图优先）：细节/法线贴图若启用 VRAM 压缩，只用
## ETC2（双变体同图）；ASTC 仅在未来 CI 按变体分别导入、且有
## 真机矩阵验证后才考虑给 HQ 版。当前仓库贴图为无损导入
## （CR-86 后果），小批量 ETC2 导入验证结果见 IMPLEMENTED.md。
## 返回 {etc2: guaranteed/likely/unknown, astc: likely/unknown,
## strategy: String, note: String}。
static func texture_format_support(profile: Dictionary = {}) -> Dictionary:
	var info := profile if not profile.is_empty() else collect()
	var driver := str(info.get("rendering_driver", ""))
	var family := str(info.get("gpu_family", "unknown"))
	var tier := int(info.get("gpu_tier", -1))
	var etc2 := "unknown"
	if driver.begins_with("opengl"):
		etc2 = "guaranteed" # GLES3 核心格式
	elif driver == "vulkan" and family in ["adreno", "mali", "immortalis",
			"xclipse", "powervr", "maleoon"]:
		etc2 = "likely"
	var astc := "unknown"
	if family in ["adreno", "mali", "immortalis", "xclipse"] and tier >= 1:
		astc = "likely" # 推断，非实测：无官方运行时查询接口
	return {
		"etc2": etc2,
		"astc": astc,
		"strategy": "etc2_universal",
		"note": "ETC2 双变体通用（标准版 GLES3 核心保证）；ASTC 仅推断" \
			+ "支持、无运行时查询接口且双包共用导入产物，不启用以防丢图",
	}

## 一行摘要：型号/SoC/GPU/内存/渲染器/热状态，日志与诊断共用。
static func summary_text(profile: Dictionary = {}) -> String:
	var info := profile if not profile.is_empty() else collect()
	var soc := " ".join([str(info.get("soc_manufacturer", "")),
		str(info.get("soc_model", ""))]).strip_edges()
	var mem_gb := float(int(info.get("memory_physical_bytes", -1))) / 1073741824.0
	return "%s · SoC %s · GPU %s（%s）· %s核 · 内存%s · %s/%s · 热%s" % [
		_or_unknown(str(info.get("device_model", ""))),
		_or_unknown(soc),
		_or_unknown(str(info.get("gpu_name", ""))),
		str(info.get("gpu_family", "unknown")),
		str(int(info.get("cpu_cores", 0))) if int(info.get("cpu_cores", 0)) > 0 else UNKNOWN,
		"约%.1fGB" % mem_gb if mem_gb > 0.0 else UNKNOWN,
		_or_unknown(str(info.get("rendering_method", ""))),
		_or_unknown(str(info.get("rendering_driver", ""))),
		str(info.get("thermal_label", UNKNOWN)),
	]

static func _clean_model(model: String) -> String:
	var m := model.strip_edges()
	return "" if m == "GenericDevice" else m # 文档：不支持平台返回此占位

## api_version 形如 "OpenGL ES 3.2 V@0676.0" / "3.3.0 NVIDIA ..."，
## 提取 "ES x.y" 或首个版本号；解析不到返回原文（不编造）。
static func _parse_gles_version(api_version: String) -> String:
	var text := api_version.strip_edges()
	if text.is_empty():
		return ""
	var es_at := text.find("ES ")
	if es_at >= 0:
		var rest := text.substr(es_at + 3).strip_edges()
		var token := rest.split(" ")[0] if not rest.is_empty() else ""
		if not token.is_empty():
			return "OpenGL ES " + token
	return text

static func _or_unknown(s: String) -> String:
	return s if not s.strip_edges().is_empty() else UNKNOWN

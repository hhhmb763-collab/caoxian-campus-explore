class_name CompatibilityDiagnostics
extends RefCounted
## 兼容性诊断：采集本机型号/系统/GPU/内存/刷新率/变体渲染器/帧率画质，
## 给出标准版 vs 高画质版、推荐画质档与帧率档的启发式结论，并生成可复制/
## 可上报的纯文本报告。设置页「兼容性诊断」区调用（settings_panel.gd）。
##
## 接口（全部 static，无需实例化、不改任何设置、不自动降级）：
## - collect(settings = null) -> Dictionary：采集原始字段（见下方键名），
##   settings 为 GameSettings（可空；为空时帧率档取 Engine.max_fps、
##   画质档记未知）。取不到的字段如实记空串/-1，报告里显示「未知」。
## - recommendation(info) -> Dictionary：只依据 info 字段推导结论
##   {conclusion, variant, quality_mode, quality_label, fps_tier,
##    reasons: Array[String], disclaimer}，便于单测/复用。
## - report_text(info = {}, settings = null) -> String：完整报告文本；
##   info 为空时先 collect(settings)。长度控制在日志中心单条上限
##   （log_center.gd MAX_MESSAGE_CHARS=4096）以内，可整段附上报。
##
## 依据：硬件字段统一经 DeviceProfile（device_profile.gd，含官方 API
## 与安卓 Build/PowerManager 公开接口的出处说明）；本模块只做结论推导。
## - OS.get_processor_name() 安卓恒空，SoC 改读 Build.SOC_*（API 31+），
##   取不到如实未知，不编造骁龙/天玑型号，也不以 SoC 推断性能。
## - RenderingServer.get_current_rendering_method()：实际生效方法
##   （forward_plus/mobile/gl_compatibility，含硬件回退结果）；
##   get_current_rendering_driver_name()：vulkan/opengl3_es 等实际驱动。
##   与 ProjectSettings 请求值（get_setting_with_override 含 .mobile 覆盖）
##   对比，可区分「装的标准包」与「装高画质包但 Vulkan 回退 OpenGL」——
##   双变体 CI 正是改 project.godot 两行 rendering_method 出包。
## - Engine.get_frames_per_second()：检测时刻实际 FPS 快照（场景相关，
##   非跑分）；Engine.max_fps 为当前帧率上限实值。
##
## 推荐只是启发式（GPU 名称分档 + 内存 + 刷新率 + 渲染器状态），
## 不是真机保证：同名 GPU 不同厂商调校/散热差异很大，最终以实际游玩为准，
## 卡顿按用户定版手动切换画质/帧率，本模块绝不自动改设置。

const FPS_TIERS: Array[int] = [30, 45, 60, 90, 120]
const QUALITY_LABELS: Array[String] = ["低", "中", "高", "自动", "自定义"]
const UNKNOWN := "未知"
const DISCLAIMER := "推荐为按 GPU/内存/刷新率/渲染器状态的启发式判断，非真机保证；" \
	+ "同芯片不同机型散热与驱动差异可能使实际表现不同，卡顿请手动切换画质/帧率档。"

## 采集本机信息。硬件字段统一来自 DeviceProfile.collect()（plan 第十章：
## 画质推荐/诊断/日志共用一份，不再散采），本函数只补版本/变体/帧率画质。
## 键名：
## app_version, godot_version, device_model, manufacturer, brand,
## soc_manufacturer, soc_model, hardware, android_sdk, os_name,
## os_version_alias, os_version, is_android, processor_name,
## processor_count, gpu_name, gpu_vendor, gpu_api_version, gpu_family,
## gpu_tier(-1未知/0低/1中/2高), vulkan_version, gles_version,
## thermal_status, thermal_label, texture_etc2, texture_astc,
## memory_physical_bytes, memory_available_bytes, screen_width,
## screen_height, refresh_rate, requested_method, rendering_method,
## rendering_driver, package_variant, effective_variant, renderer_status,
## renderer_ok, fps_tier, engine_max_fps, actual_fps, quality_mode,
## quality_label, auto_status, render_scale, shadow_level, aa_mode,
## npc_cap, view_distance, texture_quality
static func collect(settings: GameSettings = null) -> Dictionary:
	var profile := DeviceProfile.collect()
	var formats := DeviceProfile.texture_format_support(profile)
	var requested := str(profile.get("requested_method", ""))
	var method := str(profile.get("rendering_method", ""))
	var driver := str(profile.get("rendering_driver", ""))
	var info := {
		"app_version": str(ProjectSettings.get_setting(
			"application/config/version", "")).strip_edges(),
		"godot_version": str(Engine.get_version_info().get("string", "")),
		"device_model": str(profile.get("device_model", "")),
		"manufacturer": str(profile.get("manufacturer", "")),
		"brand": str(profile.get("brand", "")),
		"soc_manufacturer": str(profile.get("soc_manufacturer", "")),
		"soc_model": str(profile.get("soc_model", "")),
		"hardware": str(profile.get("hardware", "")),
		"android_sdk": int(profile.get("android_sdk", -1)),
		"os_name": str(profile.get("os_name", "")),
		"os_version_alias": str(profile.get("os_version_alias", "")),
		"os_version": str(profile.get("os_version", "")),
		"is_android": OS.get_name() == "Android",
		"processor_name": str(profile.get("cpu_name", "")),
		"processor_count": int(profile.get("cpu_cores", 0)),
		"gpu_name": str(profile.get("gpu_name", "")),
		"gpu_vendor": str(profile.get("gpu_vendor", "")),
		"gpu_api_version": str(profile.get("gpu_api_version", "")),
		"gpu_family": str(profile.get("gpu_family", "unknown")),
		"gpu_tier": int(profile.get("gpu_tier", -1)),
		"vulkan_version": str(profile.get("vulkan_version", "")),
		"gles_version": str(profile.get("gles_version", "")),
		"thermal_status": int(profile.get("thermal_status", -1)),
		"thermal_label": str(profile.get("thermal_label", UNKNOWN)),
		"texture_etc2": str(formats.get("etc2", "unknown")),
		"texture_astc": str(formats.get("astc", "unknown")),
		"memory_physical_bytes": int(profile.get("memory_physical_bytes", -1)),
		"memory_available_bytes": int(profile.get("memory_available_bytes", -1)),
		"screen_width": int(profile.get("screen_width", 0)),
		"screen_height": int(profile.get("screen_height", 0)),
		"refresh_rate": float(profile.get("refresh_rate", -1.0)),
		"requested_method": requested,
		"rendering_method": method,
		"rendering_driver": driver,
		"package_variant": _variant_of_method(requested),
		"effective_variant": _variant_of_method(method),
		"renderer_status": _renderer_status(requested, method, driver),
		"renderer_ok": _renderer_ok(requested, method, driver),
		"fps_tier": settings.fps if settings != null else Engine.max_fps,
		"engine_max_fps": Engine.max_fps,
		"actual_fps": Engine.get_frames_per_second(),
		"quality_mode": settings.quality_mode if settings != null else -1,
		"quality_label": settings.quality_label() if settings != null else UNKNOWN,
		"auto_status": settings.auto_quality_status() if settings != null else "",
		"render_scale": settings.render_scale if settings != null else -1.0,
		"shadow_level": settings.shadow_level if settings != null else -1,
		"aa_mode": settings.aa_mode if settings != null else -1,
		"npc_cap": settings.npc_cap if settings != null else -1,
		"view_distance": settings.view_distance if settings != null else -1.0,
		"texture_quality": settings.texture_quality if settings != null else -1,
	}
	return info

## GPU 名称分档：统一委托 DeviceProfile.gpu_tier_of（单一口径，
## 画质推荐/自动档/诊断不再各写一份）。保留本入口兼容既有调用/自测。
static func gpu_tier_of(gpu_name: String) -> int:
	return DeviceProfile.gpu_tier_of(gpu_name)

## 兼容结论与推荐。variant 为「高画质版」/「标准版」，
## quality_mode 为 0低/1中/2高，fps_tier 为五档之一。
static func recommendation(info: Dictionary) -> Dictionary:
	var reasons: Array[String] = []
	var gpu_tier := int(info.get("gpu_tier", -1))
	var mem_gb := _bytes_to_gb(int(info.get("memory_physical_bytes", -1)))
	var rate := float(info.get("refresh_rate", -1.0))
	var requested := str(info.get("requested_method", ""))
	var method := str(info.get("rendering_method", ""))
	var driver := str(info.get("rendering_driver", ""))
	var fell_back := requested in ["mobile", "forward_plus"] \
		and method == "gl_compatibility"
	var hq_running := method in ["mobile", "forward_plus"] and driver == "vulkan"

	# --- 变体推荐：回退证据最强；其次 GPU 分档，内存封顶 ---
	var variant := "标准版"
	if fell_back:
		reasons.append("当前装的是高画质包，但实际已回退 OpenGL（Vulkan 不可用或驱动回退），高画质效果未生效，建议改装标准版（同包名同签名可覆盖，数据保留）")
	elif gpu_tier == 2 and (mem_gb < 0.0 or mem_gb >= 5.5):
		variant = "高画质版"
		reasons.append("GPU 属高档（Adreno 7/8 系/Immortalis/Mali-G7x 等）%s，可尝试高画质版 Vulkan" \
			% ("且内存充足" if mem_gb >= 5.5 else "（内存未知，装后请留意闪退/杀后台）"))
	elif gpu_tier == 2:
		reasons.append("GPU 属高档但内存偏小（约 %.1f GB），高画质版纹理/探针更吃内存，建议标准版更稳" % mem_gb)
	elif gpu_tier == 1:
		reasons.append("GPU 属中档，高画质版 Vulkan 帧率与发热风险较高，建议标准版；想试高画质请用中画质+60 帧")
	elif gpu_tier == 0:
		reasons.append("GPU 属低档或软件渲染，建议标准版低/中画质")
	else:
		reasons.append("GPU 型号未知，无法判断 Vulkan 表现，先用标准版保底")
	if hq_running and variant == "高画质版":
		reasons.append("当前高画质版已在 Vulkan 下正常运行")
	elif hq_running and variant == "标准版":
		reasons.append("当前虽在 Vulkan 下运行，但按上条理由标准版更稳；不卡可继续用当前包")

	# --- 画质推荐：GPU 分档为底，内存封顶；未知 GPU 给中档并注明 ---
	var quality := 1
	match gpu_tier:
		2:
			quality = 2
		1:
			quality = 1
		0:
			quality = 0
		_:
			quality = 1
			reasons.append("GPU 未知，画质先按中档，流畅再手动升档")
	if mem_gb >= 0.0 and mem_gb < 3.5 and quality > 0:
		quality = 0
		reasons.append("内存约 %.1f GB 偏小，画质封顶低档防杀后台" % mem_gb)
	elif mem_gb >= 0.0 and mem_gb < 5.5 and quality > 1:
		quality = 1
		reasons.append("内存约 %.1f GB，画质封顶中档" % mem_gb)
	if variant == "高画质版" and quality == 2:
		reasons.append("高画质版默认最高画质即推荐档，卡顿再手动降档（不自动降级）")

	# --- 帧率推荐：先按 GPU/变体定期望，再被刷新率封顶到五档内 ---
	var desired := 60
	if gpu_tier == 2 and variant == "标准版" and rate >= 90.0:
		desired = 90 # 高档 GPU + 标准版 + 高刷屏才推 90；120 更热，留手动
	elif gpu_tier == 0:
		desired = 45 if (mem_gb < 0.0 or mem_gb >= 3.5) else 30
	elif gpu_tier == -1:
		desired = 60
	if gpu_tier == 2 and variant == "高画质版" and rate >= 90.0:
		reasons.append("帧率按高画质版负载推荐 60 档；留在标准版可手动试 90/120 档（更发热耗电）")
	if mem_gb >= 0.0 and mem_gb < 3.5 and desired > 45:
		desired = 45
		reasons.append("内存偏小，帧率档封顶 45 防杀后台/掉帧")
	var fps_tier := _cap_fps_tier(desired, rate)
	if rate > 0.0 and fps_tier < desired:
		reasons.append("屏幕刷新率约 %dHz，帧率档封顶 %d（超过刷新率无额外效果）" \
			% [int(round(rate)), fps_tier])
	elif rate < 0.0:
		reasons.append("屏幕刷新率未知，帧率先按 %d 档；确认高刷屏后再手动升 90/120" % fps_tier)
	if fps_tier >= 90:
		reasons.append("90/120 档更发热耗电，长时间游玩可切回 60")

	if int(info.get("thermal_status", -1)) >= 3:
		reasons.append("检测时设备热状态严重（%s），帧率可能已被系统限频；冷却后再测，或手动降一档/切自动档" \
			% str(info.get("thermal_label", UNKNOWN)))
	# --- 实际 FPS 快照只作参考，不单独改推荐（场景/温度影响大） ---
	var actual := float(info.get("actual_fps", 0.0))
	var cur_tier := int(info.get("fps_tier", 0))
	if actual > 0.0 and cur_tier > 0 and actual < float(cur_tier) * 0.6:
		reasons.append("检测时刻实际约 %d FPS，明显低于当前 %d 档（可能为当前场景负载/发热/后台占用，非跑分结论）；持续如此可手动降一档画质或帧率" \
			% [int(round(actual)), cur_tier])

	var conclusion: String
	if fell_back:
		conclusion = "可运行，但高画质包已回退，建议换标准版"
	elif hq_running:
		conclusion = "兼容：当前高画质版 Vulkan 正常运行"
	elif method == "gl_compatibility":
		conclusion = "兼容：当前标准版 OpenGL 正常运行" if gpu_tier >= 0 \
			else "可运行：标准版 OpenGL 运行中，GPU 信息不足"
	else:
		conclusion = "渲染器状态未知，建议先用标准版"
	return {
		"conclusion": conclusion,
		"variant": variant,
		"quality_mode": quality,
		"quality_label": QUALITY_LABELS[quality],
		"fps_tier": fps_tier,
		"reasons": reasons,
		"disclaimer": DISCLAIMER,
	}

## 完整诊断报告纯文本（设置页显示/复制/上报共用同一份，保证所见即所报）。
static func report_text(info: Dictionary = {},
		settings: GameSettings = null) -> String:
	var data := info if not info.is_empty() else collect(settings)
	var rec := recommendation(data)
	var lines: Array[String] = []
	lines.append("【曹县校园探索 · 兼容性诊断】")
	lines.append("包体版本：v%s（%s）· 引擎 %s" % [
		_or_unknown(str(data.get("app_version", ""))),
		str(data.get("package_variant", UNKNOWN)),
		_or_unknown(str(data.get("godot_version", "")))])
	lines.append("设备型号：%s" % _or_unknown(str(data.get("device_model", ""))))
	lines.append("系统：%s" % _os_text(data))
	lines.append("芯片/CPU：%s（%s 核）" % [
		_processor_text(data), _count_text(int(data.get("processor_count", 0)))])
	lines.append("GPU：%s%s" % [
		_or_unknown(str(data.get("gpu_name", ""))),
		_gpu_extra(data)])
	lines.append("内存：%s · 热状态：%s" % [
		_memory_text(data), str(data.get("thermal_label", UNKNOWN))])
	lines.append("纹理格式：ETC2 %s · ASTC %s（无运行时查询接口，ASTC 为推断；当前贴图无损导入不丢图）" % [
		_format_text(str(data.get("texture_etc2", "unknown"))),
		_format_text(str(data.get("texture_astc", "unknown")))])
	lines.append("屏幕：%s · 刷新率 %s" % [_screen_text(data), _rate_text(data)])
	lines.append("当前变体与渲染器：%s（实际 %s / %s，请求 %s）" % [
		str(data.get("effective_variant", UNKNOWN)),
		_or_unknown(str(data.get("rendering_method", ""))),
		_or_unknown(str(data.get("rendering_driver", ""))),
		_or_unknown(str(data.get("requested_method", "")))])
	lines.append("渲染器状态：%s" % str(data.get("renderer_status", UNKNOWN)))
	lines.append("帧率：当前档 %s（Engine.max_fps=%s）· 检测时刻实际约 %s FPS" % [
		_count_text(int(data.get("fps_tier", 0))),
		_count_text(int(data.get("engine_max_fps", 0))),
		_count_text(int(round(float(data.get("actual_fps", 0.0)))))])
	lines.append("画质：当前 %s%s" % [
		str(data.get("quality_label", UNKNOWN)), _quality_detail(data)])
	var auto_status := str(data.get("auto_status", ""))
	if not auto_status.is_empty():
		lines.append(auto_status)
	lines.append("兼容结论：%s" % str(rec["conclusion"]))
	lines.append("推荐：%s · %s画质 · %d 帧档" % [
		str(rec["variant"]), str(rec["quality_label"]), int(rec["fps_tier"])])
	for reason: String in rec["reasons"]:
		lines.append("· " + reason)
	lines.append(str(rec["disclaimer"]))
	return "\n".join(lines)

# ---------- 内部：变体/渲染器判定 ----------

static func _variant_of_method(method: String) -> String:
	if method in ["mobile", "forward_plus"]:
		return "高画质版"
	if method == "gl_compatibility":
		return "标准版"
	return UNKNOWN

static func _renderer_ok(requested: String, method: String, driver: String) -> bool:
	if method in ["mobile", "forward_plus"]:
		return driver == "vulkan"
	if method == "gl_compatibility":
		# 标准包正常；高画质包回退到此也算能跑，但状态文案会明说回退，
		# renderer_ok 只表示「当前渲染链路可用」，是否合预期看 status。
		return driver.begins_with("opengl")
	return false

static func _renderer_status(requested: String, method: String, driver: String) -> String:
	if method == "mobile" and driver == "vulkan":
		return "正常：高画质版 Mobile Vulkan 已生效"
	if method == "forward_plus" and driver == "vulkan":
		return "正常：Forward+ Vulkan（桌面调试形态，非安卓双变体包）"
	if method in ["mobile", "forward_plus"]:
		return "异常：渲染方法为 %s 但驱动为 %s（非 Vulkan），请上报诊断" \
			% [method, _or_unknown(driver)]
	if method == "gl_compatibility" and requested in ["mobile", "forward_plus"]:
		return "已回退：装的是高画质包，但 Vulkan 不可用/驱动回退 OpenGL，实际按标准版运行"
	if method == "gl_compatibility":
		return "正常：标准版 Compatibility OpenGL 已生效"
	return "未知：实际渲染方法 %s / 驱动 %s" % [_or_unknown(method), _or_unknown(driver)]

# ---------- 内部：格式化（取不到如实未知，不编造） ----------

static func _or_unknown(s: String) -> String:
	return s if not s.strip_edges().is_empty() else UNKNOWN

static func _format_text(value: String) -> String:
	match value:
		"guaranteed":
			return "保证支持"
		"likely":
			return "推断支持"
		_:
			return UNKNOWN

static func _os_text(data: Dictionary) -> String:
	var name := str(data.get("os_name", ""))
	var alias := str(data.get("os_version_alias", ""))
	var raw := str(data.get("os_version", ""))
	if name.is_empty():
		return UNKNOWN
	var text := name + (" " + alias if not alias.is_empty() else "")
	if not raw.is_empty() and raw not in text:
		text += "（%s）" % raw
	return text

static func _processor_text(data: Dictionary) -> String:
	# 安卓优先 Build.SOC_*（API 31+ 公开字段，DeviceProfile 采集）；
	# 只作展示，不以 SoC 推断性能（plan 第十章）。
	var soc := " ".join([str(data.get("soc_manufacturer", "")),
		str(data.get("soc_model", ""))]).strip_edges()
	if not soc.is_empty():
		return "SoC " + soc
	var cpu := str(data.get("processor_name", ""))
	if not cpu.is_empty():
		return cpu
	# 安卓 OS.get_processor_name 恒空（官方文档），SoC 字段取不到时如实未知
	return "未知（SoC 字段不可用，请结合 GPU 判断芯片档位）" \
		if bool(data.get("is_android", false)) else UNKNOWN

static func _gpu_extra(data: Dictionary) -> String:
	var parts: Array[String] = []
	var vendor := str(data.get("gpu_vendor", ""))
	var api := str(data.get("gpu_api_version", ""))
	if not vendor.is_empty():
		parts.append(vendor)
	if not api.is_empty():
		parts.append("驱动/API " + api)
	var tier := int(data.get("gpu_tier", -1))
	parts.append("分档 " + ["未知", "低", "中", "高"][tier + 1])
	return "（%s）" % " · ".join(parts)

static func _bytes_to_gb(bytes: int) -> float:
	return float(bytes) / 1073741824.0 if bytes > 0 else -1.0

static func _memory_text(data: Dictionary) -> String:
	var physical := _bytes_to_gb(int(data.get("memory_physical_bytes", -1)))
	if physical < 0.0:
		return UNKNOWN
	var text := "约 %.1f GB（可用物理内存，略小于标称值）" % physical
	var available := _bytes_to_gb(int(data.get("memory_available_bytes", -1)))
	if available >= 0.0:
		text += "，当前可用约 %.1f GB" % available
	return text

static func _screen_text(data: Dictionary) -> String:
	var w := int(data.get("screen_width", 0))
	var h := int(data.get("screen_height", 0))
	return "%d×%d" % [w, h] if w > 0 and h > 0 else UNKNOWN

static func _rate_text(data: Dictionary) -> String:
	var rate := float(data.get("refresh_rate", -1.0))
	return "约 %dHz" % int(round(rate)) if rate > 0.0 else UNKNOWN

static func _count_text(n: int) -> String:
	return str(n) if n > 0 else UNKNOWN

static func _quality_detail(data: Dictionary) -> String:
	if int(data.get("quality_mode", -1)) < 0:
		return ""
	return "（渲染缩放 %d%% · 阴影 %s · 抗锯齿 %s · 路人 %d · 可视 %dm · 贴图 %s）" % [
		int(round(float(data.get("render_scale", 0.0)) * 100.0)),
		["关", "低", "高"][clampi(int(data.get("shadow_level", 0)), 0, 2)],
		["关", "MSAA 2x", "MSAA 4x"][clampi(int(data.get("aa_mode", 0)), 0, 2)],
		int(data.get("npc_cap", 0)),
		int(round(float(data.get("view_distance", 0.0)))),
		["低", "中", "高"][clampi(int(data.get("texture_quality", 0)), 0, 2)],
	]

static func _cap_fps_tier(desired: int, rate: float) -> int:
	var cap := desired
	if rate > 0.0:
		cap = mini(desired, int(round(rate)) + 2)
	var best := FPS_TIERS[0]
	for tier: int in FPS_TIERS:
		if tier <= cap:
			best = tier
	return best

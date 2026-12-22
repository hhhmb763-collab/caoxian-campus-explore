class_name HqEnvironment
extends RefCounted
## 高画质版（Mobile Vulkan）环境参数基线 — G1 准备，尚未接入 main.gd。
## 方案与依据见 docs/hq-environment-params.md；数值是「晴天正午」起始基线，
## 须同机位截图 A/B 后在真机（Ace 5）上定版，未实测前不宣称效果。
##
## 接入方式（协调 Agent 在 v0.1.2 发布后合并时做，本文件不改 main.gd/weather.gd）：
##   if HqEnvironment.is_hq_variant():
##       HqEnvironment.apply_baseline(_env, _sky_mat, glow_enabled)
## 注意 weather.gd 每帧覆写：sun.light_energy/light_color、ambient_light_energy、
## fog_density/fog_light_color、sky_top/horizon/ground_horizon 颜色。
## 本基线中这些字段只作初值；天气档的 HQ 值走 WEATHER_HQ 表，
## 由 weather 集成时按 is_hq_variant() 选用（或用 *_SCALE 乘数叠加）。

## 变体判定：高画质预设 custom_features="hq"（大小写敏感，官方 feature tags 文档）。
## 编辑器内运行恒为 false（自定义 feature 只在导出包生效），本地调参需临时改此处或用导出包。
static func is_hq_variant() -> bool:
	return OS.has_feature("hq")


# ---------------------------------------------------------------- 色调映射/曝光
# 定版 Filmic：AgX 的 tonemap_white 固定 16.29，官方明说不适合 Mobile 渲染器且最慢；
# ACES 高光去饱和更强、对比更高，列为 A/B 备选（见 docs 对比表）。
const TONEMAP_MODE := Environment.TONE_MAPPER_FILMIC
const TONEMAP_EXPOSURE := 1.0 # 现标准版 0.92；Filmic 内部再乘 2.0（官方文档注）
const TONEMAP_WHITE := 2.0 # 现默认 1.0；官方写实光照建议 6~8，但本项目光强非物理单位，先 2.0 起调（范围 1.5~4.0）

# ---------------------------------------------------------------- 色彩调整（GTA5 式通透：高饱和不溢）
const ADJUSTMENT_BRIGHTNESS := 1.02
const ADJUSTMENT_CONTRAST := 1.06 # 现 1.04
const ADJUSTMENT_SATURATION := 1.12 # 现 0.88（偏灰，是与目标观感差距最大的一项）

# ---------------------------------------------------------------- 天空/环境光/反射
const BACKGROUND_ENERGY_MULTIPLIER := 1.10
const AMBIENT_SKY_CONTRIBUTION := 1.0 # 环境光全走天空，阴影区带蓝天色
const AMBIENT_ENERGY_SCALE := 1.35 # 叠加 weather 各档 ambient（sunny 0.4 -> 0.54）
const SKY_TOP_COLOR := Color(0.14, 0.40, 0.86) # 更深的蓝天（weather sunny 现 0.25,0.5,0.9）
const SKY_HORIZON_COLOR := Color(0.72, 0.83, 0.95)
const GROUND_BOTTOM_COLOR := Color(0.30, 0.36, 0.30)
const GROUND_HORIZON_COLOR := Color(0.70, 0.80, 0.90)
const SKY_ENERGY_MULTIPLIER := 1.15
const GROUND_ENERGY_MULTIPLIER := 0.90
const SKY_CURVE := 0.12 # 默认 0.15，略收紧天顶-地平线过渡
const SUN_ANGLE_MAX := 14.0 # 默认 30，收紧太阳光晕范围
const SUN_CURVE := 0.08 # 默认 0.15，太阳盘更实、光晕更集中

# ---------------------------------------------------------------- 雾（大气透视）
const FOG_LIGHT_COLOR := Color(0.74, 0.84, 0.95) # 与地平线色接近，远景融入天空
const FOG_LIGHT_ENERGY := 1.0
const FOG_SUN_SCATTER := 0.30 # 朝太阳方向雾更亮，阳光感（现默认 0）
# 高度雾基线关闭，清晨氛围在 G3 按时段启用（fog_height/fog_height_density）。

# ---------------------------------------------------------------- Glow（夜景灯光，G5 主用；G1 先给基线）
const GLOW_INTENSITY := 0.35 # 默认 0.8，过强会糊；夜景路灯/招牌用
const GLOW_STRENGTH := 1.05
const GLOW_BLOOM := 0.08
const GLOW_HDR_THRESHOLD := 1.0 # 默认值，只让超亮像素（灯/招牌）发光

# ---------------------------------------------------------------- 太阳
const SUN_ENERGY_SCALE := 1.18 # 叠加 weather 各档日照（sunny 1.0 -> 1.18）
const SUN_COLOR := Color(1.0, 0.95, 0.86) # 略暖，与蓝天环境光形成冷暖对比
const SUN_SHADOW_BLUR := 1.2 # 现 1.6，HQ 阴影边缘更实（PCSS 柔和度 G3 再调）

## 天气五档 HQ 覆写表：[ambient_light_energy, fog_density, adjustment_saturation]
## 对照 weather.gd PARAMS 现值（ambient/fog）：sunny 0.4/0.00012、cloudy 0.5/0.0006、
## rain 0.45/0.0022、snow 0.65/0.0018、storm 0.4/0.0028。
## 方向：环境光整体抬升（阴影不死黑）、雾略减（通透）、饱和度雨雪天回落防假。
const WEATHER_HQ := {
	"sunny": [0.54, 0.00016, 1.12],
	"cloudy": [0.60, 0.00055, 1.05],
	"rain": [0.52, 0.0020, 1.02],
	"snow": [0.72, 0.0016, 1.04],
	"storm": [0.46, 0.0026, 1.00],
}


## 应用一次性基线（weather 不覆写的字段在此定版；覆写字段只设初值）。
## glow 是否开启由画质档决定（低档关），故作参数传入而非写死。
static func apply_baseline(env: Environment, sky_mat: ProceduralSkyMaterial, glow_enabled: bool) -> void:
	env.tonemap_mode = TONEMAP_MODE
	env.tonemap_exposure = TONEMAP_EXPOSURE
	env.tonemap_white = TONEMAP_WHITE
	env.adjustment_enabled = true
	env.adjustment_brightness = ADJUSTMENT_BRIGHTNESS
	env.adjustment_contrast = ADJUSTMENT_CONTRAST
	env.adjustment_saturation = ADJUSTMENT_SATURATION
	env.background_energy_multiplier = BACKGROUND_ENERGY_MULTIPLIER
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = AMBIENT_SKY_CONTRIBUTION
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.fog_enabled = true
	env.fog_light_color = FOG_LIGHT_COLOR
	env.fog_light_energy = FOG_LIGHT_ENERGY
	env.fog_sun_scatter = FOG_SUN_SCATTER
	env.glow_enabled = glow_enabled
	env.glow_intensity = GLOW_INTENSITY
	env.glow_strength = GLOW_STRENGTH
	env.glow_bloom = GLOW_BLOOM
	env.glow_hdr_threshold = GLOW_HDR_THRESHOLD
	sky_mat.sky_top_color = SKY_TOP_COLOR
	sky_mat.sky_horizon_color = SKY_HORIZON_COLOR
	sky_mat.ground_bottom_color = GROUND_BOTTOM_COLOR
	sky_mat.ground_horizon_color = GROUND_HORIZON_COLOR
	sky_mat.sky_energy_multiplier = SKY_ENERGY_MULTIPLIER
	sky_mat.ground_energy_multiplier = GROUND_ENERGY_MULTIPLIER
	sky_mat.sky_curve = SKY_CURVE
	sky_mat.sun_angle_max = SUN_ANGLE_MAX
	sky_mat.sun_curve = SUN_CURVE


## 太阳的非覆写项（shadow_blur）；light_energy/light_color 每帧被 weather 覆写，
## HQ 值须在 weather 集成时乘 SUN_ENERGY_SCALE / 换 SUN_COLOR。
static func apply_sun(sun: DirectionalLight3D) -> void:
	sun.shadow_blur = SUN_SHADOW_BLUR

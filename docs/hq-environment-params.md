# 高画质版环境参数方案（G1：色调映射/曝光/天空）

> 状态：**参数基线已定版待真机 A/B**（2026-12-22，分支 `hq/g1-prep`）。数值落在独立脚本 `scripts/systems/hq_environment.gd`（`HqEnvironment`），**尚未接入 main.gd**；接入在 v0.1.2 发布后合并时由协调 Agent 做。所有数值是「晴天正午」起始基线，未经真机截图验证前不宣称效果。
> 依据：本地 Godot 4.5 官方文档 `classes/class_environment.rst`、`classes/class_proceduralskymaterial.rst`、`classes/class_sky.rst`、`tutorials/rendering/renderers.rst`、`tutorials/export/feature_tags.rst`。

## 1. 色调映射定版：Filmic（AgX 排除，ACES 备选）

官方文档对五种 ToneMapper 的定性（`class_environment.rst` 枚举说明）：

| 模式 | 官方定性 | 本项目结论 |
|---|---|---|
| Linear (0) | 不处理，高光直接裁切过曝，最快 | 不用 |
| Reinhardt (1) | 高光滚降防裁切，但画面发灰、低对比；`tonemap_white=1.0` 时与 Linear 相同 | 不用（与「通透」目标相反） |
| **Filmic (2)** | 电影曲线防裁切，对比优于 Reinhardt，略慢于 Reinhardt | **定版**。现标准版已在用，HQ 沿用只调参数，昼夜/天气既有观感不推倒 |
| ACES (3) | 高对比电影曲线，高光去饱和更写实，略慢于 Filmic | A/B 备选：若 Filmic 版蓝天/红字招牌高光溢色，再同机位对比 ACES（其曝光内部乘 1.8，Filmic 乘 2.0，切换时曝光需重调） |
| AgX (4) | 高光保色相最好，但最慢；且 **`tonemap_white` 固定 16.29，官方明说「不适合 Mobile 渲染方法」** | **排除**。规划文档原写「Filmic/AgX 对比定版」，查官方文档后 AgX 直接出局，不做无谓 A/B |

## 2. 参数表（现标准版 → HQ 基线）

现值取自 HEAD `scripts/world/main.gd::_setup_environment()` 与 `scripts/systems/weather.gd` PARAMS（sunny 档）。

| 参数 | 现标准版 | HQ 基线 | 调参范围 | 理由 |
|---|---|---|---|---|
| `tonemap_mode` | Filmic | Filmic | — | 见第 1 节 |
| `tonemap_exposure` | 0.92 | **1.0** | 0.95~1.10 | 阳光感先抬曝光；Filmic 内部已乘 2.0，别叠太高 |
| `tonemap_white` | 1.0（默认） | **2.0** | 1.5~4.0 | 白点后移减少高光裁切（白墙/路面反光）；官方写实光照建议 6~8，但本项目光强是 ~1.0 的非物理单位，照搬会整体发灰，故从 2.0 起调 |
| `adjustment_saturation` | 0.88 | **1.12** | 1.05~1.20 | 与 GTA5 式通透差距最大的一项：现版主动降饱和偏灰，HQ 反向加饱和，蓝天/红白校服/绿地立起来 |
| `adjustment_contrast` | 1.04 | **1.06** | 1.03~1.10 | 略加对比压住加饱和后的浮感 |
| `adjustment_brightness` | 1.0（默认） | **1.02** | 1.0~1.05 | 微抬 |
| `background_energy_multiplier` | 1.0 | **1.10** | 1.0~1.25 | 天空本身更亮，与曝光分开调 |
| `ambient_light_source` | SKY | SKY | — | 阴影区吃蓝天环境光，冷暖对比 |
| `ambient_light_sky_contribution` | 1.0（默认） | 1.0 | — | 全天空贡献 |
| `ambient_light_energy`（sunny） | 0.4（weather） | **0.54**（×1.35） | ×1.2~1.5 | 阴影不死黑；五档全表见脚本 `WEATHER_HQ` |
| `reflected_light_source` | BG（默认） | **SKY** | — | 玻璃/车漆吃天空反射（G2 PBR 的前提） |
| `sky_top_color`（sunny） | (0.25,0.50,0.90) | **(0.14,0.40,0.86)** | — | 天顶更深的蓝，与加饱和配合防发白 |
| `sky_horizon_color`（sunny） | (0.75,0.85,0.95) | **(0.72,0.83,0.95)** | — | 地平线保持亮，通透感来源 |
| `sky_energy_multiplier` | 1.0 | **1.15** | 1.0~1.3 | 天空辐射（环境光/反射）增强 |
| `ground_energy_multiplier` | 1.0 | **0.90** | 0.8~1.0 | 地面反弹略压，防底部发灰 |
| `sun_angle_max` / `sun_curve` | 30 / 0.15（默认） | **14 / 0.08** | — | 太阳盘更实、光晕收紧，不糊满半边天 |
| `fog_density`（sunny） | 0.00012（weather） | **0.00016** | 0.0001~0.00025 | 略加大气透视，远楼空气感；校园仅 427m，别过雾 |
| `fog_sun_scatter` | 0（默认） | **0.30** | 0.15~0.45 | 朝太阳方向雾更亮，阳光感关键项 |
| `fog_light_color` | (0.78,0.86,0.94) | **(0.74,0.84,0.95)** | — | 与地平线色对齐，远景融入天空 |
| 高度雾 | 关 | 关（G3 清晨时段启用） | — | Mobile 支持深度+高度雾，清晨氛围留 G3 |
| `glow_*` | 关 | intensity 0.35 / strength 1.05 / bloom 0.08 / hdr_threshold 1.0 | 随画质档开关 | 夜景路灯/招牌（G5 主用）；默认 intensity 0.8 太糊，压到 0.35；只让超亮像素发光 |
| 太阳 `light_energy`（sunny） | 1.0（weather） | **1.18**（×1.18） | ×1.1~1.3 | 直射阳光感，与环境光抬升配套防对比塌陷 |
| 太阳 `light_color` | (1.0,0.97,0.90) | **(1.0,0.95,0.86)** | — | 略暖，与蓝天环境光冷暖分工 |
| `shadow_blur` | 1.6 | **1.2** | 1.0~1.6 | HQ 阴影边缘更实；PCSS 柔和度 G3 调 |

天气五档 HQ 覆写（ambient / fog_density / saturation）全表在脚本 `WEATHER_HQ`：方向为环境光整体抬升、雾略减（通透）、饱和度雨雪天回落防假。

## 3. 接入注意（合并时必读）

- **weather.gd 每帧覆写**：`sun.light_energy/light_color`、`ambient_light_energy`、`fog_density/fog_light_color`、`sky_top/horizon/ground_horizon` 颜色。`apply_baseline()` 里这些只作初值；HQ 天气值必须经 weather 集成（按 `HqEnvironment.is_hq_variant()` 选 `WEATHER_HQ` 表，或乘 `AMBIENT_ENERGY_SCALE`/`SUN_ENERGY_SCALE`），否则一进游戏就被天气系统刷回标准版数值。
- **weather 不覆写、可一次性定版**：色调映射三项、adjustment 三项、`background_energy_multiplier`、`ambient_light_sky_contribution`、`reflected_light_source`、`fog_sun_scatter/fog_light_energy`、glow 全项、天空能量/太阳盘参数、`shadow_blur`。
- **变体判定**：`OS.has_feature("hq")`（高画质预设 `custom_features="hq"`，大小写敏感）。注意官方文档：自定义 feature 只在导出包生效，**编辑器内运行恒为 false**——本地调 HQ 参数要么临时改判定，要么用导出包/CI 产物看。
- **实际渲染器判定**用 `RenderingServer.get_current_rendering_method()`（回退到 Compatibility 时与项目设置不一致），设置页显示与日志上报以实际值为准；变体（装的是哪个包）以 feature tag 为准，两者别混。
- **不用 feature override 改渲染器**：项目设置虽支持 `setting.feature=value` 覆盖，但官方文档注明默认读取不带 feature、且渲染器是启动期决定，生效时机不确定；定版走 CI 构建时 sed 改 `rendering_method.mobile`（确定性），feature tag 只作变体标记。
- **不用 PhysicalSkyMaterial**：更写实但参数体系与 weather 现持有的 `ProceduralSkyMaterial` 类型不兼容，换它要改 weather 接口；ProceduralSky 轻量且支持实时更新（官方定位），G1 先把参数调透，G3 再评估。
- **Sky radiance_size 保持默认 256**：weather 每帧改天空色，512 的辐射图更新成本与延迟在 G3 反射探针阶段一并评估。

## 4. 验收（G1）

1. Ace 5 装 HQ 包：启动正常，设置/日志确认实际渲染方法 = `mobile`、变体 = `hq`。
2. 同机位截图 A/B（主楼广场/教学楼/操场/夜景）：标准版 vs HQ 版 vs HQ 参数微调版，用户目检定版曝光/饱和（重点看白墙是否过曝、蓝天是否发白、阴影是否死黑、红字招牌是否溢色）。
3. 若 Filmic 高光溢色明显，同机位补拍 ACES 版再定（曝光按 1.8/2.0 比例折算起点）。
4. 高画质档帧率目标 60（FPS 窗数据+发热观察，真机测）；Glow 开关随画质档，低档关。

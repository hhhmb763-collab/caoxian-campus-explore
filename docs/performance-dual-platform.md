# G7 性能与双平台适配（骁龙 Adreno + 天玑 Mali/Immortalis）

> 半写实 plan G7 + 第十章落地记录。原则：不以 SoC 推断 GPU 性能、
> 未知 GPU 保守档、高级效果不支持时安全降级、双 APK 同包名同签名、
> 默认最高画质不变（自动仅手动选项）。真机未测项一律标注，不宣称
> 已适配/稳 60。

## 设备识别 `scripts/systems/device_profile.gd`

统一采集（画质推荐/兼容诊断/性能窗/自动画质共用，禁止散采）：
GPU 厂商/型号/家族/分档、CPU 核数、SoC（安卓 `Build.SOC_*`，API 31+）、
Vulkan/GLES 版本与实际渲染器/驱动、内存、分辨率/刷新率、热状态
（`PowerManager.getCurrentThermalStatus`，API 29+）。只用 Godot 官方
API（RenderingServer/OS/DisplayServer）+ 安卓公开接口
（JavaClassWrapper/AndroidRuntime），任一字段取不到记未知、不影响启动。
GPU 分档：高=Adreno 7/8 系、Immortalis、Mali-G7x/G9x；中=Adreno 4/5/6 系、
Mali-G4x/G5x/G6x、Xclipse/PowerVR/Maleoon；低=Adreno 3 系、Mali-T/G3x、
软件渲染；未知=中档起步、帧时证明后探升。

## 画质五档参数表（`settings.gd` PRESETS，设置页同源显示）

| 档位 | 渲染缩放 | 阴影 | 路人 | 抗锯齿 | 可视距离 | 树木密度 | 贴图 | HQ 后期 |
|---|---|---|---|---|---|---|---|---|
| 低 | 60% | 关 | 12 | 关 | 260m | 50% | 低 | Glow/探针/大气透视关 |
| 中 | 80% | 低（320m） | 25 | MSAA 2x | 420m | 80% | 中 | Glow 降强、探针 0.8 |
| 高（默认） | 100% | 高（700m） | 40 | MSAA 4x | 600m | 100% | 高 | 全开 |
| 自动 | 起点/天花板=设备推荐（GPU 分档+内存封顶），在低/中/高间动态升降 | | | | | | | 跟随实际档 |
| 自定义 | 50~100% | 关/低/高 | 0~60 | 关/2x/4x | 150~600m | 0~100% | 低/中/高 | 以阴影档为代理 |

帧率五档 30/45/60/90/120 独立于画质档；物理 tick 固定 60。
标准版（Compatibility GLES3）无 Glow/FXAA/探针，参数表其余项同样生效。

## 智能画质（自动档）`scripts/systems/auto_quality.gd`

- 只在用户手动选「自动」时工作；默认高档与手动档永不被改。
- 采样窗口 2 秒：平均帧时/p95/FPS、CPU process+physics 帧时、
  可用内存比例、热状态、draw calls（场景负载）。
- 滞后：降档线平均帧时 > 预算 115% 或 p95 > 160%（预算按
  min(帧率档, 刷新率)）；升档线 FPS ≥ 目标 98% 且 CPU 帧时 <
  预算一半。连续确认降 2 窗/升 3 窗（热未知升 5 窗），
  冷却降后 8 秒/升后 20 秒；热状态严重（≥3）立即降档，
  中等（2）只加速已有压力的降档。已知 GPU 天花板=推荐档
  （只恢复不探高），未知 GPU 天花板高档。
- 当前实际档与原因在设置页画质区、性能悬浮窗、诊断报告可见。
- main 集成（协调者）：`AutoQualityController.new()` 入树 +
  `setup(_settings, func(): _apply_settings())`，且
  `_apply_settings` 里 `QualityEnv.apply_quality` 第一参传
  `_settings.effective_tier()` 而非 `quality_mode`。

## 纹理格式 ASTC/ETC2（检测/回退，不丢图）

- Godot 无 GDScript 运行时纹理格式查询 API；格式导入期定死，
  双 APK 共用同一导入产物，运行时无法按设备换格式。
  `DeviceProfile.texture_format_support()` 给三级结论：
  ETC2 在 GLES3 为核心格式（标准版保证），Vulkan 侧为推断；
  ASTC 仅按 GPU 家族推断，无实测接口。
- 策略：若启用 VRAM 压缩只用 ETC2 双变体通用；ASTC 需 CI 按
  变体分别导入 + 真机矩阵验证后才考虑给 HQ 版，防不支持设备丢图。
- CR-86 小批量复测（2026-12-23，本地 Godot 4.4.1 副本）：
  单张/增量 9 张细节+法线贴图改 `compress/mode=2`（ETC2）导入
  完成，etc2.ctex 512²+mips 174,828B（显存约为无损 RGBA 的 1/8）；
  但**冷导入（删 .godot 全量 57 资源）在首张 ETC2 贴图
  asphalt_detail.png 挂起，420 秒超时**（零字节 .etc2.ctex 临时
  文件），CR-86 复现。故仓库贴图**保持无损导入**，不冒 CI 冷
  缓存挂起风险；人物贴图无 mipmap 问题归人物组另行处理。

## 双平台优化方向（不假设同特性）

- Adreno（骁龙）：Vulkan 路径、overdraw/带宽、阴影分辨率、MultiMesh。
- Mali TBR（天玑）：透明 overdraw、纹理带宽、阴影贴图尺寸、
  shader 复杂度、实时灯池上限（现 6 Omni + 手电 + 载具灯）。
- 共用材质/场景数据，差异只在参数分档与效果开关，不分叉工程；
  禁 Adreno 专属 shader 必需路径，Glow/FXAA/探针/湿地面/MSAA
  不支持时安全降级（标准版保底路径恒可用）。

## 设备测试矩阵（无真机标待验证）

| 类别 | 代表 | 状态 |
|---|---|---|
| 骁龙 8 系 Adreno 8xx | Ace 5 / Adreno 750 | 真机待测（用户设备） |
| 骁龙 7 系 Adreno 7xx | — | 待验证 |
| 骁龙 6/4 系 Adreno 6xx/5xx | — | 待验证 |
| 天玑 9000 系 Mali/Immortalis | — | 待验证 |
| 天玑 8000/7000 系 Mali-G7xx/G6xx | — | 待验证 |
| 天玑 6000 系 Mali-G5xx | — | 待验证 |

每类记录：变体、画质档、FPS/1% Low、帧时、draw calls、内存、温度、异常降级。

## 性能记录

桌面实测见 IMPLEMENTED.md G7 行（headless/Xvfb llvmpipe，
FPS 无意义，只记 draw calls/节点/显存/加载量级）；
Ace 5 稳 60 为真机验收目标，未测不宣称。

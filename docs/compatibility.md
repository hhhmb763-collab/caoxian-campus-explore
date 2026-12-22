# 曹县校园 Godot 游戏兼容适配研究（骁龙 / 天玑 / Android 12~17）

> 研究日期：2026-12-22。只做研究，不含游戏代码。
> 标注约定：**【官方确证】**= 官方文档明确写明；**【经验推断】**= 基于官方规格的工程推断，需真机验证，不得当作实测结论。
> 重要前提：**目前没有任何一款芯片经过本项目实测**。用户真机一加 Ace 5（骁龙 8 Gen 3 / Adreno 750，Android 17）是计划中的首台实测机，状态为「待实测」。下文所有型号均为「理论兼容」。

## 0. 结论速览

| 项目 | 推荐 | 依据类型 |
|---|---|---|
| 渲染路径（首版） | **Compatibility（OpenGL ES 3.0）** 为默认出货；Mobile（Vulkan）作实验构建，真机 A/B 后再决定是否切换 | 官方确证 + 经验推断 |
| minSdk | **31（Android 12）**，按用户要求 12~17 | 官方确证（API 对照） |
| targetSdk | **36（Android 16）**，取当前 Godot 稳定版导出模板默认值，不手动改 37 | 官方确证（模板 SDK 包）+ 推断 |
| 架构 | 只出 **arm64-v8a**；不带 armeabi-v7a | 官方确证 + 推断 |
| 16KB page size | 用 Godot ≥4.5 导出模板（NDK r28+），CI 强制校验 ELF 对齐 | 官方确证 |
| 纹理压缩 | Compatibility 下 **ETC2**；若切 Mobile 则开 High Quality 走 **ASTC** | 官方确证 |
| 性能分档 | 低/中/高三档 + 运行时帧时间自适应缩放，不只靠 GPU 名字白名单 | 经验推断 |

---

## 1. 骁龙（Adreno）与天玑（Mali/Immortalis）的渲染路径

### 1.1 Godot 4 三种渲染器【官方确证】

- **Mobile**：走 Vulkan（RenderingDevice 后端），移动平台默认，简单场景渲染更快。
- **Compatibility（GL Compatibility）**：走 OpenGL，安卓上即 OpenGL ES 3.0，功能最少但硬件覆盖最广，官方定位低端移动设备。
- Forward+ 面向桌面，安卓不用。
- 自 Godot 4.4 起，Mobile/Forward+ 在 Vulkan 不受支持时会自动回退到 Compatibility（项目设置 `Rendering > Rendering Device > Fallback to OpenGL 3`，默认开）。

来源：https://docs.godotengine.org/en/stable/tutorials/rendering/renderers.html

### 1.2 两家 GPU 的 API 支持【官方确证】

- 高通 Adreno：官方文档列明支持 OpenGL ES 3.0/3.1/3.2 与 Vulkan 1.1（新款至 1.3/1.4）；高通游戏开发指南明确建议「Prefer Vulkan to OpenGL ES」。
  - https://docs.qualcomm.com/doc/80-70030-19/topic/graphics-overview.html
  - https://docs.qualcomm.com/doc/80-78185-2/topic/mobile_best_practices.html
- Arm Mali/Immortalis（天玑使用）：以 Immortalis-G720 为例，Arm 官方规格为 OpenGL ES 3.2 + Vulkan 1.3；Mali-G57/G68/G610/G615/G710 等同样支持 GLES 3.2 与 Vulkan 1.0~1.3。
  - https://support.arm.com/compute-ip/immortalis-g720
  - 天玑 9300 采用 Immortalis-G720 MC12（联发科官方）：https://www.mediatek.com/products/smartphones/mediatek-dimensity-9300
- Android 官方对 Vulkan 的建议门槛：Android 10+、Vulkan 1.1+；同时明确说面向老设备时应保留 OpenGL ES 回退，因为「some devices may have Vulkan implementations that can't run your game reliably」（部分设备 Vulkan 实现不可靠）。
  - https://developer.android.com/games/develop/vulkan/native-engine-support
- OpenGL ES 3.0 自 Android 4.3 起为平台 API，且 ETC2 压缩在 GLES 3.0 下保证可用。
  - https://developer.android.com/develop/ui/views/graphics/opengl/about-opengl?authuser=0&auto_signin=false

### 1.3 驱动差异风险【经验推断】

- 本项目 minSdk=31（Android 12），该年代及以后的骁龙/天玑机型在规格上普遍支持 Vulkan 1.1+ 与 GLES 3.2，**规格层面两条路径都通**。
- 真正的风险是驱动质量差异：同一 GPU 在不同厂商 ROM 上的 Vulkan 驱动版本参差，Godot 的自动回退只在「Vulkan 不受支持」时触发，**驱动存在但有 bug（花屏/闪退）时不会自动回退**。GLES3 路径在两家驱动上都经过多年打磨，行为更可预测。
- 代价：Compatibility 的 draw call CPU 开销高于 Vulkan。本项目是程序化低多边形校园，只要建筑/窗户/树木做网格合并与材质复用、控制节点数，GLES3 完全够用；若后续场景复杂度大涨，再评估 Mobile。

### 1.4 推荐结论

1. **首版默认 Compatibility（GLES3）出货**，覆盖面与稳定性优先。
2. 同一工程保留 Mobile（Vulkan）实验构建，在骁龙 8 Gen 3 真机与至少一台天玑机上 A/B 对比帧率/发热/画面一致性后，再决定是否切换默认。
3. 若切 Mobile：保持 Fallback to OpenGL 3 开启；注意切换渲染器可能需要微调光照与环境（官方提醒）。

---

## 2. Android 12~17 与 SDK 版本

### 2.1 API level 对照【官方确证】

| Android 版本 | API level | VERSION_CODE |
|---|---|---|
| 12 | 31 | S |
| 12L | 32 | S_V2 |
| 13 | 33 | TIRAMISU |
| 14 | 34 | UPSIDE_DOWN_CAKE |
| 15 | 35 | VANILLA_ICE_CREAM |
| 16 | 36 | BAKLAVA |
| 17 | 37 | CINNAMON_BUN |

来源：https://developer.android.com/guide/topics/manifest/uses-sdk-element.html

### 2.2 minSdk / targetSdk 建议

- **minSdk = 31**【按用户要求】：系统 API 低于 31 的设备无法安装；31 及以上（含 12L 的 32）可装。官方语义：minSdk 是运行所需最低 API，系统会阻止更低版本安装。
- **targetSdk = 36**【官方确证 + 推断】：当前 Godot 稳定版官方导出文档要求安装 `platforms/android-36`、Build-Tools 36.1.0、NDK 29.0.14206865，即模板按 API 36 构建；跟随模板默认值，不要手动改成 37（模板未针对 37 测试，Godot 对高于测试值的 target 会警告）。
  - https://docs.godotengine.org/en/stable/tutorials/export/exporting_for_android.html
- **Android 17 设备运行 targetSdk 36 的 APK**【官方确证】：平台 API 高于 target 时，系统启用兼容行为保证应用按预期工作；新版平台向后兼容，target 较低不影响安装与运行，只是不会启用 37 的新行为变更。用户真机 Android 17 + target 36 属正常组合。
  - https://developer.android.com/guide/topics/manifest/uses-sdk-element.html
- 不要设置 maxSdkVersion（官方明确不推荐）。

---

## 3. 16KB page size

### 3.1 官方要求【官方确证】

- 自 Android 15 起 AOSP 支持 16KB 页设备；含 native 代码（Godot 游戏的 `libgodot_android.so` 即属此类）的应用必须重编适配，否则在 16KB 设备上无法运行。
- Google Play 要求：target Android 15（API 35）及以上的应用必须支持 16KB 页；2027-02-01 起不支持的更新无法发布。本项目 target 36，在要求范围内（即使只发 GitHub Release，16KB 设备真机兼容也是实际问题）。
- **NDK r28 及以上默认按 16KB 对齐编译**；r27 及以下需加链接参数 `-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384`。
- AGP 8.5.1+ 默认把未压缩 .so 做 16KB zip 对齐。

来源：https://developer.android.google.cn/guide/practices/page-sizes?hl=en

### 3.2 与 Godot 模板的关系

- 【官方确证】当前 Godot 稳定版导出文档指定 NDK 29.0.14206865（r29），满足 r28+ 要求。
- 【经验推断】Godot 4.5 起的导出模板已带 16KB 对齐（社区对 4.5.1 模板 .so 的 ELF 实测为 0x4000 对齐）；4.4 及更早模板不要用。**结论：用当前稳定版（4.7.2 或更新的 stable）+ 其官方导出模板，不要用旧模板拼凑。**
- 任何第三方 GDExtension/插件 .so 也必须同样对齐，本项目纯 GDScript 程序化生成、无第三方 native 插件时风险最低。

### 3.3 CI 校验命令【官方确证，命令出自 Android 官方指南】

```bash
# 1) 解包后逐个检查 arm64 .so 的 LOAD 段对齐，必须全部 >= 2**14
unzip -o game.apk -d /tmp/apk_out
$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-objdump -p \
  /tmp/apk_out/lib/arm64-v8a/libgodot_android.so | grep LOAD
# 期望每行 align 2**14 或更高；出现 2**13/2**12 即不合格，CI 应失败

# 2) RELRO 检查（可选但推荐）
$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf -Wl \
  /tmp/apk_out/lib/arm64-v8a/libgodot_android.so | grep 'LOAD\|RELRO\|Type'

# 3) zip 对齐检查（Build-Tools >= 35.0.0）
$ANDROID_HOME/build-tools/36.1.0/zipalign -v -c -P 16 4 game.apk
# 最后一行应为 Verification successful
```

---

## 4. 架构：arm64-v8a 是否足够

- 【官方确证】Android NDK 支持的 ABI 中，`arm64-v8a` 为 64 位 ARM（AArch64），`armeabi-v7a` 为 32 位 ARM；Google Play 自 2019 年起要求含 native 代码的应用提供 64 位版本，32 位为可选。
  - https://developer.android.com/ndk/guides/abis.html
  - https://developer.android.com/develop/devices/chromeos/learn/device-support
- 【经验推断】骁龙 680/695 起、天玑 700 起的 SoC 均为 64 位 CPU 且运行 64 位 Android（minSdk 31 的设备基本都是 64 位系统）；只出 arm64-v8a 可覆盖本项目全部目标型号，包体更小、CI 更简单。
- **不需要 armeabi-v7a**：它只服务 32 位老设备，与 Android 12+ 的定位不符；带上反而增大包体与测试面。唯一例外是极少数 64 位 CPU 跑 32 位系统的低端机，不在本项目目标内。

---

## 5. 纹理压缩 ETC2 / ASTC

- 【官方确证】ETC2/EAC 在 OpenGL ES 3.0 下保证可用，支持透明通道；Android 官方统计 ETC2 覆盖 >95% Play 设备，ASTC >80%，并称 ETC2 是很好的默认格式，ASTC 更灵活、压缩率可调。
  - https://developer.android.com/develop/ui/views/graphics/opengl/about-opengl?authuser=0&auto_signin=false
  - https://developer.android.com/guide/playcore/asset-delivery/texture-compression
- 【官方确证】Godot 导入：VRAM Compressed 模式下，移动平台默认 ETC2；勾选 Compress > High Quality 后移动平台用 ASTC，但**该选项仅 Forward+/Mobile 有效，Compatibility 下视为禁用**。
  - https://docs.godotengine.org/en/4.4/tutorials/assets_pipeline/importing_images.html
- 【经验推断】Adreno 与 Mali/Immortalis 在本项目目标型号上均支持 ETC2 与 ASTC LDR；但只要首版走 Compatibility，实际生效的就是 ETC2，无需纠结 ASTC。
- 建议：3D 纹理导入用 **VRAM Compressed + 生成 Mipmaps**（ETC2）；UI/图标用 Lossless；本项目以纯色材质+程序化生成为主，纹理很少，压缩格式不是瓶颈。切 Mobile 后再评估开 High Quality（ASTC）。

---

## 6. 具体型号分档表（理论兼容，未实测）

> 判定标准：arm64-v8a + OpenGL ES 3.0（Compatibility 路径）规格满足即「理论兼容」；画质档为【经验推断】，需真机校准。
> **实测状态：全部未实测。** 首台计划实测机为用户一加 Ace 5（骁龙 8 Gen 3，Android 17），待 APK 出包后验证；其余型号在拿到真机或用户反馈前不得声称实测通过。

### 6.1 低档（推荐：低画质）

| 芯片 | GPU | 推荐档位 |
|---|---|---|
| 骁龙 680 | Adreno 610 | 低 |
| 骁龙 695 | Adreno 619 | 低 |
| 天玑 700 | Mali-G57 MC2 | 低 |
| 天玑 800U | Mali-G57 MC3 | 低 |
| 天玑 900 | Mali-G68 MC4 | 低（可试中） |

### 6.2 中档（推荐：中画质）

| 芯片 | GPU | 推荐档位 |
|---|---|---|
| 骁龙 778G | Adreno 642L | 中 |
| 骁龙 7 Gen 3 | Adreno 720 | 中（偏高） |
| 骁龙 7+ Gen 3 | Adreno 732 | 中高 |
| 天玑 8100 | Mali-G610 MC6 | 中 |
| 天玑 8200 | Mali-G610 MC6 | 中 |
| 天玑 8300 | Mali-G615 MC6 | 中（偏高） |
| 天玑 8400 | Mali-G720 MC7 | 中高 |

注：用户提到的「7Gen2」若指骁龙 7+ Gen 2，其 GPU 为 Adreno 725，档位介于 7 Gen 3 与 7+ Gen 3 之间，按中高处理【经验推断】。

### 6.3 高档（推荐：高画质）

| 芯片 | GPU | 推荐档位 |
|---|---|---|
| 骁龙 888 | Adreno 660 | 高（注意发热降频） |
| 骁龙 8 Gen 1 | Adreno 730 | 高（注意发热降频） |
| 骁龙 8 Gen 2 | Adreno 740 | 高 |
| 骁龙 8 Gen 3 | Adreno 750 | 高（用户真机，待实测） |
| 骁龙 8 至尊版（8 Elite） | Adreno 830 | 高 |
| 天玑 9000 | Mali-G710 MC10 | 高 |
| 天玑 9200 | Immortalis-G715 MC11 | 高 |
| 天玑 9300 | Immortalis-G720 MC12 | 高 |
| 天玑 9400 | Immortalis-G925 MC12 | 高 |

GPU 对应关系来源（官方优先）：高通骁龙 888 产品简报（Adreno 660）https://www.qualcomm.com/content/dam/qcomm-martech/dm-assets/documents/prod_brief_qcom_sd888_5g_0.pdf ；联发科天玑 9300 官方页（Immortalis-G720 MC12）https://www.mediatek.com/products/smartphones/mediatek-dimensity-9300 ；Arm Immortalis-G720 官方规格 https://support.arm.com/compute-ip/immortalis-g720 。其余型号 GPU 型号为公开规格常识，个别以厂商产品页为准。

---

## 7. 性能分档建议【经验推断，需真机校准】

校园场景特征：大面积静态建筑（合并后 draw call 低）、NPC 动态物体、单方向光+阴影是主要开销。分档如下：

| 参数 | 低档 | 中档（默认） | 高档 |
|---|---|---|---|
| 3D 分辨率缩放 scaling_3d_scale | 0.6 | 0.8 | 1.0 |
| 阴影 | 关或仅主楼近距离 | 开，2048 图集、距离 120m | 开，4096、距离 200m |
| NPC 数量 | 12 | 25 | 40 |
| 帧率上限 | 30 | 60 | 60（可解锁至屏幕刷新率） |
| MSAA | 关 | 关（靠分辨率缩放） | 2x 可选 |
| 树木/路灯等装饰密度 | 50% | 100% | 100% + 远景湖面/农田 |

依据：Godot 官方称分辨率缩放是影响 GPU 负载最直接的手段之一，对移动 GPU 尤其重要，运行时可改 Viewport 的 `scaling_3d_scale`。
https://docs.godotengine.org/en/stable/tutorials/3d/resolution_scaling.html

### 运行时检测方法

1. **初档判定**：用 `RenderingServer.get_video_adapter_name()` / `get_video_adapter_vendor()` 读 GPU 名，按第 6 节表匹配 Adreno/Mali 型号给初始档；匹配不到默认中档。
   - https://docs.godotengine.org/en/4.3/classes/class_renderingserver.html
   - 注意 `OS.get_video_adapter_driver_info()` 官方注明仅 Linux/Windows 支持，安卓上不要依赖它。
   - https://docs.godotengine.org/en/4.3/classes/class_os.html
2. **自适应修正（更重要）**：GPU 名字判定只作起点；运行时监测帧时间滑动平均，持续高于目标（如 60fps 档 >18ms）则逐步下调 scaling_3d_scale（下限 0.5），持续富余则上调（上限为档位值）。避免某台机器因 ROM 调度/散热被误判。
3. 设置里提供手动低/中/高覆盖，手动选择后不再自动改档（自适应缩放仍可在档内工作）。

---

## 8. 给开发 Agent 的落地清单

1. Godot 用当前 stable（≥4.5，推荐 4.7.2 或更新 stable）+ 官方导出模板；JDK 17；SDK 包按官方文档：platform-tools、build-tools/36.1.0、platforms/android-36、NDK 29。
2. 渲染器 Compatibility；minSdk 31；targetSdk 跟随模板默认 36；只勾 arm64-v8a。
3. CI 构建后强制跑第 3.3 节三条校验（llvm-objdump LOAD 对齐、zipalign -P 16），不合格即失败。
4. 纹理 VRAM Compressed（ETC2）+ Mipmaps；UI Lossless。
5. 画质三档 + GPU 名初判 + 帧时间自适应缩放；默认中档、60fps 上限。
6. 出包后先在用户一加 Ace 5（骁龙 8 Gen 3 / Android 17）实测，再找一台天玑机（任意 8100/8300 级别即可）验证 Mali 路径；实测结果回填第 6 节表格，把「理论兼容」逐台改成「实测」。

## 参考链接汇总（官方）

- Godot 渲染器总览：https://docs.godotengine.org/en/stable/tutorials/rendering/renderers.html
- Godot 安卓导出：https://docs.godotengine.org/en/stable/tutorials/export/exporting_for_android.html
- Godot 分辨率缩放：https://docs.godotengine.org/en/stable/tutorials/3d/resolution_scaling.html
- Godot 纹理导入：https://docs.godotengine.org/en/4.4/tutorials/assets_pipeline/importing_images.html
- Android API level / uses-sdk：https://developer.android.com/guide/topics/manifest/uses-sdk-element.html
- Android 16KB page size：https://developer.android.google.cn/guide/practices/page-sizes?hl=en
- Android Vulkan 建议：https://developer.android.com/games/develop/vulkan/native-engine-support
- Android OpenGL ES / ETC2：https://developer.android.com/develop/ui/views/graphics/opengl/about-opengl?authuser=0&auto_signin=false
- Android 纹理压缩格式：https://developer.android.com/guide/playcore/asset-delivery/texture-compression
- Android ABI：https://developer.android.com/ndk/guides/abis.html
- 高通 Adreno 图形概览：https://docs.qualcomm.com/doc/80-70030-19/topic/graphics-overview.html
- 高通 Adreno 最佳实践：https://docs.qualcomm.com/doc/80-78185-2/topic/mobile_best_practices.html
- 联发科天玑 9300：https://www.mediatek.com/products/smartphones/mediatek-dimensity-9300
- Arm Immortalis-G720：https://support.arm.com/compute-ip/immortalis-g720

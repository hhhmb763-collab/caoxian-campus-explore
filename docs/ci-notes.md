# Godot 4.4 安卓 CI 调研笔记（M5 预研）

> 状态：**预研，未触发任何构建**。本文区分「已核实」（官方文档 / 多个真实 CI 示例交叉确认）
> 与「待首次构建验证」（逻辑上成立、但必须跑一次 GitHub Actions 才能确证）。
> 配套文件：`export_presets.cfg`、`.github/workflows/build-android.yml`。
> 目标：Godot 4.4.1、arm64-v8a only、包名 `io.github.hhhmb763.caoxiancampus`、
> 应用名「曹县校园探索」、版本从 0.1.0 起、公开仓库 `hhhmb763-collab/caoxian-campus-explore`。

## v0.2.0 双变体定版（现行 CI，以本节为准）

> 下文为 M5 前 4.4.1 非 Gradle 预研记录，保留作历史；现行流水线已是
> Godot 4.5.1 + Gradle（minSdk31/target35、16KB 断言、日志密钥注入、
> 四层缓存：引擎/模板、Android SDK/NDK、Gradle、导入缓存），细节以
> `.github/workflows/build-android.yml` 为准。依据：
> `docs/high-quality-characters-plan.md` §1/§4/§5/§6、本地官方文档 4.5
> `classes/class_projectsettings.rst`（rendering_method[.mobile]）、
> `classes/class_renderingserver.rst`（get_current_rendering_method）、
> `tutorials/rendering/renderers.rst`、`tutorials/export/exporting_projects.rst`
> （--export-release）。

- **机制**：同一代码、同一 `export_presets.cfg` preset、同包名
  `io.github.hhhmb763.caoxiancampus`、同一签名 Secrets。Export 步骤内
  顺序构建两包：先把 `project.godot` 的 `renderer/rendering_method` 与
  `renderer/rendering_method.mobile` 两行切到 `gl_compatibility` 出标准版
  `CaoxianCampus-v<版本>-arm64.apk`，再切到 `mobile` 出高画质版
  `CaoxianCampus-v<版本>-arm64-hq.apk`；切换后 grep 断言两行各恰一处
  等于目标值，步骤结束/失败 trap 恢复原 `project.godot`。高画质构建前
  只清 Gradle 输出 `android/build/build` 防增量沿用标准版 pck（模板
  工程本体在 `android/build`，官方 android_gradle_build 章，勿删）；
  工具/Gradle/导入缓存四层不变（缓存 key 不含渲染方法，仓库文件未改）。
- **FileProvider 安装器补丁**（v0.2.0，双变体都带）：`--install-android-build-template`
  须与 export 连用，故标准版首导出装模板到 `android/build` 后，CI 用
  python 文本插入（幂等、不重写 manifest）给
  `android/build/src/main/AndroidManifest.xml` 注入
  `androidx.core.content.FileProvider`（authorities
  `io.github.hhhmb763.caoxiancampus.fileprovider`、exported=false、
  grantUriPermissions=true、meta-data FILE_PROVIDER_PATHS ->
  `@xml/file_paths`）+ `REQUEST_INSTALL_PACKAGES` uses-permission
  （preset custom_permissions 已声明，双保险 merger 去重），并写
  `res/xml/file_paths.xml`（files-path updates/，对应 user://updates）。
  随后不带 install 标志重导出标准版（防重装冲补丁）再导出高画质版。
  模板依赖含 androidx.fragment/core-splashscreen/documentfile（传递
  依赖 androidx.core，FileProvider 类在包内）；Verify 断言双包
  REQUEST_INSTALL_PACKAGES 权限、manifest provider/authorities/meta-data、
  dex 内 `Landroidx/core/content/FileProvider;` 存在，缺一即红。
  游戏内 `update_checker.gd` 下载校验后以 JavaClassWrapper +
  AndroidRuntime（官方 javaclasswrapper_and_androidruntimeplugin 章）
  getUriForFile 生成 content:// URI + ACTION_VIEW/APK MIME/授权 flag
  调系统安装器，未授权「安装未知应用」先跳设置页，失败回退 Release 页。
- **双变体断言**（Verify 步骤函数对两包各跑一遍，任一不过即红）：
  apksigner 有效、包名、versionName、versionCode（tag 推导）、
  minSdk 31、targetSdk 35、仅 `arm64-v8a`、INTERNET 权限、
  `log_config.cfg` 入包、docs 截图不入包、全部 .so ELF LOAD 对齐
  ≥16KB（llvm-objdump）、`zipalign -c -P 16`；另断言两包签名证书
  SHA-256 指纹一致（同签名可互相覆盖）、`SHA256SUMS` 恰两行。
- **Release**（tag 触发）：并列双 APK + `SHA256SUMS`，说明 = CHANGELOG
  对应小节 + 选包指引（高画质版适合骁龙 8 系/天玑 9000 系等中高端；
  闪退/花屏装标准版覆盖回退，同包名同签名数据保留）。push main /
  手动构建只出 artifact（双 APK + SHA256SUMS，保留 30 天）。
- **游戏内更新选包**：`scripts/systems/update_checker.gd` 以
  `RenderingServer.get_current_rendering_method() == "mobile"` 判定
  高画质变体选 `-hq` 资产，否则选标准版（评分制与资产顺序无关，
  旧单包 Release 回退唯一包）；加速源/SHA256（按包名匹配双行
  SHA256SUMS）/安装逻辑不变。高画质包在 Vulkan 不支持设备回退
  OpenGL 时实际方法非 mobile，更新自动切标准版。
- **未验证**：双变体 CI 实跑（待总协调推 tag）、高画质版真机启动/
  实际渲染方法=mobile、双包互覆盖数据保留、游戏内更新真机选包、
  FileProvider 真机调起系统安装器（补丁注入/断言待 CI 实跑确证）。

## 方案总览

| 触发 | 行为 |
|---|---|
| push `main` | 构建 release APK，上传 artifact（保留 30 天），不发布 |
| push tag `v*`（如 `v0.1.0`） | 构建 + `gh release create` 自动发布 Release，附 `CaoxianCampusExplore-v<版本>.apk` |
| `workflow_dispatch` | 手动构建，可选填版本号覆盖，仅 artifact |

流水线：checkout → JDK 17 → 定版本号 → 下载 Godot 4.4.1 + 导出模板 →
补齐 Android SDK（platform 35 / build-tools 35.0.1）→ keystore（secrets 或临时生成）→
headless 导入工程 → 写 editor settings → sed 注入 keystore 占位符与版本号 →
`godot --headless --export-release "Android" build/CaoxianCampusExplore-v<版本>.apk` →
`apksigner verify` + `aapt2 dump badging` 校验 → artifact →（tag 时）Release。

关键取舍：**非 Gradle 构建**（`gradle_build/use_gradle_build=false`、`export_format=0` 出 APK）。
这是 Godot 的「预编译模板 APK」路径，不需要 NDK/CMake/Gradle 模板，CI 最简单、最快；
代价是不能自定义 AndroidManifest/Java 代码、不能出 AAB、不能接 Android 插件。
将来若要上 Google Play（必须 AAB）或接插件，再切 Gradle 构建（见下文坑 6）。

## 已核实的事实

### 1. 下载地址与资产名（Godot 4.4.1）

- 引擎：`https://github.com/godotengine/godot/releases/download/4.4.1-stable/Godot_v4.4.1-stable_linux.x86_64.zip`
  - Godot 4.x **没有**单独的 headless 构建（3.x 才有 `linux_headless.64`），
    标准 Linux 编辑器二进制加 `--headless` 标志即无头运行；不要下 `_linux_headless` 命名（不存在）。
  - 本项目是 GDScript，不需要 Mono/.NET 版。
- 导出模板：同目录下 `Godot_v4.4.1-stable_export_templates.tpz`。
- 模板版本必须与引擎**逐位一致**（4.4.1 引擎只能用 4.4.1 模板），升级引擎时两个一起升。

### 2. 导出模板安装目录

- Linux：`~/.local/share/godot/export_templates/4.4.1.stable/`
  （注意是 `export_templates` 不是旧版的 `templates`，且目录名带 `.stable` 后缀）。
- `.tpz` 本质是 zip，内含一层 `templates/` 目录；解压后把 `templates/*` 移入上面的目录，
  其中应有 `version.txt`、`android_debug.apk`、`android_release.apk`、`android_source.zip` 等。
- 目录名错一位，报错就是「No export template found」类信息，且不告诉你期望路径——先 `ls` 该目录排查。

### 3. JDK 与 Android SDK 版本（Godot 4.4 官方要求）

- OpenJDK **17**（官方推荐；更高版本「也支持」但兼容性以 17 为准，CI 用 `setup-java` temurin 17）。
- Android SDK Platform-Tools 35.0.0+、Build-Tools **35.0.1**、Platform **35**、Command-line Tools latest。
- NDK r28b / CMake 3.10.2 只在 Gradle 构建/编译原生代码时需要；非 Gradle 路径可不装，流水线未装。
- GitHub `ubuntu-24.04` runner 预装 Android SDK，路径在 `$ANDROID_HOME`（= `$ANDROID_SDK_ROOT`），
  但预装的 build-tools/platform 版本会随镜像漂移，所以流水线用 `sdkmanager` **显式补装钉死版本**
  并先 `yes | sdkmanager --licenses` 接受许可，不依赖镜像现状。
- `sdkmanager` 在 `$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager`（流水线带了 find 兜底）。

### 4. Editor settings（CI 里最容易漏的一步）

- SDK/Java/debug keystore 路径**不在工程里**，而在每用户一份的 editor settings：
  Linux 路径 `~/.config/godot/editor_settings-4.tres`，是 Godot `.tres` 文本资源，格式：
  ```ini
  [gd_resource type="EditorSettings" format=3]

  [resource]
  export/android/android_sdk_path = "/usr/local/lib/android/sdk"
  export/android/java_sdk_path = "/path/to/jdk17"
  export/android/debug_keystore = "/home/runner/.android/debug.keystore"
  export/android/debug_keystore_user = "androiddebugkey"
  export/android/debug_keystore_pass = "android"
  ```
- `android_sdk_path` 指向 SDK 根目录（其下应有 `platform-tools/adb`）；`java_sdk_path` 指向 JDK 根目录（不是 `bin/`）。
- debug keystore 三件套（路径/用户/密码）要么全填要么全空；即使只导 release，
  校验阶段也可能检查它，流水线用标准 `androiddebugkey`/`android` 现生成一份。
- 流水线在「导入工程」之后再写这个文件，避免编辑器首次运行生成默认 settings 时把我们写的值覆盖掉。

### 5. Keystore 与签名

- `--export-release` 用 preset 的 `keystore/release*` 签名；`--export-debug` 用 debug keystore。
  release keystore 缺失/配错时，历史行为是**可能静默产出未签名 APK**（装不上），
  所以流水线加了 `apksigner verify` 硬门禁，签不上就红，不会把坏包发出去。
- Godot 的 keystore 密码与 key 密码**必须相同**（只有一个密码字段）。
- 官方支持环境变量覆盖 preset 中的 keystore 配置（优先级更高）：
  `GODOT_ANDROID_KEYSTORE_RELEASE_PATH` / `_USER` / `_PASSWORD`（debug 对应 `_DEBUG_`）。
  流水线双保险：既 sed 注入 `export_presets.cfg` 占位符，又在导出步骤设这三个环境变量。
- 环境变量里**不要写 `~`**（YAML 不展开，Godot 会当字面路径），一律绝对路径。
- Secrets 约定（仓库 Settings → Secrets and variables → Actions）：
  - `ANDROID_KEYSTORE_BASE64`：`base64 -w 0 release.keystore` 的输出（单行）。
  - `ANDROID_KEYSTORE_ALIAS`：key 别名（也兼容 `ANDROID_KEYSTORE_USER`）。
  - `ANDROID_KEYSTORE_PASSWORD`：keystore/key 密码（两者须相同，建议只用字母数字，避免特殊字符坑）。
- 无 secret 时流水线在 CI 内临时生成 keystore（随机密码、日志掩码），保证任何人 fork 后也能构建；
  但**每次构建签名都不同**，新 APK 无法覆盖升级旧版（`INSTALL_FAILED_UPDATE_INCOMPATIBLE`），需先卸载。
  tag 发布若仍用临时 keystore，流水线与 Release notes 都会打警告——正式发版前务必配齐三个 secret，
  且 keystore 文件本身要离线备份，丢了就永远无法给已装用户发升级包。
- 注入密码后**绝不要 `cat export_presets.cfg`**（密码会进日志；secret 虽有掩码，临时密码靠 `::add-mask::`）。
  keystore 解码到 `$RUNNER_TEMP` 而非工作区，避免被误打进 artifact。

### 6. preset 关键字段

- `architectures/arm64-v8a=true`，其余架构全 false（arm64 only，包更小；32 位老机装不了，属预期）。
- `package/unique_name="io.github.hhhmb763.caoxiancampus"`、`package/name="曹县校园探索"`、
  `version/name="0.1.0"`、`version/code=1`（CI 构建时会按版本号重算 code，见下）。
- `screen/immersive_mode=true` 沉浸式全屏；**横屏**不在 preset 里，在 `project.godot` 的
  `display/window/handheld/orientation="landscape"`（工程已设）。
- `gradle_build/min_sdk=""`、`target_sdk=""` 留空 = 用模板默认值（4.4 模板默认 minSdk 24 / targetSdk 35，
  待首次构建用 `aapt2 dump badging` 确证）。非 Gradle 时手填这两个值有被校验拒绝的报告，留空最稳。
- `permissions/internet=false`：离线探索游戏先不开网络权限；将来做应用内更新检查再打开。
- 启动图标三项留空 → 回退链：主图标→工程图标（`icon.svg`）→Godot 默认图标。
  SVG 能否被正确栅格化成各密度图标待验证；正式版建议补 192×192 主图标 + 432×432 自适应图标 PNG。
- `project.godot` 里 `textures/vram_compression/import_etc2_astc=true` **必须为 true**（工程已设），
  否则安卓导出报一个几乎无信息的「configuration errors」空白错误。

### 7. 版本号策略

- tag `v0.1.0` → `version/name=0.1.0`；push main / 手动构建默认取 preset 里的 `version/name`。
- `version/code` 由 CI 按语义化版本推导：`major*10000 + minor*100 + patch`（0.1.0→100，1.2.3→10203），
  保证每版递增、能覆盖升级。preset 里写的 `version/code=1` 只是本地占位，CI 产物以推导值为准。
  注意：若将来出 `0.10.0` 这类 minor≥100 的版本公式会进位冲突——正常迭代到不了，届时改公式即可。
- Release notes 取 `CHANGELOG.md` 中 `## v0.1.0`（兼容 `## 0.1.0`、`## [v0.1.0]`）小节，
  到下一个 `##` 为止；找不到该小节则用 `gh release create --generate-notes` 自动生成。
  发版流程建议：先在 CHANGELOG 写好 `## vX.Y.Z` 小节并更新 preset 的 `version/name`，再打 tag 推送。
- tag 含 `-`（如 `v0.2.0-beta1`）自动标为 prerelease；Release 已存在时重跑流水线只覆盖上传 APK，不报错。

### 8. 其他已核实细节

- 导出前必须先导入工程：CI 里没有 `.godot/` 导入缓存，直接 `--export-release` 会因资源未导入失败；
  流水线先跑 `godot --headless --path . --import`（失败则退回 `--editor --quit` 再试）。
- `--export-release "Android" <path>` 的 preset 名必须与 preset 的 `name=` 逐字一致；
  输出路径相对工程根，父目录流水线预先 `mkdir -p build`。
- `permissions: contents: write` 是 `gh release create` 必需的；`GH_TOKEN` 用内置 `github.token`。
- `concurrency.cancel-in-progress: false`：同 ref 的构建排队等待，不取消正在跑的构建。
- YAML 里 `on:` 在 YAML 1.1 解析器（如 Python yaml）下会被读成布尔 `True`，属正常现象，
  GitHub Actions 用 YAML 1.2 语义，不受影响；本地校验脚本要注意这一点。

## 待首次构建验证（按风险排序）

1. **手写 preset 是否被 4.4.1 完全接受**：本 preset 是按 4.4 字段表手写的（含 `keystore/release*` 占位符），
   未经编辑器 GUI 保存过。新版编辑器保存时可能把 keystore 密码拆到 `.godot/export_credentials.cfg`，
   手写进 `export_presets.cfg` 是否仍被读取需实测——流水线已用官方环境变量覆盖兜底，
   即使 sed 注入的密码被忽略，环境变量也能保证签名正确；首次构建看 `apksigner --print-certs` 的证书指纹确认。
2. **runner 镜像的 SDK 布局**：`ubuntu-24.04` 上 `$ANDROID_HOME` 与 `cmdline-tools/latest` 是否如预期；
   流水线带了报错诊断（打印路径/`ls`），若镜像变更，按日志调整即可。
3. **模板默认 minSdk/targetSdk**：预期 24/35，用校验步骤的 `aapt2 dump badging` 输出确证；
   若 targetSdk 过低导致新系统（如 Android 17）安装受限，需切 Gradle 构建手填 target_sdk。
4. **`icon.svg` 图标回退效果**：装机看桌面图标是否为工程图标而非 Godot 默认机器人头；
   若是后者，补 PNG 图标并填 `launcher_icons/*`。
5. **沉浸式 + 横屏实机表现**：刘海/挖孔遮挡、手势条区域；必要时再开 `screen/edge_to_edge` 并做安全区适配。
6. **导入步骤的退出行为**：`--import` 在 4.4.1 headless 下是否干净退出（个别版本会挂住或非零退出），
   流水线已带 `--editor --quit` 兜底；若仍卡住，给该步加 `timeout` 并看日志。
7. **APK 体积与启动**：arm64 模板 + 程序化场景的包体积、冷启动、GL Compatibility 渲染在真机（OnePlus PKG110）上的帧率。
8. **CHANGELOG 小节提取**：首次 tag 前确保有 `## v0.1.0` 小节，验证 notes 截取边界（不吞下一节、不丢首行）。

## 常见报错与对策速查

| 症状 | 大概率原因 | 对策 |
|---|---|---|
| `No export template found` / 模板相关报错 | 模板目录名不对（缺 `.stable`、写成 `templates/`）或版本与引擎不一致 | `ls ~/.local/share/godot/export_templates/`，确认 `4.4.1.stable/android_release.apk` 存在 |
| `Invalid Android SDK path` / 找不到 adb | editor settings 未写或路径错 | 检查 `editor_settings-4.tres` 三个路径；`android_sdk_path` 下须有 `platform-tools/adb` |
| 导出成功但 APK 装不上 / `apksigner verify` 失败 | release keystore 未生效，产出未签名包 | 查 secrets 三件套、别名/密码；看导出日志 keystore 相关行 |
| `INSTALL_FAILED_UPDATE_INCOMPATIBLE` | 新旧 APK 签名不同（临时 keystore 每次都变） | 卸载旧版再装；正式版配齐签名 secrets 后签名恒定 |
| 空白的 configuration errors | `import_etc2_astc` 未开，或 preset 字段非法 | 确认 `project.godot` 该项为 true；对照本文 preset 字段表 |
| `sdkmanager: command not found` / license 报错 | runner SDK 布局变化或未接受许可 | 用 `$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager` 全路径；先 `--licenses` |
| Java 版本相关报错（class file version 等） | JDK 不是 17 | `setup-java` 钉 temurin 17；`java_sdk_path` 指向该 JDK 根目录 |
| `gh release create` 403 | 缺 `permissions: contents: write` 或 token 未传 | workflow 顶层已声明；步骤 env 传 `GH_TOKEN: ${{ github.token }}` |
| Release 已存在导致失败 | 重跑同一 tag | 流水线已处理：存在则 `gh release upload --clobber` |
| 密码含特殊字符导致 sed 注入损坏 | `&`、`|`、`\` 未转义 | 流水线已转义；仍建议 keystore 密码只用字母数字 |

## 后续优化（不在本次预研范围）

- 缓存 Godot 引擎+模板（`actions/cache`，约 1GB）或只解压 tpz 里的 `android_*` 模板，缩短构建时间。
- 切 Gradle 构建出 AAB / 接 Android 插件：需 `Project > Install Android Build Template` 生成 `android/` 目录、
  装 NDK/CMake、`use_gradle_build=true`，并把 `android/` 的生成物处理好再入库。
- 构建前加 headless 脚本校验/冒烟（`godot --headless --path . --quit-after 10`）作为门禁。
- 应用内更新检查（读 GitHub Releases）时记得打开 `permissions/internet=true`。

## 参考来源

- Godot 官方文档《Exporting for Android》：https://docs.godotengine.org/en/stable/tutorials/export/exporting_for_android.html
  （JDK 17、SDK 组件版本、editor settings 两路径、keystore 环境变量表；4.4 时代版本要求 build-tools 35.0.1 / platform 35）
- Godot 4.4.1 发布资产命名（`Godot_v4.4.1-stable_linux.x86_64.zip` / `_export_templates.tpz`）：
  https://github.com/godotengine/godot/releases （多个真实项目 CI 交叉确认）
- 真实项目 export_presets.cfg 字段表与 CI 示例（模板目录、editor_settings-4.tres 写法、临时 keystore 做法）：
  多个公开仓库的 workflow/preset 交叉比对后取交集，手写 preset 字段以此为准。

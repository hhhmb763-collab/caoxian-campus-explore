# 代码审查修复与验证记录

> 对应 `docs/code-review.md`（CR-01~CR-65）。未验证不写已验证；真机项统一待 v0.1.0 出包后实测。

## 阻断（4/4 已修）

| 编号 | 修复 | 验证 |
|---|---|---|
| CR-01 入口封死 | 玻璃门推拉开启中央留 2.75m 通道；食堂/场馆侧门开 3.2m 洞；主楼石材带避门洞；**步行实测发现入口台阶首级 0.24m+基座边缘 0.35m 仍挡玩家，台阶改斜坡碰撞（主门+侧门）** | 物理步行测试：14 栋逐栋门前 4m 朝门走 3 秒，**14/14 进入室内**（headless，Godot 4.4.1） |
| CR-02 家具不可见 | 家具 MMI position 设建筑中心，实例变换/custom_aabb 相对坐标 | 射线/断言脚本 PASS（职高宿舍家具原点与 AABB 正确）；室内截图待真机 |
| CR-03 日志断链 | workflow 入库、Secrets 注入 log_config.cfg、preset 开 INTERNET、include_filter 含 cfg、CI 断言入包+权限 | CI 构建校验（见 M5 构建记录）；真实上报待真机 |
| CR-04 CI 定版 | Godot 4.5.1+Gradle、minSdk31/target35、NDK r28b/CMake、16KB 断言、缓存构建工具 | CI aapt2/ELF/zipalign 断言（见构建记录） |

## 错误（13/13 已修）

| 编号 | 修复 | 验证 |
|---|---|---|
| CR-05 模态键盘绕过 | Player/Vehicle input_enabled 全路径查；模态互斥开一关一 | 集成自测 PASS |
| CR-06 返回键退出 | quit_on_go_back=false + GO_BACK 依次关地图/设置/对话 | 自测 PASS；真机待测 |
| CR-07 按钮压摇杆 | 左列上移、校服移右上、性能窗移位，720 高无重叠 | 坐标核算；截图待真机 |
| CR-08 下车朝向 | set_yaw_deg 统一入口 | 自测 PASS |
| CR-09 驾驶坐标 | 驾驶同步玩家本体 + effective_pos 共用 | 自测/逻辑验证；真机待测 |
| CR-10 车灯朝后 | 去掉 Y180 旋转 | 自测 PASS |
| CR-11 树灯种进建筑 | main 内 AABB 剔除（树 96→49、路灯 33→21）+ Campus.is_point_blocked 辅助 | 脚本断言保留点位零违规 |
| CR-12 停车场双车 | 删程序化 16 辆，留 Kenney 车 | 截图待复核 |
| CR-13 日志在途记账 | 条目唯一 id 按 id 删除，裁剪跳过在途 | 假服务器 47 断言 PASS |
| CR-14 手动上传状态机 | 标记绑定反馈条目 id，失败立即回执不假报成功 | 假服务器断言 PASS |
| CR-15 隐私表述 | 文案如实描述、关开关清队列、手动提示待传条数 | 假服务器断言 PASS |
| CR-16 URL 白名单 | 强制 https://log.700370.xyz 否则禁用；APK 密钥可提取已注明服务端收紧 | 白名单 7 例断言 PASS |
| CR-17 临时签名/sed 密码 | 缺签名 Secrets 构建直接失败；去 sed，仅环境变量注入；正式 keystore 存 Secrets | CI 校验 |

## 风险（CR-18~CR-44）

已修：CR-18 摇杆推满疾跑、CR-19 地图 device 去重、CR-20 性能窗 bind/样本、CR-21 设置非法值收敛、CR-22 setup/teleport 拆分、CR-23 道路裁剪穿楼、CR-24 校门柱/伸缩门/门卫室碰撞、CR-25 校外地面碰撞、CR-26 看台入口斜坡、CR-27 雪落距/室内关粒子/覆盖层、CR-28 昼夜预设时刻、CR-29 对话地点池/可互动优先、CR-30 打卡出生点/高度、CR-31 传送下车竞态、CR-32 电车生成贴地/toast、CR-33 电车相机防穿墙/far 统一、CR-34 NPC 路线避让/隐藏停动画、CR-35 室内通道/错高/空腔门/家具碰撞、CR-37 日志去重跨会话、CR-39 队列原子持久化/4xx 分类、CR-40 包内容管控（docs 排除、log_config 入包断言）、CR-41 CI 断言门禁、CR-42 退避不可绕过、CR-43 HTTP 上限/重定向、CR-44 文档串版 sweep+CHANGELOG v0.1.0。
验证：headless import+运行无脚本错误、集成自测 20 项、假服务器 47 断言、射线断言、步行进门 14/14。真机项（触屏/返回键/帧率/字体/驾驶手感）未验证。

部分/排期：CR-36 数据驱动硬编码与 schema 校验（下期）；CR-38 4.5 Logger 真实捕获待出包真机验证；CR-34 NPC 无碰撞体穿玩家（仅路线避让，下期）。

## 优化（CR-45~CR-65）

本期未做，排期下期并在 Release 说明标注已知问题：全校批次剔除、阴影分档、树密度碰撞同步、粒子真缩放、每帧分配、纹理 mipmap/triplanar、draw call 口径、日志写盘节流、夜晚玻璃随机亮灭、glow 颜色、拍照连拍覆盖、校服一致性、天气快捷按钮、Label3D 背面镜像、WB 碰撞近似、目录命名偏差、资产许可三缺口、IMPLEMENTED 表格、版本号校验（workflow 已加正则）、固定横屏方向。

## M5 构建记录（2026-12-22）

- main 构建 run 51082896324 成功（3m35s，首次缓存未命中）；tag v0.1.0 构建 run 51083791204 成功（1m36s，Godot/SDK/Gradle/导入缓存全命中，下载步骤跳过）。
- CI 断言全过：包名、versionName 0.1.0/versionCode 100、minSdk 31、targetSdk 35、仅 arm64-v8a、INTERNET、log_config.cfg 入包、docs 截图未入包、ELF LOAD ≥16KB、zipalign -P 16、apksigner 验证。
- Release：https://github.com/hhhmb763-collab/caoxian-campus-explore/releases/tag/v0.1.0 ，APK 77,025,474 字节，附 SHA256SUMS。
- 构建中修复：ANDROID_HOME/ANDROID_SDK_ROOT 双路径冲突；aapt2 断言标签 minSdkVersion。

## v0.1.1 修复（CR-66~CR-69）

- CR-66 楼梯穿模：洞口西缘 35%→13%（净高≥2.6m）；踏步顶面下移半踢面与斜坡面齐平；斜坡顶面与坡线重合去凸唇；扶手栏板加碰撞；平台去双层碰撞；女生宿舍 x31/w66、男生宿舍 x99/w64 消除重叠。验证：物理步行逐栋逐层上/下（headless），已完成 59 项全 ok、脚底穿模量 max 0.026m（原约 0.25m）；全量 114 项因 headless 实时物理超时未跑完，真机待测。
- CR-67 电车视角：驾驶中右半屏拖动环绕相机、松手缓慢回正，与摇杆多点触控并行；自测模拟拖动验证。
- CR-68 120 帧：run/max_fps 60→120、vsync 启用、Swappy 严格模式、设置页显示刷新率与 max_fps 实值；真机 120Hz 实测待用户。
- CR-69 主角走路动画：见 IMPLEMENTED.md 与 docs/walk_anim.png；真机观感待测。

- CR-70 版本同步：project.godot/export_presets/CHANGELOG/changelog.json/IMPLEMENTED 统一 v0.2.0。
- CR-71 CI 双变体断言：双 APK sha256 必须不同 + 包体 ≤150MB 断言（渲染方法切换由导出前 project.godot 目标值断言+trap 恢复保障）。
- CR-72 湿地面接线：weather 调 WB.set_wetness（双变体）。
- CR-75 FXAA 叠加：高/中档仅 aa_mode=0 时开 FXAA。
- 书包 Q 版固定：真实比例建模+BoneAttachment3D 绑 spine_03+弹簧次级晃动，行走位移实测非零（docs/hq_backpack.png），真机待测。
- 脚陷地面：模型抬升 0.052m+疾跑附加，NPC 同步，鞋底量测 ±5mm（docs/hq_feet.png），真机待测。
- CR-86 导入挂起：9 张 PBR 贴图改无损导入（compress/mode=0，与人物贴图一致，512²/256² 包体增量可控）；`docs/.gdignore` 使截图不再参与导入；导入缓存 key 升 v2 不回退旧 VRAM 缓存；Import 步骤加 10 分钟超时。验证：本地副本全量 import 12.4 秒完成（修复前 180 秒超时）；CI 双变体构建结果见 Release。

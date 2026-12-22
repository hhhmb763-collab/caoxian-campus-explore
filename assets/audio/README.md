# 音频（v0.1.2）

全部音效与环境氛围由 `generate_audio.py` 程序化合成（numpy，确定性种子），
**许可自有、无第三方采样**，重新生成：`python3 generate_audio.py`。

格式：22050 Hz 单声道 16-bit WAV，共 24 个文件约 2.38 MB。
选 WAV 而非 Ogg：短音效与循环播放 CPU 低、循环点精确无编码延迟；
循环文件内嵌 `smpl` chunk 前向循环点（Godot 导入默认 Detect from WAV），
`scripts/systems/audio_manager.gd` 运行时也会显式设置 `loop_mode` 双保险。

## 一次性音效
`footstep_outdoor` / `footstep_indoor` 脚步、`ui_click`、`jump`、`land`、
`horn` 汽车喇叭、`thunder` 雷声、`bird_chirp` 鸟鸣、`bell` 上下课铃、
`dialog` 对话提示、`checkin` 打卡成功。

## 载具/天气循环
`vehicle_ebike_loop` 电车电机、`vehicle_car_loop` 汽车引擎怠速、
`helicopter_loop` 直升机旋翼、`rain_loop` 雨声、`snow_wind_loop` 雪天风声。
载具循环基频取整周期、环境循环尾部交叉淡入头部，接缝无跳变。

## 场景环境氛围循环
`amb_plaza` 广场鸟鸣风声、`amb_playground` 操场哨声呼喊、
`amb_teaching` 教学楼朗读回声、`amb_canteen` 食堂嘈杂餐具声、
`amb_dorm` 宿舍安静水声、`amb_rain_eaves` 雨天屋檐滴水、
`amb_night` 夜晚虫鸣、`amb_vehicle_interior` 载具内闷响。
氛围为噪声滤波/音调组合的合成感，不求真实录音。

播放与区域判定逻辑见 `scripts/systems/audio_manager.gd` 文件头接口说明。
注：`weather.gd` 现有自带程序化雷声，集成 AudioManager 时雷声二选一避免叠音。

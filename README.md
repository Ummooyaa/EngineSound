<div align="center">

# 🏎️ 声浪模拟 EngineSound

![version](https://img.shields.io/badge/version-2.0.2-blue) ![iOS](https://img.shields.io/badge/iOS-17%2B-lightgrey) ![license](https://img.shields.io/badge/license-MIT-green) ![original](https://img.shields.io/badge/原创-非%20Fork-green)

**[English](#english) · [中文](#中文)**

</div>

<a id="english"></a>

## English

EngineSound turns your e-bike into a sports car. GPS speed 0-35 km/h maps directly to revs (35 = redline, no gears — e-bikes have none; optional shift sound effect). Twenty-six vehicles: V8 muscle, V12 supercar, motorcycle, turbo four-cylinder with blow-off valve, Lamborghini V10, Maserati V8, Ferrari V12, Porsche flat-six, Dodge Hellcat supercharged, Harley V-twin, Kawasaki inline-four, Ducati L-twin, jet aircraft, guzheng, horse hooves, train clatter, wind chime, taiko drums, animal calls, US police/fire/ambulance sirens (use with caution on public roads), tank tracks, helicopter, F1 car, steam train whistle. Reverse beeper (manual switch, GPS cannot tell reverse) plus CoreMotion accelerometer fusion: launch/acceleration/braking/reverse detection and low-speed speed estimation. Connect a Bluetooth speaker for the full effect.

### Features
- **GPS drive mode**: speed → RPM directly (0-35 km/h, optional shift effect); acceleration shapes the throttle feel
- **CoreMotion fusion**: accelerometer detects launch / acceleration / braking / suspected reverse (backward acceleration from standstill), fills in low-speed speed where GPS lags; forward direction auto-learns or calibrate manually
- **Reverse beeper**: manual switch (GPS cannot tell direction) — 1kHz beep-beep + capped low-speed sound, R gear display
- **Manual throttle mode**: rev it at home with a slider or hold the big throttle button (release to fall back to idle), no GPS needed
- **Custom overspeed alert** (off by default): set your own limit in km/h; double-beep + red flashing gauge when over, stops when you slow down; setting is remembered
- **Ignition & shutdown**: starter-motor crank, flare on start, rev decay on stop
- **Real-time synthesis (1.7 physical model)**: firing pulse train with each car's real firing intervals (Harley 315/405, Ducati 270/450, cross-plane V8 burble, Lambo V10 90/54) exciting exhaust-pipe resonance formants, plus intake noise, mechanical/valve noise, muffler lowpass that opens with throttle, idle lope and per-cylinder imbalance — no audio files
- **Background playback**: keeps sounding with screen locked (audio + location background modes)
- **Bass maxed by default (1.4.1, boosted in 2.0.1, de-fizzed in 2.0.2)**: every sound with a bass component gets a full 18-60Hz sub-harmonic layer (harmonics with 2x-oversampled saturation so small speakers still convey the bass, plus a gated octave-down layer around 18-30Hz for real subwoofers), boosted low exhaust resonance formants and deeper exhaust rumble — always on, not a separate mode; 2.0.2 rebalanced gains so the limiter is no longer driven into constant saturation (the source of high-frequency fizz at loud volumes), added lowpass de-fizz filtering on the direct pulse layer and master output, and cut noise layers further — bass and V12 scream stay, the fizz goes. Best with a Bluetooth speaker / subwoofer
- **Hardware fusion (1.4)**: gyroscope lean-angle detection (cornering makes the sound brighter, louder and panned toward the lean), barometer altitude/grade (uphill deepens throttle), compass heading, Taptic Engine vibration that grows with RPM, optional flashlight reverse blinking
- **Horn (1.8)**: hold-to-honk dual-tone horn (400+500Hz cars, higher single tone bikes), works even before ignition
- **Turn signals (1.8)**: left/right/off with relay click-clack sound and blinking arrows
- **Cold start (1.8)**: first start idles high and settles as the engine warms up (~40s); short restarts keep residual warmth
- **Exhaust valve (1.8)**: open = loud and raw with stronger bass and crackle, closed = muffled and neighbour-friendly; setting is remembered
- **Dark racing UI (1.8)**: dark theme, orange/red accents, glowing ignition button
- **Acceleration timer (1.9)**: 0-35 km/h launch timer (the e-bike 0-100) — stop and hold still to auto-arm, launch starts the clock automatically, hitting 35 stops it; 10/20/30 split times, last run, run count and all-time best (persisted, with date); aborted if you stop or slow down mid-run; GPS mode only
- **Ride stats (2.0)**: ignition auto-starts a trip, shutdown auto-settles it — duration (plus moving time), GPS distance, average speed (overall and moving), top speed; history of the last 50 rides persisted with total distance, clearable; very short trips (<0.1km and <60s) are shown but not saved; distance/top-speed use accuracy- and jump-filtered GPS points
- **Quieter noise layers (1.9)**: intake / mechanical / airflow noise cut to about a third, turbo blow-off hiss much softer and duller, backfire bursts halved — pulse, exhaust resonance and bass carry the sound, no more shasha hiss
- Tachometer UI with redline, speed / gear / throttle readouts

### Install
Download the unsigned IPA from Releases, sideload with LiveContainer / SideStore. iOS 17+. Allow location for GPS mode (location stays on-device).

### Open Source
This project is open source under the MIT License — free for everyone to use, learn from, modify and share. Issues and pull requests are welcome. Vehicle/brand names are used descriptively only to describe sound character; this project is not affiliated with any car or motorcycle manufacturer. The IPA is unsigned and must be sideloaded.

**Keywords**: engine sound simulator, exhaust sound, V8 sound, car sound, GPS speed, fake engine noise, e-bike sound, rev simulator, reverse beeper, car horn, turn signal, cold start, exhaust valve, lean angle, barometer grade, compass, haptic engine vibration, acceleration timer, 0-35 launch timer, ride stats, trip computer, distance tracker

---

<a id="中文"></a>

## 中文

声浪模拟把你的电瓶车变成跑车：GPS 时速 0~35 直接映射转速（35 码拉满红线，电瓶车无换挡，换挡音效可选默认关）。二十六种车型：V8 肌肉、V12 超跑、摩托车、涡轮四缸（泄压阀）、兰博基尼 V10、玛莎拉蒂 V8、法拉利 V12、保时捷水平六缸、道奇地狱猫（机械增压）、哈雷 V 双缸、川崎四缸、杜卡迪 L 双缸、喷气飞机、古筝、马蹄声、火车哐当、风铃、太鼓鼓点、动物叫声、美式警车/消防车/救护车警笛（公共道路慎用）、坦克履带、直升机、F1 赛车、蒸汽火车汽笛。带倒车哔哔提示音（手动开关，GPS 分不清倒车）和加速度计融合识别。接蓝牙音响效果最佳。

### 功能
- **GPS 车速模式**：时速 0~35 直接映射转速（换挡音效可选）；加速度决定油门感，猛加速更炸
- **加速度计融合**：CoreMotion 识别起步加速/加速/减速/疑似倒车（静止时向后加速），低速段补 GPS 车速；车头方向可校准、行驶加速自动学习
- **倒车提示音**：手动开关（GPS 分不清方向），哔哔声 + 低速声浪封顶，挡位显示 R
- **手动油门模式**：在家拖滑杆或长按大油门按钮轰油门（松开回落怠速），无需 GPS
- **自定义超速提醒**（默认关）：自己定多少码算超速，超了双哔提醒 + 界面红闪，降下来自动停，设置会记住
- **点火/熄火**：启动马达打火声、点火后转速冲高、熄火转速衰减
- **实时合成（1.7 物理模型）**：按各车型真实点火间隔（哈雷 315/405、杜卡迪 270/450、十字曲轴 V8 burble、兰博 V10 90/54）生成点火脉冲串，激励排气管共振峰，叠加进气噪声、机械/气门噪声，消音器低通随油门开合，带怠速抖动和各缸不均衡——不再是谐波正弦叠加，无音频文件
- **后台播放**：锁屏也能响（音频+定位后台模式）
- **低音拉满（1.4.1，2.0.1 再加强，2.0.2 防滋）**：所有含低音成分的声浪默认全开 18~60Hz 次谐波层（谐波+2倍过采样饱和，小音响也能听出低音轮廓；另加低八度层约18~30Hz喂真低音炮）+ 低频排气共振峰加强 + 更沉的排气轰鸣，不是单独模式、无开关；2.0.2 重新平衡增益、主输出留余量平滑限幅，直达脉冲层与主输出加去滋低通，噪声层再压低——低音和 V12 尖叫保留，大音量不再滋滋响。接蓝牙音响/低音炮最震，先听到低音再看到车
- **硬件配合（1.4）**：陀螺仪测压弯倾斜（倾得越狠声浪越炸、声像往倾斜方向偏）、气压计测海拔算坡度（上坡油门自动加深）、指南针朝向、震动马达模拟引擎震动（转速越高震越强）、闪光灯倒车闪烁（可选默认关）
- **喇叭（1.8）**：按住响、松开停，双音喇叭（汽车 400+500Hz，摩托高音），未点火也能按
- **转向灯（1.8）**：左转/右转/关闭，继电器哒哒声 + 箭头闪烁
- **冷启动高怠速（1.8）**：冷车点火怠速明显更高，约 40 秒暖机后回落；短时间重启保留余温，不会每次都高怠速
- **排气阀门（1.8）**：开=通透炸裂、低音更猛、回火更响；关=闷声低调不扰民；设置会记住
- **深色赛车风 UI（1.8）**：深色主题、橙红点缀、点火按钮发光
- **加速计时（1.9）**：0~35 码起步计时（电瓶车版百公里）——停车停稳自动待命，起步自动开始，冲到 35 码自动停表；带 0~10/20/30 分段、上一趟成绩、完成趟数和历史最佳（持久保存带日期，可清除）；中途停下或明显减速作废；只认 GPS 真实车速，手动模式不计成绩
- **骑行统计（2.0）**：点火自动开始、熄火自动结算——骑行时间（含移动时间）、GPS 距离、平均速度（全程含等红灯 + 移动均速）、最高速度；历史记录保留最近 50 次（带累计距离，可清除）；太短的（<0.1km 且 <60 秒）只显示不进历史；距离/最高速用精度与跳变过滤后的定位点累加，防漂移虚报
- **噪声层压低（1.9）**：进气/机械/气流噪声整体压到约三分之一，涡轮泄压阀嘶声大幅减弱变闷，回火爆裂幅度减半——声浪以点火脉冲+排气共振+低音为主，不再莎莎响
- 转速表界面（红线区）、车速/挡位/油门读数

### 使用方法
Releases 下载未签名 IPA，LiveContainer / SideStore 侧载。iOS 17+。GPS 模式请允许定位（定位只在本机使用，不上传）。先点火再骑行，注意音量别扰民，骑行别看手机。

### 构建
XcodeGen 生成工程，GitHub Actions 自动打包未签名 IPA 并发布到 Releases。

### 开源说明
本项目以 MIT 许可证开源公开，大家都可以免费使用、学习、修改和分享，欢迎提 Issue 和 Pull Request。车型/品牌名称仅用于描述声浪特征，与各汽车/摩托车厂商无关。IPA 为未签名包，需要侧载安装。

### 版本记录
| 版本 | 内容 |
|---|---|
| 2.0.8 | Claude v5：新增 43Hz 下潜层（多数车型叠加固定 43Hz 低频、限制转速拉升范围防声音拉尖）、新增 V12 下潜版与斯巴鲁水平对置模式；移除马蹄声、火车哐当、坦克履带模式 |
| 2.0.7 | Claude 修音频：熄火淡出防爆音、川崎四缸收尖、喷气飞机还原第一版涡轮尖啸+喷气呼啸、动物叫声重做、趣味模式底衬调小；新增木鱼与自行车铃模式 |

<div align="center">

**作者：[Ummooyaa](https://github.com/Ummooyaa)** · 原创项目，非 Fork · 由 Muse 协助开发

骑电瓶车，也能有跑车声浪 🏎️

</div>





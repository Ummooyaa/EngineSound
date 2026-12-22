<div align="center">

# 🏎️ 声浪模拟 EngineSound

![version](https://img.shields.io/badge/version-1.4.1-blue) ![iOS](https://img.shields.io/badge/iOS-17%2B-lightgrey) ![original](https://img.shields.io/badge/原创-非%20Fork-green)

**[English](#english) · [中文](#中文)**

</div>

<a id="english"></a>

## English

EngineSound turns your e-bike into a sports car. GPS speed 0-50 km/h maps directly to revs (50 = redline, no gears — e-bikes have none; optional shift sound effect). Ten vehicles: V8 muscle, V12 supercar, motorcycle, turbo four-cylinder with blow-off valve, EV low-speed warning sound (AVAS, fades out above 30 km/h), propeller plane, jet, tank, tractor and tricycle. Reverse beeper (manual switch, GPS cannot tell reverse) plus CoreMotion accelerometer fusion: launch/acceleration/braking/reverse detection and low-speed speed estimation. Connect a Bluetooth speaker for the full effect.

### Features
- **GPS drive mode**: speed → RPM directly (0-50 km/h, optional shift effect); acceleration shapes the throttle feel
- **CoreMotion fusion**: accelerometer detects launch / acceleration / braking / suspected reverse (backward acceleration from standstill), fills in low-speed speed where GPS lags; forward direction auto-learns or calibrate manually
- **Reverse beeper**: manual switch (GPS cannot tell direction) — 1kHz beep-beep + capped low-speed sound, R gear display
- **Manual throttle mode**: rev it at home with a slider or hold the big throttle button (release to fall back to idle), no GPS needed
- **Custom overspeed alert** (off by default): set your own limit in km/h; double-beep + red flashing gauge when over, stops when you slow down; setting is remembered
- **Ignition & shutdown**: starter-motor crank, flare on start, rev decay on stop
- **Real-time synthesis**: AVAudioEngine, harmonic V8 model + exhaust noise + overrun crackle, no audio files
- **Background playback**: keeps sounding with screen locked (audio + location background modes)
- **Bass maxed by default (1.4.1)**: every sound with a bass component gets a full 20-60Hz sub-harmonic layer plus low exhaust rumble — always on, not a separate mode; soft limiter prevents clipping, best with a Bluetooth speaker / subwoofer
- **Hardware fusion (1.4)**: gyroscope lean-angle detection (cornering makes the sound brighter, louder and panned toward the lean), barometer altitude/grade (uphill deepens throttle), compass heading, Taptic Engine vibration that grows with RPM, optional flashlight reverse blinking
- Tachometer UI with redline, speed / gear / throttle readouts

### Install
Download the unsigned IPA from Releases, sideload with LiveContainer / SideStore. iOS 17+. Allow location for GPS mode (location stays on-device).

**Keywords**: engine sound simulator, exhaust sound, V8 sound, car sound, GPS speed, fake engine noise, e-bike sound, rev simulator, tank sound, tractor sound, jet sound, reverse beeper, lean angle, barometer grade, compass, haptic engine vibration

---

<a id="中文"></a>

## 中文

声浪模拟把你的电瓶车变成跑车：GPS 时速 0~50 直接映射转速（50 码拉满红线，电瓶车无换挡，换挡音效可选默认关）。十种车型：V8 肌肉、V12 超跑、摩托车、涡轮四缸（泄压阀）、电车低速提示音（AVAS，30 码以上自动消失）、螺旋桨飞机、喷气飞机、坦克、拖拉机、三轮车。带倒车哔哔提示音（手动开关，GPS 分不清倒车）和加速度计融合识别。接蓝牙音响效果最佳。

### 功能
- **GPS 车速模式**：时速 0~50 直接映射转速（换挡音效可选）；加速度决定油门感，猛加速更炸
- **加速度计融合**：CoreMotion 识别起步加速/加速/减速/疑似倒车（静止时向后加速），低速段补 GPS 车速；车头方向可校准、行驶加速自动学习
- **倒车提示音**：手动开关（GPS 分不清方向），哔哔声 + 低速声浪封顶，挡位显示 R
- **手动油门模式**：在家拖滑杆或长按大油门按钮轰油门（松开回落怠速），无需 GPS
- **自定义超速提醒**（默认关）：自己定多少码算超速，超了双哔提醒 + 界面红闪，降下来自动停，设置会记住
- **点火/熄火**：启动马达打火声、点火后转速冲高、熄火转速衰减
- **实时合成**：AVAudioEngine 谐波 V8 模型 + 排气噪声 + 回火，无音频文件
- **后台播放**：锁屏也能响（音频+定位后台模式）
- **低音拉满（1.4.1）**：所有含低音成分的声浪默认全开 20~60Hz 次谐波层 + 排气低频轰鸣，不是单独模式、无开关；防爆音软限幅，接蓝牙音响/低音炮最震
- **硬件配合（1.4）**：陀螺仪测压弯倾斜（倾得越狠声浪越炸、声像往倾斜方向偏）、气压计测海拔算坡度（上坡油门自动加深）、指南针朝向、震动马达模拟引擎震动（转速越高震越强）、闪光灯倒车闪烁（可选默认关）
- 转速表界面（红线区）、车速/挡位/油门读数

### 使用方法
Releases 下载未签名 IPA，LiveContainer / SideStore 侧载。iOS 17+。GPS 模式请允许定位（定位只在本机使用，不上传）。先点火再骑行，注意音量别扰民，骑行别看手机。

### 构建
XcodeGen 生成工程，GitHub Actions 自动打包未签名 IPA 并发布到 Releases。

### 版本记录
| 版本 | 内容 |
|---|---|
| 1.4.1 | 低音拉满：全部声浪默认全开 20~60Hz 次谐波 + 排气低频轰鸣（非单独模式），防爆音软限幅 + 直流阻断 |
| 1.4 | 硬件配合：陀螺仪压弯倾斜（声浪变亮+声像偏移）、气压计海拔/坡度（上坡加深油门）、指南针朝向、震动马达引擎震动、闪光灯倒车闪烁（可选） |
| 1.3 | 自定义超速提醒（设定码数、默认关、双哔+界面红闪、记住设置）；手动油门长按按钮（按住轰油门、松开回落） |
| 1.2.1 | 车型卡片大图标、大号车速码数显示、转速表指针平滑动效 |
| 1.2 | 新增螺旋桨飞机/喷气飞机/坦克/拖拉机/三轮车；倒车哔哔提示音（手动开关）；CoreMotion 加速度计融合（起步/加速/减速/疑似倒车识别、低速补速） |
| 1.1 | 多车型（V8/V12/摩托/涡轮四缸/电车提示音）；时速 0~50 直接映射，换挡音效可选默认关 |
| 1.0 | 首版：GPS 车速声浪、手动油门、点火/熄火、后台播放 |

<div align="center">

**作者：[Ummooyaa](https://github.com/Ummooyaa)** · 原创项目，非 Fork · 由 Muse 协助开发

骑电瓶车，也能有跑车声浪 🏎️

</div>

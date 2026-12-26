<div align="center">

# 🏎️ 声浪模拟 EngineSound

![version](https://img.shields.io/badge/version-2.4.4-blue) ![iOS](https://img.shields.io/badge/iOS-17%2B-lightgrey) ![license](https://img.shields.io/badge/license-MIT-green) ![original](https://img.shields.io/badge/原创-非%20Fork-green)

**[English](#english) · [中文](#中文)**

</div>

<a id="english"></a>

## English

EngineSound turns your e-bike into a sports car. GPS speed (or a manual throttle slider) drives real-time synthesized engine sound through a Bluetooth speaker. 53 sounds in total: 5 built-in vehicles (V12 supercar with the original first-version voice, heavy diesel truck, US police / fire / ambulance sirens — use with caution on public roads) plus 48 open-source simulation engines (Engine_Sim 16, firing-order 27, EngineLab 5; engine model names kept as-is, e.g. 2JZ-GTE, LS3, K20A).

### Features
- **Speed / rev customization**: speed cap (1-50 km/h) × rev cap (0-100%) cross-mapped sliders, remembered; GPS and manual throttle both use them
- **Bass & loudness**: optional bass layer (capsule switch, up to 150%) and loudness boost up to +30dB with +/- buttons and soft limiting; both off = original sound, source voices unchanged
- **GPS / manual throttle**: switch on the vehicle page controls everything; manual mode has a single shared throttle slider
- **Acceleration timers**: 0-35 km/h and 0-50 km/h (separate card with capsule switch, 35 split kept on the way to 50), best/last/run count persisted
- **Ride history**: ignition starts a trip, shutdown settles it — duration, distance, average/top speed; last 50 rides kept with total distance, clearable
- **Horn**: BMW-style, Toyota beep, train horn, police air horn; real-car press feel — tap for a short honk, hold for a long one, release speed shapes the decay; works before ignition
- **Turn signals, reverse beeper, overspeed alert** (own switch, also next to the exhaust valve), exhaust valve open/closed
- **Real-time synthesis**: no audio files; background playback with screen locked
- Dark racing UI, tachometer with redline, speed / gear / throttle readouts

### Install
Download the unsigned IPA from Releases, sideload with LiveContainer / SideStore. iOS 17+. Allow location for GPS mode (location stays on-device).

### Open Source
This project is open source under the MIT License — free for everyone to use, learn from, modify and share. Issues and pull requests are welcome. Vehicle/brand names are used descriptively only to describe sound character; this project is not affiliated with any car or motorcycle manufacturer. The IPA is unsigned and must be sideloaded.

**Keywords**: engine sound simulator, exhaust sound, V8 sound, car sound, GPS speed, fake engine noise, e-bike sound, rev simulator, reverse beeper, car horn, turn signal, cold start, exhaust valve, lean angle, barometer grade, compass, haptic engine vibration, acceleration timer, 0-35 launch timer, ride stats, trip computer, distance tracker

---

<a id="中文"></a>

## 中文

声浪模拟把你的电瓶车变成跑车：GPS 车速（或手动油门滑杆）驱动实时合成声浪，接蓝牙音响效果最佳。共 53 种声音：模拟音频 5 台（V12 超跑第一版原声、大货柴油机、美式警车/消防车/救护车警笛，公共道路慎用）+ 开源仿真 48 台（Engine_Sim 16 台、firing-order 27 台、EngineLab 5 台；发动机型号名保持原文，如 2JZ-GTE、LS3、K20A）。

### 功能
- **速度 / 转速自定义**：速度上限（1~50 码）× 转速上限（0~100%）双滑块交叉映射，带记忆；GPS 和手动油门都走这套
- **低音与响度**：低音强度胶囊开关（最高 150% 额外叠层）+ 响度加强最高 +30dB（加减按键、软限幅防削波）；都关 = 原声，不改原音源
- **GPS / 手动油门**：车型页整体切换；手动只有一个共用油门滑杆
- **加速计时**：0~35 码与 0~50 码（单独卡片带胶囊开关，冲 50 途中保留 35 成绩线），最佳/上一趟/趟数持久保存
- **骑行历史**：点火开始、熄火结算——时长、距离、平均/最高速度；保留最近 50 条带累计距离，可清除
- **喇叭**：宝马风格、丰田滴滴、高铁风笛、警车汽笛（气喇叭双音）；真车按压手感——轻点短响、按住长响、弹起速度决定释音；未点火也能按
- **转向灯、倒车提示、超速提醒**（单独开关，排气阀门旁也有一个）、排气阀门开/关
- **实时合成**：无音频文件；锁屏后台也能响
- 深色赛车风 UI，转速表红线区、车速/挡位/油门读数

### 使用方法
Releases 下载未签名 IPA，LiveContainer / SideStore 侧载。iOS 17+。GPS 模式请允许定位（定位只在本机使用，不上传）。先点火再骑行，注意音量别扰民，骑行别看手机。

### 构建
XcodeGen 生成工程，Codemagic 打包未签名 IPA。开源仿真三家（Engine_Sim / firing-order / EngineLab）均为 MIT 许可证，出处见各 Port*.swift 文件头。

### 开源说明
本项目以 MIT 许可证开源公开，大家都可以免费使用、学习、修改和分享，欢迎提 Issue 和 Pull Request。车型/品牌名称仅用于描述声浪特征，与各汽车/摩托车厂商无关。IPA 为未签名包，需要侧载安装。

### 版本记录
| 版本 | 内容 |
|---|---|
| 2.4.4 | 选中音效全局记住：右上角显示当前音效，熄火再点火/杀 App 重开都还是选中的那个；GPS 10 码以内怠速，超过 10 码才拉转速（上限处仍拉满） |
| 2.4.3 | 修复点火后音效切换：点任何仿真/原车型胶囊立即切换不用重新点火，仿真播放只静音原声浪不熄火不清骑行统计，停仿真自动恢复 |
| 2.4.2 | 警车汽笛改气喇叭双音、删电瓶车喇叭、喇叭真车按压手感（轻点短响/按住长响）、界面去「移植」字样、速度/转速滑块挪到响度加强下面 |
| 2.0.8 | Claude v5：新增 43Hz 下潜层（多数车型叠加固定 43Hz 低频、限制转速拉升范围防声音拉尖）、新增 V12 下潜版与斯巴鲁水平对置模式；移除马蹄声、火车哐当、坦克履带模式 |
| 2.0.7 | Claude 修音频：熄火淡出防爆音、川崎四缸收尖、喷气飞机还原第一版涡轮尖啸+喷气呼啸、动物叫声重做、趣味模式底衬调小；新增木鱼与自行车铃模式 |

<div align="center">

**作者：[Ummooyaa](https://github.com/Ummooyaa)** · 原创项目，非 Fork · 由 Muse 协助开发

骑电瓶车，也能有跑车声浪 🏎️

</div>





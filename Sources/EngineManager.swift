// 2.0.6 build 23 retry
import Foundation
import AVFoundation
import CoreLocation
import CoreMotion
import CoreHaptics
import Combine

enum TurnSignal: String, CaseIterable, Identifiable {
    case off = "关闭"
    case left = "左转"
    case right = "右转"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .off: return "arrow.left.and.right"
        case .left: return "arrow.left"
        case .right: return "arrow.right"
        }
    }
}

enum DriveMode: String, CaseIterable, Identifiable {
    case gps = "GPS 车速"
    case manual = "手动油门"
    var id: String { rawValue }
}

/// 1.9 加速计时状态：停车停稳自动待命，起步自动计时，冲到 35 码自动停表。
enum AccelerationTimerState: Equatable {
    case idle      // 未待命（行驶中 / 未点火 / 手动模式）
    case ready     // 已停稳待命，等起步
    case timing    // 计时中
    case finished  // 已完成，等停车后重新待命
}

/// 2.0 单次骑行记录：点火开始、熄火结算，历史持久保存。
struct RideRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var startDate: Date
    var endDate: Date
    var durationSec: Double       // 全程时间（含停车等待）
    var movingSec: Double         // 移动时间（车速 > 2 码）
    var distanceKm: Double
    var avgSpeedKmh: Double       // 全程平均 = 距离 / 全程时间
    var movingAvgSpeedKmh: Double // 移动平均 = 距离 / 移动时间
    var maxSpeedKmh: Double
    var vehicleName: String
}

/// 车型：每种合成参数不同。
// Claude修：新增喇叭风格，用户要求可选并记住。
enum HornStyle: String, CaseIterable, Identifiable {
    case car = "宝马风格"
    case toyota = "丰田滴滴"
    case ebike = "电瓶车嘀嘀"   // 2.1.6：改成长音，按住一直响（rawValue 不变，保住已保存选择）
    case highSpeed = "高铁风笛"
    var id: String { rawValue }
}

enum VehicleType: String, CaseIterable, Identifiable {
    case v8 = "V8 肌肉"
    case v12 = "V12 超跑"
    case v12Deep = "V12 下潜版"      // Claude修：新增
    case subaru = "斯巴鲁水平对置"    // Claude修：新增
    case motorcycle = "摩托车"
    case turbo4 = "涡轮四缸"
    case lamboV10 = "兰博基尼 V10"
    case maseratiV8 = "玛莎拉蒂 V8"
    case ferrariV12 = "法拉利 V12"
    case porscheFlat6 = "保时捷水平六缸"
    case hellcat = "道奇地狱猫"
    case harley = "哈雷 V 双缸"
    case kawasaki = "川崎四缸"
    case ducati = "杜卡迪 L 双缸"
    case jet = "喷气飞机"
    case metro = "高铁地铁"        // Claude修：新增
    case truckDiesel = "大货柴油机"  // Claude修：新增
    case policeSiren = "美式警车警笛"
    case fireSiren = "美式消防车警笛"
    case ambulanceSiren = "美式救护车警笛"
    case f1 = "F1 赛车"
    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .v8: return "低沉轰鸣，美式肌肉"
        case .subaru: return "咕噜咕噜不均匀节奏，低沉水平对置"
        case .v12: return "第一版原声，清亮响度高"
        case .v12Deep: return "V12 原声 + 93Hz 增强"
        case .motorcycle: return "万转咆哮，仿赛摩托"
        case .turbo4: return "涡轮哨声 + 泄压阀"
        case .lamboV10: return "自然吸气 V10，撕裂尖啸"
        case .maseratiV8: return "意式 V8，浑厚带回火"
        case .ferrariV12: return "V12 丝滑高亢，歌剧腔"
        case .porscheFlat6: return "水平对置，金属沙哑"
        case .hellcat: return "机械增压啸叫 + V8 怒吼"
        case .harley: return "土豆土豆，不均匀点火"
        case .kawasaki: return "直列四缸，万五千转尖叫"
        case .ducati: return "L 双缸脉冲 + 干式离合哒哒"
        case .jet: return "涡轮轰鸣 + 啸叫爬升，起飞推力感"
        case .metro: return "电机啸叫随车速爬升，带过轨声"
        case .truckDiesel: return "柴油突突声，低沉有劲"
        case .policeSiren: return "Wail 长鸣扫频，公共道路慎用"
        case .fireSiren: return "Yelp 急促扫频，公共道路慎用"
        case .ambulanceSiren: return "Phaser 高速扫频，公共道路慎用"
        case .f1: return "万五千转尖叫，35码拉满"
        }
    }
    var icon: String {
        switch self {
        case .v8: return "car.fill"
        case .subaru: return "car.side.fill"
        case .v12: return "flag.checkered"
        case .v12Deep: return "waveform.path"
        case .motorcycle: return "motorcycle.fill"
        case .turbo4: return "wind"
        case .lamboV10: return "bolt.fill"
        case .maseratiV8: return "crown.fill"
        case .ferrariV12: return "flame.fill"
        case .porscheFlat6: return "steeringwheel"
        case .hellcat: return "pawprint.fill"
        case .harley: return "star.fill"
        case .kawasaki: return "speedometer"
        case .ducati: return "heart.fill"
        case .jet: return "airplane"
        case .metro: return "tram.fill"
        case .truckDiesel: return "truck.box.fill"
        case .policeSiren: return "shield.fill"
        case .fireSiren: return "flame.fill"
        case .ambulanceSiren: return "cross.case.fill"
        case .f1: return "flag.checkered.2.crossed"
        }
    }
    var idleRPM: Double {
        switch self {
        case .v8: return 800
        case .subaru: return 750
        case .v12, .v12Deep: return 900
        case .motorcycle: return 1400
        case .turbo4: return 850
        case .lamboV10: return 1000
        case .maseratiV8: return 850
        case .ferrariV12: return 1000
        case .porscheFlat6: return 800
        case .hellcat: return 720
        case .harley: return 900
        case .kawasaki: return 1300
        case .ducati: return 1200
        case .jet: return 1200
        case .metro: return 600
        case .truckDiesel: return 600
        case .policeSiren: return 800
        case .fireSiren: return 800
        case .ambulanceSiren: return 800
        case .f1: return 3800
        }
    }
    var redlineRPM: Double {
        switch self {
        case .v8: return 7500
        case .subaru: return 7000
        case .v12, .v12Deep: return 9000
        case .motorcycle: return 14000
        case .turbo4: return 7000
        case .lamboV10: return 8500
        case .maseratiV8: return 7500
        case .ferrariV12: return 8900
        case .porscheFlat6: return 8500
        case .hellcat: return 6200
        case .harley: return 5500
        case .kawasaki: return 15500
        case .ducati: return 10500
        case .jet: return 12000
        case .metro: return 6000
        case .truckDiesel: return 2800
        case .policeSiren: return 8000
        case .fireSiren: return 8000
        case .ambulanceSiren: return 8000
        case .f1: return 15000
        }
    }
    /// 基频倍率：baseFreq = rpm/60 * k（按听感调校，缸数越多越高）
    var firingK: Double {
        switch self {
        case .v8: return 2.0
        case .subaru: return 2.0
        case .v12, .v12Deep: return 3.0
        case .motorcycle: return 2.0
        case .turbo4: return 2.0
        case .lamboV10: return 2.5
        case .maseratiV8: return 2.0
        case .ferrariV12: return 3.0
        case .porscheFlat6: return 1.5
        case .hellcat: return 2.0
        case .harley: return 1.0
        case .kawasaki: return 2.0
        case .ducati: return 1.0
        case .jet: return 1.0
        case .metro, .truckDiesel: return 1.0
        case .policeSiren: return 1.0
        case .fireSiren: return 1.0
        case .ambulanceSiren: return 1.0
        case .f1: return 3.0
        }
    }

    // Claude修：哪些车型叠加 43Hz 下潜层。原版 V12、喷气、趣味/警笛/直升机/汽笛不加。
    var hasDeepLayer: Bool {
        switch self {
        case .v8, .v12Deep, .subaru, .motorcycle, .turbo4, .lamboV10, .maseratiV8, .ferrariV12,
             .porscheFlat6, .hellcat, .harley, .kawasaki, .ducati, .f1: return true
        default: return false
        }
    }
    // Claude修：35 码/满油门只拉到“怠速→红线”的这个比例，避免高转把声音拉尖变形。想调就改这里。
    var revRange: Double {
        if self == .v12 { return 0.10 }   // Claude修：V12 的 1~35 码只对应第一版“怠速→10%油门”区间(热车 900~1710 转)
        if !hasDeepLayer { return 1.0 }
        switch self {
        case .motorcycle, .kawasaki, .f1: return 0.65
        default: return 0.5
        }
    }

    // MARK: 1.7 物理声学模型参数
    /// 点火间隔（曲轴角度，一个四冲程循环 720° 内各缸点火的间隔，合计 720）。
    /// 不均匀间隔是真车声浪的灵魂：哈雷 315/405 的「土豆土豆」、杜卡迪 270/450 的脉冲、
    /// 十字曲轴 V8 的 burble、兰博 V10 的 90/54 撕裂感都来自这里，而不是谐波表。
    var firingIntervals: [Double] {
        switch self {
        case .v8: return [135, 45, 135, 45, 135, 45, 135, 45]        // 十字曲轴 V8，两侧排气不均匀
        case .subaru: return [240, 120, 210, 150]      // 2.1.6：长短差拉大，咕噜感更明显（合计720）
        case .v12: return Array(repeating: 60, count: 12)             // V12 均匀点火，丝滑
        case .v12Deep: return Array(repeating: 60, count: 12)
        case .motorcycle: return [270, 180, 90, 180]                  // 十字曲轴仿赛（R1 式）
        case .turbo4: return Array(repeating: 180, count: 4)
        case .lamboV10: return [90, 54, 90, 54, 90, 54, 90, 54, 90, 54] // V10 不均匀点火
        case .maseratiV8: return Array(repeating: 90, count: 8)       // 平面曲轴 V8，均匀高亢
        case .ferrariV12: return Array(repeating: 60, count: 12)
        case .porscheFlat6: return Array(repeating: 120, count: 6)
        case .hellcat: return [112.5, 67.5, 112.5, 67.5, 112.5, 67.5, 112.5, 67.5]
        case .harley: return [315, 405]                               // 45° V 双缸
        case .kawasaki: return Array(repeating: 180, count: 4)        // 直列四缸均匀尖叫
        case .ducati: return [270, 450]                               // 90° L 双缸
        case .jet: return Array(repeating: 30, count: 24)             // 2.0.6 喷气：无点火脉冲感，密间隔均匀激励成连续涡轮轰鸣
        case .metro: return Array(repeating: 30, count: 24)
        case .truckDiesel: return Array(repeating: 30, count: 24)
        case .policeSiren: return Array(repeating: 90, count: 8)
        case .fireSiren: return Array(repeating: 90, count: 8)
        case .ambulanceSiren: return Array(repeating: 90, count: 8)
        case .f1: return Array(repeating: 90, count: 8)
        }
    }
    /// 排气管共振峰（频率 Hz, Q 值, 增益）：排气管长度决定的固定共振，
    /// 转速升高时基频穿过这些共振峰，音色随之变化——这是真车听感的关键。
    var exhaustResonances: [(Double, Double, Double)] {
        switch self {
        case .v8: return [(42, 7, 1.15), (84, 6, 0.95), (168, 4, 0.5), (340, 3, 0.12)]
        case .subaru: return [(48, 7, 1.15), (96, 6, 0.9), (192, 4, 0.45), (390, 3, 0.15)]
        case .v12: return [(90, 6, 1.0), (180, 5, 0.8), (360, 4, 0.5), (720, 3, 0.15)]
        case .v12Deep: return [(76, 7, 1.2), (152, 6, 0.95), (310, 4, 0.5), (640, 3, 0.12)]
        case .motorcycle: return [(105, 6, 1.1), (210, 5, 0.85), (430, 4, 0.5), (900, 3, 0.15)]
        case .turbo4: return [(62, 7, 1.15), (124, 6, 0.9), (250, 4, 0.5), (510, 3, 0.25)]
        case .lamboV10: return [(92, 6, 1.1), (184, 5, 0.85), (375, 4, 0.5), (760, 3, 0.15)]
        case .maseratiV8: return [(50, 7, 1.15), (100, 6, 0.9), (205, 4, 0.45), (420, 3, 0.12)]
        case .ferrariV12: return [(88, 6, 1.1), (176, 5, 0.85), (360, 4, 0.5), (730, 3, 0.15)]
        case .porscheFlat6: return [(72, 6, 1.1), (144, 5, 0.85), (295, 4, 0.5), (600, 3, 0.25)]
        case .hellcat: return [(40, 7, 1.25), (80, 6, 1.0), (162, 4, 0.5), (330, 3, 0.12)]
        case .harley: return [(44, 7, 1.2), (88, 6, 0.95), (180, 4, 0.45), (370, 3, 0.2)]
        case .kawasaki: return [(118, 6, 1.1), (236, 5, 0.85), (480, 4, 0.5), (980, 3, 0.25)]
        case .ducati: return [(58, 7, 1.15), (116, 6, 0.9), (238, 4, 0.45), (490, 3, 0.2)]
        case .jet: return [(38, 7, 1.2), (76, 6, 1.0), (156, 4, 0.5), (320, 3, 0.12)]  // 低频喷流轰鸣为主
        case .metro: return [(40, 7, 1.2), (80, 6, 1.0), (164, 4, 0.5), (330, 3, 0.12)]
        case .truckDiesel: return [(42, 6, 1.0), (84, 5, 0.85), (168, 4, 0.5), (336, 3, 0.15)]
        case .policeSiren: return [(50, 6, 0.9), (100, 5, 0.7), (200, 4, 0.4), (400, 3, 0.1)]
        case .fireSiren: return [(50, 6, 0.9), (100, 5, 0.7), (200, 4, 0.4), (400, 3, 0.1)]
        case .ambulanceSiren: return [(50, 6, 0.9), (100, 5, 0.7), (200, 4, 0.4), (400, 3, 0.1)]
        case .f1: return [(100, 6, 1.1), (200, 5, 0.85), (410, 4, 0.5), (840, 3, 0.15)]
        }
    }
    /// 消音器低通基频：涡轮车最闷，摩托/超跑最通透
    var mufflerBaseHz: Double {
        switch self {
        case .v8: return 560
        case .subaru: return 720
        case .v12: return 900
        case .v12Deep: return 820
        case .motorcycle: return 1250
        case .turbo4: return 620
        case .lamboV10: return 1150
        case .maseratiV8: return 760
        case .ferrariV12: return 1050
        case .porscheFlat6: return 1200
        case .hellcat: return 560
        case .harley: return 700
        case .kawasaki: return 1350   // 2.0.6 川崎收尖：消音器截止降低
        case .ducati: return 1100
        case .jet: return 480
        case .metro: return 500
        case .truckDiesel: return 520
        case .policeSiren: return 600
        case .fireSiren: return 600
        case .ambulanceSiren: return 600
        case .f1: return 1750
        }
    }
    /// 进气噪声强度（油门开度决定，节气门全开时最明显）
    var intakeAmount: Double {
        switch self {
        case .v8, .hellcat: return 0.5
        case .subaru: return 0.6
        case .v12: return 0.7
        case .v12Deep: return 0.75
        case .porscheFlat6: return 0.8
        case .motorcycle, .ferrariV12: return 0.9
        case .turbo4: return 0.75
        case .maseratiV8, .ducati: return 0.65
        case .lamboV10: return 1.0
        case .kawasaki: return 0.7
        case .harley: return 0.4
        case .jet: return 0.9
        case .metro: return 0.9
        case .truckDiesel: return 0.9
        case .policeSiren: return 0.2
        case .fireSiren: return 0.2
        case .ambulanceSiren: return 0.2
        case .f1: return 0.45
        }
    }
    /// 机械噪声强度（气门/链条/风扇，杜卡迪和保时捷最明显）
    var mechAmount: Double {
        switch self {
        case .v8, .maseratiV8: return 0.3
        case .subaru: return 0.4
        case .v12: return 0.2
        case .v12Deep: return 0.2
        case .motorcycle, .harley: return 0.5
        case .turbo4: return 0.3
        case .lamboV10: return 0.25
        case .ferrariV12: return 0.15
        case .porscheFlat6: return 0.7
        case .hellcat: return 0.35
        case .kawasaki: return 0.45
        case .ducati: return 0.9
        case .jet: return 0.2
        case .metro: return 0.2
        case .truckDiesel: return 0.2
        case .policeSiren: return 0.1
        case .fireSiren: return 0.1
        case .ambulanceSiren: return 0.1
        case .f1: return 0.2
        }
    }
    /// 排气脉冲宽度（毫秒）：大排量低转脉冲宽厚，高转小排量脉冲尖锐
    var pulseTauMs: Double {
        switch self {
        case .v8: return 4.8
        case .subaru: return 4.0
        case .v12: return 3.2
        case .v12Deep: return 3.4
        case .motorcycle: return 2.5
        case .turbo4: return 2.4
        case .lamboV10: return 2.7
        case .maseratiV8: return 4.1
        case .ferrariV12: return 2.8
        case .porscheFlat6: return 2.2
        case .hellcat: return 4.9
        case .harley: return 4.6
        case .kawasaki: return 2.2   // 2.0.6 川崎收尖：脉冲放宽软化陡度
        case .ducati: return 3.1
        case .jet: return 6.5
        case .metro: return 6.0
        case .truckDiesel: return 6.0
        case .policeSiren: return 4.0
        case .fireSiren: return 4.0
        case .ambulanceSiren: return 4.0
        case .f1: return 1.2
        }
    }
    /// 输出增益平衡（脉冲密的车型单脉冲能量小，补回来）
    var outputGain: Double {
        switch self {
        case .kawasaki: return 1.0   // 2.0.6 川崎收尖：峰值增益降低防削波炸音
        case .v12: return 1.05
        case .v12Deep, .ferrariV12, .lamboV10: return 1.10
        case .motorcycle: return 0.8
        case .harley, .ducati: return 0.8
        case .jet: return 0.9
        case .metro: return 0.95
        case .truckDiesel: return 0.9
        case .policeSiren: return 0.30
        case .fireSiren: return 0.30
        case .ambulanceSiren: return 0.30
        case .f1: return 1.05
        default: return 1.0
        }
    }
}

/// 声浪模拟核心：电瓶车没有换挡，GPS 时速 0~35km/h 直接映射转速/声浪强度。
/// 换挡只作音效可选开关（默认关）。手动油门模式保留。
final class EngineManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var isRunning = false
    @Published var isStarting = false
    @Published var mode: DriveMode = .gps
    @Published var vehicle: VehicleType = .v8
    @Published var shiftEffectEnabled = false   // 换挡音效，默认关（电瓶车无换挡）
    @Published var reverseManual = false        // 手动倒车开关（GPS 分不清倒车）
    @Published var autoReverseDetected = false  // 加速度计疑似倒车
    @Published var motionStateText = "静止"      // 静止/起步加速/加速/减速/疑似倒车
    @Published var longitudinalAccelG: Double = 0
    @Published var forwardCalibrated = false
    var effectiveReverse: Bool { reverseManual || autoReverseDetected }
    @Published var speedKmh: Double = 0
    @Published var rpm: Double = 0
    @Published var gear: Int = 1
    @Published var throttle: Double = 0
    @Published var manualThrottle: Double = 0
    @Published var overspeedEnabled = false    // 自定义超速提醒，默认关
    @Published var overspeedLimitKmh: Double = 40
    @Published var isOverspeed = false
    @Published var volume: Double = 1.0   // Claude修：固定最大，音量用手机/蓝牙调
    @Published var locationStatusText = "未开启定位"
    @Published var gpsAccuracy: Double = -1
    // 1.4 硬件配合
    @Published var leanDegrees: Double = 0        // 压弯倾斜角，正=右倾
    @Published var leanText = "直立"
    @Published var relativeAltitudeM: Double = 0  // 相对海拔变化（气压计）
    @Published var gradePercent: Double = 0       // 坡度 %，正=上坡
    @Published var pressureKPa: Double = 0
    @Published var headingDegrees: Double = -1    // 指南针航向 0=北
    @Published var headingText = "—"
    @Published var hapticsEnabled = false         // 震动马达模拟引擎震动
    @Published var torchReverseEnabled = false    // 闪光灯倒车闪烁（可选，默认关）
    @Published var hardwareStatusText = "点火后开始识别硬件"
    // 1.8 喇叭 / 转向灯 / 冷启动 / 排气阀门
    @Published var isHornPressed = false
    // Claude修：喇叭风格，改动即保存，下次打开沿用。
    @Published var hornStyle: HornStyle = .car {
        didSet {
            renderHornStyle = hornStyle
            UserDefaults.standard.set(hornStyle.rawValue, forKey: "hornStyle")
        }
    }
    @Published var turnSignal: TurnSignal = .off
    @Published var exhaustValveOpen = true       // 开=炸，关=闷
    @Published var isColdStart = false           // 冷启动高怠速暖机中
    @Published var warmupProgress: Double = 1    // 0=刚冷启动，1=暖机完成
    // 1.9 加速计时（电瓶车版百公里：0~35 码）
    @Published var accelTimerEnabled = true
    @Published var accelTimerState: AccelerationTimerState = .idle
    @Published var accelElapsed: Double = 0          // 当前/刚完成一趟的用时（秒）
    @Published var accelLastTime: Double?            // 上一趟成绩
    @Published var accelBestTime: Double?            // 历史最佳（持久保存）
    @Published var accelBestDate: Date?              // 最佳成绩日期
    @Published var accelRunCount = 0                 // 完成趟数
    @Published var accelIsNewBest = false
    @Published var accelStatusText = "点火停车后自动待命"
    @Published var accelSplit10: Double?             // 0~10 码分段
    @Published var accelSplit20: Double?             // 0~20 码分段
    @Published var accelSplit30: Double?             // 0~30 码分段
    // 2.0 单次骑行统计：点火开始、熄火结算
    @Published var tripActive = false
    @Published var tripElapsedSec: Double = 0        // 本次骑行已用时间（秒）
    @Published var tripMovingSec: Double = 0         // 本次移动时间（车速 > 2 码）
    @Published var tripDistanceKm: Double = 0
    @Published var tripMaxSpeedKmh: Double = 0
    @Published var tripStatusText = "点火后自动开始统计，熄火结算"
    @Published var lastTrip: RideRecord?             // 上次结算（太短的不进历史也显示）
    @Published var rideHistory: [RideRecord] = []    // 历史记录（新在前，最多 50 条）
    /// 本次全程平均速度（距离 / 全程时间）
    var tripAvgSpeedKmh: Double {
        tripElapsedSec > 1 ? tripDistanceKm / (tripElapsedSec / 3600) : 0
    }
    /// 本次移动平均速度（距离 / 移动时间，不含等红灯）
    var tripMovingAvgSpeedKmh: Double {
        tripMovingSec > 1 ? tripDistanceKm / (tripMovingSec / 3600) : 0
    }
    /// 历史累计距离（公里）
    var rideTotalDistanceKm: Double { rideHistory.reduce(0) { $0 + $1.distanceKm } }
    /// 当前目标怠速：冷启动时明显高于热车怠速，随暖机回落。
    var effectiveIdleRPM: Double { vehicle.idleRPM * (1 + 0.55 * coldFactor) }

    /// 时速映射按 0~35 拉满（35 码拉满红线）
    private let fullSpeedKmh = 35.0

    private let locationManager = CLLocationManager()
    private let motionManager = CMMotionManager()
    private let altimeter = CMAltimeter()
    private var lastAltitudeM: Double = 0
    private var lastAltitudeTime = Date()
    private var smoothedClimbRate: Double = 0     // m/s
    private var smoothedLean: Double = 0
    private var hapticEngine: CHHapticEngine?
    private var hapticPlayer: CHHapticAdvancedPatternPlayer?
    private var hapticTickCount = 0
    private var torchOn = false
    @Published var torchForwardEnabled = false   // Claude修：新增前进闪烁，默认关
    private var gpsSpeedKmh: Double = 0
    private var fusedSpeedKmh: Double = 0
    private var forwardAxisX: Double = 0        // 车头方向在手机坐标系（默认手机顶部朝前 = -Y）
    private var forwardAxisY: Double = -1
    private var lastUserAccelX: Double = 0
    private var lastUserAccelY: Double = 0
    private var smoothedLongAccelG: Double = 0
    private var reverseCandidateTime: Double = 0
    private var forwardCandidateTime: Double = 0
    private var timer: Timer?
    private var lastSpeedKmh: Double = 0
    private var lastSpeedTime = Date()
    private var smoothedAccel: Double = 0
    private var startTime: Date?
    private var stopDecay = false
    private var manualGearHold: Double = 0
    private var lastThrottle: Double = 0
    private var coldFactor: Double = 0           // 1=完全冷车，0=热车
    private var initialColdFactor: Double = 0
    private var warmthAtStop: Double = 0
    private var lastStopDate: Date?
    private var auxAudioStopWork: DispatchWorkItem?
    // 1.9 加速计时内部状态
    private var accelStillTime: Double = 0       // 停稳累计时间，够 0.5 秒才待命
    private var accelStartDate: Date?
    private var accelPeakSpeed: Double = 0
    private var accelPreviousSpeed: Double = 0
    private var accelPreviousDate: Date?
    // 2.0 骑行统计内部状态
    private var tripStartDate: Date?
    private var lastTripLocation: CLLocation?
    private var lastTripSpeedSampleKmh: Double = 0   // 上一个 GPS 速度样本，防跳变虚报最高速

    // 渲染线程参数
    private var renderRPM: Double = 0
    private var renderThrottle: Double = 0
    private var renderVolume: Double = 0.7
    private var renderRunning = false
    private var renderCrackle: Double = 0    // 回火/泄压强度
    private var renderSpeedKmh: Double = 0
    private var renderVehicle: VehicleType = .v8
    private var renderReverse = false
    private var renderOverspeed = false
    private var renderLean: Double = 0            // -1~1，压弯方向与幅度
    private var renderGrade: Double = 0           // -1~1，上坡负荷
    private var renderHorn = false
    private var renderHornStyle: HornStyle = .car          // Claude修：渲染线程用的喇叭风格
    private var hornTime: Double = 0                        // Claude修：本次按下已响时长
    private var hornPhases: [Double] = [0, 0, 0, 0]         // Claude修：新喇叭的相位(预分配)
    private var hornNoiseLP: Double = 0                     // Claude修：气喇叭气声
    private var dropTime: Double = 0                        // Claude修：深低音砸的节奏状态
    private var dropStep = 0
    private var dropPhase: Double = 0
    private var renderTurnSignal: TurnSignal = .off
    private var renderExhaustValveOpen = true
    private var renderColdFactor: Double = 0
    private var renderIdleRPM: Double = 800
    // Claude修：新增熄火淡出状态。原来熄火没有真正的淡出，低转稀疏脉冲逐个砸出来后直接断音频，听着像爆炸。
    private var renderStopping = false
    // Claude修（接触噪声）：音频线程专用的轻量随机数和预分配缓存，避免实时回调里调系统随机数、反复分配数组导致断音咔嚓。
    private var noiseSeed: UInt64 = 0x9E3779B97F4A7C15
    private var cachedVehicle: VehicleType?
    // 2.1.9真移植：原车型（除V12/大货柴油/三警笛）走Engine_Sim移植核心
    private var portSynth: PortEngineSimSynth?
    private var portVehicle: VehicleType?
    static func portPresetIndex(for v: VehicleType) -> Int? {
        switch v {
        case .v8: return 11        // V8 cross-plane
        case .v12Deep: return 15   // V12
        case .subaru: return 4     // Flat-4 unequal headers
        case .motorcycle: return 0 // V-twin
        case .turbo4: return 3     // Inline-4
        case .lamboV10: return 14  // V10
        case .maseratiV8: return 13 // V8 flat-plane
        case .ferrariV12: return 15 // V12
        case .porscheFlat6: return 10 // Flat-6
        case .hellcat: return 12   // V8 twin-turbo build
        case .harley: return 0     // V-twin
        case .kawasaki: return 3   // Inline-4
        case .ducati: return 0     // V-twin 90
        case .jet: return 14       // 近似：V10高转啸叫（无喷气机型）
        case .metro: return 7      // 近似：直六柴油低沉
        case .f1: return 14        // V10
        case .v12, .truckDiesel, .policeSiren, .fireSiren, .ambulanceSiren: return nil
        }
    }
    private var cachedIntervals: [Double] = []
    private var cachedResonances: [(Double, Double, Double)] = []
    private var coeffL: [(Double, Double, Double)] = Array(repeating: (0, 0, 0), count: 4)
    private var coeffR: [(Double, Double, Double)] = Array(repeating: (0, 0, 0), count: 4)
    private var pulseNormSmooth: Double = 0
    private var v12Phase: Double = 0   // Claude修：第一版 V12 的相位
    private var v12NoiseLP: Double = 0
    private var motionLeadRPM: Double = 0       // Claude修（跟车）
    private var motionLeadThrottle: Double = 0
    private var metroPhase: Double = 0, metroRumble: Double = 0, metroClock: Double = 0   // Claude修
    private var v12StartMix: Double = 0   // Claude修：1=点火中(完全按第一版)，0=运行中
    private var renderCranking = false   // Claude修：是否正在打火（给油车点火声用）
    private var ignMode = 0              // Claude修：0 无 / 1 点火 / 2 熄火
    private var ignTime: Double = 0
    private var ignPhase: Double = 0
    private var presencePhase: Double = 0                                    // Claude修：中频泛音层相位
    private var presenceAmps: [Double] = Array(repeating: 0, count: 24)      // 每个缓冲块计算一次
    private var deepPhase: Double = 0    // Claude修：43Hz 下潜层
    private var deepSmooth: Double = 0
    private var bpX1: Double = 0, bpX2: Double = 0, bpY1: Double = 0, bpY2: Double = 0   // Claude修：93Hz 带通状态
    // Claude修：趣味音色重做用的状态。modes=敲击共振模态(每项 y1,y2,c1,c2)，string=古筝弦延迟线
    private var modes: [(Double, Double, Double, Double)] = Array(repeating: (0, 0, 0, 0), count: 24)
    private var modeSlot = 0
    private var stringBuf: [Double] = Array(repeating: 0, count: 256)
    private var stringLen = 150
    private var stringPos = 0
    private var noiseLPfx: Double = 0
    private var shutdownGain: Double = 0     // 引擎声总包络 0~1
    private var stopBeganAt = Date()
    // Claude修：脉冲包络的平滑版本，只用于低音层/轰鸣的调制（硬跳变调制是滋声主因）
    private var modEnv: Double = 0
    // Claude修：第一版喷气飞机的独立状态
    private var jetPhase: Double = 0
    private var jetWhinePhase: Double = 0
    private var jetNoiseLP: Double = 0
    // Claude修：新动物叫声的独立状态
    private var animalTime: Double = 0
    private var animalKind: Int = 0
    private var animalPhase: Double = 0

    private let audioEngine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var phase: Double = 0
    private var phase2: Double = 0
    private var noiseState: Double = 0
    private var cracklePhase: Double = 0
    private var beepTime: Double = 0
    private var overspeedBeepTime: Double = 0
    // 1.4.1 低音拉满（默认全开，不是单独模式）：次谐波 + 排气低频轰鸣
    private var subPhase: Double = 0
    private var subHalfPhase: Double = 0   // 2.0.1 低八度层（约 18~30Hz，低音炮胸腔震感）
    private var subFreqSmooth: Double = 30
    private var bassGainSmooth: Double = 0
    private var rumbleState1: Double = 0
    private var rumbleState2: Double = 0
    private var dcPrevIn: Double = 0
    private var dcPrevOut: Double = 0
    private var dcPrevInR: Double = 0
    private var dcPrevOutR: Double = 0
    // 1.7 物理模型状态：曲轴转角 / 点火脉冲 / 排气共振器（左右声道微失谐）
    private var crankDeg: Double = 0
    private var firingIndex: Int = 0
    private var nextFiringDeg: Double = 90
    private var pulseEnv: Double = 0
    private var prevPulseEnv: Double = 0
    private var bankPan: Double = 0          // 左右缸组交替，声像微摆
    private var resY1: [Double] = [0, 0, 0, 0]
    private var resY2: [Double] = [0, 0, 0, 0]
    private var resY1R: [Double] = [0, 0, 0, 0]
    private var resY2R: [Double] = [0, 0, 0, 0]
    private var mufflerLP1: Double = 0
    private var mufflerLP2: Double = 0
    private var mufflerLP1R: Double = 0
    private var mufflerLP2R: Double = 0
    private var intakeY1: Double = 0
    private var intakeY2: Double = 0
    private var mechLP: Double = 0
    private var mechSmooth: Double = 0
    private var excLP: Double = 0
    private var pulseMeanLP: Double = 0   // 1.8.1 脉冲激励慢均值，直达脉冲层取偏差
    private var tickEnv: Double = 0
    // 2.0.6 古筝拨弦状态
    private var guzhengTimer: Double = 0
    private var guzhengIndex: Int = 0
    private var guzhengEnv: Double = 0
    private var guzhengFreq: Double = 440
    private var guzhengPhase: Double = 0
    // 2.0.6 趣味模式状态（马蹄/火车/风铃/太鼓/动物/警笛共用）
    private var fxTimer: Double = 0
    private var fxIndex: Int = 0
    private var fxEnv: Double = 0
    private var fxFreq: Double = 440
    private var fxPhase: Double = 0
    private var sirenTime: Double = 0
    // 2.0.2 防滋：直达脉冲低通 + 主输出去滋低通（左右声道）
    private var directLP1: Double = 0
    private var directLP2: Double = 0
    private var fizzLP1: Double = 0
    private var fizzLP2: Double = 0
    private var fizzLP1R: Double = 0
    private var fizzLP2R: Double = 0
    private var fizzLP3: Double = 0   // 2.0.3 第三级去滋低通
    private var fizzLP3R: Double = 0
    private var ampSmooth: Double = 0   // 2.0.3 主增益平滑，防缓冲块间阶跃滋声
    private var idlePhase: Double = 0
    private var hornGainSmooth: Double = 0
    private var hornPhase1: Double = 0
    private var hornPhase2: Double = 0
    private var turnSignalTime: Double = 0
    private var exhaustValveSmooth: Double = 1   // 1=阀门全开，0=关闭

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = kCLDistanceFilterNone   // Claude修：每个定位点都要
        locationManager.activityType = .automotiveNavigation
        overspeedEnabled = UserDefaults.standard.bool(forKey: "overspeedEnabled")
        // Claude修：读取上次选的喇叭风格
        if let raw = UserDefaults.standard.string(forKey: "hornStyle"), let saved = HornStyle(rawValue: raw) {
            hornStyle = saved
            renderHornStyle = saved
        } else if UserDefaults.standard.string(forKey: "hornStyle") != nil {
            // 2.1.6：旧保存值是已删的大货车/自行车铃，回退默认宝马并写回，不崩
            hornStyle = .car
            renderHornStyle = .car
            UserDefaults.standard.set(HornStyle.car.rawValue, forKey: "hornStyle")
        }
        hapticsEnabled = false   // Claude修：震动功能按反馈停用（忽略旧的保存值）
        torchReverseEnabled = false   // Claude修：闪烁功能按反馈停用
        torchForwardEnabled = false
        if UserDefaults.standard.object(forKey: "exhaustValveOpen") != nil {
            exhaustValveOpen = UserDefaults.standard.bool(forKey: "exhaustValveOpen")
        }
        renderExhaustValveOpen = exhaustValveOpen
        exhaustValveSmooth = exhaustValveOpen ? 1 : 0
        let savedLimit = UserDefaults.standard.double(forKey: "overspeedLimitKmh")
        if savedLimit >= 10 { overspeedLimitKmh = savedLimit }
        // 1.9 加速计时：恢复开关与历史最佳
        if UserDefaults.standard.object(forKey: "accelTimerEnabled") != nil {
            accelTimerEnabled = UserDefaults.standard.bool(forKey: "accelTimerEnabled")
        }
        let savedBest = UserDefaults.standard.double(forKey: "accelBestTime")
        if savedBest > 0 { accelBestTime = savedBest }
        let savedLast = UserDefaults.standard.double(forKey: "accelLastTime")
        if savedLast > 0 { accelLastTime = savedLast }
        accelRunCount = UserDefaults.standard.integer(forKey: "accelRunCount")
        let savedBestDate = UserDefaults.standard.double(forKey: "accelBestDate")
        if savedBestDate > 0 { accelBestDate = Date(timeIntervalSince1970: savedBestDate) }
        // 2.0 骑行历史恢复
        if let data = UserDefaults.standard.data(forKey: "rideHistory"),
           let decoded = try? JSONDecoder().decode([RideRecord].self, from: data) {
            rideHistory = decoded
            lastTrip = decoded.first
        }
        setupAudio()
    }

    func toggleEngine() {
        if isRunning || isStarting { stopEngine() } else { startEngine() }
    }

    func startEngine() {
        guard !isRunning && !isStarting else { return }
        stopDecay = false
        // 冷启动判定：首次启动为冷车；熄火后按停放时长逐渐变冷，
        // 短时间重启保留余温，不会每次都高怠速。
        if let lastStopDate {
            let parked = Date().timeIntervalSince(lastStopDate)
            coldFactor = min(1, max(0, (1 - warmthAtStop) + parked / 1800))
        } else {
            coldFactor = 1
        }
        initialColdFactor = coldFactor
        isColdStart = coldFactor > 0.08
        warmupProgress = isColdStart ? 0 : 1
        isStarting = true
        startTime = Date()
        gear = 1
        // 加速计时重新待命流程（停稳 0.5 秒后自动待命）
        accelTimerState = .idle
        accelStillTime = 0
        accelStartDate = nil
        accelIsNewBest = false
        accelStatusText = mode == .gps ? "停车停稳后自动待命" : "切到 GPS 车速模式后自动计时"
        beginTrip()
        startAudio()
        startTimer()
        if mode == .gps { startLocation() }
        startMotion()
        startAltimeter()
        startHeading()
        startHaptics()
    }

    func stopEngine() {
        // Claude修：记录熄火时刻（重复点击不重置），让 tick 等淡出放完再关音频。
        if !stopDecay { stopBeganAt = Date() }
        finishTrip()
        isStarting = false
        stopDecay = true
        renderStopping = true
        isOverspeed = false
        if accelTimerState == .timing {
            cancelAccelerationRun(reason: "熄火，本次计时作废")
        } else if accelTimerState == .ready {
            accelTimerState = .idle
            accelStatusText = "点火停车后自动待命"
        }
    }

    func setMode(_ newMode: DriveMode) {
        mode = newMode
        // 加速计时只认 GPS 真实车速，手动虚拟车速不计成绩
        if accelTimerState == .timing || accelTimerState == .ready {
            cancelAccelerationRun(reason: newMode == .gps ? "停车停稳后自动待命" : "切到 GPS 车速模式后自动计时")
        }
        if newMode == .gps {
            if isRunning || isStarting { startLocation() }
        } else {
            locationManager.stopUpdatingLocation()
            speedKmh = 0
        }
    }

    func setVehicle(_ v: VehicleType) {
        vehicle = v
        renderVehicle = v
        gear = 1
    }

    /// 校准车头方向：校准时请保持手机顶部朝车头，或在起步加速瞬间点（用当前加速度方向）。
    func calibrateForward() {
        let mag = hypot(lastUserAccelX, lastUserAccelY)
        if mag > 0.03 {
            forwardAxisX = lastUserAccelX / mag
            forwardAxisY = lastUserAccelY / mag
        } else {
            forwardAxisX = 0; forwardAxisY = -1   // 手机顶部朝车头
        }
        forwardCalibrated = true
    }

    func setReverseManual(_ on: Bool) {
        reverseManual = on
        renderReverse = effectiveReverse
        renderVolume = volume
        if !on { autoReverseDetected = false }
        if on && accelTimerState == .timing {
            cancelAccelerationRun(reason: "倒车，本次计时作废")
        }
        // 2.1.6：没点火也能播倒车哔声，激活方式和转向灯一样（辅助音频）
        if on {
            auxAudioStopWork?.cancel()
            startAudio()
            renderRunning = true
        } else {
            scheduleAuxAudioStopIfNeeded()
        }
    }

    func setOverspeedEnabled(_ on: Bool) {
        overspeedEnabled = on
        UserDefaults.standard.set(on, forKey: "overspeedEnabled")
        if !on { isOverspeed = false }
    }

    func setOverspeedLimit(_ kmh: Double) {
        overspeedLimitKmh = kmh
        UserDefaults.standard.set(kmh, forKey: "overspeedLimitKmh")
    }

    func setHapticsEnabled(_ on: Bool) {
        hapticsEnabled = on
        UserDefaults.standard.set(on, forKey: "hapticsEnabled")
        if on && (isRunning || isStarting) { startHaptics() } else if !on { stopHaptics() }
    }

    func setTorchReverseEnabled(_ on: Bool) {
        torchReverseEnabled = on
        UserDefaults.standard.set(on, forKey: "torchReverseEnabled")
        if !on { setTorch(false) }
    }

    // Claude修：前进闪烁开关
    func setTorchForwardEnabled(_ on: Bool) {
        torchForwardEnabled = on
        UserDefaults.standard.set(on, forKey: "torchForwardEnabled")
        if !on { setTorch(false) }
    }

    /// 喇叭：按住响、松开停。未点火时也能按（辅助音频），像真车喇叭不依赖发动机转速。
    func setHornPressed(_ pressed: Bool) {
        isHornPressed = pressed
        renderHorn = pressed
        renderVolume = volume
        if pressed {
            auxAudioStopWork?.cancel()
            startAudio()
            renderRunning = true
        } else {
            scheduleAuxAudioStopIfNeeded()
        }
    }

    /// 转向灯：左/右/关，继电器哒哒声由渲染层按固定节拍合成。
    func setTurnSignal(_ signal: TurnSignal) {
        turnSignal = signal
        renderTurnSignal = signal
        renderVolume = volume
        if signal != .off {
            auxAudioStopWork?.cancel()
            startAudio()
            renderRunning = true
        } else {
            scheduleAuxAudioStopIfNeeded()
        }
    }

    /// 排气阀门：开=通透炸裂，关=闷声低调。设置会记住。
    func setExhaustValveOpen(_ open: Bool) {
        exhaustValveOpen = open
        renderExhaustValveOpen = open
        UserDefaults.standard.set(open, forKey: "exhaustValveOpen")
    }

    // MARK: - 1.9 加速计时（0~35 码，电瓶车版百公里）

    func setAccelTimerEnabled(_ on: Bool) {
        accelTimerEnabled = on
        UserDefaults.standard.set(on, forKey: "accelTimerEnabled")
        if !on {
            cancelAccelerationRun(reason: "加速计时已关闭")
        } else {
            accelStatusText = mode == .gps ? "停车停稳后自动待命" : "切到 GPS 车速模式后自动计时"
        }
    }

    /// 清除历史最佳（保留上一趟成绩和完成趟数）。
    func resetAccelBest() {
        accelBestTime = nil
        accelBestDate = nil
        accelIsNewBest = false
        UserDefaults.standard.removeObject(forKey: "accelBestTime")
        UserDefaults.standard.removeObject(forKey: "accelBestDate")
    }

    private func cancelAccelerationRun(reason: String) {
        if accelTimerState == .timing {
            accelElapsed = 0
            accelSplit10 = nil; accelSplit20 = nil; accelSplit30 = nil
        }
        accelTimerState = .idle
        accelStartDate = nil
        accelStillTime = 0
        accelPeakSpeed = 0
        accelStatusText = reason
    }

    /// 穿过目标码数那一刻的用时（在上一帧与当前帧之间线性插值，比 20Hz 帧更准）。
    private func accelCrossingElapsed(targetKmh: Double, now: Date, start: Date) -> Double {
        if let prevDate = accelPreviousDate,
           accelPreviousSpeed < targetKmh, speedKmh > accelPreviousSpeed {
            let fraction = (targetKmh - accelPreviousSpeed) / (speedKmh - accelPreviousSpeed)
            let crossing = prevDate.addingTimeInterval(now.timeIntervalSince(prevDate) * fraction)
            return crossing.timeIntervalSince(start)
        }
        return now.timeIntervalSince(start)
    }

    /// 每帧（20Hz）推进加速计时。只认 GPS 模式真实车速，手动虚拟车速不计成绩。
    private func updateAccelerationTimer(now: Date) {
        defer {
            accelPreviousSpeed = speedKmh
            accelPreviousDate = now
        }
        guard accelTimerEnabled else { return }
        guard mode == .gps else {
            if accelTimerState == .timing || accelTimerState == .ready {
                cancelAccelerationRun(reason: "切到 GPS 车速模式后自动计时")
            }
            return
        }
        guard isRunning else { return }
        if effectiveReverse {
            if accelTimerState == .timing {
                cancelAccelerationRun(reason: "倒车，本次计时作废")
            } else if accelTimerState == .ready {
                accelTimerState = .idle
                accelStatusText = "倒车中，停车停稳后重新待命"
            }
            return
        }

        switch accelTimerState {
        case .idle, .finished:
            // 停车停稳 0.5 秒自动待命；GPS 精度太差不待命，防室内漂移误触发
            let gpsUsable = gpsAccuracy >= 0 && gpsAccuracy <= 35
            if speedKmh <= 1.0 {
                if gpsUsable {
                    accelStillTime += 0.05
                    if accelStillTime >= 0.5 {
                        accelTimerState = .ready
                        accelElapsed = 0
                        accelSplit10 = nil; accelSplit20 = nil; accelSplit30 = nil
                        accelIsNewBest = false
                        accelStatusText = "已待命，起步自动开始计时"
                    } else if accelTimerState == .idle {
                        accelStatusText = "停稳后自动待命…"
                    }
                } else {
                    accelStillTime = 0
                    if accelTimerState == .idle {
                        accelStatusText = "GPS 精度不足，户外信号好时自动待命"
                    }
                }
            } else {
                accelStillTime = 0
                if accelTimerState == .idle {
                    accelStatusText = "行驶中，停车停稳后自动待命"
                }
            }

        case .ready:
            // 起步判定：车速起来，或加速度计先感到推背（GPS 低速有延迟，融合车速补位）
            let launched = speedKmh >= 1.2 || (speedKmh >= 0.6 && smoothedLongAccelG >= 0.045)
            if launched {
                accelTimerState = .timing
                accelStartDate = now
                accelPeakSpeed = speedKmh
                accelElapsed = 0
                accelSplit10 = nil; accelSplit20 = nil; accelSplit30 = nil
                accelIsNewBest = false
                accelStatusText = "计时中…冲到 35 码自动停表"
            }

        case .timing:
            guard let start = accelStartDate else {
                cancelAccelerationRun(reason: "计时异常，停车后重新待命")
                return
            }
            accelElapsed = now.timeIntervalSince(start)
            accelPeakSpeed = max(accelPeakSpeed, speedKmh)
            if accelSplit10 == nil, speedKmh >= 10 {
                accelSplit10 = accelCrossingElapsed(targetKmh: 10, now: now, start: start)
            }
            if accelSplit20 == nil, speedKmh >= 20 {
                accelSplit20 = accelCrossingElapsed(targetKmh: 20, now: now, start: start)
            }
            if accelSplit30 == nil, speedKmh >= 30 {
                accelSplit30 = accelCrossingElapsed(targetKmh: 30, now: now, start: start)
            }
            if speedKmh >= fullSpeedKmh {
                finishAccelerationRun(now: now, start: start)
            } else if accelElapsed > 30 {
                cancelAccelerationRun(reason: "超过 30 秒未到 35 码，本次作废")
            } else if accelElapsed > 1, speedKmh < 2 {
                cancelAccelerationRun(reason: "中途停下，本次作废，停稳后重新待命")
            } else if accelPeakSpeed > 15, speedKmh < accelPeakSpeed - 8 {
                cancelAccelerationRun(reason: "中途明显减速，本次作废")
            }
        }
    }

    private func finishAccelerationRun(now: Date, start: Date) {
        let result = accelCrossingElapsed(targetKmh: fullSpeedKmh, now: now, start: start)
        // 太快多半是 GPS 跳变，太慢不算加速成绩，都不记录
        guard result >= 2, result <= 30 else {
            cancelAccelerationRun(reason: "成绩异常（GPS 跳变？），本次不记录")
            return
        }
        accelElapsed = result
        accelLastTime = result
        accelRunCount += 1
        accelIsNewBest = accelBestTime == nil || result < (accelBestTime ?? .infinity) - 0.001
        if accelIsNewBest {
            accelBestTime = result
            accelBestDate = now
            UserDefaults.standard.set(result, forKey: "accelBestTime")
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: "accelBestDate")
        }
        UserDefaults.standard.set(result, forKey: "accelLastTime")
        UserDefaults.standard.set(accelRunCount, forKey: "accelRunCount")
        accelTimerState = .finished
        accelStartDate = nil
        accelStillTime = 0
        accelStatusText = accelIsNewBest
            ? "新纪录！0~35 码 \(String(format: "%.2f", result)) 秒"
            : "完成！0~35 码 \(String(format: "%.2f", result)) 秒，停车后自动再来"
    }

    // MARK: - 2.0 单次骑行统计（点火开始、熄火结算）

    private func beginTrip() {
        tripActive = true
        tripStartDate = Date()
        tripElapsedSec = 0
        tripMovingSec = 0
        tripDistanceKm = 0
        tripMaxSpeedKmh = 0
        lastTripLocation = nil
        lastTripSpeedSampleKmh = 0
        tripStatusText = mode == .gps ? "骑行统计中…熄火自动结算" : "手动模式只计时间，切 GPS 模式计距离"
    }

    /// 熄火结算：太短的（距离 < 0.1km 且时间 < 60 秒，多半是原地试声浪）只显示不进历史。
    private func finishTrip() {
        guard tripActive, let start = tripStartDate else { return }
        tripActive = false
        let now = Date()
        tripElapsedSec = now.timeIntervalSince(start)
        let record = RideRecord(
            startDate: start,
            endDate: now,
            durationSec: tripElapsedSec,
            movingSec: tripMovingSec,
            distanceKm: tripDistanceKm,
            avgSpeedKmh: tripAvgSpeedKmh,
            movingAvgSpeedKmh: tripMovingAvgSpeedKmh,
            maxSpeedKmh: tripMaxSpeedKmh,
            vehicleName: vehicle.rawValue
        )
        lastTrip = record
        if record.distanceKm >= 0.1 || record.durationSec >= 60 {
            rideHistory.insert(record, at: 0)
            if rideHistory.count > 50 { rideHistory = Array(rideHistory.prefix(50)) }
            if let data = try? JSONEncoder().encode(rideHistory) {
                UserDefaults.standard.set(data, forKey: "rideHistory")
            }
            tripStatusText = "已结算并存入历史，点火开始下一次"
        } else {
            tripStatusText = "本次太短未存历史，点火开始下一次"
        }
        tripStartDate = nil
        lastTripLocation = nil
    }

    /// 清除全部骑行历史（保留上次结算显示）。
    func clearRideHistory() {
        rideHistory = []
        UserDefaults.standard.removeObject(forKey: "rideHistory")
    }

    /// 每帧（20Hz）推进骑行时间与移动时间；距离在定位回调里按定位点累加。
    private func updateTrip(now: Date) {
        guard tripActive, let start = tripStartDate else { return }
        // Claude修（卡顿）：原来每 50ms 发布一次，整页跟着重绘；改为每 0.5 秒更新。
        let elapsed = now.timeIntervalSince(start)
        let delta = elapsed - tripElapsedSec
        if delta >= 0.5 {
            tripElapsedSec = elapsed
            if mode == .gps && speedKmh > 2 { tripMovingSec += delta }
        }
    }

    /// 定位回调里累加距离与最高速：过滤精度差、定位跳变和速度尖峰，防漂移虚报。
    private func accumulateTripLocation(_ loc: CLLocation, gpsKmh: Double) {
        guard tripActive, mode == .gps else { return }
        // 最高速：只认精度够好的真实 GPS 速度，且与上一采样差不太离谱（防跳变尖峰）
        if loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 25,
           gpsKmh < 90, abs(gpsKmh - lastTripSpeedSampleKmh) < 25 || tripMaxSpeedKmh == 0 {
            if gpsKmh > tripMaxSpeedKmh { tripMaxSpeedKmh = gpsKmh }
        }
        if loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 25 {
            lastTripSpeedSampleKmh = gpsKmh
        }
        // 距离：相邻定位点距离累加；精度差的点不用，跳太远的段丢弃
        guard loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 30 else { return }
        if let last = lastTripLocation {
            let segmentM = loc.distance(from: last)
            let dt = loc.timestamp.timeIntervalSince(last.timestamp)
            // 段长合理且隐含速度不离谱才计（电瓶车 < 90km/h），静止漂移小段也滤掉
            if dt > 0, segmentM >= 2, segmentM < 300, segmentM / dt < 25 {
                tripDistanceKm += segmentM / 1000
            }
        }
        lastTripLocation = loc
    }

    private func scheduleAuxAudioStopIfNeeded() {
        guard !isRunning && !isStarting && !stopDecay else { return }
        auxAudioStopWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isRunning, !self.isStarting,
                  !self.isHornPressed, self.turnSignal == .off, !self.reverseManual else { return }
            self.renderRunning = false
            self.stopAudio()
        }
        auxAudioStopWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    // MARK: - 硬件：气压计 / 指南针 / 震动 / 闪光灯
    private func startAltimeter() {
        guard CMAltimeter.isRelativeAltitudeAvailable() else {
            hardwareStatusText = "本机无气压计"
            return
        }
        lastAltitudeTime = Date()
        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
            guard let self, let data else { return }
            let alt = data.relativeAltitude.doubleValue
            let now = Date()
            let dt = max(0.2, now.timeIntervalSince(self.lastAltitudeTime))
            let climb = (alt - self.lastAltitudeM) / dt
            self.smoothedClimbRate = self.smoothedClimbRate * 0.8 + climb * 0.2
            self.lastAltitudeM = alt
            self.lastAltitudeTime = now
            self.relativeAltitudeM = alt
            self.pressureKPa = data.pressure.doubleValue
            // 坡度 = 爬升率 / 车速；低速时气压噪声大，坡度归零防乱跳
            let speedMs = self.speedKmh / 3.6
            if speedMs > 2 {
                let grade = self.smoothedClimbRate / speedMs * 100
                self.gradePercent += (min(30, max(-30, grade)) - self.gradePercent) * 0.3
            } else {
                self.gradePercent *= 0.9
            }
        }
    }

    private func startHeading() {
        guard CLLocationManager.headingAvailable() else { return }
        locationManager.headingFilter = 2
        locationManager.startUpdatingHeading()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let deg = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        guard deg >= 0 else { return }
        headingDegrees = deg
        let names = ["北", "东北", "东", "东南", "南", "西南", "西", "西北"]
        headingText = names[Int((deg + 22.5) / 45) % 8]
    }

    /// 震动马达模拟引擎震动：转速越高震越强、越尖锐。
    private func startHaptics() {
        guard hapticsEnabled, CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            if hapticEngine == nil {
                let eng = try CHHapticEngine()
                eng.isAutoShutdownEnabled = true
                eng.stoppedHandler = { [weak self] _ in self?.hapticPlayer = nil }
                eng.resetHandler = { [weak self] in
                    guard let self else { return }
                    self.hapticPlayer = nil
                    if self.isRunning || self.isStarting { self.startHaptics() }
                }
                hapticEngine = eng
            }
            try hapticEngine?.start()
            if hapticPlayer == nil {
                let event = CHHapticEvent(eventType: .hapticContinuous,
                                          parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.2),
                                                       CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.3)],
                                          relativeTime: 0, duration: 3600)
                let pattern = try CHHapticPattern(events: [event], parameters: [])
                hapticPlayer = try hapticEngine?.makeAdvancedPlayer(with: pattern)
                try hapticPlayer?.start(atTime: CHHapticTimeImmediate)
            }
        } catch {
            hardwareStatusText = "震动马达不可用"
        }
    }

    private func stopHaptics() {
        try? hapticPlayer?.stop(atTime: CHHapticTimeImmediate)
        hapticPlayer = nil
        hapticEngine?.stop()
    }

    private func updateHaptics() {
        guard hapticsEnabled, let player = hapticPlayer else { return }
        hapticTickCount += 1
        guard hapticTickCount % 5 == 0 else { return }   // 4Hz 更新够了，省电
        let ratio = min(1, max(0, rpm / max(1, vehicle.redlineRPM)))
        let intensity = Float(isRunning ? 0.12 + 0.88 * pow(ratio, 1.4) : 0)
        let sharpness = Float(0.25 + 0.6 * ratio)
        try? player.sendParameters([
            CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: intensity, relativeTime: 0),
            CHHapticDynamicParameter(parameterID: .hapticSharpnessControl, value: sharpness, relativeTime: 0)
        ], atTime: CHHapticTimeImmediate)
    }

    /// 闪光灯倒车闪烁：与哔哔同步（0.6s 周期亮 0.18s），可选默认关。
    private func updateTorch() {
        let shouldBlink = torchReverseEnabled && effectiveReverse && isRunning
        // Claude修：前进且车速超过 2 码时慢闪
        let forwardBlink = torchForwardEnabled && !effectiveReverse && isRunning && speedKmh > 2
        if shouldBlink {
            let cycle = Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 0.6)
            setTorch(cycle < 0.18)
        } else if forwardBlink {
            let cycle = Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1.0)
            setTorch(cycle < 0.20)
        } else if torchOn {
            setTorch(false)
        }
    }

    private func setTorch(_ on: Bool) {
        guard torchOn != on,
              let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return }
        do {
            try device.lockForConfiguration()
            device.torchMode = on ? .on : .off
            device.unlockForConfiguration()
            torchOn = on
        } catch {
            hardwareStatusText = "闪光灯不可用"
        }
    }

    // MARK: - 加速度计 + 陀螺仪（CoreMotion）
    private func startMotion() {
        guard motionManager.isDeviceMotionAvailable else {
            motionStateText = "本机无加速度计"
            return
        }
        motionManager.deviceMotionUpdateInterval = 0.01   // Claude修：100Hz，更跟车
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self, let data else { return }
            // userAcceleration 已扣除重力，单位 g；取水平面分量投影到车头方向
            let ax = data.userAcceleration.x
            let ay = data.userAcceleration.y
            self.lastUserAccelX = ax
            self.lastUserAccelY = ay
            let longG = ax * self.forwardAxisX + ay * self.forwardAxisY
            self.smoothedLongAccelG = self.smoothedLongAccelG * 0.85 + longG * 0.15   // Claude修：100Hz 下约 60ms 平滑，压住车把抖动
            // Claude修（流畅度）：这里不直接发布给界面，改到 fuseMotion 里按 20Hz 发布
            self.applyMotionLead()   // Claude修（跟车）：每次读数直接修正声音
            // 陀螺仪/姿态：重力向量算压弯倾斜角（手机竖装支架，顶部朝上）
            // 直立时重力 (0,-1)；右倾时 gx 变负，故取负号使正=右倾
            let g = data.gravity
            let lean = -atan2(g.x, -g.y) * 180 / .pi
            // 结合绕车头轴角速度，压弯动作更跟手
            let leanRate = data.rotationRate.z * 180 / .pi
            self.smoothedLean = self.smoothedLean * 0.8 + (lean + leanRate * 0.04) * 0.2
            // Claude修：左右倾卡片已删除，不再发布倾角（避免无用的界面刷新）
        }
    }

    // Claude修（跟车）：用加速度提前约 0.3 秒推高/压低转速和油门。只改声音，不改界面车速。
    // 需要车头方向已校准；0.04g 以内当作车把抖动忽略。
    private func applyMotionLead() {
        var lead: Double = 0
        var throttleLead: Double = 0
        if mode == .gps && isRunning && !stopDecay && forwardCalibrated && !effectiveReverse {
            let g: Double = smoothedLongAccelG
            let mag: Double = max(0, abs(g) - 0.04)
            let signed: Double = g >= 0 ? mag : -mag
            let leadKmh: Double = max(-7, min(7, signed * 9.81 * 3.6 * 0.3))
            let span: Double = (vehicle.redlineRPM - effectiveIdleRPM) * vehicle.revRange
            lead = leadKmh / fullSpeedKmh * span
            throttleLead = max(-0.4, min(0.4, signed * 3.0))
        }
        motionLeadRPM = lead
        motionLeadThrottle = throttleLead
        if isRunning && !stopDecay {
            renderRPM = max(effectiveIdleRPM, rpm + motionLeadRPM)
            renderThrottle = min(1, max(0, throttle + motionLeadThrottle))
        }
    }

    /// GPS+加速度融合：低速/信号弱时用加速度积分补车速，GPS 好时向 GPS 收敛；
    /// 前后加速度符号判起步/减速/疑似倒车（静止时向后加速才算倒车，行驶中负加速度是减速）。
    private func fuseMotion(dt: Double) {
        longitudinalAccelG = smoothedLongAccelG
        let accelKmhPerSec = smoothedLongAccelG * 9.81 * 3.6
        let gpsGood = gpsAccuracy >= 0 && gpsAccuracy < 20 && mode == .gps
        if gpsGood && gpsSpeedKmh > 3 {
            // Claude修（延迟）：GPS 约 1 秒一次，中间用加速度计往前推算（需先校准车头方向）。
            var predicted = gpsSpeedKmh
            if forwardCalibrated && abs(accelKmhPerSec) > 1.0 {
                let age = min(1.5, Date().timeIntervalSince(lastSpeedTime) + 0.4)
                predicted = max(0, gpsSpeedKmh + accelKmhPerSec * age)
            }
            fusedSpeedKmh += (predicted - fusedSpeedKmh) * 0.6
            // 行驶加速时自动学习车头方向
            let mag = hypot(lastUserAccelX, lastUserAccelY)
            if smoothedAccel > 1.5 && mag > 0.05 {
                forwardAxisX = forwardAxisX * 0.9 + (lastUserAccelX / mag) * 0.1
                forwardAxisY = forwardAxisY * 0.9 + (lastUserAccelY / mag) * 0.1
                let n = max(0.001, hypot(forwardAxisX, forwardAxisY))
                forwardAxisX /= n; forwardAxisY /= n
                forwardCalibrated = true
            }
        } else {
            // 低速段 GPS 不灵，积分加速度估速（倒车时速度大小同样增长）
            fusedSpeedKmh = min(fullSpeedKmh, max(0, fusedSpeedKmh + abs(accelKmhPerSec) * dt * (abs(smoothedLongAccelG) > 0.02 ? 1 : 0)))
            if gpsGood { fusedSpeedKmh += (gpsSpeedKmh - fusedSpeedKmh) * 0.12 }
            if abs(smoothedLongAccelG) < 0.015 { fusedSpeedKmh *= 0.92 }   // 无加速度时衰减防漂移
        }
        if mode == .gps { speedKmh = fusedSpeedKmh }

        // 状态识别
        let a = smoothedLongAccelG
        let nearStop = fusedSpeedKmh < 2.5 && gpsSpeedKmh < 3
        if nearStop && a < -0.035 {
            reverseCandidateTime += dt; forwardCandidateTime = 0
            if reverseCandidateTime > 0.5 { autoReverseDetected = true }
        } else if nearStop && a > 0.035 {
            forwardCandidateTime += dt; reverseCandidateTime = 0
            if forwardCandidateTime > 0.5 { autoReverseDetected = false }
        } else {
            reverseCandidateTime = max(0, reverseCandidateTime - dt)
            forwardCandidateTime = max(0, forwardCandidateTime - dt)
        }
        if effectiveReverse {
            motionStateText = reverseManual ? "倒车（手动）" : "疑似倒车"
        } else if nearStop && a > 0.035 {
            motionStateText = "起步加速"
        } else if fusedSpeedKmh > 3 && a > 0.03 {
            motionStateText = "加速"
        } else if fusedSpeedKmh > 3 && a < -0.03 {
            motionStateText = "减速"
        } else if fusedSpeedKmh > 3 {
            motionStateText = "匀速"
        } else {
            motionStateText = "静止"
        }
    }

    // MARK: - 定位
    private func startLocation() {
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            locationManager.allowsBackgroundLocationUpdates = true
            locationManager.pausesLocationUpdatesAutomatically = false
            locationManager.startUpdatingLocation()
            locationStatusText = "定位中…"
        case .denied, .restricted:
            locationStatusText = "定位被拒绝，请到设置里允许，或用手动油门模式"
        @unknown default:
            locationStatusText = "定位状态未知"
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if mode == .gps && (isRunning || isStarting) { startLocation() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        gpsAccuracy = loc.horizontalAccuracy
        guard loc.horizontalAccuracy >= 0 && loc.horizontalAccuracy < 50 else {
            locationStatusText = "GPS 信号弱"
            return
        }
        locationStatusText = "GPS 正常"
        let kmh = max(0, loc.speed) * 3.6
        let now = Date()
        let dt = max(0.1, now.timeIntervalSince(lastSpeedTime))
        let accel = (kmh - lastSpeedKmh) / dt
        smoothedAccel = smoothedAccel * 0.3 + accel * 0.7   // Claude修：旧值占比降低
        lastSpeedKmh = kmh
        lastSpeedTime = now
        gpsSpeedKmh = kmh
        accumulateTripLocation(loc, gpsKmh: kmh)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        locationStatusText = "定位失败：\(error.localizedDescription)"
    }

    // MARK: - 逻辑 20Hz
    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    private func tick() {
        let now = Date()
        updateTrip(now: now)
        let idle = effectiveIdleRPM

        if isStarting, let t0 = startTime {
            let t = now.timeIntervalSince(t0)
            if t < 1.1 {
                rpm = 320 + 260 * abs(sin(t * 22)) + Double.random(in: -40...40)
                throttle = 0.15
            } else if t < 1.7 {
                let k = (t - 1.1) / 0.6
                // Claude修：V12 点火轰油高度按第一版固定 1400 转
                let flare: Double = vehicle == .v12 ? 1400 : 900 + 700 * coldFactor
                rpm = idle + flare * sin(k * .pi)   // 冷启动点火冲得更高
                throttle = 0.4
            } else {
                isStarting = false
                isRunning = true
                rpm = idle
            }
            syncRender()
            return
        }

        if stopDecay {
            rpm = max(0, rpm - 2600 * 0.05)
            throttle = 0
            // Claude修：除了转速归零，还要等 0.9 秒（淡出 0.8 秒）放完，避免波形中途被硬切。
            if rpm <= 0 && now.timeIntervalSince(stopBeganAt) > 0.9 {
                stopDecay = false
                isOverspeed = false
                isRunning = false
                warmthAtStop = 1 - coldFactor
                lastStopDate = Date()
                isColdStart = false
                if isHornPressed || turnSignal != .off || reverseManual {
                    renderRunning = true   // 喇叭/转向灯/倒车辅助音频继续
                } else {
                    stopAudio()
                }
                stopHaptics()
                setTorch(false)
                timer?.invalidate()
                locationManager.stopUpdatingLocation()
                locationManager.stopUpdatingHeading()
                motionManager.stopDeviceMotionUpdates()
                altimeter.stopRelativeAltitudeUpdates()
                autoReverseDetected = false
                motionStateText = "静止"
            }
            syncRender()
            return
        }

        guard isRunning else { return }
        // 冷启动暖机：高怠速约 40 秒内平滑回落到热车怠速
        if coldFactor > 0 {
            coldFactor *= exp(-0.05 / 16)
            if coldFactor < 0.03 {
                coldFactor = 0
                isColdStart = false
                warmupProgress = 1
            } else if initialColdFactor > 0 {
                warmupProgress = min(1, max(0, 1 - coldFactor / initialColdFactor))
            }
        }
        fuseMotion(dt: 0.05)
        if mode == .gps { updateFromGPS() } else { updateFromManual() }
        if effectiveReverse {
            // 倒车：低速声浪封顶 + 哔哔提示音（渲染层）
            throttle = min(throttle, 0.25)
            let cap = effectiveIdleRPM + (vehicle.redlineRPM - effectiveIdleRPM) * 0.18
            if rpm > cap { rpm += (cap - rpm) * 0.4 }
        }

        // 1.9 加速计时：起步自动开始，冲到 35 码自动停表记成绩
        updateAccelerationTimer(now: now)

        // 自定义超速提醒：超设定码数哔声 + 界面红闪（手动模式虚拟车速同样触发，方便在家演示）
        isOverspeed = overspeedEnabled && speedKmh > overspeedLimitKmh && !effectiveReverse

        updateHaptics()
        updateTorch()
        // 涡轮泄压：油门快速松开时触发
        if vehicle == .turbo4 && lastThrottle - throttle > 0.25 {
            renderCrackle = 1
        }
        lastThrottle = throttle
        syncRender()
    }

    /// GPS：时速 0~35 直接映射转速，35 码拉满红线。无换挡（可选音效除外）。
    private func updateFromGPS() {
        let speed = speedKmh
        let ratio = min(1, max(0, speed / fullSpeedKmh))
        // 融合加速度：GPS 加速度与加速度计取更灵敏者（低速靠加速度计）
        let motionAccel = smoothedLongAccelG * 9.81 * 3.6
        // Claude修：原来取两者较大值，减速时旧的 GPS 正加速度会盖住刹车。现在加速度计有明显动作时以它为准。
        let trustMotion = forwardCalibrated && abs(motionAccel) > 1.2
        let fusedAccel = trustMotion ? motionAccel : (speed > 3 ? smoothedAccel : motionAccel)

        // 油门感：加速猛更炸 + 速度本身的负荷
        var targetThrottle: Double
        if speed < 1 {
            targetThrottle = 0
        } else if fusedAccel > 0.5 {
            targetThrottle = min(1, 0.4 + fusedAccel / 10 + ratio * 0.3)
        } else if fusedAccel < -1.2 {
            targetThrottle = 0.05
            renderCrackle = min(1, -fusedAccel / 15)
        } else {
            targetThrottle = 0.25 + ratio * 0.45
        }
        // 气压计坡度负荷：上坡更吃力油门更深，下坡收油
        if gradePercent > 2 { targetThrottle = min(1, targetThrottle + gradePercent / 60) }
        else if gradePercent < -3 { targetThrottle = max(0.05, targetThrottle + gradePercent / 80) }
        throttle += (targetThrottle - throttle) * (targetThrottle < throttle ? 0.6 : 0.4)
        if renderCrackle > 0 { renderCrackle = max(0, renderCrackle - 0.04) }

        let idle = effectiveIdleRPM
        let redline = idle + (vehicle.redlineRPM - idle) * vehicle.revRange   // Claude修：限制拉升范围
        var targetRPM: Double
        if shiftEffectEnabled && !effectiveReverse {
            // 可选换挡音效：5 个虚拟挡位区间，区间内转速爬升、跨区间掉转
            let band = min(4, Int(speed / 7))           // 每 7km/h 一挡，35 码五挡
            gear = band + 1
            let inBand = (speed - Double(band) * 7) / 7
            let base = idle + Double(band) * (redline - idle) * 0.08
            targetRPM = speed < 1 ? idle : base + inBand * (redline - base) * 0.92
        } else {
            gear = 1
            targetRPM = idle + ratio * (redline - idle)
            if speed < 1 { targetRPM = idle + throttle * 600 }
        }
        let rate = targetRPM < rpm ? 0.75 : 0.6   // Claude修：跟车更紧
        rpm += (targetRPM - rpm) * rate
    }

    private func updateFromManual() {
        // 2.1.6：删长按油门，手动油门只认滑块位置
        throttle += (manualThrottle - throttle) * 0.7
        let idle = effectiveIdleRPM
        let redline = idle + (vehicle.redlineRPM - idle) * vehicle.revRange   // Claude修：限制拉升范围
        let targetRPM = idle + throttle * (redline - idle)
        if shiftEffectEnabled {
            if rpm > redline * 0.9 && throttle > 0.7 {
                manualGearHold += 0.05
                if manualGearHold > 0.7 && gear < 6 {
                    gear += 1
                    manualGearHold = 0
                    rpm = redline * 0.55
                }
            } else { manualGearHold = 0 }
            if throttle < 0.15 && gear > 1 {
                gear -= 1
                renderCrackle = 0.6
            }
        } else {
            gear = 1
        }
        if renderCrackle > 0 { renderCrackle = max(0, renderCrackle - 0.04) }
        // 虚拟车速 0~35 与油门联动
        speedKmh = throttle * fullSpeedKmh
        let rate = targetRPM < rpm ? 0.3 : 0.4
        rpm += (targetRPM - rpm) * rate
        if vehicle.revRange >= 1 && rpm > redline * 0.97 && throttle > 0.9 {   // Claude修：限范围车型不做红线抖动
            rpm = redline * 0.97 + Double.random(in: -redline * 0.02...redline * 0.02)
        }
    }

    private func syncRender() {
        renderRPM = rpm
        renderThrottle = throttle
        renderVolume = volume
        renderRunning = isRunning || isStarting || stopDecay
        renderSpeedKmh = speedKmh
        renderVehicle = vehicle
        renderReverse = effectiveReverse   // 2.1.6：倒车哔声不依赖点火
        renderOverspeed = isOverspeed && isRunning
        renderLean = min(1, max(-1, leanDegrees / 40))   // 40 度压满
        renderGrade = min(1, max(-1, gradePercent / 12))
        renderHorn = isHornPressed
        renderTurnSignal = turnSignal
        renderExhaustValveOpen = exhaustValveOpen
        renderColdFactor = coldFactor
        renderIdleRPM = effectiveIdleRPM
        if isRunning && !stopDecay && mode == .gps {   // Claude修（跟车）：20Hz 节拍也带上提前量
            renderRPM = max(effectiveIdleRPM, rpm + motionLeadRPM)
            renderThrottle = min(1, max(0, throttle + motionLeadThrottle))
        }
        renderStopping = stopDecay   // Claude修：把熄火状态传给渲染线程做淡出
        renderCranking = isStarting  // Claude修：把打火状态传给渲染线程
        if isHornPressed || turnSignal != .off || reverseManual { renderRunning = true }
    }

    // Claude修：敲击声用“衰减共振模态”合成：给定频率、衰减时间、音量，像敲一下实物那样自然衰减。
    private func strike(_ freq: Double, _ decay: Double, _ amp: Double) {
        let w: Double = 2 * .pi * freq / 44100
        let r: Double = exp(-1 / (44100 * decay))
        modes[modeSlot] = (amp * r * sin(w), 0, 2 * r * cos(w), r * r)
        modeSlot = (modeSlot + 1) % modes.count
    }

    // Claude修：原来趣味模式大多是“正弦+衰减”，听起来像电子琴。这里按各自发声原理重做，
    // 并在引擎低通之后混入（原来会被压小、闷掉）。
    private func funSample(veh: VehicleType, intensity: Double, thr: Double, vol: Double, sampleRate: Double) -> Double {
        let dt: Double = 1 / sampleRate
        fxTimer -= dt
        var extra: Double = 0
        switch veh {
        case .policeSiren, .fireSiren, .ambulanceSiren:  // 号角喇叭：加谐波
            let period: Double = veh == .policeSiren ? (5.0 - 2.5 * intensity)
                : (veh == .fireSiren ? (0.85 - 0.45 * intensity) : (0.32 - 0.16 * intensity))
            sirenTime += dt / period      // 按周期累加相位，车速变化时扫频不跳
            if sirenTime >= 1 { sirenTime -= 1 }
            let tri: Double = sirenTime < 0.5 ? sirenTime * 2 : 2 - sirenTime * 2
            fxPhase += 2 * .pi * (650 + 800 * tri) * dt
            if fxPhase > 2 * .pi { fxPhase -= 2 * .pi }
            var horn: Double = sin(fxPhase)
            horn += 0.5 * sin(fxPhase * 2) + 0.3 * sin(fxPhase * 3)
            extra = horn * (0.20 + 0.08 * intensity)
        default:
            return 0
        }
        for i in 0..<modes.count {
            let m = modes[i]
            let y: Double = m.2 * m.0 - m.3 * m.1
            modes[i] = (y, m.0, m.2, m.3)
            extra += y
        }
        return tanh(extra) * vol * 0.75
    }

    // Claude修：第一版（v1.0 IPA）喷气飞机还原。公式和常数来自对旧版二进制渲染函数的反汇编：
    // 基频 rpm/60*0.5 的 1/2/3/4/6 次谐波 + 一阶低通白噪声（喷气呼啸）+ 700~3900Hz 涡轮尖啸，整体 tanh。
    // 这里有意不经过现版的消音器/去滋低通/次低音层，否则又会变闷变味。
    private func jetV1Sample(rpm: Double, idle: Double, redline: Double, thr: Double, vol: Double, sampleRate: Double) -> Double {
        let sharp: Double = min(1, max(0, (rpm - idle) / max(1, redline - idle)))
        jetPhase += 2 * .pi * (rpm / 60 * 0.5) / sampleRate
        if jetPhase > 2 * .pi * 1000 { jetPhase.formTruncatingRemainder(dividingBy: 2 * .pi) }
        var harm: Double = sin(jetPhase) + 0.5 * sin(jetPhase * 0.5)   // 2.1.6：低八度沉底
        harm += 0.6 * sin(jetPhase * 2)
        harm += 0.4 * sin(jetPhase * 3)
        harm += 0.25 * sin(jetPhase * 4)
        harm += 0.15 * sin(jetPhase * 6)
        harm /= 2.6
        let coeff: Double = 0.04 + 0.25 * thr + 0.15 * sharp
        jetNoiseLP += coeff * (self.fastNoise() - jetNoiseLP)
        // Claude修：呼啸噪声强度。1.0 = 第一版原样；如果嫌沙，只调小这个数。
        let whooshAmount: Double = 1.1
        let whoosh: Double = jetNoiseLP * (0.5 + 0.9 * thr) * whooshAmount
        jetWhinePhase += 2 * .pi * (700 + 3200 * sharp) / sampleRate
        if jetWhinePhase > 2 * .pi * 1000 { jetWhinePhase.formTruncatingRemainder(dividingBy: 2 * .pi) }
        let whine: Double = sin(jetWhinePhase) * (0.06 + 0.16 * sharp) * (0.4 + thr)
        let gain: Double = (0.35 + 0.65 * thr) * vol * 0.5
        return tanh(gain * (harm + whoosh + whine) * 1.6)
    }

    // Claude修：每次重新点火前清空滤波器/共振器残留，避免上次熄火时的能量突然倒出来。
    private func resetEngineFilters() {
        resY1 = [0, 0, 0, 0]; resY2 = [0, 0, 0, 0]; resY1R = [0, 0, 0, 0]; resY2R = [0, 0, 0, 0]
        mufflerLP1 = 0; mufflerLP2 = 0; mufflerLP1R = 0; mufflerLP2R = 0
        fizzLP1 = 0; fizzLP2 = 0; fizzLP3 = 0; fizzLP1R = 0; fizzLP2R = 0; fizzLP3R = 0
        dcPrevIn = 0; dcPrevOut = 0; dcPrevInR = 0; dcPrevOutR = 0
        directLP1 = 0; directLP2 = 0; excLP = 0; pulseMeanLP = 0
        pulseEnv = 0; prevPulseEnv = 0; modEnv = 0
        rumbleState1 = 0; rumbleState2 = 0; bassGainSmooth = 0; ampSmooth = 0
        jetNoiseLP = 0; animalTime = 0; animalKind = 0; pulseNormSmooth = 0
        deepPhase = 0; deepSmooth = 0; v12Phase = 0; v12NoiseLP = 0; v12StartMix = 0; presencePhase = 0
        bpX1 = 0; bpX2 = 0; bpY1 = 0; bpY2 = 0
        fxTimer = 0; fxIndex = 0; fxEnv = 0; fxPhase = 0; sirenTime = 0; noiseLPfx = 0
        for i in 0..<modes.count { modes[i] = (0, 0, 0, 0) }
        dropTime = 0; dropStep = 0; dropPhase = 0
        for i in 0..<stringBuf.count { stringBuf[i] = 0 }
    }

    // Claude修（接触噪声）：xorshift 随机数，返回 -1...1，无系统调用。
    @inline(__always)
    private func fastNoise() -> Double {
        noiseSeed ^= noiseSeed << 13
        noiseSeed ^= noiseSeed >> 7
        noiseSeed ^= noiseSeed << 17
        return Double(noiseSeed >> 11) * (2.0 / 9007199254740992.0) - 1
    }

    // 喇叭合成。在引擎低通之后混入，不经过也不改动引擎/降噪链路。
    // 2.1.6：删大货车/自行车铃；电瓶车改长音（按住一直响、松开停）。
    private func styledHorn(_ style: HornStyle, isBike: Bool, sampleRate: Double) -> Double {
        hornTime += 1 / sampleRate
        let tones: (Double, Double, Double)
        let count: Int
        let harmonics: Int
        switch style {
        case .car:       tones = (isBike ? 520 : 400, isBike ? 660 : 500, 0); count = 2; harmonics = 5
        case .toyota:    tones = (500, 620, 0); count = 2; harmonics = 4
        case .ebike:     tones = (880, 1108, 0); count = 2; harmonics = 6
        case .highSpeed: tones = (311, 370, 466); count = 3; harmonics = 5
        }
        var sum: Double = 0
        for v in 0..<count {
            let f: Double = v == 0 ? tones.0 : (v == 1 ? tones.1 : tones.2)
            hornPhases[v] += 2 * .pi * f / sampleRate
            if hornPhases[v] > 2 * .pi { hornPhases[v] -= 2 * .pi }
            for k in 1...harmonics {
                sum += sin(hornPhases[v] * Double(k)) / Double(k)
            }
        }
        switch style {
        case .ebike:       // 2.1.6 长音：按住一直响，松开靠 hornGainSmooth 淡出
            return tanh(sum * 1.4) * min(1, hornTime / 0.02) * 0.55
        case .highSpeed:   // 缓起长鸣
            return tanh(sum * 0.9) * min(1, hornTime / 0.18) * 0.66
        case .car, .toyota:
            return tanh(sum * 1.1) * min(1, hornTime / 0.02) * 0.65
        }
    }

    // Claude修：新增高铁地铁和大货柴油机的合成
    private func machineSample(veh: VehicleType, rpm: Double, thr: Double, vol: Double, sampleRate: Double) -> Double {
        if veh == .metro {
            let sharp: Double = min(1, max(0, (rpm - 600) / 5400))
            // 逆变器啸声按台阶升调，像地铁起步
            let stair: Double = (sharp * 8).rounded(.down) / 8
            metroPhase += 2 * .pi * (190 + 700 * stair + 500 * sharp) / sampleRate
            if metroPhase > 2 * .pi { metroPhase -= 2 * .pi }
            metroRumble += 2 * .pi * (55 + 45 * sharp) / sampleRate
            if metroRumble > 2 * .pi { metroRumble -= 2 * .pi }
            metroClock += (0.4 + 3.0 * sharp) / sampleRate
            if metroClock >= 1 { metroClock -= 1 }
            var whine: Double = sin(metroPhase) + 0.45 * sin(2 * metroPhase)
            whine += 0.2 * sin(3 * metroPhase)
            var clunk: Double = 0
            if sharp > 0.02 && metroClock < 0.22 {
                let u: Double = metroClock.truncatingRemainder(dividingBy: 0.11)
                clunk = sin(u * 2 * .pi * 40) * exp(-u * 45) * min(1, u / 0.004)
            }
            let low: Double = sin(metroRumble) + 0.4 * sin(2 * metroRumble)
            return tanh(whine * (0.16 + 0.20 * thr) + low * 0.55 + clunk * 0.6) * vol * 0.68   // 2.1.6：低频轰鸣加重
        }
        let f0: Double = max(rpm, 500) / 60 * 3
        metroPhase += 2 * .pi * f0 / sampleRate
        if metroPhase > 4 * .pi { metroPhase -= 4 * .pi }
        var wave: Double = 0
        for k in 1...10 {
            let f: Double = f0 * Double(k)
            let boost: Double = (f > 70 && f < 220) ? 1.7 : 1.0
            wave += boost * sin(metroPhase * Double(k) + 0.2 * Double(k * k)) / Double(k)
        }
        wave += 0.8 * sin(metroPhase * 0.5)
        var knock: Double = max(0, sin(metroPhase))   // 柴油敲缸感
        knock = knock * knock * knock * knock
        wave += knock * sin(metroPhase * 7) * 0.7
        return tanh(wave * (0.7 + 0.5 * thr)) * vol * (0.46 + 0.16 * thr)
    }

    // Claude修：第一版 V12 还原（公式和常数来自第一版二进制）。
    // 点火过程：完全按第一版（含那层气声、油门影响不打折）；点着后约 0.3 秒内过渡到无底噪、10% 油门范围。
    private func v12V1Sample(rpm: Double, thr: Double, vol: Double, cranking: Bool, sampleRate: Double) -> Double {
        let sharp: Double = min(1, max(0, (rpm - 900) / 8100))
        v12StartMix += ((cranking ? 1.0 : 0.0) - v12StartMix) * 0.0002
        let thrEff: Double = thr * (0.10 + 0.90 * v12StartMix)
        v12Phase += 2 * .pi * (rpm / 60 * 3) / sampleRate
        if v12Phase > 2 * .pi { v12Phase -= 2 * .pi }
        var h: Double = 0.8 * sin(v12Phase) + 0.7 * sin(v12Phase * 2)
        h += 0.55 * sin(v12Phase * 3) + (0.45 + 0.3 * sharp) * sin(v12Phase * 4)
        h += (0.3 + 0.3 * sharp) * sin(v12Phase * 5) + (0.22 + 0.28 * sharp) * sin(v12Phase * 6)
        h += (0.12 + 0.25 * sharp) * sin(v12Phase * 8) + (0.06 + 0.18 * sharp) * sin(v12Phase * 10)
        v12NoiseLP += (0.04 + 0.25 * thrEff + 0.15 * sharp) * (fastNoise() - v12NoiseLP)
        let air: Double = v12NoiseLP * (0.08 + 0.35 * thrEff) * v12StartMix
        let gain: Double = (0.35 + 0.65 * thrEff) * vol * 0.35     // 第一版的增益
        return tanh(gain * (h / 2.6 + air) * 1.6) * 1.9            // 失真量不变，只在后面整体放大
    }

    // Claude修：油车点火/熄火音效。点火=起动机呜呜声随压缩一顿一顿；熄火=三下渐弱的“突、突、突”。
    // 每一下都有 8 毫秒起音，避免再出现爆音。
    private func ignitionSample(sampleRate: Double) -> Double {
        ignTime += 1 / sampleRate
        let t = ignTime
        if ignMode == 1 {
            if t >= 1.15 { return 0 }
            let comp: Double = abs(sin(2 * .pi * 3.5 * t))             // 与打火时转速抖动同节奏
            ignPhase += 2 * .pi * (230 - 70 * comp) / sampleRate       // 压缩时起动机被拖慢
            if ignPhase > 2 * .pi { ignPhase -= 2 * .pi }
            var whine: Double = sin(ignPhase) + 0.5 * sin(ignPhase * 2)
            whine += 0.3 * sin(ignPhase * 3) + 0.2 * sin(ignPhase * 5)
            let env: Double = min(1, t / 0.03) * min(1, (1.15 - t) / 0.08)
            return (whine * 0.11 + sin(2 * .pi * 85 * t) * comp * comp * 0.18) * env
        }
        let hits: (Double, Double, Double) = (0.12, 0.34, 0.60)
        var out: Double = 0
        for i in 0..<3 {
            let start: Double = i == 0 ? hits.0 : (i == 1 ? hits.1 : hits.2)
            let u = t - start
            if u < 0 || u > 0.20 { continue }
            let level: Double = i == 0 ? 0.30 : (i == 1 ? 0.21 : 0.13)
            let env: Double = min(1, u / 0.008) * exp(-u / 0.045) * min(1, (0.20 - u) / 0.02)
            out += (sin(2 * .pi * 78 * u) + 0.4 * sin(2 * .pi * 156 * u)) * level * env
        }
        return out
    }

    // MARK: - 音频合成
    private func setupAudio() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            guard let self else { return noErr }
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let frames = Int(frameCount)
            let sampleRate = 44100.0
            let rpmNow = self.renderRPM
            let thr = self.renderThrottle
            let vol = self.renderVolume
            let crackle = self.renderCrackle
            let veh = self.renderVehicle
            let reverse = self.renderReverse
            let overspeed = self.renderOverspeed
            let lean: Double = 0   // Claude修：左右倾功能按反馈关闭
            let gradeLoad = self.renderGrade
            let horn = self.renderHorn
            let turnSignal = self.renderTurnSignal
            let cold = self.renderColdFactor
            let idleNow = self.renderIdleRPM
            // 排气阀门平滑开合，避免开关瞬间咔哒/音色跳变
            self.exhaustValveSmooth += ((self.renderExhaustValveOpen ? 1.0 : 0.0) - self.exhaustValveSmooth) * 0.06
            let valve = self.exhaustValveSmooth
            // Claude修：熄火淡出期间即使转速已低于 30 也继续渲染，直到包络归零。
            let stopping = self.renderStopping
            let engineSoundOn = rpmNow > 30 || (stopping && self.shutdownGain > 0.0005)
            if !stopping && engineSoundOn && self.shutdownGain == 0 { self.resetEngineFilters() }

            guard self.renderRunning && (engineSoundOn || reverse || overspeed || horn || self.hornGainSmooth > 0.001 || turnSignal != .off) else {   // Claude修：松开喇叭让尾音淡出，避免咔哒
                for buffer in abl {
                    if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
                }
                return noErr
            }

            // 1.7 物理声学模型：点火脉冲串激励排气管共振峰 + 进气噪声 + 机械噪声。
            // 压弯时声浪更亮更炸，上坡负荷更沉
            let sharpness = min(1, max(0, (rpmNow - idleNow) / max(1, veh.redlineRPM - idleNow) + abs(lean) * 0.25))
            // 1.7.1 低速噪声门：4~5 码时转速只比怠速高一点，机械高通嘶声/进气噪声/
            // 气流底噪若不衰减会盖过排气低频，听起来滋滋响。按车速+转速双路平滑开门：
            // 3 码以下/怠速近乎关死，12 码或转速比 0.32 以上全开；手动轰油门靠转速路开门。
            let speedGateRaw = min(1, max(0, (self.renderSpeedKmh - 3) / 9))
            let rpmGateRaw = min(1, max(0, (sharpness - 0.04) / 0.28))
            let gateRaw = max(speedGateRaw, rpmGateRaw)
            let noiseGate = gateRaw * gateRaw * (3 - 2 * gateRaw)   // smoothstep 防突变
            // 1.8.1 高转噪声退让：极速/红线时进气共振噪声（650Hz 窄带呼啸）RMS 是排气
            // 脉冲的 5~30 倍，气流底噪也恒定不衰减，排气脉冲却因归一化+共振峰低于点火
            // 频率而塌陷，整车只剩一片「海洋噪声」。转速比过半后噪声层平滑退让：
            // 进气留 12%、气流留 10%、机械留 25%，把舞台还给点火脉冲（中低转不受影响）。
            let hiRaw = min(1, max(0, (sharpness - 0.5) / 0.5))
            let hiRpm = hiRaw * hiRaw * (3 - 2 * hiRaw)   // smoothstep 防突变
            let intakeHiScale = 1 - 0.88 * hiRpm
            let flowHiScale = 1 - 0.90 * hiRpm
            let mechHiScale = 1 - 0.75 * hiRpm
            // 1.9：用户不喜欢「莎莎」噪声声，噪声层整体压低。
            // 2.0.2 防滋：连音响听仍滋滋响且音量越大越响，确认是信号本身的高频滋声/
            // 失真（不是小喇叭破音）。噪声层再压到 0.16，只留极淡的空气感。
            let noiseScale = 0.0   // 2.0.4 噪声层全关排查滋源（进气/机械/气流）
            // 2.0.5：用户反馈带“缸”字车型已改善，其余车型仍滋。
            // 其余车型（V8/V12/摩托/兰博/玛莎/法拉利/地狱猫）再降脉冲与高频、强低通、留余量。
            // Claude修：川崎移出高驱动组（更高限幅驱动/更亮低通/更快激励），它是炸裂感来源之一。
            let isCylinderNamed = (veh == .turbo4 || veh == .porscheFlat6 || veh == .harley || veh == .ducati)
            // Claude修：tidy=1 用新的降噪低音链。V12 怠速保持原声(0)，转速比升到 0.2 时过渡到 1。
            let tidy: Double = (veh == .v12 || veh == .v12Deep) ? min(1, sharpness * 5) : 1
            // Claude修：趣味/警笛模式去掉气流轰鸣噪声和超低八度，保留引擎脉冲底衬（减小音量）。
            let quietBed: Bool
            switch veh {
            case .policeSiren, .fireSiren, .ambulanceSiren: quietBed = true
            default: quietBed = false
            }
            // Claude修：原输出峰值只有约 0.2~0.3，余量很大，引擎声整体补约 +3.5dB（后面仍有 tanh 保护）。
            let makeup: Double = (quietBed || veh == .jet) ? 1 : 1 + 0.5 * tidy
            let portIdx = Self.portPresetIndex(for: veh)
            let engineMix: Double = (portIdx != nil || veh == .jet || veh == .v12 || veh == .metro || veh == .truckDiesel || veh.hasDeepLayer) ? 0 : 1   // Claude修：喷气走第一版独立链路
            let deFizz = isCylinderNamed ? 1.0 : 0.60
            let mufflerCap = isCylinderNamed ? 7000.0 : 2400.0
            if let portIdx, self.portVehicle != veh {
                self.portVehicle = veh
                self.portSynth = PortEngineSimSynth(presetIndex: portIdx)
            }
            if self.cachedVehicle != veh {   // Claude修（接触噪声）：换车型时才生成数组
                self.cachedVehicle = veh
                self.cachedIntervals = veh.firingIntervals
                self.cachedResonances = veh.exhaustResonances
            }
            let intervals = self.cachedIntervals
            // Claude修（去"放屁感"）：低转时的分立脉冲听着像噗噗声。改为连续泛音合成：
            // 基频按车型整数倍抬到 50Hz 以上，泛音权重按各车排气共振分配，93Hz 附近加强。
            let idleHz: Double = veh.idleRPM * veh.firingK / 60.0
            let mult: Double = max(1, (50.0 / max(1, idleHz)).rounded(.up))
            let presenceF0: Double = max(rpmNow, idleNow * 0.6) / 60.0 * veh.firingK * mult
            var presenceSum: Double = 0
            for i in 0..<self.presenceAmps.count {
                let k: Double = Double(i + 1)
                let f: Double = k * presenceF0
                var a: Double = 0
                if f < 3200 {
                    a = 0.30
                    for res in self.cachedResonances {
                        let d: Double = (f - res.0 * 2) / (res.0 * 0.6)
                        a += res.2 / (1 + d * d)
                    }
                    a /= pow(k, 0.55)
                    if f > 60 && f < 140 { a *= 2.0 }   // 2.1.6：低音拉满
                    a *= min(1, (3200 - f) / 700)
                }
                self.presenceAmps[i] = a
                presenceSum += a * a
            }
            let presenceNorm: Double = presenceSum > 0 ? 1 / (presenceSum / 2).squareRoot() : 0
            let burble: Double      // 半阶分量：V缸/水平对置的“咕噜”感
            switch veh {
            case .harley: burble = 1.0
            case .subaru: burble = 0.85
            case .v8, .hellcat: burble = 0.75
            case .ducati, .maseratiV8: burble = 0.55
            default: burble = 0.15
            }
            if self.firingIndex >= intervals.count { self.firingIndex = 0 }
            // 排气共振器系数（双极点共振器）：油门深时排气温度高，共振频率微升
            // 2.0.1 低频共振峰加强：最低两个共振峰增益拉高、Q 提高（衰减更慢、
            // 轰鸣拖尾更长），第三峰小幅加强，高频峰不动——低音先声夺人，
            // 又不把中高频一起糊掉。用户明确要低音拉满、不怕占内存/算力。
            for idx in 0..<min(4, self.cachedResonances.count) {
                let (freq, q, gain) = self.cachedResonances[idx]
                let lowResGainBoost: Double = idx == 0 ? 1.85 : (idx == 1 ? 1.50 : (idx == 2 ? 1.18 : 1.0))
                let lowResQBoost: Double = idx == 0 ? 1.30 : (idx == 1 ? 1.20 : (idx == 2 ? 1.05 : 1.0))
                let f = freq * (1 + 0.05 * thr)
                let qBoosted = q * lowResQBoost
                let gainBoosted = gain * lowResGainBoost
                let r = exp(-Double.pi * (f / qBoosted) / sampleRate)
                self.coeffL[idx] = (2 * r * cos(2 * Double.pi * f / sampleRate), r * r, (1 - r) * gainBoosted)
                let fr = f * 1.004   // 右声道微失谐，立体声宽度
                let rr = exp(-Double.pi * (fr / qBoosted) / sampleRate)
                self.coeffR[idx] = (2 * rr * cos(2 * Double.pi * fr / sampleRate), rr * rr, (1 - rr) * gainBoosted)
            }
            // 消音器低通：收油闷、全油门通透
            // 低速消音器更闷（真车低速排气本就闷），压掉共振峰高频滋滋成分
            // 排气阀门：开=截止频率抬高更通透炸裂，关=压低更闷；冷启动排气更生硬粗糙
            let mufflerCutoff = min(mufflerCap, max(280, veh.mufflerBaseHz * (0.5 + thr * 1.8 + sharpness)
                * (0.6 + 0.4 * noiseGate) * (0.42 + 0.95 * valve) * (1 + 0.22 * cold)))
            let mufflerA = 1 - exp(-2 * Double.pi * mufflerCutoff / sampleRate)
            // 排气脉冲衰减：油门越深缸压越高，脉冲越尖锐。
            // 1.8.1：高转再缩短脉冲宽度——红线时点火间隔只有约 1ms，脉冲太宽会糊成
            // 近直流的恒定电平（被直流阻断吃掉），缩短后每发脉冲仍是独立的一下。
            // Claude修：川崎脉冲加宽一倍，短尖脉冲听起来就是持续噼啪。
            let tauScale: Double = veh == .kawasaki ? 2.0 : 1.0
            let pulseTau = veh.pulseTauMs * tauScale / 1000 * (1.3 - 0.6 * thr) * (1 - 0.45 * sharpness)
            let pulseDecay = exp(-1 / (sampleRate * pulseTau))
            let firingRate = rpmNow / 60 * Double(intervals.count) / 2
            // 1.8.1：归一化指数 0.5→0.32，高转脉冲不再被压得太狠（V12 红线约 +80%）
            // 2.0.2 防滋：共振器在怠速/低转与点火频率重合时会大幅堆积（原型验算
            // 怠速主声浪 RMS 远超预期），把后面的 tanh 压进深度饱和、生成一串
            // 高频谐波就是滋声。脉冲归一化 0.25→0.16，先把激励电平降下来。
            let pulseNorm = 0.16 * deFizz * veh.outputGain / pow(max(0.5, firingRate / 50), 0.32)
            // 进气共振（约 650Hz 节气门/空滤共振）
            let intakeR = exp(-Double.pi * (650 / 1.2) / sampleRate)
            let intakeC1 = 2 * intakeR * cos(2 * Double.pi * 650 / sampleRate)
            let intakeC2 = intakeR * intakeR
            let intakeG = (1 - intakeR) * 2.2

            let loadGain = 0.35 + 0.65 * thr
            // 主声浪让位（2.0.1 让得更多 0.85→0.76），给拉满的低音留动态余量，
            // 低音占比更高又不把限幅器压扁、防爆音
            let amp = 0.85 * vol * loadGain * (1 + 0.3 * abs(lean) + 0.2 * max(0, gradeLoad)) * 0.76
                * (0.74 + 0.40 * valve) * (1 + 0.08 * cold) * (engineSoundOn ? 1 : 0)

            let baseFreq = rpmNow / 60.0 * veh.firingK

            // 低音拉满（2.0.1 再加强）：所有含低音成分的声浪默认全开（不是单独模式，无开关）。
            // 次谐波层频率压进 18~60Hz：怠速约 25~30Hz 沉底，高转爬到约 60Hz 不糊成一片。
            let bassWeight: Double
            switch veh {
            case .v8: bassWeight = 1.15
            case .subaru: bassWeight = 1.15
            case .turbo4: bassWeight = 1.05
            case .v12: bassWeight = 1.0
            case .v12Deep: bassWeight = 1.10
            case .motorcycle: bassWeight = 1.0
            case .lamboV10: bassWeight = 1.0
            case .maseratiV8: bassWeight = 1.15
            case .ferrariV12: bassWeight = 1.05
            case .porscheFlat6: bassWeight = 1.0
            case .hellcat: bassWeight = 1.25
            case .harley: bassWeight = 1.2
            case .kawasaki: bassWeight = 0.95
            case .ducati: bassWeight = 1.1
            case .jet: bassWeight = 1.2
            case .metro: bassWeight = 1.1
            case .truckDiesel: bassWeight = 1.0
            case .policeSiren: bassWeight = 0.8
            case .fireSiren: bassWeight = 0.8
            case .ambulanceSiren: bassWeight = 0.8
            case .f1: bassWeight = 1.05
            }
            let subFreq = 18 + 42 * (1 - exp(-max(0, baseFreq) / 90))
            // 怠速就有沉底轰鸣，油门越深低音越猛；倒车收一点（保哔声清楚）。
            // 2.0.1：次谐波增益曾拉到 0.80。2.0.2 防滋实测：低音层占总能量约
            // 94%，峰值把最终限幅长期压进饱和区（限幅前峰值 1.6~2.7、满音量
            // 一半时间 |x|>0.96），低音每周期被削波生成高频谐波=滋滋响，
            // 音量越大削得越狠。增益回落到 0.58，低音主体仍在（能量占比约
            // 96%），但给限幅留出余量，不再靠削波出声。
            var bassTargetGain = 0.46 * (isCylinderNamed ? 1.0 : 0.85) * bassWeight * (0.60 + 0.90 * thr) * vol * (0.68 + 0.48 * valve)   // 2.0.4 修复注释吃掉乘法；低音靠60~150Hz谐波，留余量
            if reverse { bassTargetGain *= 0.65 }
            if !engineSoundOn { bassTargetGain = 0 }
            // 涡轮哨频率：随转速和油门升
            let turboFreq = 1200 + sharpness * 2600 + thr * 600

            for frame in 0..<frames {
                // 怠速转速微抖（各缸不均衡），油门深了消失
                self.idlePhase += 2 * Double.pi * 7 / sampleRate
                let idleWobble = 1 + (1 - thr) * 0.012 * sin(self.idlePhase)
                // 曲轴转动，到点火角就触发一次排气脉冲（按车型真实点火间隔）
                self.crankDeg += rpmNow * idleWobble / 60 * 360 / sampleRate
                // Claude修：熄火时转速掉到怠速 60% 以下就不再点火，避免稀疏脉冲一个个“砰砰”砸出来。
                if self.crankDeg >= self.nextFiringDeg && !(stopping && rpmNow < idleNow * 0.6) {
                    self.crankDeg -= self.nextFiringDeg
                    self.firingIndex = (self.firingIndex + 1) % intervals.count
                    self.nextFiringDeg = intervals[self.firingIndex]
                    // 每缸强度微差，怠速时更明显（老车怠速抖的来源）
                    // Claude修：川崎每缸随机强弱差 18%→6%，减少忽大忽小的爆裂感。
                    let imbalance = 1 - (1 - thr) * (veh == .kawasaki ? 0.06 : 0.18)
                    self.pulseEnv = imbalance + (self.fastNoise() + 1) * (1 - imbalance)
                    self.bankPan = -self.bankPan == 0 ? 0.15 : -self.bankPan
                    self.tickEnv = 1   // 气门机械敲击
                }
                // 排气脉冲激励：衰减脉冲 + 微分边沿（油门深边沿越陡越炸）。
                // 1.7.1：点火瞬间 pulseEnv 单样本跳到 1 是宽带咔哒（混叠），低速点火稀疏时
                // 每个咔哒都听得清。低速削弱微分边沿 + 激励低通平滑上升沿，高转恢复陡峭。
                // 2.0.2 防滋：微分边沿是宽带咔哒/混叠源，系数再削约四成；
                // 激励低通高转也不再放到 0.62（边沿太陡，谐波折回可听区成滋声），
                // 上限 0.36，点火脉冲的基频/低次谐波不受影响。
                let rawExcitation = self.pulseEnv
                    + (self.pulseEnv - self.prevPulseEnv) * (0.08 + 0.14 * thr) * deFizz * (0.25 + 0.75 * noiseGate)   // 2.0.4 微分边沿减半并恢复噪声门乘法
                self.prevPulseEnv = self.pulseEnv
                self.pulseEnv *= pulseDecay
                self.excLP += (isCylinderNamed ? (0.08 + 0.18 * sharpness) : (0.045 + 0.09 * sharpness)) * (rawExcitation - self.excLP)   // 2.0.4 修复注释吃掉乘法：此前每样本固定累加，激励无限爬升=滋声主因
                let excitation = self.excLP
                // 排气管共振峰并联（左右声道微失谐 + 缸组交替声像）
                var exhaustL = 0.0
                var exhaustR = 0.0
                for j in 0..<4 {
                    let (c1, c2, g) = self.coeffL[j]
                    let y = excitation * g * (1 - self.bankPan) + c1 * self.resY1[j] - c2 * self.resY2[j]
                    self.resY2[j] = self.resY1[j]
                    self.resY1[j] = y
                    exhaustL += y
                    let (c1r, c2r, gr) = self.coeffR[j]
                    let yr = excitation * gr * (1 + self.bankPan) + c1r * self.resY1R[j] - c2r * self.resY2R[j]
                    self.resY2R[j] = self.resY1R[j]
                    self.resY1R[j] = yr
                    exhaustR += yr
                }
                // Claude修（接触噪声）：音量系数逐样本平滑，不再每个缓冲块跳一下。
                self.pulseNormSmooth += 0.002 * (pulseNorm - self.pulseNormSmooth)
                exhaustL *= self.pulseNormSmooth
                exhaustR *= self.pulseNormSmooth
                // 消音器双级低通
                self.mufflerLP1 += mufflerA * (exhaustL - self.mufflerLP1)
                self.mufflerLP2 += mufflerA * (self.mufflerLP1 - self.mufflerLP2)
                self.mufflerLP1R += mufflerA * (exhaustR - self.mufflerLP1R)
                self.mufflerLP2R += mufflerA * (self.mufflerLP1R - self.mufflerLP2R)
                var sampleL = self.mufflerLP2
                var sampleR = self.mufflerLP2R
                // 1.8.1 直达脉冲层：排气共振峰是固定低频（45~1040Hz），红线时点火频率
                // （V12 约 900Hz、川崎约 517Hz）已远超共振峰，共振器只剩恒定电平、几乎
                // 不出声。把脉冲激励相对慢均值的偏差直达输出，增益随转速比 1.5 次方涨，
                // 高转的点火基频+谐波（真车高转尖叫的本体）由这一层扛；低转增益近零不添咔哒。
                self.pulseMeanLP += 0.002 * (excitation - self.pulseMeanLP)
                // 2.0.2 防滋：直达脉冲层此前完全绕过消音器低通，脉冲陡边沿的
                // 高次谐波+混叠直达输出，是高转滋声的主力。加双级低通
                // （截止 2400Hz 起、随转速升到约 5000Hz）：V12 红线基频约
                // 900Hz、三四次谐波的尖叫保留，6kHz 以上滋声砍掉。
                let directCutoff = isCylinderNamed ? (900 + 900 * sharpness) : (600 + 600 * sharpness)   // 2.0.4 直达层截止0.9~1.8kHz
                let directA = 1 - exp(-2 * Double.pi * directCutoff / sampleRate)
                let directRaw = (excitation - self.pulseMeanLP)
                    * (0.005 + 0.30 * pow(sharpness, 1.5)) * veh.outputGain * 0.05 * deFizz   // 2.0.4 直达脉冲层近乎关掉
                self.directLP1 += directA * (directRaw - self.directLP1)
                self.directLP2 += directA * (self.directLP1 - self.directLP2)
                sampleL += self.directLP2
                sampleR += self.directLP2

                let white = self.fastNoise()
                // 进气噪声：节气门开度决定，被点火脉冲调制成「吸气」起伏
                let intakeY = white * intakeG + intakeC1 * self.intakeY1 - intakeC2 * self.intakeY2
                self.intakeY2 = self.intakeY1
                self.intakeY1 = intakeY
                let intake = intakeY * veh.intakeAmount * pow(thr, 1.5) * (0.55 + 0.45 * min(1, self.pulseEnv)) * 0.32
                    * (0.15 + 0.85 * noiseGate) * intakeHiScale * noiseScale   // 1.8.1 高转退让 + 1.9/2.0.2 整体压低
                sampleL += intake
                sampleR += intake
                // 机械噪声：高通嘶声随转速涨 + 气门敲击。
                // 1.7.1：高通白噪声直出是滋滋声主凶——再过一级低通磨掉极高频，
                // 气门敲击降幅+慢衰减（少咔哒多闷响），整体乘低速噪声门。
                self.mechLP += 0.08 * (white - self.mechLP)
                let mechRaw = ((white - self.mechLP) * (0.15 + 0.5 * sharpness)
                    + self.tickEnv * white * 0.04 * (0.3 + 0.7 * noiseGate))   // 2.0.2 气门敲击白噪声再降
                    * veh.mechAmount * 0.10 * (0.3 + 0.7 * sharpness)
                self.mechSmooth += (0.16 + 0.22 * sharpness) * (mechRaw - self.mechSmooth)   // 2.0.2 平滑更狠，磨掉高频滋声
                let mech = self.mechSmooth * (0.05 + 0.95 * noiseGate) * mechHiScale * noiseScale   // 1.8.1 高转退让 + 1.9 整体压低
                self.tickEnv *= 0.96
                sampleL += mech
                sampleR += mech
                // 排气气流噪声（旧 noiseState 保留作气流底噪）
                // 2.0.2：气流噪声截止与增益同步下调，旧参数高油门时接近白噪声直出
                let cutoff = 0.02 + 0.12 * thr + 0.06 * sharpness
                self.noiseState += cutoff * (white - self.noiseState)
                let flowNoise = self.noiseState * (0.03 + 0.10 * thr) * (0.2 + 0.8 * noiseGate) * flowHiScale * noiseScale   // 1.8.1 高转退让 + 1.9 整体压低
                sampleL += flowNoise
                sampleR += flowNoise
                var sample = (sampleL + sampleR) / 2
                if engineSoundOn && (veh == .turbo4 || veh == .hellcat) {
                    // 涡轮哨声 / 地狱猫机械增压啸叫（更高更尖，随油门涨）
                    let whineFreq = veh == .hellcat ? 900 + sharpness * 3400 + thr * 900 : turboFreq
                    let whineGain = veh == .hellcat ? 0.010 : 0.008   // 2.0.4 啸叫再降
                    sample += sin(self.phase2) * whineGain * thr * (0.4 + sharpness)
                    self.phase2 += 2 * .pi * whineFreq / sampleRate
                    if self.phase2 > 2 * .pi * 1000 { self.phase2.formTruncatingRemainder(dividingBy: 2 * .pi) }
                }
                if engineSoundOn && veh == .ducati && thr < 0.35 {
                    // 干式离合哒哒声：怠速/低油门时随机敲击
                    if (self.fastNoise() + 1) * 0.5 < 0.0025 { self.cracklePhase = 0 }
                    if self.cracklePhase < 40 {
                        // 1.9：干式离合敲击也压低，少莎莎声
                        sample += (1 - self.cracklePhase / 40) * 0.006 * (0.35 - thr) / 0.35 * self.fastNoise()   // 2.0.4 恢复乘法并减半
                    }
                    self.cracklePhase += 1
                }
                // 回火（油车）/ 泄压阀（涡轮）：随机爆裂 / 嘶嘶泄压
                let crackleBoost = ((veh == .maseratiV8 || veh == .lamboV10 || veh == .ferrariV12) ? 1.6 : 1.0)
                    * (0.35 + 0.9 * valve)   // 阀门关时回火也被闷住
                if engineSoundOn && crackle > 0.05 {
                    self.cracklePhase += 1
                    if veh == .turbo4 {
                        // 泄压阀嘶声（1.9 大幅减弱）：原来高通白噪声直出太莎莎，
                        // 现在高频成分只留三成、混入低通气流声变闷，增益 0.5→0.18，
                        // 只留轻轻一声「嘘」，不抢排气声浪。
                        let hiss = (self.fastNoise() - self.noiseState) * 0.15 + self.noiseState * 0.85
                        sample += hiss * crackle * 0.0   // 2.0.4 泄压嘶声关掉排查
                    } else {
                        if (self.fastNoise() + 1) * 0.5 < crackle * crackleBoost * 0.004 { self.cracklePhase = 0 }
                        if self.cracklePhase < 55 {
                            // 1.9 幅度减半；2.0.2 再减半并缩短，白噪声爆裂是滋声源之一
                            sample += (1 - self.cracklePhase / 55) * min(1, crackle * crackleBoost) * (self.fastNoise() * 0.015)   // 2.0.4 回火白噪声大幅降低
                        }
                    }
                }
                // 左右声道各自软限幅，保留立体声差异（sample 里混入的哨声/回火为单声道成分）
                let monoExtra = sample - (sampleL + sampleR) / 2
                // 2.0.2 防滋：主声浪 tanh 驱动 1.6→1.3，少生成饱和谐波
                self.ampSmooth += (amp - self.ampSmooth) * 0.0015   // 2.0.3 增益逐样本平滑
                sampleL = tanh((sampleL + monoExtra) * self.ampSmooth * (isCylinderNamed ? 0.70 : 0.55))
                sampleR = tanh((sampleR + monoExtra) * self.ampSmooth * (isCylinderNamed ? 0.70 : 0.55))
                sample = (sampleL + sampleR) / 2

                // 次谐波低频层（18~60Hz）+ 低八度层 + 排气低频轰鸣：
                // 频率平滑跟随防咔哒；增益快攻慢放，拧油门低音立刻跟上、松油拖尾。
                self.subFreqSmooth += (subFreq - self.subFreqSmooth) * 0.001
                let bassAttack = bassTargetGain > self.bassGainSmooth ? 0.0022 : 0.0004
                self.bassGainSmooth += (bassTargetGain - self.bassGainSmooth) * bassAttack
                // 基波沉底 + 二/三/四次谐波（小音响放不出 30Hz 时靠谐波听出
                // 低音轮廓），tanh 饱和增厚，2 倍过采样防混叠。
                // 2.0.2 防滋：谐波与饱和驱动同步收敛（0.52/0.24/0.08→
                // 0.42/0.16/0.04，tanh 1.35→0.85），低音基波仍满，
                // 高次谐波不再滋。
                let subInc = 2 * .pi * self.subFreqSmooth / sampleRate
                var subSatSum = 0.0
                for _ in 0..<2 {
                    self.subPhase += subInc / 2
                    if self.subPhase > 2 * .pi * 1000 { self.subPhase.formTruncatingRemainder(dividingBy: 2 * .pi) }
                    // Claude修：低音能量往二、三次谐波(约60~150Hz)挪，你的小喇叭放得出来；V12 怠速保持原比例。
                    // Claude修：有 43Hz 层的车型把原低音基波压小，避免两个相近低频打架造成忽大忽小。
                    let w1: Double = 1.0 - 0.25 * tidy   // Claude修：改用93Hz层后，恢复原低音基波
                    let w2: Double = 0.42 + 0.28 * tidy
                    let w3: Double = 0.16 + 0.12 * tidy
                    let w4: Double = 0.04 + 0.02 * tidy
                    var subRaw: Double = w1 * sin(self.subPhase) + w2 * sin(self.subPhase * 2)
                    subRaw += w3 * sin(self.subPhase * 3) + w4 * sin(self.subPhase * 4)
                    subRaw /= 1.28 + 0.17 * tidy
                    subSatSum += tanh(subRaw * 0.70)   // 2.0.3 次谐波饱和再降
                }
                let subOsc = subSatSum / 2 / 0.604   // 除以 tanh(0.70)   // 除以 tanh(0.85) 归一化峰值
                // 低八度层：次谐波频率够高时（>36Hz）叠一半频率（约 18~30Hz），
                // 真低音炮的胸腔震感；怠速频率太低时自动关掉，不浪费动态余量。
                self.subHalfPhase += subInc / 2
                if self.subHalfPhase > 2 * .pi * 1000 { self.subHalfPhase.formTruncatingRemainder(dividingBy: 2 * .pi) }
                let infraGateRaw = min(1, max(0, (self.subFreqSmooth - 36) / 16))
                let infraGate = infraGateRaw * infraGateRaw * (3 - 2 * infraGateRaw)
                // Claude修：18~30Hz 超低层减到约 1/3（你的设备放不出，只占余量）；趣味模式关闭。
                let infraOsc = sin(self.subHalfPhase) * ((quietBed || veh.hasDeepLayer) ? 0 : 0.18 - 0.12 * tidy) * infraGate
                // 爆燃脉冲调制出排气一顿一顿的轰鸣感；2.0.2 调制深度收敛，
                // 深调制会在低音两侧生成边带、听感发毛
                // Claude修（问题1主因）：低音/轰鸣原来直接乘 pulseEnv，每次点火音量瞬间跳变，
                // 产生大量 1kHz 以上杂音。改用约 60Hz 平滑后的包络（V12 怠速仍用原值）。
                self.modEnv += 0.0085 * (min(1, self.pulseEnv) - self.modEnv)
                let mod: Double = min(1, self.pulseEnv) * (1 - tidy) + self.modEnv * tidy
                let exhaustPulse = 0.85 + 0.25 * mod
                // 双级低通噪声 = 排气低频轰鸣（2.0.1 截止更低约 55Hz 以下、增益回升），
                // 随爆燃脉冲起伏；这是低频轰鸣不是莎莎噪声，不与 1.9 压噪声冲突
                let rumbleWhite = self.fastNoise()
                self.rumbleState1 += 0.009 * (rumbleWhite - self.rumbleState1)
                self.rumbleState2 += 0.009 * (self.rumbleState1 - self.rumbleState2)
                let rumble = self.rumbleState2 * 4.5 * (0.65 + 0.8 * mod) * (quietBed ? 0 : 1)   // Claude修：平滑调制；趣味模式无轰鸣噪声
                // Claude修：引擎声总包络。点火 0.25 秒淡入，熄火 0.8 秒淡出（平方曲线）。
                if stopping {
                    self.shutdownGain = max(0, self.shutdownGain - 1 / (0.8 * sampleRate))
                } else if rpmNow > 30 {
                    self.shutdownGain = min(1, self.shutdownGain + 1 / (0.25 * sampleRate))
                } else {
                    self.shutdownGain = 0
                }
                let fade: Double = self.shutdownGain * self.shutdownGain
                let engineGain: Double = fade * makeup * engineMix
                // Claude修：包络只作用于引擎部分，喇叭/哔声/转向灯不受影响。
                sampleL *= engineGain
                sampleR *= engineGain
                sample = (sampleL + sampleR) / 2
                if engineSoundOn {
                    var bed: Double = subOsc * exhaustPulse + infraOsc * (0.85 + 0.3 * mod) + rumble * 0.28
                    if quietBed { bed *= 0.55 }   // Claude修：深低音砸需要安静蓄势   // Claude修：趣味模式引擎底衬调小，别盖住主音效
                    sample += bed * self.bassGainSmooth * engineGain
                }
                // Claude修：喷气(第一版)和动物叫声在所有低通之后再混入，不会被闷掉或压得太小。
                var voice: Double = 0
                if engineSoundOn, portIdx != nil, self.portSynth != nil {
                    voice = self.portSynth!.render(rpm: rpmNow, throttle: thr, sampleRate: sampleRate) * vol * fade
                }
                if engineSoundOn && veh == .v12 {   // Claude修：原版 V12 走第一版链路
                    voice = self.v12V1Sample(rpm: rpmNow, thr: thr, vol: vol, cranking: self.renderCranking, sampleRate: sampleRate) * fade
                }
                if engineSoundOn && portIdx == nil && (veh == .metro || veh == .truckDiesel) {   // Claude修
                    voice = self.machineSample(veh: veh, rpm: rpmNow, thr: thr, vol: vol, sampleRate: sampleRate) * fade
                }
                if engineSoundOn && portIdx == nil && veh == .jet {
                    voice = self.jetV1Sample(rpm: rpmNow, idle: idleNow, redline: veh.redlineRPM,
                                             thr: thr, vol: vol, sampleRate: sampleRate) * fade
                }
                if engineSoundOn && portIdx == nil && quietBed {   // Claude修：喇叭不再借用趣味音效，删掉失效判断
                    let intensity: Double = min(1, sharpness * 0.85 + thr * 0.35)
                    voice = self.funSample(veh: veh, intensity: intensity, thr: thr, vol: vol, sampleRate: sampleRate) * fade
                }

                if reverse {
                    // 倒车哔哔：1000Hz，响 0.18s 停 0.42s，独立音量不被声浪盖住
                    self.beepTime += 1 / sampleRate
                    let cycle = self.beepTime.truncatingRemainder(dividingBy: 0.6)
                    if cycle < 0.18 {
                        let env = min(1, min(cycle, 0.18 - cycle) / 0.015)
                        // 2.1.6：倒车声加大（0.30→0.48）并叠二次谐波，小喇叭也听得清
                        let beep: Double = sin(2 * .pi * 1000 * self.beepTime)
                            + 0.35 * sin(2 * .pi * 2000 * self.beepTime)
                        sample += beep * 0.85 * max(vol, 0.6) * env
                    }
                }
                if overspeed {
                    // 超速哔声：1560Hz 双哔（响-停-响-长停），比倒车哔更高更急，独立音量
                    self.overspeedBeepTime += 1 / sampleRate
                    let cycle = self.overspeedBeepTime.truncatingRemainder(dividingBy: 0.55)
                    let on = cycle < 0.12 || (cycle >= 0.2 && cycle < 0.32)
                    if on {
                        let segStart = cycle < 0.12 ? 0.0 : 0.2
                        let env = min(1, min(cycle - segStart, segStart + 0.12 - cycle) / 0.012)
                        sample += sin(2 * .pi * 1560 * self.overspeedBeepTime) * 0.28 * vol * env
                    }
                }
                // 喇叭：双音（汽车 400+500Hz，摩托单高音约 520Hz）+ 谐波，按住响松开停，
                // 增益平滑防咔哒；独立音量，未点火也能按。
                self.hornGainSmooth += ((horn ? 1.0 : 0.0) - self.hornGainSmooth) * 0.0018
                // Claude修：小汽车保持原代码和原链路；其他风格单独合成，最后混入。
                var hornOut: Double = 0
                var hornDuck: Double = 1
                let style = self.renderHornStyle
                if self.hornGainSmooth <= 0.001 { self.hornTime = 0 }
                if self.hornGainSmooth > 0.001 {
                    let isBike = veh == .motorcycle || veh == .harley || veh == .kawasaki || veh == .ducati
                    hornOut = self.styledHorn(style, isBike: isBike, sampleRate: sampleRate) * max(vol, 0.35) * self.hornGainSmooth
                    hornDuck = 1 - 0.65 * self.hornGainSmooth
                }
                // 转向灯继电器哒哒：约 85 次/分钟，每周期两声（接通 tick / 断开 tock，音高略不同）
                var signalOut: Double = 0   // Claude修：转向灯单独混入，不再被低通和引擎声盖住
                if turnSignal != .off {
                    self.turnSignalTime += 1 / sampleRate
                    let cycle = self.turnSignalTime.truncatingRemainder(dividingBy: 0.706)
                    for (start, freq) in [(0.0, 1900.0), (0.353, 1450.0)] {
                        let dtClick = cycle - start
                        if dtClick >= 0 && dtClick < 0.045 {
                            let env = exp(-dtClick * 160)
                            signalOut += sin(2 * .pi * freq * dtClick) * env * 0.65   // Claude修：约为原来的 5 倍以上
                        }
                    }
                } else {
                    self.turnSignalTime = 0
                }
                self.phase += 2 * .pi * baseFreq / sampleRate
                if self.phase > 2 * .pi * 1000 { self.phase.formTruncatingRemainder(dividingBy: 2 * .pi) }

                // 低音/哔声为单声道成分，叠回左右声道保留排气立体声差异
                let monoAdd = sample - (sampleL + sampleR) / 2
                let outL = sampleL + monoAdd
                let outR = sampleR + monoAdd
                // 直流阻断（约 7Hz 高通）：清掉低频轰鸣的直流漂移，不吃 20Hz 低音
                let dcOutL = outL - self.dcPrevIn + 0.999 * self.dcPrevOut
                self.dcPrevIn = outL
                self.dcPrevOut = dcOutL
                let dcOutR = outR - self.dcPrevInR + 0.999 * self.dcPrevOutR
                self.dcPrevInR = outR
                self.dcPrevOutR = dcOutR

                // 2.0.2 防滋主输出级：
                // ① 去滋低通（双级，截止 4800Hz 起随转速升到约 7000Hz）：
                //    砍掉 6kHz 以上滋声/混叠，V12 尖叫的基频与低次谐波保留；
                // ② 主增益 0.85 留余量 + 限幅天花板 0.96→0.88 平滑限幅：
                //    旧版满音量时限幅前峰值达 2.5 以上、一半时间在削波区，
                //    低音每周期被削出高频谐波，音量越大滋得越响——这是主因。
                let fizzCutoff = isCylinderNamed ? (1400 + 1000 * sharpness) : (900 + 700 * sharpness)   // 2.0.4 主输出强低通1.4~2.4kHz三级
                let fizzA = 1 - exp(-2 * Double.pi * fizzCutoff / sampleRate)
                self.fizzLP1 += fizzA * (dcOutL - self.fizzLP1)
                self.fizzLP2 += fizzA * (self.fizzLP1 - self.fizzLP2)
                self.fizzLP1R += fizzA * (dcOutR - self.fizzLP1R)
                self.fizzLP2R += fizzA * (self.fizzLP1R - self.fizzLP2R)
                self.fizzLP3 += fizzA * (self.fizzLP2 - self.fizzLP3)
                self.fizzLP3R += fizzA * (self.fizzLP2R - self.fizzLP3R)
                // Claude修：固定 93Hz 震感层，在所有低通和限幅之后混入。deepLevel 调大小。
                // Claude修：去掉固定 93Hz 单音（盖住了各车型的区别），改为把每辆车自己声音里
                // 93Hz 附近提升约 6dB，保留各自的节奏和音色。boost 调大小。
                let deep: Double = 0
                // Claude修：汽车/摩托的新声浪（大声、连续、轻度过载），喇叭和转向灯另走。
                var presence: Double = 0
                let bodyTrim: Double = 1
                if engineSoundOn && veh.hasDeepLayer && portIdx == nil {
                    self.presencePhase += 2 * .pi * presenceF0 / sampleRate
                    if self.presencePhase > 4 * .pi { self.presencePhase -= 4 * .pi }
                    var wave: Double = 0
                    for i in 0..<self.presenceAmps.count where self.presenceAmps[i] > 0 {
                        let k: Double = Double(i + 1)
                        // 错开各泛音相位，避免叠成一下一下的尖脉冲
                        wave += self.presenceAmps[i] * sin(self.presencePhase * k + 0.196 * k * k)
                    }
                    wave = wave * presenceNorm + burble * sin(self.presencePhase * 0.5) + burble * 0.5 * sin(self.presencePhase * 1.5)
                    if veh == .turbo4 { wave += 0.12 * sin(self.presencePhase * 14) }
                    let rhythm: Double = 0.85 + 0.15 * self.modEnv
                    let level: Double = vol * (0.48 + 0.18 * thr)
                    presence = tanh(wave * (0.9 + 0.7 * thr)) * level * rhythm
                    // 回火：收油时几下柔和的“砰”
                    if self.renderCrackle > 0.05 && veh != .kawasaki {
                        let u: Double = self.presencePhase / (4 * .pi)
                        presence += sin(u * 2 * .pi) * self.renderCrackle * 0.18 * (self.fastNoise() > 0 ? 1 : 0.4)
                    }
                    presence *= self.shutdownGain * self.shutdownGain
                }
                // Claude修：只有油车加点火/熄火声
                var ignition: Double = 0
                // Claude修：V12 点火不叠加起动机声（第一版没有）；熄火三下保留。
                let isGas: Bool = veh.hasDeepLayer || (veh == .v12 && self.renderStopping)
                let ignNow: Int = self.renderStopping ? 2 : (self.renderCranking ? 1 : 0)
                if ignNow != self.ignMode { self.ignMode = ignNow; self.ignTime = 0; self.ignPhase = 0 }
                if ignNow != 0 && isGas && engineSoundOn {
                    ignition = self.ignitionSample(sampleRate: sampleRate) * vol
                }
                // 压弯声像偏移：往哪边倾，声音往哪边偏
                for (idx, buffer) in abl.enumerated() {
                    if let data = buffer.mData {
                        let ptr = data.assumingMemoryBound(to: Float.self)
                        let pan = idx == 0 ? 1 - 0.3 * lean : 1 + 0.3 * lean
                        let cleaned = idx == 0 ? self.fizzLP3 : self.fizzLP3R
                        // Claude修：删掉按转速分台阶的 stopFade（还会连喇叭一起压掉），改用上面的逐样本包络。
                        let ceiling: Double = isCylinderNamed ? 0.75 : 0.70
                        let drive: Double = isCylinderNamed ? 0.55 : 0.45
                        let engineOut: Double = ceiling * tanh(cleaned * pan * drive / ceiling)
                        // Claude修：拆成几步，避免 Swift 类型检查超时
                        let layers: Double = voice + deep + presence + ignition
                        let body: Double = engineOut * bodyTrim + layers * pan
                        let alerting: Bool = turnSignal != .off || reverse || overspeed
                        let alertDuck: Double = alerting ? 0.7 : 1.0
                        var mixed: Double = body * hornDuck * alertDuck
                        mixed += hornOut + signalOut   // Claude修：混入新喇叭
                        // Claude修：总输出补约 1.6dB；0.7 以下完全线性，超过才软限幅，避免削波杂音。
                        let loud: Double = mixed * 1.2
                        let mag: Double = abs(loud)
                        let limited: Double = mag <= 0.7 ? mag : 0.7 + 0.27 * tanh((mag - 0.7) / 0.27)
                        ptr[frame] = Float(loud < 0 ? -limited : limited)
                    }
                }
            }
            return noErr
        }
        sourceNode = node
        audioEngine.attach(node)
        audioEngine.connect(node, to: audioEngine.mainMixerNode, format: format)
    }

    private func startAudio() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            if !audioEngine.isRunning { try audioEngine.start() }
        } catch {
            locationStatusText = "音频启动失败：\(error.localizedDescription)"
        }
    }

    private func stopAudio() {
        audioEngine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// retry2

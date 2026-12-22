import Foundation
import AVFoundation
import CoreLocation
import CoreMotion
import CoreHaptics
import Combine

enum DriveMode: String, CaseIterable, Identifiable {
    case gps = "GPS 车速"
    case manual = "手动油门"
    var id: String { rawValue }
}

/// 车型：每种合成参数不同。
enum VehicleType: String, CaseIterable, Identifiable {
    case v8 = "V8 肌肉"
    case v12 = "V12 超跑"
    case motorcycle = "摩托车"
    case turbo4 = "涡轮四缸"
    case ev = "电车提示音"
    case propeller = "螺旋桨飞机"
    case jet = "喷气飞机"
    case tank = "坦克"
    case tractor = "拖拉机"
    case tricycle = "三轮车"
    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .v8: return "低沉轰鸣，美式肌肉"
        case .v12: return "高转尖叫，超跑声浪"
        case .motorcycle: return "万转咆哮，仿赛摩托"
        case .turbo4: return "涡轮哨声 + 泄压阀"
        case .ev: return "低速科幻嗡嗡，高速消失（AVAS）"
        case .propeller: return "活塞轰鸣 + 螺旋桨切风"
        case .jet: return "涡轮尖啸 + 喷气呼啸"
        case .tank: return "柴油低吼 + 履带哐当"
        case .tractor: return "单缸突突突，经典拖拉机"
        case .tricycle: return "单缸哒哒响，载货三轮"
        }
    }
    var icon: String {
        switch self {
        case .v8: return "car.fill"
        case .v12: return "flag.checkered"
        case .motorcycle: return "motorcycle.fill"
        case .turbo4: return "wind"
        case .ev: return "bolt.car.fill"
        case .propeller: return "fanblades.fill"
        case .jet: return "airplane.departure"
        case .tank: return "shield.fill"
        case .tractor: return "truck.pickup.fill"
        case .tricycle: return "bicycle"
        }
    }
    var idleRPM: Double {
        switch self {
        case .v8: return 800
        case .v12: return 900
        case .motorcycle: return 1400
        case .turbo4: return 850
        case .ev: return 0
        case .propeller: return 600
        case .jet: return 1200
        case .tank: return 500
        case .tractor: return 450
        case .tricycle: return 900
        }
    }
    var redlineRPM: Double {
        switch self {
        case .v8: return 7500
        case .v12: return 9000
        case .motorcycle: return 14000
        case .turbo4: return 7000
        case .ev: return 3000   // 电车用等效转速显示音高
        case .propeller: return 2700
        case .jet: return 12000
        case .tank: return 2200
        case .tractor: return 1800
        case .tricycle: return 4500
        }
    }
    /// 基频倍率：baseFreq = rpm/60 * k
    var firingK: Double {
        switch self {
        case .v8: return 2.0
        case .v12: return 3.0
        case .motorcycle: return 2.0
        case .turbo4: return 2.0
        case .ev: return 0
        case .propeller: return 2.0    // 桨叶通过频率感
        case .jet: return 0.5          // 低频轰鸣底，尖啸单独合成
        case .tank: return 1.5
        case .tractor: return 0.5      // 单缸四冲程：两转一爆
        case .tricycle: return 1.0
        }
    }
}

/// 声浪模拟核心：电瓶车没有换挡，GPS 时速 0~50km/h 直接映射转速/声浪强度。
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
    @Published var isHoldingThrottle = false   // 长按油门按钮中
    @Published var overspeedEnabled = false    // 自定义超速提醒，默认关
    @Published var overspeedLimitKmh: Double = 40
    @Published var isOverspeed = false
    @Published var volume: Double = 0.7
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
    @Published var hapticsEnabled = true          // 震动马达模拟引擎震动
    @Published var torchReverseEnabled = false    // 闪光灯倒车闪烁（可选，默认关）
    @Published var hardwareStatusText = "点火后开始识别硬件"

    /// 电瓶车最高约 50 码，时速映射按 0~50 拉满
    private let fullSpeedKmh = 50.0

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
    private var throttleHoldDecay = false      // 松开长按后油门回落中
    private var lastThrottle: Double = 0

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

    private let audioEngine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var phase: Double = 0
    private var phase2: Double = 0
    private var noiseState: Double = 0
    private var cracklePhase: Double = 0
    private var beepTime: Double = 0
    private var overspeedBeepTime: Double = 0
    private var trackPhase: Double = 0
    // 1.4.1 低音拉满（默认全开，不是单独模式）：次谐波 + 排气低频轰鸣
    private var subPhase: Double = 0
    private var subFreqSmooth: Double = 30
    private var bassGainSmooth: Double = 0
    private var rumbleState1: Double = 0
    private var rumbleState2: Double = 0
    private var dcPrevIn: Double = 0
    private var dcPrevOut: Double = 0

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = 1
        locationManager.activityType = .automotiveNavigation
        overspeedEnabled = UserDefaults.standard.bool(forKey: "overspeedEnabled")
        if UserDefaults.standard.object(forKey: "hapticsEnabled") != nil {
            hapticsEnabled = UserDefaults.standard.bool(forKey: "hapticsEnabled")
        }
        torchReverseEnabled = UserDefaults.standard.bool(forKey: "torchReverseEnabled")
        let savedLimit = UserDefaults.standard.double(forKey: "overspeedLimitKmh")
        if savedLimit >= 10 { overspeedLimitKmh = savedLimit }
        setupAudio()
    }

    func toggleEngine() {
        if isRunning || isStarting { stopEngine() } else { startEngine() }
    }

    func startEngine() {
        guard !isRunning && !isStarting else { return }
        stopDecay = false
        isStarting = true
        startTime = Date()
        gear = 1
        startAudio()
        startTimer()
        if mode == .gps { startLocation() }
        startMotion()
        startAltimeter()
        startHeading()
        startHaptics()
    }

    func stopEngine() {
        isStarting = false
        stopDecay = true
        isOverspeed = false
        setThrottleHold(false)
    }

    func setMode(_ newMode: DriveMode) {
        mode = newMode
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
        if !on { autoReverseDetected = false }
    }

    /// 长按油门：按住油门往上爬，松开自动回落到怠速。
    func setThrottleHold(_ holding: Bool) {
        isHoldingThrottle = holding
        throttleHoldDecay = !holding && manualThrottle > 0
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
        if shouldBlink {
            let cycle = Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 0.6)
            setTorch(cycle < 0.18)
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
        motionManager.deviceMotionUpdateInterval = 0.05   // 20Hz
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self, let data else { return }
            // userAcceleration 已扣除重力，单位 g；取水平面分量投影到车头方向
            let ax = data.userAcceleration.x
            let ay = data.userAcceleration.y
            self.lastUserAccelX = ax
            self.lastUserAccelY = ay
            let longG = ax * self.forwardAxisX + ay * self.forwardAxisY
            self.smoothedLongAccelG = self.smoothedLongAccelG * 0.75 + longG * 0.25
            self.longitudinalAccelG = self.smoothedLongAccelG
            // 陀螺仪/姿态：重力向量算压弯倾斜角（手机竖装支架，顶部朝上）
            // 直立时重力 (0,-1)；右倾时 gx 变负，故取负号使正=右倾
            let g = data.gravity
            let lean = -atan2(g.x, -g.y) * 180 / .pi
            // 结合绕车头轴角速度，压弯动作更跟手
            let leanRate = data.rotationRate.z * 180 / .pi
            self.smoothedLean = self.smoothedLean * 0.8 + (lean + leanRate * 0.04) * 0.2
            self.leanDegrees = self.smoothedLean
            let a = abs(self.smoothedLean)
            self.leanText = a < 5 ? "直立" : (self.smoothedLean > 0 ? "右倾压弯" : "左倾压弯")
        }
    }

    /// GPS+加速度融合：低速/信号弱时用加速度积分补车速，GPS 好时向 GPS 收敛；
    /// 前后加速度符号判起步/减速/疑似倒车（静止时向后加速才算倒车，行驶中负加速度是减速）。
    private func fuseMotion(dt: Double) {
        let accelKmhPerSec = smoothedLongAccelG * 9.81 * 3.6
        let gpsGood = gpsAccuracy >= 0 && gpsAccuracy < 20 && mode == .gps
        if gpsGood && gpsSpeedKmh > 3 {
            fusedSpeedKmh += (gpsSpeedKmh - fusedSpeedKmh) * 0.35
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
        smoothedAccel = smoothedAccel * 0.7 + accel * 0.3
        lastSpeedKmh = kmh
        lastSpeedTime = now
        gpsSpeedKmh = kmh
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
        let idle = vehicle.idleRPM

        if isStarting, let t0 = startTime {
            let t = now.timeIntervalSince(t0)
            if vehicle == .ev {
                // 电车：就绪提示音，等效转速快速升起
                rpm = min(1200, t * 1500)
                throttle = 0.3
                if t > 0.8 { isStarting = false; isRunning = true }
            } else if t < 1.1 {
                rpm = 320 + 260 * abs(sin(t * 22)) + Double.random(in: -40...40)
                throttle = 0.15
            } else if t < 1.7 {
                let k = (t - 1.1) / 0.6
                rpm = idle + 1400 * sin(k * .pi)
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
            if rpm <= 0 {
                stopDecay = false
                isOverspeed = false
                isRunning = false
                stopAudio()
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
        fuseMotion(dt: 0.05)
        if mode == .gps { updateFromGPS() } else { updateFromManual() }
        if effectiveReverse {
            // 倒车：低速声浪封顶 + 哔哔提示音（渲染层）
            throttle = min(throttle, 0.25)
            let cap = vehicle.idleRPM + (vehicle.redlineRPM - vehicle.idleRPM) * 0.18
            if rpm > cap { rpm += (cap - rpm) * 0.4 }
        }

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

    /// GPS：时速 0~50 直接映射转速，50 码拉满红线。无换挡（可选音效除外）。
    private func updateFromGPS() {
        let speed = speedKmh
        let ratio = min(1, max(0, speed / fullSpeedKmh))
        // 融合加速度：GPS 加速度与加速度计取更灵敏者（低速靠加速度计）
        let motionAccel = smoothedLongAccelG * 9.81 * 3.6
        let fusedAccel = speed > 3 ? max(smoothedAccel, motionAccel) : motionAccel

        // 油门感：加速猛更炸 + 速度本身的负荷
        var targetThrottle: Double
        if speed < 1 {
            targetThrottle = 0
        } else if fusedAccel > 0.5 {
            targetThrottle = min(1, 0.4 + fusedAccel / 10 + ratio * 0.3)
        } else if fusedAccel < -1.5 {
            targetThrottle = 0.05
            if vehicle != .ev { renderCrackle = min(1, -fusedAccel / 15) }
        } else {
            targetThrottle = 0.25 + ratio * 0.45
        }
        // 气压计坡度负荷：上坡更吃力油门更深，下坡收油
        if gradePercent > 2 { targetThrottle = min(1, targetThrottle + gradePercent / 60) }
        else if gradePercent < -3 { targetThrottle = max(0.05, targetThrottle + gradePercent / 80) }
        throttle += (targetThrottle - throttle) * 0.25
        if renderCrackle > 0 { renderCrackle = max(0, renderCrackle - 0.04) }

        let idle = vehicle.idleRPM
        let redline = vehicle.redlineRPM
        var targetRPM: Double
        if shiftEffectEnabled && vehicle != .ev && !effectiveReverse {
            // 可选换挡音效：5 个虚拟挡位区间，区间内转速爬升、跨区间掉转
            let band = min(4, Int(speed / 10))          // 每 10km/h 一挡
            gear = band + 1
            let inBand = (speed - Double(band) * 10) / 10
            let base = idle + Double(band) * (redline - idle) * 0.08
            targetRPM = speed < 1 ? idle : base + inBand * (redline - base) * 0.92
        } else {
            gear = 1
            targetRPM = idle + ratio * (redline - idle)
            if speed < 1 && vehicle != .ev { targetRPM = idle + throttle * 600 }
        }
        let rate = targetRPM < rpm ? 0.4 : 0.28
        rpm += (targetRPM - rpm) * rate
    }

    private func updateFromManual() {
        if isHoldingThrottle {
            manualThrottle = min(1, manualThrottle + 0.05 * 1.1)   // 按住约 0.9 秒轰到地板油
        } else if throttleHoldDecay {
            manualThrottle = max(0, manualThrottle - 0.05 * 1.6)   // 松开快速回落
            if manualThrottle <= 0 { throttleHoldDecay = false }
        }
        throttle += (manualThrottle - throttle) * 0.3
        let idle = vehicle.idleRPM
        let redline = vehicle.redlineRPM
        let targetRPM = idle + throttle * (redline - idle)
        if shiftEffectEnabled && vehicle != .ev {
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
        // 虚拟车速 0~50 与油门联动（电车提示音靠它淡出）
        speedKmh = throttle * fullSpeedKmh
        let rate = targetRPM < rpm ? 0.18 : 0.12
        rpm += (targetRPM - rpm) * rate
        if vehicle != .ev && rpm > redline * 0.97 && throttle > 0.9 {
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
        renderReverse = effectiveReverse && isRunning
        renderOverspeed = isOverspeed && isRunning
        renderLean = min(1, max(-1, leanDegrees / 40))   // 40 度压满
        renderGrade = min(1, max(-1, gradePercent / 12))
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
            let speed = self.renderSpeedKmh
            let veh = self.renderVehicle
            let reverse = self.renderReverse
            let overspeed = self.renderOverspeed
            let lean = self.renderLean
            let gradeLoad = self.renderGrade

            guard self.renderRunning && (rpmNow > 30 || reverse || overspeed) else {
                for buffer in abl {
                    if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
                }
                return noErr
            }

            // 谐波表按车型
            // 压弯时声浪更亮更炸，上坡负荷更沉
            let sharpness = min(1, max(0, (rpmNow - veh.idleRPM) / max(1, veh.redlineRPM - veh.idleRPM) + abs(lean) * 0.25))
            let harmonics: [(Double, Double)]
            let noiseAmount: Double
            switch veh {
            case .v8:
                harmonics = [(0.5, 0.55), (1, 1), (2, 0.65), (3, 0.35 + 0.25 * sharpness),
                             (4, 0.22 + 0.3 * sharpness), (6, 0.1 + 0.22 * sharpness), (8, 0.05 + 0.15 * sharpness)]
                noiseAmount = 0.15 + 0.55 * thr
            case .v12:
                // 更平滑密集，次谐波少，高阶多 -> 尖叫
                harmonics = [(1, 0.8), (2, 0.7), (3, 0.55), (4, 0.45 + 0.3 * sharpness),
                             (5, 0.3 + 0.3 * sharpness), (6, 0.22 + 0.28 * sharpness),
                             (8, 0.12 + 0.25 * sharpness), (10, 0.06 + 0.18 * sharpness)]
                noiseAmount = 0.08 + 0.35 * thr
            case .motorcycle:
                harmonics = [(0.5, 0.3), (1, 0.9), (2, 0.75), (3, 0.5 + 0.35 * sharpness),
                             (4, 0.35 + 0.4 * sharpness), (6, 0.18 + 0.35 * sharpness), (8, 0.1 + 0.28 * sharpness)]
                noiseAmount = 0.2 + 0.65 * thr
            case .turbo4:
                // 四缸单薄 + 涡轮哨（下方单独加）
                harmonics = [(0.5, 0.4), (1, 0.9), (2, 0.5), (3, 0.28 + 0.2 * sharpness),
                             (4, 0.18 + 0.22 * sharpness), (6, 0.08 + 0.14 * sharpness)]
                noiseAmount = 0.12 + 0.45 * thr
            case .ev:
                harmonics = []   // 电车单独合成
                noiseAmount = 0
            case .propeller:
                harmonics = [(0.5, 0.5), (1, 1), (2, 0.7), (3, 0.45), (4, 0.3 + 0.25 * sharpness), (6, 0.15 + 0.2 * sharpness)]
                noiseAmount = 0.25 + 0.6 * thr   // 桨风
            case .jet:
                harmonics = [(1, 0.35), (2, 0.2)]   // 低轰底，主体是噪声呼啸+涡轮尖啸
                noiseAmount = 0.5 + 0.9 * thr
            case .tank:
                harmonics = [(0.5, 0.7), (1, 1), (2, 0.55), (3, 0.3), (4, 0.18 + 0.15 * sharpness)]
                noiseAmount = 0.2 + 0.5 * thr
            case .tractor:
                harmonics = [(1, 1), (2, 0.6), (3, 0.4), (4, 0.25), (6, 0.15)]
                noiseAmount = 0.15 + 0.4 * thr
            case .tricycle:
                harmonics = [(0.5, 0.35), (1, 1), (2, 0.65), (3, 0.4 + 0.2 * sharpness), (4, 0.22 + 0.2 * sharpness)]
                noiseAmount = 0.18 + 0.5 * thr
            }

            let loadGain = 0.35 + 0.65 * thr
            // 主声浪略让位，给拉满的低音留动态余量，防爆音
            var amp = 0.5 * vol * loadGain * (1 + 0.3 * abs(lean) + 0.2 * max(0, gradeLoad)) * 0.85

            // 电车 AVAS：低速明显，20~30km/h 淡出，高速消失；静止不响
            var evFreq = 0.0
            var evFade = 1.0
            if veh == .ev {
                if speed < 0.5 { evFade = 0 }
                else if speed < 20 { evFade = min(1, speed / 3) }
                else if speed < 30 { evFade = 1 - (speed - 20) / 10 }
                else { evFade = 0 }
                amp = 0.45 * vol * evFade
                evFreq = 90 + speed * 14    // 音高随车速升，提醒路人
            }

            let baseFreq = veh == .ev ? evFreq : rpmNow / 60.0 * veh.firingK

            // 低音拉满：所有含低音成分的声浪默认全开（不是单独模式，无开关）。
            // 次谐波层频率压进 20~60Hz：怠速约 26~32Hz 沉底，高转爬到约 60Hz 不糊成一片。
            let bassWeight: Double
            switch veh {
            case .v8, .propeller, .jet: bassWeight = 1.0
            case .tank, .tractor: bassWeight = 1.1
            case .turbo4, .tricycle: bassWeight = 0.95
            case .v12: bassWeight = 0.9
            case .motorcycle: bassWeight = 0.85
            case .ev: bassWeight = 0.7
            }
            let subFreq = 20 + 40 * (1 - exp(-max(0, baseFreq) / 80))
            // 怠速就有沉底轰鸣，油门越深低音越猛；电车低音随 AVAS 一起淡出，倒车收一点
            var bassTargetGain = 0.62 * bassWeight * (0.55 + 0.85 * thr) * vol
            if veh == .ev { bassTargetGain *= evFade }
            if reverse { bassTargetGain *= 0.65 }
            // 涡轮哨频率：随转速和油门升
            let turboFreq = 1200 + sharpness * 2600 + thr * 600

            for frame in 0..<frames {
                var sample = 0.0
                if veh == .ev {
                    // 科幻嗡嗡：基频 + 五度 + 八度 + 微颤
                    let tremolo = 0.85 + 0.15 * sin(self.phase2 * 0.5)
                    sample = (sin(self.phase) * 0.7
                              + sin(self.phase * 1.5) * 0.35
                              + sin(self.phase * 2) * 0.3
                              + sin(self.phase * 3) * 0.12) * tremolo
                    sample /= 1.5
                    self.phase2 += 2 * .pi * 6 / sampleRate
                } else {
                    for (mult, weight) in harmonics {
                        sample += weight * sin(self.phase * mult)
                    }
                    sample /= 2.6
                    let white = Double.random(in: -1...1)
                    let cutoff = 0.04 + 0.25 * thr + 0.15 * sharpness
                    self.noiseState += cutoff * (white - self.noiseState)
                    sample += self.noiseState * noiseAmount
                    if veh == .turbo4 {
                        // 涡轮哨声
                        sample += sin(self.phase2) * 0.10 * thr * (0.4 + sharpness)
                        self.phase2 += 2 * .pi * turboFreq / sampleRate
                        if self.phase2 > 2 * .pi * 1000 { self.phase2.formTruncatingRemainder(dividingBy: 2 * .pi) }
                    }
                    // 车型特征塑形
                    switch veh {
                    case .propeller:
                        // 桨叶切风：幅度调制
                        sample *= 0.75 + 0.45 * sin(self.phase)
                    case .jet:
                        // 涡轮尖啸：高频正弦随转速升
                        sample += sin(self.phase2) * (0.06 + 0.16 * sharpness) * (0.4 + thr)
                        self.phase2 += 2 * .pi * (700 + sharpness * 3200) / sampleRate
                        if self.phase2 > 2 * .pi * 1000 { self.phase2.formTruncatingRemainder(dividingBy: 2 * .pi) }
                    case .tank:
                        // 履带哐当：随车速的金属敲击
                        self.trackPhase += (2 + speed * 0.55) / sampleRate
                        if self.trackPhase >= 1 {
                            self.trackPhase -= 1
                            sample += Double.random(in: -0.7...0.7) * (0.25 + 0.5 * thr)
                        }
                    case .tractor, .tricycle:
                        // 单缸突突：爆燃脉冲门控，怠速一顿一顿
                        let pulse = pow(max(0, sin(self.phase)), veh == .tractor ? 3 : 2)
                        sample = sample * (0.25 + 0.95 * pulse) + self.noiseState * pulse * 0.35
                    default:
                        break
                    }
                    // 回火（油车）/ 泄压阀（涡轮）：随机爆裂 / 嘶嘶泄压
                    if crackle > 0.05 && veh != .jet && veh != .propeller {
                        self.cracklePhase += 1
                        if veh == .turbo4 {
                            // 泄压：高通感噪声嘶声，约 0.35 秒衰减
                            let hiss = Double.random(in: -1...1) - self.noiseState
                            sample += hiss * crackle * 0.5
                        } else {
                            if Double.random(in: 0...1) < crackle * 0.004 { self.cracklePhase = 0 }
                            if self.cracklePhase < 90 {
                                sample += (1 - self.cracklePhase / 90) * crackle * Double.random(in: -0.9...0.9)
                            }
                        }
                    }
                }
                sample = tanh(sample * amp * 1.6)

                // 次谐波低频层（20~60Hz）+ 排气低频轰鸣：频率/增益平滑跟随，防咔哒声
                self.subFreqSmooth += (subFreq - self.subFreqSmooth) * 0.001
                self.bassGainSmooth += (bassTargetGain - self.bassGainSmooth) * 0.0006
                self.subPhase += 2 * .pi * self.subFreqSmooth / sampleRate
                if self.subPhase > 2 * .pi * 1000 { self.subPhase.formTruncatingRemainder(dividingBy: 2 * .pi) }
                // 基波沉底 + 二/三次谐波让小音响也听得见低音轮廓；爆燃脉冲调制出排气一顿一顿的轰鸣感
                let subOsc = (sin(self.subPhase) + 0.38 * sin(self.subPhase * 2) + 0.14 * sin(self.subPhase * 3)) / 1.15
                let exhaustPulse = 0.82 + 0.18 * sin(self.phase)
                // 双级低通噪声 = 排气低频轰鸣（约 70Hz 以下），随爆燃脉冲起伏
                let rumbleWhite = Double.random(in: -1...1)
                self.rumbleState1 += 0.012 * (rumbleWhite - self.rumbleState1)
                self.rumbleState2 += 0.012 * (self.rumbleState1 - self.rumbleState2)
                let rumble = self.rumbleState2 * 6.0 * (0.65 + 0.55 * max(0, sin(self.phase)))
                sample += (subOsc * exhaustPulse + rumble * 0.5) * self.bassGainSmooth

                if reverse {
                    // 倒车哔哔：1000Hz，响 0.18s 停 0.42s，独立音量不被声浪盖住
                    self.beepTime += 1 / sampleRate
                    let cycle = self.beepTime.truncatingRemainder(dividingBy: 0.6)
                    if cycle < 0.18 {
                        let env = min(1, min(cycle, 0.18 - cycle) / 0.015)
                        sample += sin(2 * .pi * 1000 * self.beepTime) * 0.30 * vol * env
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
                self.phase += 2 * .pi * baseFreq / sampleRate
                if self.phase > 2 * .pi * 1000 { self.phase.formTruncatingRemainder(dividingBy: 2 * .pi) }

                // 直流阻断（约 7Hz 高通）：清掉低频轰鸣的直流漂移，不吃 20Hz 低音
                let dcOut = sample - self.dcPrevIn + 0.999 * self.dcPrevOut
                self.dcPrevIn = sample
                self.dcPrevOut = dcOut

                // 压弯声像偏移：往哪边倾，声音往哪边偏
                // 防爆音软限幅：每声道天花板 0.96，低音拉满 + 哔声叠加也不破音、不削波
                for (idx, buffer) in abl.enumerated() {
                    if let data = buffer.mData {
                        let ptr = data.assumingMemoryBound(to: Float.self)
                        let pan = idx == 0 ? 1 - 0.3 * lean : 1 + 0.3 * lean
                        ptr[frame] = Float(0.96 * tanh(dcOut * pan / 0.96))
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

import Foundation
import AVFoundation
import CoreLocation
import CoreMotion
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
    @Published var volume: Double = 0.7
    @Published var locationStatusText = "未开启定位"
    @Published var gpsAccuracy: Double = -1

    /// 电瓶车最高约 50 码，时速映射按 0~50 拉满
    private let fullSpeedKmh = 50.0

    private let locationManager = CLLocationManager()
    private let motionManager = CMMotionManager()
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

    // 渲染线程参数
    private var renderRPM: Double = 0
    private var renderThrottle: Double = 0
    private var renderVolume: Double = 0.7
    private var renderRunning = false
    private var renderCrackle: Double = 0    // 回火/泄压强度
    private var renderSpeedKmh: Double = 0
    private var renderVehicle: VehicleType = .v8
    private var renderReverse = false

    private let audioEngine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var phase: Double = 0
    private var phase2: Double = 0
    private var noiseState: Double = 0
    private var cracklePhase: Double = 0
    private var beepTime: Double = 0
    private var trackPhase: Double = 0

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = 1
        locationManager.activityType = .automotiveNavigation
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
    }

    func stopEngine() {
        isStarting = false
        stopDecay = true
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

    // MARK: - 加速度计（CoreMotion）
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
                isRunning = false
                stopAudio()
                timer?.invalidate()
                locationManager.stopUpdatingLocation()
                motionManager.stopDeviceMotionUpdates()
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
        let targetThrottle: Double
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

            guard self.renderRunning && (rpmNow > 30 || reverse) else {
                for buffer in abl {
                    if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
                }
                return noErr
            }

            // 谐波表按车型
            let sharpness = min(1, max(0, (rpmNow - veh.idleRPM) / max(1, veh.redlineRPM - veh.idleRPM)))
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
            var amp = 0.5 * vol * loadGain

            // 电车 AVAS：低速明显，20~30km/h 淡出，高速消失；静止不响
            var evFreq = 0.0
            if veh == .ev {
                let fade: Double
                if speed < 0.5 { fade = 0 }
                else if speed < 20 { fade = min(1, speed / 3) }
                else if speed < 30 { fade = 1 - (speed - 20) / 10 }
                else { fade = 0 }
                amp = 0.45 * vol * fade
                evFreq = 90 + speed * 14    // 音高随车速升，提醒路人
            }

            let baseFreq = veh == .ev ? evFreq : rpmNow / 60.0 * veh.firingK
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
                if reverse {
                    // 倒车哔哔：1000Hz，响 0.18s 停 0.42s，独立音量不被声浪盖住
                    self.beepTime += 1 / sampleRate
                    let cycle = self.beepTime.truncatingRemainder(dividingBy: 0.6)
                    if cycle < 0.18 {
                        let env = min(1, min(cycle, 0.18 - cycle) / 0.015)
                        sample += sin(2 * .pi * 1000 * self.beepTime) * 0.30 * vol * env
                    }
                }
                self.phase += 2 * .pi * baseFreq / sampleRate
                if self.phase > 2 * .pi * 1000 { self.phase.formTruncatingRemainder(dividingBy: 2 * .pi) }

                for buffer in abl {
                    if let data = buffer.mData {
                        let ptr = data.assumingMemoryBound(to: Float.self)
                        ptr[frame] = Float(sample)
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

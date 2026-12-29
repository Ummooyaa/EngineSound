import CoreLocation

/// Muse改：可选的定位增强保活，默认关。只为让进程不被挂起，位置不读取、不保存、不上传。
///
/// iOS 16.4 起，不显示定位指示器时必须同时满足：精度百米或更好、
/// distanceFilter 为 none，否则进后台照样会被挂起。
final class LocationKeepAlive: NSObject, CLLocationManagerDelegate {
    private var manager: CLLocationManager?

    func start() {
        guard manager == nil else { return }
        let new = CLLocationManager()
        new.delegate = self
        new.desiredAccuracy = kCLLocationAccuracyHundredMeters
        new.distanceFilter = kCLDistanceFilterNone
        new.pausesLocationUpdatesAutomatically = false
        new.allowsBackgroundLocationUpdates = true
        new.showsBackgroundLocationIndicator = false
        manager = new
        authorize(new)
    }

    func stop() {
        manager?.stopUpdatingLocation()
        manager = nil
    }

    private func authorize(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            manager.requestAlwaysAuthorization()
            manager.startUpdatingLocation()
            KeepAliveLog.add("定位保活：只有「使用期间」权限，建议改为「始终」")
        case .authorizedAlways:
            manager.startUpdatingLocation()
            KeepAliveLog.add("定位保活已启动")
        default:
            KeepAliveLog.add("定位保活：没有定位权限")
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            guard let self, let current = self.manager else { return }
            authorize(current)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager,
                                     didUpdateLocations locations: [CLLocation]) {}

    nonisolated func locationManager(_ manager: CLLocationManager,
                                     didFailWithError error: any Error) {
        let message = error.localizedDescription
        Task { @MainActor in KeepAliveLog.add("定位出错：\(message)") }
    }
}

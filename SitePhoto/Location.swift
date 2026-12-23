import Combine
import Contacts
import CoreLocation
import Network

@MainActor
final class SiteLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var point: GPS?
    @Published private(set) var status: CLAuthorizationStatus = .notDetermined
    @Published private(set) var address = ""
    private(set) var addressPoint: GPS?
    @Published private(set) var connected = false
    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private let monitor = NWPathMonitor()
    private var activeLookup = false

    override init() {
        super.init()
        guard !Launch.testing else {
            status = Launch.state == "no-gps" ? .denied : .authorizedWhenInUse
            if status != .denied {
                point = ["new-site", "limit"].contains(Launch.state) ? GPS(latitude: 35.69, longitude: 139.69) : Seed.point
                addressPoint = point
                address = L.t("seed.address")
            }
            return
        }
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = 8
        status = manager.authorizationStatus
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in self?.connected = path.status == .satisfied }
        }
        monitor.start(queue: DispatchQueue(label: "sitephoto.network"))
    }

    deinit { monitor.cancel() }

    var denied: Bool { status == .denied || status == .restricted }
    var capturePoint: GPS? { denied ? nil : point }
    var captureAddress: String { addressPoint == capturePoint ? address : "" }

    func request() {
        guard !Launch.testing else { return }
        if status == .notDetermined { manager.requestWhenInUseAuthorization() }
        if status == .authorizedWhenInUse || status == .authorizedAlways { manager.startUpdatingLocation() }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        status = manager.authorizationStatus
        if denied {
            point = nil
            address = ""
            addressPoint = nil
        } else if status != .notDetermined {
            request()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last, last.horizontalAccuracy >= 0,
              abs(last.timestamp.timeIntervalSinceNow) < 60 else { return }
        let newPoint = GPS(latitude: last.coordinate.latitude, longitude: last.coordinate.longitude)
        point = newPoint
        if let addressPoint, addressPoint.location.distance(from: last) < 12 { self.addressPoint = newPoint }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .denied { point = nil }
    }

    func fillAddresses(in store: Store) async {
        guard connected, !Launch.testing, !activeLookup else { return }
        activeLookup = true
        defer { activeLookup = false }
        var points = store.library.shots.filter { $0.address.isEmpty }.compactMap(\.gps)
        if let point, point != addressPoint { points.insert(point, at: 0) }
        var tried: [GPS] = []
        for point in points where connected && !Task.isCancelled {
            guard point.valid, !tried.contains(point) else { continue }
            tried.append(point)
            do {
                guard let place = try await geocoder.reverseGeocodeLocation(point.location, preferredLocale: .current).first else { continue }
                let value = place.postalAddress.map {
                    CNPostalAddressFormatter.string(from: $0, style: .mailingAddress)
                        .split(whereSeparator: \.isNewline).joined(separator: " ")
                } ?? place.name ?? ""
                guard !value.isEmpty else { continue }
                if self.point == point {
                    addressPoint = point
                    address = value
                }
                try store.locate(point, address: value)
            } catch {
                if (error as? CLError)?.code == .network { break }
                if !(error is CLError) { store.message = error.localizedDescription }
            }
        }
    }
}

import CoreLocation

#if os(iOS)
  import UIKit
#else
  import AppKit
#endif

/// The location integration over CoreLocation. Every call arrives on the main
/// thread, where the manager was made and where it calls its delegate back,
/// so the waiting lists need no lock.
final class AppleLocation: NSObject, AppleLocationApi, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var accessWaiters: [(Result<AppleLocationAccess, Error>) -> Void] = []
  private var fixWaiters: [(Result<AppleLocationFix, Error>) -> Void] = []

  override init() {
    super.init()
    manager.delegate = self
    // A street is more than a weather question needs, and a coarser fix
    // comes back sooner.
    manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
  }

  func access() throws -> AppleLocationAccess {
    Self.access(manager.authorizationStatus)
  }

  func requestAccess(completion: @escaping (Result<AppleLocationAccess, Error>) -> Void) {
    let now = Self.access(manager.authorizationStatus)
    guard now == .notAsked else { return completion(.success(now)) }
    // With Location Services off for the whole device the app is never asked
    // and the delegate never answers. Off the main thread, which the check
    // would otherwise hold up.
    DispatchQueue.global().async {
      let enabled = CLLocationManager.locationServicesEnabled()
      DispatchQueue.main.async {
        guard enabled else { return completion(.success(.denied)) }
        self.accessWaiters.append(completion)
        self.manager.requestWhenInUseAuthorization()
      }
    }
  }

  func openSystemSettings() throws {
    #if os(iOS)
      if let url = URL(string: UIApplication.openSettingsURLString) {
        UIApplication.shared.open(url)
      }
    #else
      if let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")
      {
        NSWorkspace.shared.open(url)
      }
    #endif
  }

  func current(completion: @escaping (Result<AppleLocationFix, Error>) -> Void) {
    fixWaiters.append(completion)
    // One request answers every caller waiting on it.
    if fixWaiters.count == 1 { manager.requestLocation() }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    let now = Self.access(manager.authorizationStatus)
    // Called once as the manager is made, before anyone was asked.
    guard now != .notAsked else { return }
    let waiters = accessWaiters
    accessWaiters = []
    waiters.forEach { $0(.success(now)) }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let location = locations.last else { return }
    let waiters = fixWaiters
    fixWaiters = []
    CLGeocoder().reverseGeocodeLocation(location) { placemarks, error in
      if let error { NSLog("[location] the place could not be named: %@", "\(error)") }
      let fix = AppleLocationFix(
        latitude: location.coordinate.latitude,
        longitude: location.coordinate.longitude,
        accuracyMeters: location.horizontalAccuracy,
        place: placemarks?.first.flatMap(Self.place))
      waiters.forEach { $0(.success(fix)) }
    }
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    let waiters = fixWaiters
    fixWaiters = []
    let failure = AppleLocationError(
      code: "location", message: error.localizedDescription, details: nil)
    waiters.forEach { $0(.failure(failure)) }
  }

  private static func access(_ status: CLAuthorizationStatus) -> AppleLocationAccess {
    switch status {
    case .notDetermined: .notAsked
    case .restricted: .restricted
    case .denied: .denied
    case .authorizedAlways, .authorizedWhenInUse: .granted
    @unknown default: .denied
    }
  }

  /// The town, region and country, each once.
  private static func place(_ mark: CLPlacemark) -> String? {
    var parts: [String] = []
    for part in [mark.locality, mark.administrativeArea, mark.country] {
      if let part, !part.isEmpty, !parts.contains(part) { parts.append(part) }
    }
    return parts.isEmpty ? nil : parts.joined(separator: ", ")
  }
}

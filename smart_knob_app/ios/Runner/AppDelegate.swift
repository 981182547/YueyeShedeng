import Flutter
import UIKit
import CoreLocation

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let altitude = AltitudeStream()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    FlutterEventChannel(
      name: "com.auroraspotlight.knob/altitude",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    ).setStreamHandler(altitude)
  }
}

// Only the altitude, quality and timestamp leave Core Location.
private final class AltitudeStream: NSObject, FlutterStreamHandler, CLLocationManagerDelegate {
  private var current: CLLocationManager?
  private var sink: FlutterEventSink?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    stop()
    let manager = CLLocationManager()
    current = manager
    sink = events
    manager.desiredAccuracy = kCLLocationAccuracyBest
    manager.pausesLocationUpdatesAutomatically = false
    manager.delegate = self
    if manager.authorizationStatus == .notDetermined {
      manager.requestWhenInUseAuthorization()
    } else {
      locationManagerDidChangeAuthorization(manager)
    }
    return nil
  }

  private func stop() {
    current?.stopUpdatingLocation()
    current?.delegate = nil
    current = nil
    sink = nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    stop()
    return nil
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    guard manager === current else { return }
    switch manager.authorizationStatus {
    case .authorizedAlways, .authorizedWhenInUse:
      if manager.accuracyAuthorization == .fullAccuracy {
        manager.startUpdatingLocation()
        return
      }
    case .notDetermined:
      return
    default:
      break
    }
    manager.stopUpdatingLocation()
    sink?(FlutterError(code: "denied", message: "Precise location required", details: nil))
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard manager === current, let fix = locations.last,
          manager.accuracyAuthorization == .fullAccuracy,
          fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= 50,
          fix.verticalAccuracy > 0, fix.verticalAccuracy <= 30 else { return }
    sink?(["m": fix.altitude, "accuracy": fix.verticalAccuracy,
           "time": Int64(fix.timestamp.timeIntervalSince1970 * 1000)] as [String: Any])
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    guard manager === current else { return }
    let code = (error as? CLError)?.code
    if code == .locationUnknown { return }
    sink?(FlutterError(code: code == .denied ? "denied" : "unavailable",
                       message: "Altitude unavailable", details: nil))
  }
}

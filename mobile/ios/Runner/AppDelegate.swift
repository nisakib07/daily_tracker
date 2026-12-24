import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let privacyCover = PrivacyCover()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    privacyCover.start()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}

/// Covers the app with a plain view whenever it stops being active, so the
/// app switcher's snapshot doesn't show balances. Screenshots aren't
/// affected: the cover is only up while the app is in the background or
/// behind a system sheet (Face ID, Control Center).
final class PrivacyCover {
  private var covers: [ObjectIdentifier: UIView] = [:]
  private var observers: [NSObjectProtocol] = []

  func start() {
    let center = NotificationCenter.default
    observers.append(
      center.addObserver(
        forName: UIScene.willDeactivateNotification, object: nil, queue: .main
      ) { [weak self] notification in
        guard let scene = notification.object as? UIWindowScene else { return }
        self?.cover(scene)
      })
    observers.append(
      center.addObserver(
        forName: UIScene.didActivateNotification, object: nil, queue: .main
      ) { [weak self] notification in
        guard let scene = notification.object as? UIWindowScene else { return }
        self?.uncover(scene)
      })
  }

  private func cover(_ scene: UIWindowScene) {
    let id = ObjectIdentifier(scene)
    guard covers[id] == nil,
      let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first
    else { return }
    let view = UIView(frame: window.bounds)
    view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    // The app's background colour (#05070C).
    view.backgroundColor = UIColor(
      red: 5.0 / 255.0, green: 7.0 / 255.0, blue: 12.0 / 255.0, alpha: 1.0)
    window.addSubview(view)
    covers[id] = view
  }

  private func uncover(_ scene: UIWindowScene) {
    covers.removeValue(forKey: ObjectIdentifier(scene))?.removeFromSuperview()
  }
}

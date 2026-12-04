import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // The Timelapse MP4 encoder channel (ADR 0004) — a hand-written host, not a plugin,
    // registered through a registrar so it works under the scene-based implicit engine.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "TimelapseChannel") {
      TimelapseChannel.register(with: registrar.messenger())
    }
    // The unread badge on the app icon (lib/club/push/app_badge.dart): the server sets it with
    // each push, and the app corrects it when it learns the true count. Zero also removes the
    // delivered notifications, as reading the Notifications page reads them all.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AppBadgeChannel") {
      let badge = FlutterMethodChannel(
        name: "club.makapix.app/badge", binaryMessenger: registrar.messenger())
      badge.setMethodCallHandler { call, result in
        guard call.method == "set" else {
          result(FlutterMethodNotImplemented)
          return
        }
        let count = max(0, call.arguments as? Int ?? 0)
        if #available(iOS 16.0, *) {
          UNUserNotificationCenter.current().setBadgeCount(count) { _ in }
        } else {
          UIApplication.shared.applicationIconBadgeNumber = count
        }
        if count == 0 {
          UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        }
        result(nil)
      }
    }
  }
}

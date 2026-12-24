import AudioToolbox
import Flutter
import UIKit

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
    let alerts = FlutterMethodChannel(name: "pharmacy_app/alerts",
                                      binaryMessenger: engineBridge.binaryMessenger)
    alerts.setMethodCallHandler { call, result in
      guard call.method == "playSound" else { return result(FlutterMethodNotImplemented) }
      AudioServicesPlayAlertSound(1007)  // the iPhone's message sound
      result(nil)
    }
    let channel = FlutterMethodChannel(name: "pharmacy_app/reminder_queue",
                                       binaryMessenger: engineBridge.binaryMessenger)
    channel.setMethodCallHandler { call, result in
      let defaults = UserDefaults.standard
      switch call.method {
      case "save":
        defaults.set(call.arguments as? String, forKey: "pharmacy_app.reminder_queue")
        result(nil)
      case "load":
        result(defaults.string(forKey: "pharmacy_app.reminder_queue"))
      case "clear":
        defaults.removeObject(forKey: "pharmacy_app.reminder_queue")
        result(nil)
      case "saveSettings":
        defaults.set(call.arguments as? String, forKey: "pharmacy_app.reminder_settings")
        result(nil)
      case "loadSettings":
        result(defaults.string(forKey: "pharmacy_app.reminder_settings"))
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

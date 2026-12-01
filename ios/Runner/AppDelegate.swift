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
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MobileBridge") else {
      return
    }
    let channel = FlutterMethodChannel(
      name: "xin.dart.deer/mobile",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "acquireMulticast", "releaseMulticast":
        // iOS has no multicast lock; the multicast entitlement is used instead.
        result(nil)
      case "getClipboardImage":
        if let image = UIPasteboard.general.image,
           let data = image.pngData() {
          result(FlutterStandardTypedData(bytes: data))
        } else {
          result(nil)
        }
      case "deviceLabel":
        let name = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        result(name.isEmpty ? "iPhone" : name)
      case "openFolder":
        let args = call.arguments as? [String: Any]
        let path = (args?["path"] as? String) ?? ""
        // Files 未公开 URL scheme，shareddocuments:// 是打开“文件”App 指定目录的通用做法。
        var target = URL(string: "shareddocuments://")
        if !path.isEmpty {
          let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
          target = URL(string: "shareddocuments://" + encoded)
        }
        guard let url = target else {
          result(false)
          return
        }
        UIApplication.shared.open(url, options: [:]) { opened in
          result(opened)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

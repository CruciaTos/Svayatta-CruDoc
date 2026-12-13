import Flutter
import UIKit
import GoogleMaps

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Google Maps SDK for iOS — required by google_maps_flutter.
    // The API key is read from Info.plist, supplied by ios/Flutter/Secrets.xcconfig.
    if let key = Bundle.main.object(forInfoDictionaryKey: "GMSApiKey") as? String,
       !key.isEmpty, !key.hasPrefix("$(") {
      GMSServices.provideAPIKey(key)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // Which iPhone this is ("iPhone14,5"), so the island can fit its cutout
    // (lib/features/mobile/island_models.dart).
    FlutterMethodChannel(
      name: "crudoc/display",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    ).setMethodCallHandler { call, result in
      guard call.method == "model" else { return result(FlutterMethodNotImplemented) }
      var info = utsname()
      uname(&info)
      let id = withUnsafeBytes(of: &info.machine) { raw in
        String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
      }
      // The simulator names the Mac; it says which iPhone it plays here.
      result(ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? id)
    }
  }
}

import AVFoundation
import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let appUpdates = FlutterMethodChannel(
      name: "beatpeck/app_updates",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    appUpdates.setMethodCallHandler { call, result in
      switch call.method {
      case "currentVersion":
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        if let version, let build, !build.isEmpty {
          result("\(version)+\(build)")
        } else {
          result(version)
        }
      case "openDownload":
        guard let value = call.arguments as? String, let url = URL(string: value),
              url.scheme == "https", url.host != nil else {
          result(FlutterError(code: "invalid_download_url", message: nil, details: nil))
          return
        }
        result(NSWorkspace.shared.open(url))
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let audioPermissions = FlutterMethodChannel(
      name: "beatpeck/audio_permissions",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    audioPermissions.setMethodCallHandler { call, result in
      guard call.method == "requestAudioInput" else {
        result(FlutterMethodNotImplemented)
        return
      }
      switch AVCaptureDevice.authorizationStatus(for: .audio) {
      case .authorized:
        result(true)
      case .notDetermined:
        AVCaptureDevice.requestAccess(for: .audio) { granted in
          DispatchQueue.main.async { result(granted) }
        }
      case .denied, .restricted:
        result(false)
      @unknown default:
        result(false)
      }
    }

    super.awakeFromNib()
    self.title = "BeatPeck"
  }
}

import Cocoa
import FlutterMacOS
import UserNotifications

class MainFlutterWindow: NSWindow {
  private let minimumWindowSize = NSSize(width: 1600, height: 960)
  private var notificationSettingsChannel: FlutterMethodChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    var windowFrame = self.frame
    windowFrame.size = minimumWindowSize
    self.contentViewController = flutterViewController
    self.minSize = minimumWindowSize
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    registerNotificationSettingsChannel(with: flutterViewController)

    super.awakeFromNib()
  }

  private func registerNotificationSettingsChannel(
    with flutterViewController: FlutterViewController
  ) {
    let channel = FlutterMethodChannel(
      name: "com.avdok.artimsinfotech/notifications",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    notificationSettingsChannel = channel

    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "openNotificationSettings":
        result(self?.openNotificationSettings() ?? false)
      case "areNotificationsEnabled":
        self?.getNotificationAuthorizationStatus(result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func getNotificationAuthorizationStatus(
    result: @escaping FlutterResult
  ) {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let enabled: Bool
      switch settings.authorizationStatus {
      case .authorized, .provisional:
        enabled = true
      case .denied, .notDetermined:
        enabled = false
      case .ephemeral:
        enabled = true
      @unknown default:
        enabled = false
      }

      DispatchQueue.main.async {
        result(enabled)
      }
    }
  }

  private func openNotificationSettings() -> Bool {
    let bundleIdentifier = Bundle.main.bundleIdentifier ?? "com.avdok.artimsinfotech"
    let urls = [
      "x-apple.systempreferences:com.apple.Notifications-Settings.extension?bundleId=\(bundleIdentifier)",
      "x-apple.systempreferences:com.apple.Notifications-Settings.extension",
      "x-apple.systempreferences:com.apple.preference.notifications",
    ]

    for value in urls {
      if let url = URL(string: value), NSWorkspace.shared.open(url) {
        return true
      }
    }
    return false
  }
}

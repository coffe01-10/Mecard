import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let audioRecorder = AudioRecorderManager()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    if let launchURL = launchOptions?[.url] as? URL {
      IncomingShareManager.shared.handleURL(launchURL)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MecardNativeChannels") {
      registerNativeChannels(messenger: registrar.messenger())
    }
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if IncomingShareManager.shared.handleURL(url) {
      return true
    }
    return super.application(app, open: url, options: options)
  }

  override func applicationWillTerminate(_ application: UIApplication) {
    audioRecorder.cancel()
    LiveActivityManager.shared.end(dismissImmediately: true)
    super.applicationWillTerminate(application)
  }

  // 允许应用在前台时展示测试提醒横幅与提示音。
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list, .sound])
  }

  private func registerNativeChannels(messenger: FlutterBinaryMessenger) {
    let secureChannel = FlutterMethodChannel(
      name: "mecard/secure_storage",
      binaryMessenger: messenger
    )
    secureChannel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any]
      do {
        switch call.method {
        case "write":
          guard let key = args?["key"] as? String,
                let value = args?["value"] as? String else {
            result(FlutterError(code: "invalid_args", message: "缺少 key 或 value", details: nil))
            return
          }
          try SecureCredentialStore.write(key: key, value: value)
          result(nil)
        case "read":
          guard let key = args?["key"] as? String else {
            result(FlutterError(code: "invalid_args", message: "缺少 key", details: nil))
            return
          }
          result(try SecureCredentialStore.read(key: key))
        case "delete":
          guard let key = args?["key"] as? String else {
            result(FlutterError(code: "invalid_args", message: "缺少 key", details: nil))
            return
          }
          try SecureCredentialStore.delete(key: key)
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      } catch {
        result(FlutterError(code: "secure_storage_failed", message: error.localizedDescription, details: nil))
      }
    }

    let recorderChannel = FlutterMethodChannel(
      name: "mecard/audio_recorder",
      binaryMessenger: messenger
    )
    recorderChannel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "start":
        self.audioRecorder.start { outcome in
          switch outcome {
          case .success(let ok):
            result(ok)
          case .failure(let error):
            result(FlutterError(code: "audio_recorder_failed", message: error.localizedDescription, details: nil))
          }
        }
      case "stop":
        result(self.audioRecorder.stop())
      case "cancel":
        self.audioRecorder.cancel()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let reminderChannel = FlutterMethodChannel(
      name: "mecard/study_reminders",
      binaryMessenger: messenger
    )
    reminderChannel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "sync":
        let databasePath = args?["databasePath"] as? String
        StudyRemindersManager.shared.sync(databasePath: databasePath) { error in
          if let error {
            result(FlutterError(code: "reminder_failed", message: error.localizedDescription, details: nil))
          } else {
            result(nil)
          }
        }
      case "isAllowed":
        StudyRemindersManager.shared.isAllowed { allowed in
          result(allowed)
        }
      case "requestPermission":
        StudyRemindersManager.shared.requestPermission { allowed in
          result(allowed)
        }
      case "openSettings":
        StudyRemindersManager.shared.openSettings()
        result(nil)
      case "preview":
        StudyRemindersManager.shared.preview { sent in
          result(sent)
        }
      case "refreshWidgets":
        StudyRemindersManager.shared.refreshWidgets()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let shareChannel = FlutterMethodChannel(
      name: "mecard/incoming_share",
      binaryMessenger: messenger
    )
    IncomingShareManager.shared.attach(channel: shareChannel)

    let liveActivityChannel = FlutterMethodChannel(
      name: "mecard/live_activity",
      binaryMessenger: messenger
    )
    liveActivityChannel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "areActivitiesEnabled":
        result(LiveActivityManager.shared.areActivitiesEnabled())
      case "startOrUpdate":
        if let args {
          LiveActivityManager.shared.startOrUpdate(arguments: args)
        }
        result(nil)
      case "end":
        let dismissImmediately = (args?["dismissImmediately"] as? Bool) ?? true
        LiveActivityManager.shared.end(dismissImmediately: dismissImmediately)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

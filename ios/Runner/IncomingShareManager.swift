import Flutter
import Foundation

/// iOS 外部文件打开（.mdeck / .apkg / 图片）与 URL Scheme（mecard://share?text=...）接入管理器，
/// 与 Android 端 `mecard/incoming_share` 通道协议完全一致。
final class IncomingShareManager {
  static let shared = IncomingShareManager()

  private let shareQueue = DispatchQueue(label: "dev.mecard.incoming_share", qos: .userInitiated)
  private var channel: FlutterMethodChannel?
  private var initialPayload: [String: Any]?
  private var pendingLoads = 0
  private var pendingTakeInitialResult: FlutterResult?

  private static let imageExtensions: Set<String> = [
    "png", "jpg", "jpeg", "webp", "gif", "heic", "heif",
  ]
  private static let deckExtensions: Set<String> = ["mdeck", "apkg"]

  private init() {}

  func attach(channel: FlutterMethodChannel) {
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "takeInitial":
        if let payload = self.initialPayload {
          self.initialPayload = nil
          result(payload)
        } else if self.pendingLoads > 0 {
          self.pendingTakeInitialResult?(nil)
          self.pendingTakeInitialResult = result
        } else {
          result(nil)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  @discardableResult
  func handleURL(_ url: URL) -> Bool {
    if let scheme = url.scheme?.lowercased(), scheme == "mecard" {
      if url.host?.lowercased() == "share",
         let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
         let text = components.queryItems?.first(where: { $0.name == "text" })?.value?
          .trimmingCharacters(in: .whitespacesAndNewlines),
         !text.isEmpty {
        deliverPayload(["kind": "text", "text": text])
      }
      // mecard://study、mecard://practice、mecard://exam、mecard://home 等用于点击灵动岛/小组件唤起应用。
      return true
    }

    guard url.isFileURL else { return false }
    let ext = url.pathExtension.lowercased()
    let isDeck = Self.deckExtensions.contains(ext)
    let isImage = Self.imageExtensions.contains(ext)
    guard isDeck || isImage else { return false }

    let maxBytes = isDeck ? (120 * 1024 * 1024) : (20 * 1024 * 1024)
    pendingLoads += 1
    shareQueue.async { [weak self] in
      let payload = Self.readFilePayload(url: url, isDeck: isDeck, maxBytes: maxBytes)
      DispatchQueue.main.async {
        guard let self else { return }
        self.pendingLoads = max(0, self.pendingLoads - 1)
        if let payload {
          self.deliverPayload(payload)
        } else if self.pendingLoads == 0 {
          self.pendingTakeInitialResult?(nil)
          self.pendingTakeInitialResult = nil
        }
      }
    }
    return true
  }

  private func deliverPayload(_ payload: [String: Any]) {
    if let waiting = pendingTakeInitialResult {
      pendingTakeInitialResult = nil
      waiting(payload)
      return
    }
    if let channel {
      channel.invokeMethod("onShare", arguments: payload)
    } else {
      initialPayload = payload
    }
  }

  private static func readFilePayload(url: URL, isDeck: Bool, maxBytes: Int) -> [String: Any]? {
    let accessed = url.startAccessingSecurityScopedResource()
    defer {
      if accessed {
        url.stopAccessingSecurityScopedResource()
      }
    }
    guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
          let fileSize = values.fileSize,
          fileSize > 0,
          fileSize <= maxBytes else {
      // 若系统未返回 fileSizeKey，尝试直接读取并校验上限。
      guard let data = try? Data(contentsOf: url), !data.isEmpty, data.count <= maxBytes else {
        return nil
      }
      return buildPayload(url: url, isDeck: isDeck, data: data)
    }
    guard let data = try? Data(contentsOf: url), !data.isEmpty, data.count <= maxBytes else {
      return nil
    }
    return buildPayload(url: url, isDeck: isDeck, data: data)
  }

  private static func buildPayload(url: URL, isDeck: Bool, data: Data) -> [String: Any] {
    let fallbackName = isDeck ? "shared.mdeck" : "shared_image.png"
    let fileName = url.lastPathComponent.isEmpty ? fallbackName : url.lastPathComponent
    return [
      "kind": isDeck ? "deckFile" : "image",
      "fileName": fileName,
      "bytes": FlutterStandardTypedData(bytes: data),
    ]
  }
}

import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

/// 主应用与 Widget Extension 共享的桌面/锁屏小组件统计快照。
public struct MecardWidgetSnapshot: Codable, Equatable {
  public var pendingReview: Int
  public var pendingNew: Int
  public var pendingRelearn: Int
  public var completedToday: Int
  public var dailyCounts30: [Int]
  public var activeDays30: Int
  public var hasDatabase: Bool
  public var updatedAtMs: Int64

  public var pendingTotal: Int {
    pendingReview + pendingNew + pendingRelearn
  }

  public static let empty = MecardWidgetSnapshot(
    pendingReview: 0,
    pendingNew: 0,
    pendingRelearn: 0,
    completedToday: 0,
    dailyCounts30: Array(repeating: 0, count: 30),
    activeDays30: 0,
    hasDatabase: false,
    updatedAtMs: 0
  )
}

/// 跨主应用与 Widget Extension 的共享容器读写器。
/// 优先从 Info.plist 的 `MecardAppGroupIdentifier` 解析 App Group（兼容侧载工具重签名改名），
/// 若当前签名未授予 App Group 能力则静默回退而不崩溃。
public enum MecardSharedStorage {
  private static let snapshotKey = "mecard_widget_snapshot_v1"

  public static var appGroupIdentifier: String {
    if let configured = Bundle.main.object(forInfoDictionaryKey: "MecardAppGroupIdentifier") as? String,
       !configured.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return configured
    }
    return "group.dev.mecard.mecard"
  }

  private static var sharedDefaults: UserDefaults? {
    UserDefaults(suiteName: appGroupIdentifier)
  }

  public static func save(_ snapshot: MecardWidgetSnapshot) {
    guard let data = try? JSONEncoder().encode(snapshot) else { return }
    sharedDefaults?.set(data, forKey: snapshotKey)
    UserDefaults.standard.set(data, forKey: snapshotKey)
  }

  public static func load() -> MecardWidgetSnapshot {
    if let data = sharedDefaults?.data(forKey: snapshotKey),
       let decoded = try? JSONDecoder().decode(MecardWidgetSnapshot.self, from: data) {
      return decoded
    }
    if let data = UserDefaults.standard.data(forKey: snapshotKey),
       let decoded = try? JSONDecoder().decode(MecardWidgetSnapshot.self, from: data) {
      return decoded
    }
    return .empty
  }
}

#if canImport(ActivityKit)
/// iOS 灵动岛与锁屏实时活动共享属性模型（主应用与 MecardWidgetsExtension 共用）。
@available(iOS 16.2, *)
public struct MecardLiveActivityAttributes: ActivityAttributes {
  public struct ContentState: Codable, Hashable {
    public var mode: String
    public var title: String
    public var subtitle: String
    public var badge: String
    public var completed: Int
    public var total: Int
    public var remaining: Int
    public var progress: Double
    public var timerStartEpochMs: Int64?
    public var timerEndEpochMs: Int64?
    public var countsDown: Bool
    public var paused: Bool
    public var pausedClockText: String?
    public var urgent: Bool
    public var deepLink: String

    public init(
      mode: String,
      title: String,
      subtitle: String,
      badge: String,
      completed: Int,
      total: Int,
      remaining: Int,
      progress: Double,
      timerStartEpochMs: Int64?,
      timerEndEpochMs: Int64?,
      countsDown: Bool,
      paused: Bool,
      pausedClockText: String?,
      urgent: Bool,
      deepLink: String
    ) {
      self.mode = mode
      self.title = title
      self.subtitle = subtitle
      self.badge = badge
      self.completed = completed
      self.total = total
      self.remaining = remaining
      self.progress = progress
      self.timerStartEpochMs = timerStartEpochMs
      self.timerEndEpochMs = timerEndEpochMs
      self.countsDown = countsDown
      self.paused = paused
      self.pausedClockText = pausedClockText
      self.urgent = urgent
      self.deepLink = deepLink
    }

    public var timerStartDate: Date? {
      guard let ms = timerStartEpochMs else { return nil }
      return Date(timeIntervalSince1970: TimeInterval(ms) / 1000.0)
    }

    public var timerEndDate: Date? {
      guard let ms = timerEndEpochMs else { return nil }
      return Date(timeIntervalSince1970: TimeInterval(ms) / 1000.0)
    }

    public var countdownRange: ClosedRange<Date>? {
      guard countsDown, !paused, let end = timerEndDate else { return nil }
      let start = timerStartDate ?? Date()
      guard end > start else { return nil }
      return start...end
    }

    public var resolvedDeepLinkURL: URL {
      URL(string: deepLink) ?? URL(string: "mecard://study")!
    }
  }

  public var sessionId: String

  public init(sessionId: String) {
    self.sessionId = sessionId
  }
}
#endif

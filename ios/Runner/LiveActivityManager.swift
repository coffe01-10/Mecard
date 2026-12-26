import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

/// iOS 灵动岛与锁屏实时活动控制器（ActivityKit，iOS 16.2+ 生效）。
/// 通过单线程串行任务队列保证同一时刻仅维护一个优雅的 Mecard 灵动岛实例，避免重复创建或竞态闪烁。
final class LiveActivityManager {
  static let shared = LiveActivityManager()

  private let lock = NSLock()
  private var lastTask: Task<Void, Never>?

  private init() {}

  func areActivitiesEnabled() -> Bool {
    #if canImport(ActivityKit)
    if #available(iOS 16.2, *) {
      return ActivityAuthorizationInfo().areActivitiesEnabled
    }
    #endif
    return false
  }

  func startOrUpdate(arguments: [String: Any]) {
    #if canImport(ActivityKit)
    guard #available(iOS 16.2, *) else { return }
    let state = Self.parseState(arguments)
    enqueue {
      await Self.applyStartOrUpdate(state: state)
    }
    #endif
  }

  func end(dismissImmediately: Bool = true) {
    #if canImport(ActivityKit)
    guard #available(iOS 16.2, *) else { return }
    enqueue {
      await Self.applyEnd(dismissImmediately: dismissImmediately)
    }
    #endif
  }

  private func enqueue(_ operation: @escaping () async -> Void) {
    lock.lock()
    let previous = lastTask
    let next = Task {
      await previous?.value
      await operation()
    }
    lastTask = next
    lock.unlock()
  }

  #if canImport(ActivityKit)
  @available(iOS 16.2, *)
  private static func parseState(_ raw: [String: Any]) -> MecardLiveActivityAttributes.ContentState {
    let mode = (raw["mode"] as? String) ?? "study"
    let title = (raw["title"] as? String) ?? "Mecard"
    let subtitle = (raw["subtitle"] as? String) ?? ""
    let badge = (raw["badge"] as? String) ?? "学习中"
    let completed = (raw["completed"] as? NSNumber)?.intValue ?? 0
    let total = (raw["total"] as? NSNumber)?.intValue ?? 0
    let remaining = (raw["remaining"] as? NSNumber)?.intValue ?? 0
    let progress = min(1.0, max(0.0, (raw["progress"] as? NSNumber)?.doubleValue ?? 0.0))
    let timerStartEpochMs = (raw["timerStartEpochMs"] as? NSNumber)?.int64Value
    let timerEndEpochMs = (raw["timerEndEpochMs"] as? NSNumber)?.int64Value
    let countsDown = (raw["countsDown"] as? Bool) ?? false
    let paused = (raw["paused"] as? Bool) ?? false
    let pausedClockText = raw["pausedClockText"] as? String
    let urgent = (raw["urgent"] as? Bool) ?? false
    let deepLink = (raw["deepLink"] as? String) ?? "mecard://study"

    return MecardLiveActivityAttributes.ContentState(
      mode: mode,
      title: title,
      subtitle: subtitle,
      badge: badge,
      completed: completed,
      total: total,
      remaining: remaining,
      progress: progress,
      timerStartEpochMs: timerStartEpochMs,
      timerEndEpochMs: timerEndEpochMs,
      countsDown: countsDown,
      paused: paused,
      pausedClockText: pausedClockText,
      urgent: urgent,
      deepLink: deepLink
    )
  }

  @available(iOS 16.2, *)
  private static func applyStartOrUpdate(state: MecardLiveActivityAttributes.ContentState) async {
    guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

    let staleDate: Date
    if let endDate = state.timerEndDate, endDate > Date() {
      staleDate = endDate.addingTimeInterval(600)
    } else {
      staleDate = Date().addingTimeInterval(7200)
    }
    let content = ActivityContent(state: state, staleDate: staleDate)

    let active = Activity<MecardLiveActivityAttributes>.activities
    if let first = active.first {
      await first.update(content)
      // 若历史上存在残留多余实例，顺手清理确保只保留一个灵动岛。
      for extra in active.dropFirst() {
        await extra.end(nil, dismissalPolicy: .immediate)
      }
      return
    }

    let attributes = MecardLiveActivityAttributes(sessionId: UUID().uuidString)
    do {
      _ = try Activity.request(
        attributes: attributes,
        content: content,
        pushType: nil
      )
    } catch {
      // 用户禁用实时活动或系统限制时不抛致命异常，保持应用学习流畅。
    }
  }

  @available(iOS 16.2, *)
  private static func applyEnd(dismissImmediately: Bool) async {
    let policy: ActivityUIDismissalPolicy = dismissImmediately ? .immediate : .default
    for activity in Activity<MecardLiveActivityAttributes>.activities {
      await activity.end(nil, dismissalPolicy: policy)
    }
  }
  #endif
}

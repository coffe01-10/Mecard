import Foundation
import UIKit
import UserNotifications
#if canImport(WidgetKit)
import WidgetKit
#endif

/// iOS 本地学习提醒与小组件统计引擎。
/// 完整对齐 Android `StudyReminders.kt` 的只读 SQLite 统计与学习日切点口径，
/// 同时把最新统计快照同步至 App Group 共享存储并刷新 WidgetKit 桌面与锁屏小组件。
final class StudyRemindersManager {
  static let shared = StudyRemindersManager()

  private static let dbPathKey = "mecard_study_reminders_db_path"
  private static let dailyReminderIdentifier = "mecard_daily_study_reminder"
  private static let previewReminderIdentifier = "mecard_preview_study_reminder"
  private static let scheduledAsNewSql = "COALESCE(json_extract(payload,'$.scheduledAsNew'),0)=1"
  private static let notBuriedSql = "COALESCE(json_extract(payload,'$.buriedUntilMs'),0)<=?"
  private static let sqliteTransient = UnsafeMutableRawPointer(bitPattern: -1)

  private let workerQueue = DispatchQueue(label: "dev.mecard.study_reminders", qos: .utility)

  private init() {}

  func sync(databasePath: String?, completion: @escaping (Error?) -> Void) {
    workerQueue.async {
      if let path = databasePath, !path.isEmpty {
        UserDefaults.standard.set(path, forKey: Self.dbPathKey)
      }

      let snapshot = self.readWidgetStats()
      MecardSharedStorage.save(snapshot)
      self.reloadWidgets()

      let prefs = self.withReadableDatabase { db -> [String: Any] in
        self.readSettingJson(db, key: "preferences") ?? [:]
      } ?? [:]

      let enabled = (prefs["studyReminder"] as? Bool) ?? false
      let hour = (prefs["reminderHour"] as? Int) ?? 20
      let minute = (prefs["reminderMinute"] as? Int) ?? 0
      let pendingReview = snapshot.pendingReview

      let center = UNUserNotificationCenter.current()
      if !enabled {
        center.removePendingNotificationRequests(withIdentifiers: [Self.dailyReminderIdentifier])
        center.removeDeliveredNotifications(withIdentifiers: [Self.dailyReminderIdentifier])
        DispatchQueue.main.async { completion(nil) }
        return
      }

      let content = UNMutableNotificationContent()
      content.title = "Mecard · 学习提醒"
      content.body = pendingReview > 0
        ? "今日待复习 \(pendingReview) 张"
        : "每天留一点时间给记忆，打开 Mecard 查看今日安排"
      content.sound = .default
      if pendingReview > 0 {
        content.badge = NSNumber(value: pendingReview)
      }

      var components = DateComponents()
      components.hour = max(0, min(23, hour))
      components.minute = max(0, min(59, minute))
      let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
      let request = UNNotificationRequest(
        identifier: Self.dailyReminderIdentifier,
        content: content,
        trigger: trigger
      )

      center.removePendingNotificationRequests(withIdentifiers: [Self.dailyReminderIdentifier])
      center.add(request) { error in
        DispatchQueue.main.async { completion(error) }
      }
    }
  }

  func isAllowed(completion: @escaping (Bool) -> Void) {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let allowed: Bool
      switch settings.authorizationStatus {
      case .authorized, .provisional, .ephemeral:
        allowed = true
      default:
        allowed = false
      }
      DispatchQueue.main.async { completion(allowed) }
    }
  }

  func requestPermission(completion: @escaping (Bool) -> Void) {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, _ in
      if granted {
        DispatchQueue.main.async { completion(true) }
      } else {
        self.isAllowed(completion: completion)
      }
    }
  }

  func openSettings() {
    DispatchQueue.main.async {
      guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
      UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }
  }

  func preview(completion: @escaping (Bool) -> Void) {
    isAllowed { allowed in
      guard allowed else {
        completion(false)
        return
      }
      self.workerQueue.async {
        let count = self.withReadableDatabase { db -> Int in
          let prefs = self.readSettingJson(db, key: "preferences") ?? [:]
          let dayStartHour = (prefs["dayStartHour"] as? Int) ?? 4
          return self.pendingReviews(db, dayStartHour: dayStartHour)
        } ?? 0

        let content = UNMutableNotificationContent()
        content.title = "Mecard · 学习提醒"
        content.body = "今日待复习 \(count) 张"
        content.sound = .default

        let request = UNNotificationRequest(
          identifier: Self.previewReminderIdentifier,
          content: content,
          trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
          DispatchQueue.main.async { completion(error == nil) }
        }
      }
    }
  }

  func refreshWidgets() {
    workerQueue.async {
      let snapshot = self.readWidgetStats()
      MecardSharedStorage.save(snapshot)
      self.reloadWidgets()
    }
  }

  private func reloadWidgets() {
    #if canImport(WidgetKit)
    if #available(iOS 14.0, *) {
      WidgetCenter.shared.reloadAllTimelines()
    }
    #endif
  }

  // MARK: - SQLite 只读统计（与 Android StudyReminders.kt 同口径）

  private func withReadableDatabase<T>(_ block: (OpaquePointer) -> T) -> T? {
    guard BundledSqlite.shared != nil,
          let path = UserDefaults.standard.string(forKey: Self.dbPathKey),
          !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return nil
    }
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else {
      return nil
    }

    var db: OpaquePointer?
    let status = sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
    guard let handle = db else { return nil }
    defer { sqlite3_close(handle) }
    guard status == SQLITE_OK else { return nil }
    BundledSqlite.shared?.busyTimeout.map { _ = $0(handle, 2000) }
    return block(handle)
  }

  private func readSettingJson(_ db: OpaquePointer, key: String) -> [String: Any]? {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, "SELECT value FROM settings WHERE key=?", -1, &stmt, nil) == SQLITE_OK,
          let statement = stmt else {
      return nil
    }
    defer { sqlite3_finalize(statement) }
    sqlite3_bind_text(statement, 1, (key as NSString).utf8String, -1, Self.sqliteTransient)
    guard sqlite3_step(statement) == SQLITE_ROW,
          let cStr = sqlite3_column_text(statement, 0) else {
      return nil
    }
    let raw = String(cString: cStr)
    guard let data = raw.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return nil
    }
    return obj
  }

  private func studyDayBounds(dayStartHour: Int, now: Date = Date()) -> (start: Date, end: Date, todayKey: String) {
    let calendar = Calendar.current
    var comps = calendar.dateComponents([.year, .month, .day], from: now)
    comps.hour = dayStartHour
    comps.minute = 0
    comps.second = 0
    var start = calendar.date(from: comps) ?? now
    if start > now {
      start = calendar.date(byAdding: .day, value: -1, to: start) ?? start
    }
    let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
    let keyComps = calendar.dateComponents([.year, .month, .day], from: start)
    let todayKey = String(
      format: "%04d-%02d-%02d",
      keyComps.year ?? 2026,
      keyComps.month ?? 1,
      keyComps.day ?? 1
    )
    return (start, end, todayKey)
  }

  private func parseIsoDatePrefix(_ raw: String) -> (year: Int, month: Int, day: Int, key: String)? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count >= 10 else { return nil }
    let prefix = String(trimmed.prefix(10))
    let parts = prefix.split(separator: "-")
    guard parts.count == 3,
          let y = Int(parts[0]),
          let m = Int(parts[1]),
          let d = Int(parts[2]) else {
      return nil
    }
    return (y, m, d, String(format: "%04d-%02d-%02d", y, m, d))
  }

  private func recoveryBatch(
    _ db: OpaquePointer,
    start: Date,
    end: Date,
    todayKey: String,
    nowMs: Int64
  ) -> Set<String>? {
    guard let plan = readSettingJson(db, key: "learningPlan"),
          let untilStr = plan["recoveryUntil"] as? String,
          let parsedUntil = parseIsoDatePrefix(untilStr),
          parsedUntil.key >= todayKey else {
      return nil
    }

    if let recoveryDay = readSettingJson(db, key: "recoveryDay"),
       (recoveryDay["day"] as? String) == todayKey,
       (recoveryDay["until"] as? String) == untilStr.trimmingCharacters(in: .whitespacesAndNewlines) {
      let ids = (recoveryDay["ids"] as? [String]) ?? []
      return Set(ids.filter { !$0.isEmpty })
    }

    let startMs = Int64(start.timeIntervalSince1970 * 1000)
    let endMs = Int64(end.timeIntervalSince1970 * 1000)
    let sql = """
      SELECT id FROM cards WHERE plan='active' AND due_at<? AND NOT (\(Self.scheduledAsNewSql)) AND \(Self.notBuriedSql)
      AND NOT EXISTS (
        SELECT 1 FROM reviews WHERE card_id=cards.id AND kind='formal' AND reviewed_at>=? AND reviewed_at<?
      ) ORDER BY due_at
      """
    var backlog: [String] = []
    var stmt: OpaquePointer?
    if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt {
      defer { sqlite3_finalize(statement) }
      sqlite3_bind_int64(statement, 1, startMs)
      sqlite3_bind_int64(statement, 2, nowMs)
      sqlite3_bind_int64(statement, 3, startMs)
      sqlite3_bind_int64(statement, 4, endMs)
      while sqlite3_step(statement) == SQLITE_ROW {
        if let cStr = sqlite3_column_text(statement, 0) {
          backlog.append(String(cString: cStr))
        }
      }
    }
    if backlog.isEmpty { return nil }

    var utcCal = Calendar(identifier: .gregorian)
    utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
    let startComps = Calendar.current.dateComponents([.year, .month, .day], from: start)
    let todayUtc = utcCal.date(from: DateComponents(year: startComps.year, month: startComps.month, day: startComps.day)) ?? start
    let untilUtc = utcCal.date(from: DateComponents(year: parsedUntil.year, month: parsedUntil.month, day: parsedUntil.day)) ?? start
    let diffDays = Int(untilUtc.timeIntervalSince(todayUtc) / 86400.0)
    let days = max(1, diffDays + 1)
    let batchSize = (backlog.count + days - 1) / days
    return Set(backlog.prefix(batchSize))
  }

  private func pendingReviews(_ db: OpaquePointer, dayStartHour: Int) -> Int {
    let now = Date()
    let nowMs = Int64(now.timeIntervalSince1970 * 1000)
    let bounds = studyDayBounds(dayStartHour: dayStartHour, now: now)
    let startMs = Int64(bounds.start.timeIntervalSince1970 * 1000)
    let endMs = Int64(bounds.end.timeIntervalSince1970 * 1000)

    var remaining: [String: Int?] = [:]
    var stmt: OpaquePointer?
    if sqlite3_prepare_v2(db, "SELECT id,payload FROM decks WHERE id!='official-library'", -1, &stmt, nil) == SQLITE_OK,
       let statement = stmt {
      defer { sqlite3_finalize(statement) }
      while sqlite3_step(statement) == SQLITE_ROW {
        guard let idPtr = sqlite3_column_text(statement, 0),
              let payloadPtr = sqlite3_column_text(statement, 1) else { continue }
        let deckId = String(cString: idPtr)
        let payloadRaw = String(cString: payloadPtr)
        guard let data = payloadRaw.data(using: .utf8),
              let deckJson = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
        if let limitNum = deckJson["reviewLimit"] as? NSNumber {
          remaining.updateValue(limitNum.intValue, forKey: deckId)
        } else {
          remaining.updateValue(nil, forKey: deckId)
        }
      }
    }

    var reviewed: [String: Set<String>] = [:]
    let reviewedSql = """
      SELECT r.card_id,c.first_learned,r.payload,cd.deck_id FROM reviews r
      JOIN cards c ON c.id=r.card_id JOIN card_decks cd ON cd.card_id=c.id
      WHERE r.kind='formal' AND r.reviewed_at>=? AND r.reviewed_at<?
      """
    if sqlite3_prepare_v2(db, reviewedSql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt {
      defer { sqlite3_finalize(statement) }
      sqlite3_bind_int64(statement, 1, startMs)
      sqlite3_bind_int64(statement, 2, endMs)
      while sqlite3_step(statement) == SQLITE_ROW {
        guard let cardPtr = sqlite3_column_text(statement, 0),
              let deckPtr = sqlite3_column_text(statement, 3) else { continue }
        let cardId = String(cString: cardPtr)
        let deckId = String(cString: deckPtr)
        let hasFirstLearned = sqlite3_column_type(statement, 1) != SQLITE_NULL
        let firstLearned = sqlite3_column_int64(statement, 1)
        var stage = ""
        if let pPtr = sqlite3_column_text(statement, 2),
           let pData = String(cString: pPtr).data(using: .utf8),
           let pJson = try? JSONSerialization.jsonObject(with: pData) as? [String: Any] {
          stage = (pJson["stage"] as? String) ?? ""
        }
        if stage == "review" || (hasFirstLearned && firstLearned < startMs) {
          reviewed[deckId, default: []].insert(cardId)
        }
      }
    }
    for (deckId, cards) in reviewed {
      if let current = remaining[deckId], let limit = current {
        remaining[deckId] = max(0, limit - cards.count)
      }
    }

    var relearning: Set<String> = []
    if let session = readSettingJson(db, key: "session"),
       let queue = session["queue"] as? [[String: Any]] {
      for entry in queue where (entry["stage"] as? String) == "relearn" {
        if let cardId = entry["cardId"] as? String, !cardId.isEmpty {
          relearning.insert(cardId)
        }
      }
    }

    let batch = recoveryBatch(db, start: bounds.start, end: bounds.end, todayKey: bounds.todayKey, nowMs: nowMs)

    var pending: Set<String> = []
    let pendingSql = """
      SELECT c.id,c.due_at,cd.deck_id FROM cards c JOIN card_decks cd ON cd.card_id=c.id
      WHERE c.plan='active' AND c.due_at<? AND NOT (\(Self.scheduledAsNewSql))
      AND COALESCE(json_extract(c.payload,'$.buriedUntilMs'),0)<=?
      AND NOT EXISTS (
        SELECT 1 FROM reviews r WHERE r.card_id=c.id AND r.kind='formal'
        AND r.reviewed_at>=? AND r.reviewed_at<?
      ) ORDER BY c.due_at,c.rowid
      """
    if sqlite3_prepare_v2(db, pendingSql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt {
      defer { sqlite3_finalize(statement) }
      sqlite3_bind_int64(statement, 1, endMs)
      sqlite3_bind_int64(statement, 2, nowMs)
      sqlite3_bind_int64(statement, 3, startMs)
      sqlite3_bind_int64(statement, 4, endMs)
      while sqlite3_step(statement) == SQLITE_ROW {
        guard let idPtr = sqlite3_column_text(statement, 0),
              let deckPtr = sqlite3_column_text(statement, 2) else { continue }
        let cardId = String(cString: idPtr)
        let dueAt = sqlite3_column_int64(statement, 1)
        let deckId = String(cString: deckPtr)
        if let batch, dueAt < startMs && !batch.contains(cardId) { continue }
        if relearning.contains(cardId) { continue }
        guard let slotOptional = remaining[deckId] else { continue }
        if let slots = slotOptional {
          if slots == 0 { continue }
          remaining[deckId] = slots - 1
        }
        pending.insert(cardId)
      }
    }
    return pending.count
  }

  private func readWidgetStats() -> MecardWidgetSnapshot {
    return withReadableDatabase { db -> MecardWidgetSnapshot in
      let prefs = readSettingJson(db, key: "preferences") ?? [:]
      let dayStartHour = (prefs["dayStartHour"] as? Int) ?? 4
      let now = Date()
      let nowMs = Int64(now.timeIntervalSince1970 * 1000)
      let bounds = studyDayBounds(dayStartHour: dayStartHour, now: now)
      let startMs = Int64(bounds.start.timeIntervalSince1970 * 1000)
      let endMs = Int64(bounds.end.timeIntervalSince1970 * 1000)

      let pendingReview = pendingReviews(db, dayStartHour: dayStartHour)

      var relearningIds: Set<String> = []
      if let session = readSettingJson(db, key: "session"),
         let queue = session["queue"] as? [[String: Any]] {
        for entry in queue where (entry["stage"] as? String) == "relearn" {
          if let cardId = entry["cardId"] as? String, !cardId.isEmpty {
            relearningIds.insert(cardId)
          }
        }
      }

      var pauseNew = false
      if let learningPlan = readSettingJson(db, key: "learningPlan"),
         (learningPlan["pauseNew"] as? Bool) == true,
         let untilStr = learningPlan["recoveryUntil"] as? String,
         let parsed = parseIsoDatePrefix(untilStr) {
        pauseNew = parsed.key >= bounds.todayKey
      }

      var pendingNewIds: Set<String> = []
      if !pauseNew {
        var newLimits: [String: Int] = [:]
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT id,payload FROM decks WHERE id!='official-library'", -1, &stmt, nil) == SQLITE_OK,
           let statement = stmt {
          defer { sqlite3_finalize(statement) }
          while sqlite3_step(statement) == SQLITE_ROW {
            guard let idPtr = sqlite3_column_text(statement, 0),
                  let pPtr = sqlite3_column_text(statement, 1),
                  let data = String(cString: pPtr).data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let limit = max(0, (json["newLimit"] as? Int) ?? 20)
            if limit > 0 {
              newLimits[String(cString: idPtr)] = limit
            }
          }
        }

        for (deckId, limit) in newLimits {
          var studiedNew = 0
          let studiedSql = """
            SELECT count(DISTINCT r.card_id) FROM reviews r
            JOIN card_decks cd ON cd.card_id=r.card_id
            WHERE r.kind='formal' AND r.reviewed_at>=? AND r.reviewed_at<? AND cd.deck_id=?
            AND coalesce(json_extract(r.payload,'$.stage'),'new')='new'
            """
          if sqlite3_prepare_v2(db, studiedSql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt {
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int64(statement, 1, startMs)
            sqlite3_bind_int64(statement, 2, endMs)
            sqlite3_bind_text(statement, 3, (deckId as NSString).utf8String, -1, Self.sqliteTransient)
            if sqlite3_step(statement) == SQLITE_ROW {
              studiedNew = Int(sqlite3_column_int64(statement, 0))
            }
          }
          let room = max(0, limit - studiedNew)
          if room <= 0 { continue }

          let newCardsSql = """
            SELECT id FROM cards WHERE plan='active' AND first_learned IS NULL
            AND (NOT (\(Self.scheduledAsNewSql)) OR due_at<?)
            AND \(Self.notBuriedSql)
            AND EXISTS (SELECT 1 FROM card_decks WHERE card_id=cards.id AND deck_id=?)
            ORDER BY enrolled_at, cards.rowid LIMIT ?
            """
          if sqlite3_prepare_v2(db, newCardsSql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt {
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int64(statement, 1, endMs)
            sqlite3_bind_int64(statement, 2, nowMs)
            sqlite3_bind_text(statement, 3, (deckId as NSString).utf8String, -1, Self.sqliteTransient)
            sqlite3_bind_int64(statement, 4, Int64(room))
            while sqlite3_step(statement) == SQLITE_ROW {
              if let idPtr = sqlite3_column_text(statement, 0) {
                let id = String(cString: idPtr)
                if !relearningIds.contains(id) {
                  pendingNewIds.insert(id)
                }
              }
            }
          }
        }
      }

      var completedToday = 0
      var stmt: OpaquePointer?
      let completedSql = """
        SELECT
          (SELECT count(DISTINCT card_id) FROM reviews WHERE kind IN ('formal','practice') AND reviewed_at>=? AND reviewed_at<?) +
          (SELECT count(DISTINCT card_id) FROM practice_activity WHERE studied_at>=? AND studied_at<?)
        """
      if sqlite3_prepare_v2(db, completedSql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt {
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, startMs)
        sqlite3_bind_int64(statement, 2, endMs)
        sqlite3_bind_int64(statement, 3, startMs)
        sqlite3_bind_int64(statement, 4, endMs)
        if sqlite3_step(statement) == SQLITE_ROW {
          completedToday = Int(sqlite3_column_int64(statement, 0))
        }
      }

      let calendar = Calendar.current
      let since30 = calendar.date(byAdding: .day, value: -29, to: bounds.start) ?? bounds.start
      let since30Ms = Int64(since30.timeIntervalSince1970 * 1000)
      let shift = "-\(dayStartHour) hours"
      var countsByDay: [String: Int] = [:]
      let heatSql = """
        SELECT strftime('%Y-%m-%d', stamp/1000, 'unixepoch', 'localtime', ?) AS day, count(*) AS n
        FROM (
          SELECT reviewed_at AS stamp FROM reviews WHERE kind IN ('formal','practice') AND reviewed_at>=? AND reviewed_at<=?
          UNION ALL
          SELECT studied_at AS stamp FROM practice_activity WHERE studied_at>=? AND studied_at<=?
        ) GROUP BY day
        """
      if sqlite3_prepare_v2(db, heatSql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt {
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, (shift as NSString).utf8String, -1, Self.sqliteTransient)
        sqlite3_bind_int64(statement, 2, since30Ms)
        sqlite3_bind_int64(statement, 3, endMs)
        sqlite3_bind_int64(statement, 4, since30Ms)
        sqlite3_bind_int64(statement, 5, endMs)
        while sqlite3_step(statement) == SQLITE_ROW {
          if let dayPtr = sqlite3_column_text(statement, 0) {
            countsByDay[String(cString: dayPtr)] = Int(sqlite3_column_int64(statement, 1))
          }
        }
      }

      var dailyCounts = Array(repeating: 0, count: 30)
      var activeDays = 0
      var cursorDay = since30
      for i in 0..<30 {
        let comps = calendar.dateComponents([.year, .month, .day], from: cursorDay)
        let key = String(format: "%04d-%02d-%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)
        let value = countsByDay[key] ?? 0
        dailyCounts[i] = value
        if value > 0 { activeDays += 1 }
        cursorDay = calendar.date(byAdding: .day, value: 1, to: cursorDay) ?? cursorDay.addingTimeInterval(86400)
      }

      return MecardWidgetSnapshot(
        pendingReview: pendingReview,
        pendingNew: pendingNewIds.count,
        pendingRelearn: relearningIds.count,
        completedToday: completedToday,
        dailyCounts30: dailyCounts,
        activeDays30: activeDays,
        hasDatabase: true,
        updatedAtMs: nowMs
      )
    } ?? .empty
  }
}

// MARK: - 复用 Dart 侧内置的 SQLite

/// 同一进程内不能用两份 SQLite 打开同一个数据库：系统 libsqlite3 关闭连接时会释放
/// Dart 内置 SQLite 持有的文件锁并截断 WAL 共享内存，导致 Dart 侧 SIGBUS 崩溃。
/// 因此这里按 Flutter 原生资源清单加载与 Dart 相同的 SQLite 动态库。
private final class BundledSqlite {
  typealias Open = @convention(c) (UnsafePointer<CChar>?, UnsafeMutablePointer<OpaquePointer?>?, Int32, UnsafePointer<CChar>?) -> Int32
  typealias Close = @convention(c) (OpaquePointer?) -> Int32
  typealias Prepare = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, Int32, UnsafeMutablePointer<OpaquePointer?>?, UnsafeMutablePointer<UnsafePointer<CChar>?>?) -> Int32
  typealias Statement = @convention(c) (OpaquePointer?) -> Int32
  typealias BindText = @convention(c) (OpaquePointer?, Int32, UnsafePointer<CChar>?, Int32, UnsafeMutableRawPointer?) -> Int32
  typealias BindInt64 = @convention(c) (OpaquePointer?, Int32, Int64) -> Int32
  typealias ColumnText = @convention(c) (OpaquePointer?, Int32) -> UnsafePointer<UInt8>?
  typealias ColumnType = @convention(c) (OpaquePointer?, Int32) -> Int32
  typealias ColumnInt64 = @convention(c) (OpaquePointer?, Int32) -> Int64
  typealias BusyTimeout = @convention(c) (OpaquePointer?, Int32) -> Int32

  static let shared = BundledSqlite()

  let open: Open
  let close: Close
  let prepare: Prepare
  let finalize: Statement
  let step: Statement
  let bindText: BindText
  let bindInt64: BindInt64
  let columnText: ColumnText
  let columnType: ColumnType
  let columnInt64: ColumnInt64
  let busyTimeout: BusyTimeout?

  private init?() {
    guard let library = Self.loadLibrary() else { return nil }
    func symbol<T>(_ name: String, _ type: T.Type) -> T? {
      dlsym(library, name).map { unsafeBitCast($0, to: type) }
    }
    guard let open = symbol("sqlite3_open_v2", Open.self),
          let close = symbol("sqlite3_close_v2", Close.self),
          let prepare = symbol("sqlite3_prepare_v2", Prepare.self),
          let finalize = symbol("sqlite3_finalize", Statement.self),
          let step = symbol("sqlite3_step", Statement.self),
          let bindText = symbol("sqlite3_bind_text", BindText.self),
          let bindInt64 = symbol("sqlite3_bind_int64", BindInt64.self),
          let columnText = symbol("sqlite3_column_text", ColumnText.self),
          let columnType = symbol("sqlite3_column_type", ColumnType.self),
          let columnInt64 = symbol("sqlite3_column_int64", ColumnInt64.self) else {
      return nil
    }
    self.open = open
    self.close = close
    self.prepare = prepare
    self.finalize = finalize
    self.step = step
    self.bindText = bindText
    self.bindInt64 = bindInt64
    self.columnText = columnText
    self.columnType = columnType
    self.columnInt64 = columnInt64
    busyTimeout = symbol("sqlite3_busy_timeout", BusyTimeout.self)
  }

  private static func loadLibrary() -> UnsafeMutableRawPointer? {
    guard let frameworks = Bundle.main.privateFrameworksURL else { return nil }
    let manifestUrl = frameworks.appendingPathComponent(
      "App.framework/flutter_assets/NativeAssetsManifest.json"
    )
    guard let data = try? Data(contentsOf: manifestUrl),
          let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let targets = manifest["native-assets"] as? [String: [String: [String]]] else {
      return nil
    }
    for assets in targets.values {
      guard let entry = assets["package:sqlite3/src/ffi/libsqlite3.g.dart"],
            entry.count == 2, entry[0] == "absolute" else { continue }
      let path = frameworks.appendingPathComponent(entry[1]).path
      if let library = dlopen(path, RTLD_NOW | RTLD_LOCAL) { return library }
    }
    return nil
  }
}

private let SQLITE_OK: Int32 = 0
private let SQLITE_ROW: Int32 = 100
private let SQLITE_NULL: Int32 = 5
private let SQLITE_OPEN_READONLY: Int32 = 0x0000_0001
private let SQLITE_OPEN_NOMUTEX: Int32 = 0x0000_8000

// 以下包装只在 withReadableDatabase 确认 BundledSqlite.shared 可用后调用。
private var sqlite: BundledSqlite { BundledSqlite.shared! }

private func sqlite3_open_v2(_ path: String, _ db: inout OpaquePointer?, _ flags: Int32, _ vfs: UnsafePointer<CChar>?) -> Int32 {
  sqlite.open(path, &db, flags, vfs)
}

@discardableResult
private func sqlite3_close(_ db: OpaquePointer) -> Int32 { sqlite.close(db) }

private func sqlite3_prepare_v2(_ db: OpaquePointer, _ sql: String, _ length: Int32, _ stmt: inout OpaquePointer?, _ tail: UnsafeMutablePointer<UnsafePointer<CChar>?>?) -> Int32 {
  sqlite.prepare(db, sql, length, &stmt, tail)
}

@discardableResult
private func sqlite3_finalize(_ stmt: OpaquePointer) -> Int32 { sqlite.finalize(stmt) }

private func sqlite3_step(_ stmt: OpaquePointer) -> Int32 { sqlite.step(stmt) }

@discardableResult
private func sqlite3_bind_text(_ stmt: OpaquePointer, _ index: Int32, _ text: UnsafePointer<CChar>?, _ length: Int32, _ destructor: UnsafeMutableRawPointer?) -> Int32 {
  sqlite.bindText(stmt, index, text, length, destructor)
}

@discardableResult
private func sqlite3_bind_int64(_ stmt: OpaquePointer, _ index: Int32, _ value: Int64) -> Int32 {
  sqlite.bindInt64(stmt, index, value)
}

private func sqlite3_column_text(_ stmt: OpaquePointer, _ index: Int32) -> UnsafePointer<UInt8>? {
  sqlite.columnText(stmt, index)
}

private func sqlite3_column_type(_ stmt: OpaquePointer, _ index: Int32) -> Int32 {
  sqlite.columnType(stmt, index)
}

private func sqlite3_column_int64(_ stmt: OpaquePointer, _ index: Int32) -> Int64 {
  sqlite.columnInt64(stmt, index)
}

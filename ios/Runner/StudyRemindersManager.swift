import Foundation
import SQLite3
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
  private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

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
    guard let path = UserDefaults.standard.string(forKey: Self.dbPathKey),
          !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return nil
    }
    let fm = FileManager.default
    var isDir: ObjCBool = false
    guard fm.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else {
      return nil
    }

    let walPath = "\(path)-wal"
    let shmPath = "\(path)-shm"
    let walAttrs = try? fm.attributesOfItem(atPath: walPath)
    let walSize = (walAttrs?[.size] as? NSNumber)?.int64Value ?? 0
    let needsSnapshotFirst = fm.fileExists(atPath: walPath) && walSize > 0 && !fm.fileExists(atPath: shmPath)

    if !needsSnapshotFirst {
      var db: OpaquePointer?
      if sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
         let handle = db {
        defer { sqlite3_close(handle) }
        return block(handle)
      } else if let handle = db {
        sqlite3_close(handle)
      }
      if !fm.fileExists(atPath: walPath) {
        return nil
      }
    }

    // 含未合并 WAL 时复制到临时目录，仅在副本上 checkpoint 后只读查询，绝不修改主库。
    let snapshotDir = fm.temporaryDirectory.appendingPathComponent("reminder_snapshot_\(UUID().uuidString)")
    defer { try? fm.removeItem(at: snapshotDir) }
    do {
      try fm.createDirectory(at: snapshotDir, withIntermediateDirectories: true)
      let dbName = URL(fileURLWithPath: path).lastPathComponent
      let snapshotDb = snapshotDir.appendingPathComponent(dbName)
      try fm.copyItem(atPath: path, toPath: snapshotDb.path)
      if fm.fileExists(atPath: walPath) {
        try fm.copyItem(atPath: walPath, toPath: "\(snapshotDb.path)-wal")
      }
      if fm.fileExists(atPath: shmPath) {
        try fm.copyItem(atPath: shmPath, toPath: "\(snapshotDb.path)-shm")
      }

      if fm.fileExists(atPath: walPath) {
        var rwDb: OpaquePointer?
        if sqlite3_open_v2(snapshotDb.path, &rwDb, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
           let handle = rwDb {
          sqlite3_exec(handle, "PRAGMA wal_checkpoint(TRUNCATE)", nil, nil, nil)
          sqlite3_close(handle)
        } else if let handle = rwDb {
          sqlite3_close(handle)
        }
      }

      var roDb: OpaquePointer?
      guard sqlite3_open_v2(snapshotDb.path, &roDb, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
            let handle = roDb else {
        if let handle = roDb { sqlite3_close(handle) }
        return nil
      }
      defer { sqlite3_close(handle) }
      return block(handle)
    } catch {
      return nil
    }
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

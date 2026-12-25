package dev.mecard.mecard

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteException
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import org.json.JSONObject
import java.io.File
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone
import java.util.UUID

/** 桌面小组件所需的今日待学与近 30 天热力统计快照。 */
internal data class WidgetStudyStats(
    val pendingReview: Int,
    val pendingNew: Int,
    val pendingRelearn: Int,
    val completedToday: Int,
    val dailyCounts30: IntArray,
    val activeDays30: Int,
    val hasDatabase: Boolean
) {
    val pendingTotal: Int get() = pendingReview + pendingNew + pendingRelearn
}

/** 每日本地学习提醒。在发送时实时只读数据库统计待复习数，不缓存旧数量。 */
object StudyReminders {
    private const val channelId = "study_reminders"
    private const val notificationId = 2101
    private const val alarmId = 2102
    const val alarmAction = "dev.mecard.mecard.STUDY_REMINDER"
    private val isoDatePattern = Regex("^(\\d{4})-(\\d{2})-(\\d{2})")
    private const val scheduledAsNewSql = "COALESCE(json_extract(payload,'$.scheduledAsNew'),0)=1"
    private const val notBuriedSql = "COALESCE(json_extract(payload,'$.buriedUntilMs'),0)<=?"

    private fun preferences(context: Context) =
        context.getSharedPreferences("study_reminders", Context.MODE_PRIVATE)

    fun configure(context: Context, databasePath: String) {
        preferences(context).edit().putString("databasePath", databasePath).apply()
        sync(context)
    }

    private fun <T> withReadableDatabase(context: Context, block: (SQLiteDatabase) -> T): T? {
        // 首次安装尚未打开资料库时，尚未记录数据库路径。
        val path = preferences(context).getString("databasePath", null)?.takeIf { it.isNotBlank() }
            ?: return null
        val dbFile = File(path)
        if (!dbFile.exists() || !dbFile.isFile) return null

        val walFile = File("$path-wal")
        val shmFile = File("$path-shm")
        val needsSnapshotFirst = walFile.exists() && walFile.length() > 0L && !shmFile.exists()

        if (!needsSnapshotFirst) {
            try {
                return SQLiteDatabase.openDatabase(
                    path,
                    null,
                    SQLiteDatabase.OPEN_READONLY or SQLiteDatabase.NO_LOCALIZED_COLLATORS
                ).use(block)
            } catch (error: SQLiteException) {
                if (!walFile.exists()) {
                    Log.e("StudyReminder", "只读打开数据库失败: $path", error)
                    return null
                }
                Log.w("StudyReminder", "直接只读打开含 WAL 的数据库失败，改用临时只读快照", error)
            } catch (error: Exception) {
                Log.e("StudyReminder", "读取数据库异常", error)
                return null
            }
        }

        // 若存在未合并 WAL 且无法直接只读打开，则复制到临时快照并仅在快照上合并 WAL 后只读查询，不改动原数据库。
        val snapshotDir = File(context.cacheDir, "reminder_snapshot_${UUID.randomUUID()}")
        return try {
            if (!snapshotDir.mkdirs() && !snapshotDir.exists()) return null
            val snapshotDb = File(snapshotDir, dbFile.name)
            dbFile.copyTo(snapshotDb, overwrite = true)
            if (walFile.exists()) walFile.copyTo(File("${snapshotDb.path}-wal"), overwrite = true)
            if (shmFile.exists()) shmFile.copyTo(File("${snapshotDb.path}-shm"), overwrite = true)

            if (walFile.exists()) {
                SQLiteDatabase.openDatabase(
                    snapshotDb.path,
                    null,
                    SQLiteDatabase.OPEN_READWRITE or SQLiteDatabase.NO_LOCALIZED_COLLATORS
                ).use { rwDb ->
                    rwDb.rawQuery("PRAGMA wal_checkpoint(TRUNCATE)", null).use { cursor ->
                        cursor.moveToFirst()
                    }
                }
            }
            SQLiteDatabase.openDatabase(
                snapshotDb.path,
                null,
                SQLiteDatabase.OPEN_READONLY or SQLiteDatabase.NO_LOCALIZED_COLLATORS
            ).use(block)
        } catch (error: Exception) {
            Log.e("StudyReminder", "读取数据库快照失败", error)
            null
        } finally {
            snapshotDir.deleteRecursively()
        }
    }

    private fun readSettingJson(database: SQLiteDatabase, key: String): JSONObject? = try {
        database.rawQuery("SELECT value FROM settings WHERE key=?", arrayOf(key)).use { cursor ->
            if (cursor.moveToFirst() && !cursor.isNull(0)) {
                val raw = cursor.getString(0)
                if (!raw.isNullOrBlank()) JSONObject(raw) else null
            } else {
                null
            }
        }
    } catch (error: Exception) {
        Log.w("StudyReminder", "解析设置项失败: $key", error)
        null
    }

    private fun config(database: SQLiteDatabase): JSONObject =
        readSettingJson(database, "preferences") ?: JSONObject()

    private fun alarmIntent(context: Context) = PendingIntent.getBroadcast(
        context, alarmId,
        Intent(context, StudyReminderReceiver::class.java).setAction(alarmAction),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )

    private fun schedule(context: Context, config: JSONObject) {
        val manager = context.getSystemService(AlarmManager::class.java) ?: return
        val intent = alarmIntent(context)
        if (!config.optBoolean("studyReminder", false)) {
            manager.cancel(intent)
            NotificationManagerCompat.from(context).cancel(notificationId)
            return
        }
        val now = System.currentTimeMillis()
        val next = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, config.optInt("reminderHour", 20))
            set(Calendar.MINUTE, config.optInt("reminderMinute", 0))
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
            if (timeInMillis <= now) add(Calendar.DAY_OF_YEAR, 1)
        }
        // 学习提醒使用普通定时闹钟，不申请精确闹钟权限或前台服务。
        manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next.timeInMillis, intent)
    }

    fun sync(context: Context, deliver: Boolean = false) {
        withReadableDatabase(context) { database ->
            val settings = config(database)
            schedule(context, settings)
            if (deliver && settings.optBoolean("studyReminder", false)) {
                val count = pendingReviews(database, settings.optInt("dayStartHour", 4))
                if (count > 0) post(context, count)
            }
        }
        StudyAppWidgetProvider.updateAll(context)
    }

    /** 复用本地只读数据库与学习日切点口径，为桌面小组件计算今日待学数与近 30 天学习热力点阵。 */
    internal fun readWidgetStats(context: Context): WidgetStudyStats {
        val empty = WidgetStudyStats(0, 0, 0, 0, IntArray(30), 0, false)
        return withReadableDatabase(context) { database ->
            val settings = config(database)
            val dayStartHour = settings.optInt("dayStartHour", 4)
            val now = System.currentTimeMillis()
            val start = Calendar.getInstance().apply {
                set(Calendar.HOUR_OF_DAY, dayStartHour)
                set(Calendar.MINUTE, 0)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
                if (timeInMillis > now) add(Calendar.DAY_OF_YEAR, -1)
            }
            val end = (start.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, 1) }
            val todayKey = String.format(
                Locale.US,
                "%04d-%02d-%02d",
                start.get(Calendar.YEAR),
                start.get(Calendar.MONTH) + 1,
                start.get(Calendar.DAY_OF_MONTH)
            )

            val pendingReview = pendingReviews(database, dayStartHour)

            // 统计队列中未完成的巩固重学张数。
            val relearningIds = mutableSetOf<String>()
            readSettingJson(database, "session")?.optJSONArray("queue")?.let { queue ->
                for (index in 0 until queue.length()) {
                    val entry = queue.optJSONObject(index) ?: continue
                    if (entry.optString("stage") == "relearn") {
                        val cardId = entry.optString("cardId", "")
                        if (cardId.isNotEmpty()) relearningIds.add(cardId)
                    }
                }
            }

            // 统计今日可新学卡片张数（遵循牌组每日新学上限与积压恢复期暂停新卡开关）。
            val learningPlan = readSettingJson(database, "learningPlan")
            var pauseNew = false
            if (learningPlan != null && learningPlan.optBoolean("pauseNew", false) && !learningPlan.isNull("recoveryUntil")) {
                val untilStr = learningPlan.optString("recoveryUntil", "").trim()
                val match = isoDatePattern.find(untilStr)
                if (match != null) {
                    val untilKey = "${match.groupValues[1]}-${match.groupValues[2]}-${match.groupValues[3]}"
                    pauseNew = untilKey >= todayKey
                }
            }
            val pendingNewIds = mutableSetOf<String>()
            if (!pauseNew) {
                val newLimits = mutableMapOf<String, Int>()
                database.rawQuery("SELECT id,payload FROM decks WHERE id!='official-library'", null).use { cursor ->
                    while (cursor.moveToNext()) {
                        val deckJson = try { JSONObject(cursor.getString(1) ?: "{}") } catch (_: Exception) { continue }
                        val limit = deckJson.optInt("newLimit", 20).coerceAtLeast(0)
                        if (limit > 0) newLimits[cursor.getString(0)] = limit
                    }
                }
                for ((deckId, limit) in newLimits) {
                    var studiedNew = 0
                    database.rawQuery(
                        """SELECT count(DISTINCT r.card_id) FROM reviews r
                            JOIN card_decks cd ON cd.card_id=r.card_id
                            WHERE r.kind='formal' AND r.reviewed_at>=? AND r.reviewed_at<? AND cd.deck_id=?
                            AND coalesce(json_extract(r.payload,'$.stage'),'new')='new'""",
                        arrayOf(start.timeInMillis.toString(), end.timeInMillis.toString(), deckId)
                    ).use { c -> if (c.moveToFirst()) studiedNew = c.getInt(0) }
                    val room = (limit - studiedNew).coerceAtLeast(0)
                    if (room <= 0) continue
                    database.rawQuery(
                        """SELECT id FROM cards WHERE plan='active' AND first_learned IS NULL
                            AND (NOT ($scheduledAsNewSql) OR due_at<?)
                            AND $notBuriedSql
                            AND EXISTS (SELECT 1 FROM card_decks WHERE card_id=cards.id AND deck_id=?)
                            ORDER BY enrolled_at, cards.rowid LIMIT ?""",
                        arrayOf(end.timeInMillis.toString(), now.toString(), deckId, room.toString())
                    ).use { c ->
                        while (c.moveToNext()) {
                            val id = c.getString(0)
                            if (id !in relearningIds) pendingNewIds.add(id)
                        }
                    }
                }
            }

            // 今日已作答次数（正式 + 巩固 + 独立专项练习）。
            var completedToday = 0
            database.rawQuery(
                """SELECT
                    (SELECT count(DISTINCT card_id) FROM reviews WHERE kind IN ('formal','practice') AND reviewed_at>=? AND reviewed_at<?) +
                    (SELECT count(DISTINCT card_id) FROM practice_activity WHERE studied_at>=? AND studied_at<?)""",
                arrayOf(
                    start.timeInMillis.toString(), end.timeInMillis.toString(),
                    start.timeInMillis.toString(), end.timeInMillis.toString()
                )
            ).use { c -> if (c.moveToFirst()) completedToday = c.getInt(0) }

            // 近 30 个学习日的每日作答次数热力点阵（索引 0 为 29 天前，索引 29 为今日）。
            val countsByDay = mutableMapOf<String, Int>()
            val since30 = (start.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, -29) }
            val shift = "-$dayStartHour hours"
            database.rawQuery(
                """SELECT strftime('%Y-%m-%d', stamp/1000, 'unixepoch', 'localtime', ?) AS day, count(*) AS n
                    FROM (
                        SELECT reviewed_at AS stamp FROM reviews WHERE kind IN ('formal','practice') AND reviewed_at>=? AND reviewed_at<=?
                        UNION ALL
                        SELECT studied_at AS stamp FROM practice_activity WHERE studied_at>=? AND studied_at<=?
                    ) GROUP BY day""",
                arrayOf(
                    shift,
                    since30.timeInMillis.toString(), end.timeInMillis.toString(),
                    since30.timeInMillis.toString(), end.timeInMillis.toString()
                )
            ).use { c ->
                while (c.moveToNext()) {
                    val key = c.getString(0) ?: continue
                    countsByDay[key] = c.getInt(1)
                }
            }

            val dailyCounts = IntArray(30)
            var activeDays = 0
            val cursorDay = since30.clone() as Calendar
            for (i in 0 until 30) {
                val key = String.format(
                    Locale.US,
                    "%04d-%02d-%02d",
                    cursorDay.get(Calendar.YEAR),
                    cursorDay.get(Calendar.MONTH) + 1,
                    cursorDay.get(Calendar.DAY_OF_MONTH)
                )
                val v = countsByDay[key] ?: 0
                dailyCounts[i] = v
                if (v > 0) activeDays++
                cursorDay.add(Calendar.DAY_OF_YEAR, 1)
            }

            WidgetStudyStats(
                pendingReview = pendingReview,
                pendingNew = pendingNewIds.size,
                pendingRelearn = relearningIds.size,
                completedToday = completedToday,
                dailyCounts30 = dailyCounts,
                activeDays30 = activeDays,
                hasDatabase = true
            )
        } ?: empty
    }

    /**
     * 对齐 Dart 侧 `LearningPlans._recoveryBatch`：
     * 若今日处于有效的积压分期恢复期内，返回今日允许进入队列的逾期卡集合；否则返回 null。
     */
    private fun recoveryBatch(
        database: SQLiteDatabase,
        start: Calendar,
        end: Calendar,
        todayKey: String
    ): Set<String>? {
        val learningPlan = readSettingJson(database, "learningPlan") ?: return null
        if (learningPlan.isNull("recoveryUntil")) return null
        val untilStr = learningPlan.optString("recoveryUntil", "").trim()
        if (untilStr.isEmpty()) return null
        val match = isoDatePattern.find(untilStr) ?: return null
        val untilYear = match.groupValues[1].toIntOrNull() ?: return null
        val untilMonth = match.groupValues[2].toIntOrNull() ?: return null
        val untilDay = match.groupValues[3].toIntOrNull() ?: return null
        val untilKey = String.format(Locale.US, "%04d-%02d-%02d", untilYear, untilMonth, untilDay)
        if (untilKey < todayKey) return null

        val recoveryDay = readSettingJson(database, "recoveryDay")
        if (recoveryDay != null &&
            recoveryDay.optString("day") == todayKey &&
            recoveryDay.optString("until") == untilStr
        ) {
            val ids = recoveryDay.optJSONArray("ids") ?: return emptySet()
            val result = mutableSetOf<String>()
            for (index in 0 until ids.length()) {
                val id = ids.optString(index, "")
                if (id.isNotEmpty()) result.add(id)
            }
            return result
        }

        // 若今日尚未打开过应用生成 recoveryDay，按与 Dart 相同的分批算法在内存中推算今日配额。
        val nowMs = System.currentTimeMillis()
        val backlog = mutableListOf<String>()
        database.rawQuery(
            """SELECT id FROM cards WHERE plan='active' AND due_at<? AND NOT ($scheduledAsNewSql) AND $notBuriedSql AND NOT EXISTS
                (SELECT 1 FROM reviews WHERE card_id=cards.id AND kind='formal'
                AND reviewed_at>=? AND reviewed_at<?) ORDER BY due_at""",
            arrayOf(start.timeInMillis.toString(), nowMs.toString(), start.timeInMillis.toString(), end.timeInMillis.toString())
        ).use { cursor ->
            while (cursor.moveToNext()) {
                backlog.add(cursor.getString(0))
            }
        }
        if (backlog.isEmpty()) return null

        val todayUtc = Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply {
            clear()
            set(start.get(Calendar.YEAR), start.get(Calendar.MONTH), start.get(Calendar.DAY_OF_MONTH))
        }
        val untilUtc = Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply {
            clear()
            set(untilYear, untilMonth - 1, untilDay)
        }
        val diffDays = ((untilUtc.timeInMillis - todayUtc.timeInMillis) / 86_400_000L).toInt()
        val days = maxOf(1, diffDays + 1)
        val batchSize = (backlog.size + days - 1) / days
        return backlog.take(batchSize).toSet()
    }

    private fun pendingReviews(database: SQLiteDatabase, dayStartHour: Int): Int {
        // 学习日按 dayStartHour 切换，与 AppStore.studyDayStart 保持一致。
        val now = System.currentTimeMillis()
        val start = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, dayStartHour)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
            if (timeInMillis > now) add(Calendar.DAY_OF_YEAR, -1)
        }
        val end = (start.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, 1) }
        val todayKey = String.format(
            Locale.US,
            "%04d-%02d-%02d",
            start.get(Calendar.YEAR),
            start.get(Calendar.MONTH) + 1,
            start.get(Calendar.DAY_OF_MONTH)
        )

        val remaining = mutableMapOf<String, Int?>()
        database.rawQuery("SELECT id,payload FROM decks WHERE id!='official-library'", null).use { cursor ->
            while (cursor.moveToNext()) {
                val payload = cursor.getString(1) ?: continue
                val deck = try {
                    JSONObject(payload)
                } catch (_: Exception) {
                    continue
                }
                remaining[cursor.getString(0)] =
                    if (!deck.has("reviewLimit") || deck.isNull("reviewLimit")) null else deck.optInt("reviewLimit")
            }
        }
        val reviewed = mutableMapOf<String, MutableSet<String>>()
        database.rawQuery(
            """SELECT r.card_id,c.first_learned,r.payload,cd.deck_id FROM reviews r
                JOIN cards c ON c.id=r.card_id JOIN card_decks cd ON cd.card_id=c.id
                WHERE r.kind='formal' AND r.reviewed_at>=? AND r.reviewed_at<?""",
            arrayOf(start.timeInMillis.toString(), end.timeInMillis.toString())
        ).use { cursor ->
            while (cursor.moveToNext()) {
                val stage = try {
                    JSONObject(cursor.getString(2) ?: "{}").optString("stage")
                } catch (_: Exception) {
                    ""
                }
                if (stage == "review" || (!cursor.isNull(1) && cursor.getLong(1) < start.timeInMillis)) {
                    reviewed.getOrPut(cursor.getString(3)) { mutableSetOf() }.add(cursor.getString(0))
                }
            }
        }
        for ((deckId, cards) in reviewed) {
            remaining[deckId]?.let { remaining[deckId] = (it - cards.size).coerceAtLeast(0) }
        }

        val relearning = mutableSetOf<String>()
        readSettingJson(database, "session")?.optJSONArray("queue")?.let { queue ->
            for (index in 0 until queue.length()) {
                val entry = queue.optJSONObject(index) ?: continue
                if (entry.optString("stage") == "relearn") {
                    val cardId = entry.optString("cardId", "")
                    if (cardId.isNotEmpty()) relearning.add(cardId)
                }
            }
        }

        val batch = recoveryBatch(database, start, end, todayKey)

        // 先按牌组扣减复习额度，再对共享卡片去重，与 prepareSession 顺序一致。
        val pending = mutableSetOf<String>()
        database.rawQuery(
            """SELECT c.id,c.due_at,cd.deck_id FROM cards c JOIN card_decks cd ON cd.card_id=c.id
                WHERE c.plan='active' AND c.due_at<? AND NOT ($scheduledAsNewSql) AND COALESCE(json_extract(c.payload,'$.buriedUntilMs'),0)<=? AND NOT EXISTS
                (SELECT 1 FROM reviews r WHERE r.card_id=c.id AND r.kind='formal'
                AND r.reviewed_at>=? AND r.reviewed_at<?) ORDER BY c.due_at,c.rowid""",
            arrayOf(end.timeInMillis.toString(), now.toString(), start.timeInMillis.toString(), end.timeInMillis.toString())
        ).use { cursor ->
            while (cursor.moveToNext()) {
                val id = cursor.getString(0)
                val dueAt = cursor.getLong(1)
                val deckId = cursor.getString(2)
                if (batch != null && dueAt < start.timeInMillis && id !in batch) continue
                if (id in relearning || !remaining.containsKey(deckId)) continue
                val slots = remaining[deckId]
                if (slots != null && slots == 0) continue
                pending.add(id)
                if (slots != null) remaining[deckId] = slots - 1
            }
        }
        return pending.size
    }

    fun createChannel(context: Context) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.getSystemService(NotificationManager::class.java)?.createNotificationChannel(
                NotificationChannel(channelId, "学习提醒", NotificationManager.IMPORTANCE_DEFAULT).apply {
                    description = "每天提醒未完成的到期复习"
                }
            )
        }
    }

    fun isAllowed(context: Context): Boolean {
        if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return false
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            context.getSystemService(NotificationManager::class.java)
                ?.getNotificationChannel(channelId)?.importance != NotificationManager.IMPORTANCE_NONE
    }

    private fun post(context: Context, count: Int): Boolean {
        createChannel(context)
        if (!isAllowed(context)) return false
        val open = PendingIntent.getActivity(
            context, notificationId,
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val notification = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(R.drawable.ic_study_reminder)
            .setContentTitle("Mecard · 学习提醒")
            .setContentText("今日待复习 $count 张")
            .setNumber(count)
            .setContentIntent(open)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .build()
        NotificationManagerCompat.from(context).notify(notificationId, notification)
        return true
    }

    fun preview(context: Context): Boolean = withReadableDatabase(context) { database ->
        post(context, pendingReviews(database, config(database).optInt("dayStartHour", 4)))
    } ?: false
}

class StudyReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        Thread {
            try {
                StudyReminders.sync(context, deliver = intent.action == StudyReminders.alarmAction)
            } catch (error: Exception) {
                Log.e("StudyReminder", "恢复或发送学习提醒失败", error)
            } finally {
                pending.finish()
            }
        }.start()
    }
}

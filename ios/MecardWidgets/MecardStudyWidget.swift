import SwiftUI
import WidgetKit

// MARK: - Timeline

struct MecardWidgetEntry: TimelineEntry {
  let date: Date
  let snapshot: MecardWidgetSnapshot
}

struct MecardWidgetProvider: TimelineProvider {
  func placeholder(in context: Context) -> MecardWidgetEntry {
    MecardWidgetEntry(
      date: Date(),
      snapshot: MecardWidgetSnapshot(
        pendingReview: 18,
        pendingNew: 10,
        pendingRelearn: 2,
        completedToday: 24,
        dailyCounts30: [
          4, 12, 0, 18, 22, 8, 30, 14, 0, 6,
          19, 25, 38, 12, 16, 4, 0, 20, 31, 15,
          9, 28, 36, 17, 11, 23, 40, 18, 26, 24,
        ],
        activeDays30: 27,
        hasDatabase: true,
        updatedAtMs: 0
      )
    )
  }

  func getSnapshot(in context: Context, completion: @escaping (MecardWidgetEntry) -> Void) {
    let loaded = MecardSharedStorage.load()
    if context.isPreview && !loaded.hasDatabase {
      completion(placeholder(in: context))
    } else {
      completion(MecardWidgetEntry(date: Date(), snapshot: loaded))
    }
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<MecardWidgetEntry>) -> Void) {
    let now = Date()
    let entry = MecardWidgetEntry(date: now, snapshot: MecardSharedStorage.load())
    let nextRefresh = Calendar.current.date(byAdding: .minute, value: 30, to: now) ?? now.addingTimeInterval(1800)
    completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
  }
}

// MARK: - Widget Definition

struct MecardStudyWidget: Widget {
  let kind = "MecardStudyWidget"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: MecardWidgetProvider()) { entry in
      MecardStudyWidgetEntryView(entry: entry)
        .widgetURL(URL(string: "mecard://study"))
    }
    .configurationDisplayName("Mecard 今日学习")
    .description("一眼查看今日待学张数与近 7 / 30 天记忆热力点阵。")
    .supportedFamilies(Self.supportedFamilies)
  }

  private static var supportedFamilies: [WidgetFamily] {
    if #available(iOS 16.0, *) {
      return [.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular]
    }
    return [.systemSmall, .systemMedium]
  }
}

// MARK: - Palette & Background

private struct MecardWidgetPalette {
  let isDark: Bool

  var accent: Color {
    isDark
      ? Color(red: 0.58, green: 0.72, blue: 1.0)
      : Color(red: 0.33, green: 0.47, blue: 0.74)
  }

  var backgroundGradient: LinearGradient {
    if isDark {
      return LinearGradient(
        colors: [
          Color(red: 0.09, green: 0.10, blue: 0.14),
          Color(red: 0.12, green: 0.14, blue: 0.20),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
    }
    return LinearGradient(
      colors: [
        Color(red: 0.98, green: 0.976, blue: 1.0),
        Color(red: 0.94, green: 0.955, blue: 0.99),
      ],
      startPoint: .topLeading,
      endPoint: .bottomTrailing
    )
  }

  var heatmapColors: [Color] {
    if isDark {
      return [
        Color(red: 0.16, green: 0.17, blue: 0.21),
        Color(red: 0.17, green: 0.25, blue: 0.42),
        Color(red: 0.23, green: 0.38, blue: 0.65),
        Color(red: 0.36, green: 0.54, blue: 0.87),
        Color(red: 0.58, green: 0.72, blue: 1.0),
      ]
    }
    return [
      Color(red: 0.91, green: 0.93, blue: 0.96),
      Color(red: 0.77, green: 0.84, blue: 0.97),
      Color(red: 0.56, green: 0.70, blue: 0.94),
      Color(red: 0.33, green: 0.47, blue: 0.74),
      Color(red: 0.20, green: 0.33, blue: 0.59),
    ]
  }

  func cellColor(count: Int) -> Color {
    let level: Int
    switch count {
    case ...0: level = 0
    case 1...5: level = 1
    case 6...15: level = 2
    case 16...35: level = 3
    default: level = 4
    }
    return heatmapColors[level]
  }
}

private extension View {
  @ViewBuilder
  func mecardWidgetBackground(_ gradient: LinearGradient) -> some View {
    if #available(iOS 17.0, *) {
      self.containerBackground(for: .widget) {
        gradient
      }
    } else {
      self.padding(14).background(gradient)
    }
  }
}

// MARK: - Views

struct MecardStudyWidgetEntryView: View {
  @Environment(\.widgetFamily) private var family
  @Environment(\.colorScheme) private var colorScheme
  let entry: MecardWidgetEntry

  var body: some View {
    let palette = MecardWidgetPalette(isDark: colorScheme == .dark)
    switch family {
    case .systemSmall:
      MecardSmallWidgetView(snapshot: entry.snapshot, palette: palette)
        .mecardWidgetBackground(palette.backgroundGradient)
    case .systemMedium:
      MecardMediumWidgetView(snapshot: entry.snapshot, palette: palette)
        .mecardWidgetBackground(palette.backgroundGradient)
    default:
      if #available(iOS 16.0, *) {
        MecardLockScreenWidgetView(snapshot: entry.snapshot, family: family)
      } else {
        MecardSmallWidgetView(snapshot: entry.snapshot, palette: palette)
          .mecardWidgetBackground(palette.backgroundGradient)
      }
    }
  }
}

private struct MecardSmallWidgetView: View {
  let snapshot: MecardWidgetSnapshot
  let palette: MecardWidgetPalette

  var body: some View {
    let counts7 = Array(snapshot.dailyCounts30.suffix(7))
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 5) {
        Image(systemName: "book.pages.fill")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(palette.accent)
        Text("Mecard")
          .font(.system(size: 11, weight: .semibold, design: .rounded))
          .foregroundStyle(.secondary)
        Spacer()
        if snapshot.hasDatabase {
          Text(snapshot.pendingTotal > 0 ? "今日待学" : "已完成")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(palette.accent)
        }
      }

      Spacer(minLength: 2)

      if snapshot.hasDatabase {
        Text("\(snapshot.pendingTotal)")
          .font(.system(size: 38, weight: .bold, design: .rounded))
          .monospacedDigit()
          .foregroundStyle(palette.accent)
          .minimumScaleFactor(0.6)
          .lineLimit(1)
        Text(breakdownText)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(.secondary)
          .lineLimit(1)
      } else {
        Text("—")
          .font(.system(size: 32, weight: .bold, design: .rounded))
          .foregroundStyle(palette.accent)
        Text("打开 Mecard 开始学习")
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }

      Spacer(minLength: 4)

      HStack(spacing: 4) {
        ForEach(Array(counts7.enumerated()), id: \.offset) { idx, count in
          RoundedRectangle(cornerRadius: 3.5, style: .continuous)
            .fill(palette.cellColor(count: count))
            .overlay(
              RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .stroke(palette.accent, lineWidth: idx == counts7.count - 1 ? 1.2 : 0)
            )
            .frame(height: 14)
        }
      }
    }
  }

  private var breakdownText: String {
    if snapshot.pendingTotal > 0 {
      var parts: [String] = []
      if snapshot.pendingReview > 0 { parts.append("复 \(snapshot.pendingReview)") }
      if snapshot.pendingNew > 0 { parts.append("新 \(snapshot.pendingNew)") }
      if snapshot.pendingRelearn > 0 { parts.append("固 \(snapshot.pendingRelearn)") }
      return parts.joined(separator: " · ")
    }
    return snapshot.completedToday > 0 ? "今日已学 \(snapshot.completedToday) 张" : "暂无待学任务"
  }
}

private struct MecardMediumWidgetView: View {
  let snapshot: MecardWidgetSnapshot
  let palette: MecardWidgetPalette

  var body: some View {
    HStack(spacing: 14) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 5) {
          Image(systemName: "book.pages.fill")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(palette.accent)
          Text("Mecard")
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary)
        }

        Spacer(minLength: 2)

        if snapshot.hasDatabase {
          HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(snapshot.pendingTotal)")
              .font(.system(size: 40, weight: .bold, design: .rounded))
              .monospacedDigit()
              .foregroundStyle(palette.accent)
              .minimumScaleFactor(0.6)
              .lineLimit(1)
            Text("张")
              .font(.system(size: 13, weight: .medium))
              .foregroundStyle(.secondary)
          }
          Text(snapshot.pendingTotal > 0 ? "今日待学" : "今日已完成")
            .font(.system(size: 12, weight: .semibold))
          Text(detailText)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        } else {
          Text("—")
            .font(.system(size: 36, weight: .bold, design: .rounded))
            .foregroundStyle(palette.accent)
          Text("打开 Mecard 开始学习")
            .font(.system(size: 12, weight: .medium))
          Text("点击进入资料库")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text("学习热力")
            .font(.system(size: 11, weight: .semibold))
          Spacer()
          Text("活跃 \(snapshot.activeDays30) 天")
            .font(.system(size: 10, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }

        let grid = normalized30
        VStack(spacing: 4) {
          ForEach(0..<3, id: \.self) { row in
            HStack(spacing: 4) {
              ForEach(0..<10, id: \.self) { col in
                let idx = row * 10 + col
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                  .fill(palette.cellColor(count: grid[idx]))
                  .overlay(
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                      .stroke(palette.accent, lineWidth: idx == 29 ? 1.2 : 0)
                  )
                  .aspectRatio(1, contentMode: .fit)
              }
            }
          }
        }

        HStack {
          Text("近 30 天")
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
          Spacer()
          if snapshot.hasDatabase {
            Text("今日已学 \(snapshot.completedToday)")
              .font(.system(size: 10, weight: .medium))
              .monospacedDigit()
              .foregroundStyle(palette.accent)
          }
        }
      }
      .frame(maxWidth: .infinity)
    }
  }

  private var normalized30: [Int] {
    if snapshot.dailyCounts30.count >= 30 {
      return Array(snapshot.dailyCounts30.suffix(30))
    }
    return Array(repeating: 0, count: 30 - snapshot.dailyCounts30.count) + snapshot.dailyCounts30
  }

  private var detailText: String {
    if snapshot.pendingTotal > 0 {
      var parts: [String] = []
      if snapshot.pendingReview > 0 { parts.append("复习 \(snapshot.pendingReview)") }
      if snapshot.pendingNew > 0 { parts.append("新学 \(snapshot.pendingNew)") }
      if snapshot.pendingRelearn > 0 { parts.append("巩固 \(snapshot.pendingRelearn)") }
      return parts.joined(separator: " · ")
    }
    return snapshot.completedToday > 0 ? "今天已学习 \(snapshot.completedToday) 张" : "暂无待学任务"
  }
}

@available(iOS 16.0, *)
private struct MecardLockScreenWidgetView: View {
  let snapshot: MecardWidgetSnapshot
  let family: WidgetFamily

  var body: some View {
    let denominator = max(1, snapshot.pendingTotal + snapshot.completedToday)
    let progress = Double(snapshot.completedToday) / Double(denominator)

    if family == .accessoryCircular {
      Gauge(value: snapshot.hasDatabase ? progress : 0, in: 0...1) {
        Image(systemName: "book.pages.fill")
      } currentValueLabel: {
        Text(snapshot.hasDatabase ? "\(snapshot.pendingTotal)" : "—")
          .font(.system(size: 16, weight: .bold, design: .rounded))
          .monospacedDigit()
      }
      .gaugeStyle(.accessoryCircular)
      .mecardAccessoryBackground()
    } else {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 4) {
          Image(systemName: "book.pages.fill")
            .font(.system(size: 11, weight: .semibold))
          Text(snapshot.hasDatabase ? "Mecard · 待学 \(snapshot.pendingTotal) 张" : "Mecard 记忆卡")
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .lineLimit(1)
        }
        if snapshot.hasDatabase {
          Text("复 \(snapshot.pendingReview) · 新 \(snapshot.pendingNew) · 已学 \(snapshot.completedToday)")
            .font(.system(size: 11))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
          Gauge(value: progress, in: 0...1) {
            EmptyView()
          }
          .gaugeStyle(.accessoryLinearCapacity)
        } else {
          Text("点击进入资料库开始学习")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }
      .mecardAccessoryBackground()
    }
  }
}

private extension View {
  @ViewBuilder
  func mecardAccessoryBackground() -> some View {
    if #available(iOS 17.0, *) {
      self.containerBackground(for: .widget) { Color.clear }
    } else {
      self
    }
  }
}

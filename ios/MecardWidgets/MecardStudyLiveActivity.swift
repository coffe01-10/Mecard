import SwiftUI
import WidgetKit
#if canImport(ActivityKit)
import ActivityKit

/// Mecard 灵动岛与锁屏实时活动视图（支持学习、番茄专注/休息、听觉免手背诵、限时模考、专项练习与录音）。
@available(iOS 16.2, *)
struct MecardStudyLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: MecardLiveActivityAttributes.self) { context in
      MecardLockScreenLiveActivityView(state: context.state)
        .widgetURL(context.state.resolvedDeepLinkURL)
        .activityBackgroundTint(Color(red: 0.07, green: 0.09, blue: 0.15).opacity(0.88))
        .activitySystemActionForegroundColor(.white)
    } dynamicIsland: { context in
      let style = MecardIslandStyle.resolve(for: context.state)
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          HStack(spacing: 6) {
            ZStack {
              Circle()
                .fill(style.accent.opacity(0.22))
                .frame(width: 24, height: 24)
              Image(systemName: style.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(style.accent)
            }
            Text(context.state.badge)
              .font(.system(size: 12, weight: .semibold, design: .rounded))
              .foregroundStyle(style.accent)
              .lineLimit(1)
          }
          .padding(.leading, 4)
        }

        DynamicIslandExpandedRegion(.trailing) {
          MecardIslandMetricView(state: context.state, style: style, large: true)
            .padding(.trailing, 4)
        }

        DynamicIslandExpandedRegion(.bottom) {
          VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
              Text(context.state.title)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
              Spacer(minLength: 4)
              if let trailingCaption = style.secondaryTag(for: context.state) {
                Text(trailingCaption)
                  .font(.system(size: 12, weight: .medium, design: .rounded))
                  .monospacedDigit()
                  .foregroundStyle(.white.opacity(0.76))
                  .lineLimit(1)
              }
            }

            MecardIslandProgressBar(state: context.state, style: style)

            HStack(spacing: 6) {
              Text(context.state.subtitle)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(.white.opacity(0.72))
                .lineLimit(1)
              Spacer(minLength: 4)
              Text("Mecard")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.42))
            }
          }
          .padding(.horizontal, 6)
          .padding(.bottom, 4)
        }
      } compactLeading: {
        HStack(spacing: 4) {
          Image(systemName: style.symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(style.accent)
        }
        .padding(.leading, 2)
      } compactTrailing: {
        MecardIslandMetricView(state: context.state, style: style, large: false)
          .padding(.trailing, 2)
      } minimal: {
        MecardIslandMinimalView(state: context.state, style: style)
      }
      .widgetURL(context.state.resolvedDeepLinkURL)
      .keylineTint(style.accent)
    }
  }
}

// MARK: - 视觉样式映射

@available(iOS 16.2, *)
private struct MecardIslandStyle {
  let symbol: String
  let accent: Color
  let secondary: Color

  static func resolve(for state: MecardLiveActivityAttributes.ContentState) -> MecardIslandStyle {
    switch state.mode {
    case "pomodoroFocus":
      return MecardIslandStyle(
        symbol: state.paused ? "pause.fill" : "flame.fill",
        accent: Color(red: 0.96, green: 0.65, blue: 0.37),
        secondary: Color(red: 0.89, green: 0.48, blue: 0.38)
      )
    case "pomodoroBreak":
      return MecardIslandStyle(
        symbol: state.paused ? "pause.fill" : "cup.and.saucer.fill",
        accent: Color(red: 0.38, green: 0.82, blue: 0.62),
        secondary: Color(red: 0.24, green: 0.67, blue: 0.54)
      )
    case "handsFree":
      return MecardIslandStyle(
        symbol: "waveform",
        accent: Color(red: 0.64, green: 0.58, blue: 0.96),
        secondary: Color(red: 0.45, green: 0.52, blue: 0.92)
      )
    case "exam":
      if state.urgent {
        return MecardIslandStyle(
          symbol: "timer",
          accent: Color(red: 1.0, green: 0.49, blue: 0.43),
          secondary: Color(red: 0.93, green: 0.34, blue: 0.31)
        )
      }
      return MecardIslandStyle(
        symbol: state.paused ? "pause.fill" : "doc.text.fill",
        accent: Color(red: 0.46, green: 0.70, blue: 0.98),
        secondary: Color(red: 0.33, green: 0.51, blue: 0.88)
      )
    case "practice":
      return MecardIslandStyle(
        symbol: "sparkles",
        accent: Color(red: 0.40, green: 0.78, blue: 0.92),
        secondary: Color(red: 0.33, green: 0.54, blue: 0.86)
      )
    case "recording":
      return MecardIslandStyle(
        symbol: "mic.fill",
        accent: Color(red: 1.0, green: 0.43, blue: 0.43),
        secondary: Color(red: 0.90, green: 0.28, blue: 0.32)
      )
    default:
      return MecardIslandStyle(
        symbol: "book.pages.fill",
        accent: Color(red: 0.54, green: 0.70, blue: 0.98),
        secondary: Color(red: 0.33, green: 0.48, blue: 0.74)
      )
    }
  }

  var gradient: LinearGradient {
    LinearGradient(colors: [accent, secondary], startPoint: .leading, endPoint: .trailing)
  }

  func secondaryTag(for state: MecardLiveActivityAttributes.ContentState) -> String? {
    if state.mode == "recording" {
      return "AAC 录音"
    }
    if state.total > 0 {
      let pct = Int((state.progress * 100).rounded())
      return "\(state.completed)/\(state.total) · \(pct)%"
    }
    return nil
  }
}

// MARK: - 灵动岛右侧计时/进度指标

@available(iOS 16.2, *)
private struct MecardIslandMetricView: View {
  let state: MecardLiveActivityAttributes.ContentState
  let style: MecardIslandStyle
  let large: Bool

  var body: some View {
    if state.mode == "recording", let start = state.timerStartDate {
      Text(start, style: .timer)
        .font(.system(size: large ? 17 : 12, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(style.accent)
        .multilineTextAlignment(.trailing)
        .frame(maxWidth: large ? 82 : 48, alignment: .trailing)
        .lineLimit(1)
    } else if let range = state.countdownRange {
      Text(timerInterval: range, countsDown: true)
        .font(.system(size: large ? 17 : 12, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(style.accent)
        .multilineTextAlignment(.trailing)
        .frame(maxWidth: large ? 82 : 50, alignment: .trailing)
        .lineLimit(1)
    } else if state.paused, let clock = state.pausedClockText, !clock.isEmpty {
      HStack(spacing: 3) {
        Image(systemName: "pause.fill")
          .font(.system(size: large ? 10 : 8, weight: .bold))
        Text(clock)
          .font(.system(size: large ? 16 : 12, weight: .semibold, design: .rounded))
          .monospacedDigit()
      }
      .foregroundStyle(style.accent.opacity(0.88))
      .lineLimit(1)
    } else if state.total > 0 {
      Text("\(state.completed)/\(state.total)")
        .font(.system(size: large ? 16 : 12, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(style.accent)
        .lineLimit(1)
    } else {
      Text(state.badge)
        .font(.system(size: large ? 14 : 11, weight: .semibold, design: .rounded))
        .foregroundStyle(style.accent)
        .lineLimit(1)
    }
  }
}

// MARK: - 灵动岛最小态（圆环微光）

@available(iOS 16.2, *)
private struct MecardIslandMinimalView: View {
  let state: MecardLiveActivityAttributes.ContentState
  let style: MecardIslandStyle

  var body: some View {
    ZStack {
      if state.mode == "recording" {
        Circle()
          .fill(style.accent.opacity(0.24))
        Image(systemName: "mic.fill")
          .font(.system(size: 11, weight: .bold))
          .foregroundStyle(style.accent)
      } else {
        Circle()
          .stroke(style.accent.opacity(0.24), lineWidth: 2)
        Circle()
          .trim(from: 0, to: CGFloat(max(0.08, min(1.0, state.progress))))
          .stroke(style.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
          .rotationEffect(.degrees(-90))
        Image(systemName: style.symbol)
          .font(.system(size: 9, weight: .semibold))
          .foregroundStyle(style.accent)
      }
    }
    .padding(2)
  }
}

// MARK: - 平滑胶囊进度条

@available(iOS 16.2, *)
private struct MecardIslandProgressBar: View {
  let state: MecardLiveActivityAttributes.ContentState
  let style: MecardIslandStyle

  var body: some View {
    if state.mode == "recording" {
      // 录音态展示柔和呼吸感声纹条装饰。
      HStack(spacing: 4) {
        ForEach([0.35, 0.72, 0.95, 0.58, 0.86, 0.42, 0.78, 0.90, 0.50, 0.68, 0.38, 0.80], id: \.self) { level in
          Capsule()
            .fill(style.gradient)
            .frame(maxWidth: .infinity)
            .frame(height: 3 + CGFloat(level) * 7)
        }
      }
      .frame(height: 11)
    } else if let range = state.countdownRange,
              (state.mode == "pomodoroFocus" || state.mode == "pomodoroBreak" || state.mode == "exam") {
      ProgressView(timerInterval: range, countsDown: true) {
        EmptyView()
      } currentValueLabel: {
        EmptyView()
      }
      .progressViewStyle(.linear)
      .tint(style.accent)
      .frame(height: 6)
    } else {
      GeometryReader { geo in
        let clamped = CGFloat(max(0.03, min(1.0, state.progress)))
        ZStack(alignment: .leading) {
          Capsule()
            .fill(Color.white.opacity(0.14))
          Capsule()
            .fill(style.gradient)
            .frame(width: max(8, geo.size.width * clamped))
        }
      }
      .frame(height: 6)
    }
  }
}

// MARK: - 锁屏实时活动卡片

@available(iOS 16.2, *)
private struct MecardLockScreenLiveActivityView: View {
  let state: MecardLiveActivityAttributes.ContentState

  var body: some View {
    let style = MecardIslandStyle.resolve(for: state)
    VStack(alignment: .leading, spacing: 11) {
      HStack(alignment: .center, spacing: 10) {
        ZStack {
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(style.accent.opacity(0.20))
            .frame(width: 34, height: 34)
          Image(systemName: style.symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(style.accent)
        }

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(state.badge)
              .font(.system(size: 11, weight: .semibold, design: .rounded))
              .foregroundStyle(style.accent)
              .padding(.horizontal, 7)
              .padding(.vertical, 2)
              .background(Capsule().fill(style.accent.opacity(0.18)))
            Text("Mecard")
              .font(.system(size: 11, weight: .medium, design: .rounded))
              .foregroundStyle(.white.opacity(0.48))
          }
          Text(state.title)
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .lineLimit(1)
        }

        Spacer(minLength: 6)

        MecardIslandMetricView(state: state, style: style, large: true)
      }

      MecardIslandProgressBar(state: state, style: style)

      HStack(spacing: 6) {
        Text(state.subtitle)
          .font(.system(size: 12, weight: .regular))
          .foregroundStyle(.white.opacity(0.78))
          .lineLimit(1)
        Spacer(minLength: 4)
        if let caption = style.secondaryTag(for: state) {
          Text(caption)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.58))
            .lineLimit(1)
        } else {
          Text("轻点返回")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white.opacity(0.54))
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 14)
  }
}
#endif

import ActivityKit
import AppIntents
import StandardCore
import StandardDesign
import StandardShared
import SwiftUI
import WidgetKit

/// The focus session on the Lock Screen and in the Dynamic Island. The app starts, updates
/// and ends it (FocusController); this extension only draws it.
struct FocusLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FocusActivityAttributes.self) { context in
            FocusLockScreenView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(StandardColor.background)
                .activitySystemActionForegroundColor(StandardColor.textPrimary)
                .widgetURL(DeepLink.module(.focus).url)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.phaseTitle, systemImage: context.state.phase == .focus ? "timer" : "cup.and.saucer")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(StandardColor.accent)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.totalCycles > 1 {
                        Text("\(context.state.cycle)/\(context.state.totalCycles)")
                            .font(.system(size: 13)).monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    FocusCountdown(state: context.state)
                        .font(.system(size: 34, weight: .light, design: .rounded))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(context.attributes.label).font(.system(size: 13)).lineLimit(1)
                        Spacer()
                        Button(intent: StopFocusIntent()) {
                            Label("Stop", systemImage: "stop.fill").font(.system(size: 13, weight: .semibold))
                        }
                        .tint(StandardColor.warning)
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.phase == .focus ? "timer" : "cup.and.saucer")
                    .foregroundStyle(StandardColor.accent)
            } compactTrailing: {
                FocusCountdown(state: context.state)
                    .font(.system(size: 13, weight: .medium))
                    .frame(maxWidth: 48)
            } minimal: {
                Image(systemName: "timer").foregroundStyle(StandardColor.accent)
            }
            .widgetURL(DeepLink.module(.focus).url)
        }
    }
}

struct FocusCountdown: View {
    let state: FocusActivityAttributes.ContentState

    var body: some View {
        if let end = state.phaseEndsAt, end > Date() {
            Text(timerInterval: Date()...end, countsDown: true)
                .monospacedDigit()
                .multilineTextAlignment(.center)
        } else {
            Text(DurationText.clock(state.pausedRemaining ?? 0))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }
}

struct FocusLockScreenView: View {
    let attributes: FocusActivityAttributes
    let state: FocusActivityAttributes.ContentState

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(state.isPaused ? "\(state.phaseTitle) · Paused" : state.phaseTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(StandardColor.accent)
                Text(attributes.label)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(StandardColor.textPrimary)
                    .lineLimit(1)
                FocusCountdown(state: state)
                    .font(.system(size: 36, weight: .light, design: .rounded))
                    .foregroundStyle(StandardColor.textPrimary)
            }
            Spacer()
            Button(intent: StopFocusIntent()) {
                Image(systemName: "stop.fill").font(.system(size: 16, weight: .semibold))
            }
            .tint(StandardColor.warning)
        }
        .padding(16)
    }
}

import ActivityKit
import SwiftUI
import WidgetKit

/// A running timer on the lock screen and in the Dynamic Island, for the timers this user started. The clock counts
/// by itself; Durdur (iOS 17+) stops it through the app in the background.
struct TimerLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: HallyTimerAttributes.self) { context in
      TimerLockScreenView(attributes: context.attributes, state: context.state)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Text(context.attributes.emoji).font(.title2)
        }
        DynamicIslandExpandedRegion(.center) {
          Text(context.state.title).font(.headline).foregroundColor(.white).lineLimit(1)
        }
        DynamicIslandExpandedRegion(.trailing) {
          Text(context.state.since, style: .timer).font(.headline.monospacedDigit()).foregroundColor(.white)
            .frame(maxWidth: 72)
        }
        DynamicIslandExpandedRegion(.bottom) {
          LiveStopButton(attributes: context.attributes)
        }
      } compactLeading: {
        Text(context.attributes.emoji)
      } compactTrailing: {
        Text(context.state.since, style: .timer).monospacedDigit().foregroundColor(.white).frame(maxWidth: 48)
      } minimal: {
        Text(context.attributes.emoji)
      }
      .keylineTint(.hallyCherry)
    }
  }
}

/// The lock-screen card: Hally's own light or dark card with text colors that belong to it (HallyLiveColors).
struct TimerLockScreenView: View {
  let attributes: HallyTimerAttributes
  let state: HallyTimerAttributes.ContentState
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let c = HallyLiveColors.of(scheme)
    HStack(spacing: 12) {
      Text(attributes.emoji).font(.title)
      VStack(alignment: .leading, spacing: 2) {
        Text(state.title).font(.headline).foregroundColor(c.title).lineLimit(1)
        if !state.body.isEmpty {
          Text(state.body).font(.caption).foregroundColor(c.body).lineLimit(1)
        }
        Text(state.since, style: .timer).font(.title2.weight(.semibold).monospacedDigit()).foregroundColor(c.clock)
      }
      Spacer(minLength: 8)
      LiveStopButton(attributes: attributes, colors: c)
    }
    .padding(16)
    .activityBackgroundTint(c.background)
    .activitySystemActionForegroundColor(c.clock)
  }
}

struct LiveStopButton: View {
  let attributes: HallyTimerAttributes
  /// Lock-screen colors; nil in the Dynamic Island, which is always dark.
  var colors: HallyLiveColors? = nil

  var body: some View {
    if #available(iOS 17.0, *) {
      Button(intent: StopTimerIntent(type: attributes.type, familyId: attributes.familyId, childId: attributes.childId)) {
        Text(attributes.stopLabel).font(.subheadline.weight(.semibold))
          .foregroundColor(colors?.buttonText ?? Color(hex: 0xE6A3B3))
      }
      .buttonStyle(.borderedProminent)
      .tint(colors?.button ?? Color(hex: 0x3E2A30))
    }
  }
}

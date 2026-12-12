import SwiftUI
import WidgetKit

/// Hally's widget extension: the "Bugün" and "Şu an" widgets (home screen and lock screen) and the Live Activity of a
/// running timer. They read what the app saved in the App Group; the app redraws them when the data changes.
@main
struct HallyWidgetsBundle: WidgetBundle {
  var body: some Widget {
    TodayWidget()
    NowWidget()
    TimerLiveActivity()
  }
}

extension Color {
  /// Brand cherry. Never used for errors or delays.
  static let hallyCherry = Color(hex: 0xAD5268)

  /// 0xRRGGBB, as the app's design tokens (lib/core/design/tokens.dart) write them.
  init(hex: UInt32) {
    self.init(
      red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
  }
}

/// Fixed colors for the lock-screen Live Activity, from the app's tokens. The background and the text are chosen
/// together from one light/dark value, so they can never disagree: a system background with system text colors let
/// iOS draw white text on a light card.
struct HallyLiveColors {
  let background: Color
  let title: Color
  let body: Color
  let clock: Color
  let button: Color
  let buttonText: Color

  static func of(_ scheme: ColorScheme) -> HallyLiveColors {
    scheme == .dark
      ? HallyLiveColors(
        background: Color(hex: 0x242B29),  // surfaceDark
        title: Color(hex: 0xEEF0EA),  // inkDark
        body: Color(hex: 0xA9B5AC),  // inkMutedDark
        clock: Color(hex: 0xE6A3B3),  // cherryStrongDark
        button: Color(hex: 0x3E2A30),  // cherrySoftDark
        buttonText: Color(hex: 0xE6A3B3))
      : HallyLiveColors(
        background: Color(hex: 0xF7F3ED),  // canvas
        title: Color(hex: 0x374B45),  // ink
        body: Color(hex: 0x5E6F63),  // inkMuted
        clock: Color(hex: 0x914057),  // cherryStrong
        button: Color(hex: 0xF3E4E7),  // cherrySoft
        buttonText: Color(hex: 0x914057))
  }
}

extension View {
  /// iOS 17 wants the widget background declared; older versions draw it as a plain background.
  @ViewBuilder
  func hallyWidgetBackground() -> some View {
    if #available(iOS 17.0, *) {
      containerBackground(for: .widget) { Color(.systemBackground) }
    } else {
      padding().background(Color(.systemBackground))
    }
  }
}

/// "14:30" in 24-hour time, as on Android.
func hallyClock(_ date: Date) -> String {
  let f = DateFormatter()
  f.locale = Locale(identifier: "en_US_POSIX")
  f.dateFormat = "HH:mm"
  return f.string(from: date)
}

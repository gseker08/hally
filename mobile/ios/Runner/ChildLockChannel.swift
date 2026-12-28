import FamilyControls
import Flutter
import ManagedSettings
import SwiftUI
import UIKit

/// `hally/child_lock` on iPhone/iPad: the same channel as Android's ChildLock.kt, backed by Apple's Screen Time API
/// (see HallyChild/ChildControls.swift). Methods:
/// - `status` → supported, authorized, running, free/blocked (how many apps or categories each pick holds),
///   state (ChildControls.state) with used/limit minutes, named (how many apps show on the parents' phones), namedSent (the server has the last saved names)
/// - `authorize` → asks for Screen Time access; on a child account in Family Sharing a parent approves with their
///   Apple ID. Errors: `notChild` (the device isn't signed in with a child account),
///   `managed` (a school's or company's device management forbids it), `denied`, `unavailable`.
/// - `pick` {kind: free|blocked|named, token, baseUrl} → Apple's app picker (`named`: the apps with the names a
///   parent types); true when saved. Only opens within minutes
///   of the first Apple approval on this device, or after a parent said yes on their phone; otherwise `needsApproval`.
/// - `askPicks` {token, baseUrl} → asks the parents' phones for that yes; `picksState` → how it stands. Both return
///   None, Pending, Approved or Refused (`GET`/`POST /api/v1/child/asks/app-picks`), or a FlutterError (`offline`...).
/// - `code` {code, minutes} → extra time from a code the app checked without internet; false when it can't be given now
/// - `start` {token, baseUrl}, `stop`, `sync`, `used` (today's counted seconds)
enum ChildLockChannel {
  /// When a parent approved the access for the first time on this installation (kept in memory only).
  private static var approvedAt: Date?
  private static let setupWindow: TimeInterval = 10 * 60
  /// Access was already seen as approved: `requestAuthorization` then returns without asking a parent.
  private static let approvedKey = "child.approvedBefore"

  private static let picksPath = "/api/v1/child/asks/app-picks"

  /// Apple's Screen Time calls (DeviceActivityCenter, ManagedSettingsStore) are synchronous trips to system services
  /// that can take many seconds; on the main thread they froze the iPad (Sentry "App Hang", 2026-12-28). They run here,
  /// one at a time, and the answer goes back to Flutter on the main thread.
  private static let work = DispatchQueue(label: "app.hally.childlock", qos: .userInitiated)

  private static func offMain(_ result: @escaping FlutterResult, _ body: @escaping () -> Any?) {
    work.async {
      let value = body()
      DispatchQueue.main.async { result(value) }
    }
  }

  private static var freshlyApproved: Bool {
    approvedAt.map { Date().timeIntervalSince($0) < setupWindow } ?? false
  }

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "hally/child_lock", binaryMessenger: messenger)
    if #available(iOS 16.0, *), ChildControls.builtIn {
      NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
        // May restart the daily schedule: off the main thread, with a little background time to finish.
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        let end = {
          DispatchQueue.main.async {
            guard task != .invalid else { return }
            app.endBackgroundTask(task)
            task = .invalid
          }
        }
        task = app.beginBackgroundTask(withName: "hally.childlock.own", expirationHandler: end)
        work.async {
          ChildControls.ownEnded()
          end()
        }
      }
      NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
        ChildControls.ownTick(first: true)
      }
    }
    channel.setMethodCallHandler { call, result in
      guard #available(iOS 16.0, *), ChildControls.builtIn else {
        if call.method == "status" {
          result(["supported": false, "ios": true])
        } else {
          result(FlutterError(code: "unavailable", message: "Screen Time is not in this build", details: nil))
        }
        return
      }
      handle(call, result)
    }
  }

  @available(iOS 16.0, *)
  private static func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "status":
      let approved = AuthorizationCenter.shared.authorizationStatus == .approved
      offMain(result) { status(approved: approved) }
    case "authorize":
      Task { @MainActor in
        do {
          let before = AuthorizationCenter.shared.authorizationStatus == .approved || ChildControls.defaults.bool(forKey: approvedKey)
          try await AuthorizationCenter.shared.requestAuthorization(for: .child)
          if !before { approvedAt = Date() }
          ChildControls.defaults.set(true, forKey: approvedKey)
          result(true)
        } catch let error as FamilyControlsError {
          switch error {
          case .restricted:
            result(FlutterError(code: "managed", message: "\(error)", details: nil))
          case .invalidAccountType:
            result(FlutterError(code: "notChild", message: "\(error)", details: nil))
          case .authorizationCanceled:
            result(FlutterError(code: "denied", message: "\(error)", details: nil))
          default:
            result(FlutterError(code: "unavailable", message: "\(error)", details: nil))
          }
        } catch {
          result(FlutterError(code: "unavailable", message: "\(error)", details: nil))
        }
      }
    case "askPicks", "picksState":
      Task { @MainActor in
        let (code, body) = await send(picksPath, args, post: call.method == "askPicks")
        if code == 200, let state = body?["state"] as? String {
          result(state)
        } else {
          result(FlutterError(code: body?["code"] as? String ?? (code == 0 ? "offline" : "http\(code)"), message: nil, details: nil))
        }
      }
    case "pick":
      let kind = (args["kind"] as? String).flatMap(ChildControls.Pick.init(rawValue:))
      guard kind != nil || args["kind"] as? String == "named" else {
        result(FlutterError(code: "args", message: "kind", details: nil))
        return
      }
      // Only a parent changes the apps: they just approved with their Apple ID here, or said yes on their phone.
      Task { @MainActor in
        if !freshlyApproved {
          let (code, body) = await send(picksPath, args)
          guard code == 200 else {
            result(FlutterError(code: code == 0 ? "offline" : "http\(code)", message: nil, details: nil))
            return
          }
          guard body?["state"] as? String == "Approved" else {
            result(FlutterError(code: "needsApproval", message: nil, details: nil))
            return
          }
        }
        guard let kind else {
          presentNamed { saved in
            guard saved else { return result(false) }
            Task {
              await ChildControls.sync()
              await MainActor.run { result(true) }
            }
          }
          return
        }
        present(kind) { saved in
          guard saved else { return result(false) }
          offMain(result) {
            if kind != .blocked { ChildControls.startMonitoring() }
            ChildControls.apply()
            return true
          }
        }
      }
    case "start":
      ChildControls.start(token: args["token"] as? String, baseUrl: args["baseUrl"] as? String)
      ChildControls.ownTick(first: true)
      Task {
        await ChildControls.sync()
        ChildControls.startMonitoring()
        ChildControls.apply()
        await MainActor.run { result(nil) }
      }
    case "sync":
      Task {
        await ChildControls.sync()
        await MainActor.run { result(nil) }
      }
    case "code":
      let code = args["code"] as? String ?? ""
      let minutes = args["minutes"] as? Int ?? 0
      offMain(result) { ChildControls.addCode(code, minutes: minutes) }
    case "stop":
      offMain(result) {
        ChildControls.stop()
        return nil
      }
    case "used":
      // Read every few seconds while Hally is in front.
      if ChildControls.enabled && UIApplication.shared.applicationState == .active { ChildControls.ownTick() }
      result(ChildControls.enabled ? ChildControls.usedMinutes * 60 : nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// A call as this child device. Status 0 = no answer.
  private static func send(_ path: String, _ args: [String: Any], post: Bool = false) async -> (Int, [String: Any]?) {
    guard let token = args["token"] as? String, let base = args["baseUrl"] as? String,
          let url = URL(string: base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else { return (0, nil) }
    var request = URLRequest(url: url, timeoutInterval: 15)
    request.setValue(token, forHTTPHeaderField: "X-Hally-Child")
    request.setValue("ios", forHTTPHeaderField: "X-Hally-Platform")
    if post {
      request.httpMethod = "POST"
      request.setValue(UUID().uuidString, forHTTPHeaderField: "Idempotency-Key")
    }
    guard let (data, response) = try? await URLSession.shared.data(for: request) else { return (0, nil) }
    return ((response as? HTTPURLResponse)?.statusCode ?? 0, (try? JSONSerialization.jsonObject(with: data)) as? [String: Any])
  }

  @available(iOS 16.0, *)
  private static func status(approved: Bool) -> [String: Any] {
    func count(_ p: ChildControls.Pick) -> Int {
      let s = ChildControls.selection(p)
      return s.applicationTokens.count + s.categoryTokens.count + s.webDomainTokens.count
    }
    if approved { ChildControls.defaults.set(true, forKey: approvedKey) }
    return [
      "supported": true,
      "ios": true,
      "authorized": approved,
      "running": ChildControls.enabled,
      "free": count(.free),
      "blocked": count(.blocked),
      "named": ChildControls.named.count,
      "namedSent": ChildControls.namedSent,
      "state": ChildControls.state,
      "used": ChildControls.usedMinutes,
      "limit": ChildControls.limitMinutes,
    ]
  }

  @available(iOS 16.0, *)
  private static func present(_ kind: ChildControls.Pick, done: @escaping (Bool) -> Void) {
    guard let top = topController() else {
      done(false)
      return
    }
    var host: UIViewController?
    let view = PickerSheet(selection: ChildControls.selection(kind), kind: kind) { picked in
      if let picked { ChildControls.savePick(picked, for: kind) }
      // After the picker is gone, so the next one can open.
      host?.dismiss(animated: true) { done(picked != nil) }
    }
    host = show(view, on: top)
  }

  @available(iOS 16.0, *)
  private static func presentNamed(done: @escaping (Bool) -> Void) {
    guard let top = topController() else {
      done(false)
      return
    }
    var host: UIViewController?
    let view = NamedAppsSheet(apps: ChildControls.named + ChildControls.unnamed) { apps in
      if let apps {
        ChildControls.named = apps.filter { !$0.label.isEmpty }
        ChildControls.unnamed = apps.filter { $0.label.isEmpty }
      }
      host?.dismiss(animated: true) { done(apps != nil) }
    }
    host = show(view, on: top)
  }

  private static func show<V: View>(_ view: V, on top: UIViewController) -> UIViewController {
    let controller = UIHostingController(rootView: view)
    controller.isModalInPresentation = true
    top.present(controller, animated: true)
    return controller
  }

  private static func topController() -> UIViewController? {
    let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first { $0.isKeyWindow } }.first
    var top = window?.rootViewController
    while let next = top?.presentedViewController { top = next }
    return top
  }
}

/// A push about this child's limit or apps (`ChildScreen`, sent with content-available) applies the parents' change
/// while Hally is in the background. Registered before firebase_messaging, which would keep the push to itself.
final class ChildLockPush: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    registrar.addApplicationDelegate(ChildLockPush())
  }

  func application(
    _ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) -> Bool {
    guard #available(iOS 16.0, *), userInfo["kind"] as? String == "ChildScreen", ChildControls.builtIn, ChildControls.enabled else { return false }
    // Keeps the app awake for the two short requests, whoever answers iOS first.
    var work = UIBackgroundTaskIdentifier.invalid
    let end = {
      guard work != .invalid else { return }
      application.endBackgroundTask(work)
      work = .invalid
    }
    work = application.beginBackgroundTask(withName: "hally.childlock", expirationHandler: end)
    Task { @MainActor in
      await ChildControls.sync()
      end()
    }
    return false
  }
}

/// "Telefonda görünecekler": the apps picked on this device, each with a box for the name the parents' phones show. Apple
/// shows the icon and name only here (`Label(token)`) and never gives the text to Hally, so it can't be filled in. Only
/// apps with a name go to the phones; the rest stay in the list for later and keep counting in the total.
@available(iOS 16.0, *)
private struct NamedAppsSheet: View {
  @State private var apps: [ChildControls.NamedApp]
  let finish: ([ChildControls.NamedApp]?) -> Void
  @State private var picking: Bool
  @FocusState private var focused: String?

  private let cherry = Color(red: 0xAD / 255, green: 0x52 / 255, blue: 0x68 / 255)
  private let orange = Color(red: 0xA3 / 255, green: 0x5A / 255, blue: 0x2E / 255)
  private var turkish: Bool { Locale.preferredLanguages.first?.hasPrefix("tr") ?? false }

  /// Typing help: two letters and a tap for the apps children use most.
  private static let common = [
    "Among Us", "Block Blast", "Brawl Stars", "Candy Crush", "Canva", "CapCut", "Clash of Clans", "Clash Royale", "Discord",
    "Disney+", "Duolingo", "EBA", "eFootball", "Facebook", "FaceTime", "FC Mobile", "Fortnite", "Free Fire", "Geometry Dash",
    "Gmail", "Google", "Google Chrome", "Google Classroom", "Hay Day", "Instagram", "Kahoot", "Mesajlar", "Messenger",
    "Minecraft", "Netflix", "Pinterest", "PK XD", "Pokémon GO", "PUBG Mobile", "Roblox", "Royal Match", "Safari", "Snapchat",
    "Spotify", "Stumble Guys", "Subway Surfers", "Telegram", "Temple Run", "TikTok", "Toca Boca World", "TRT Çocuk", "Twitch",
    "WhatsApp", "X", "YouTube", "YouTube Kids", "YouTube Music", "Zoom",
  ]

  /// Starts with every app the parent already picked on this device; Apple's picker opens first only when there is none.
  init(apps named: [ChildControls.NamedApp], finish: @escaping ([ChildControls.NamedApp]?) -> Void) {
    let picked = ChildControls.Pick.allCases.reduce(into: Set<ApplicationToken>()) {
      $0.formUnion(ChildControls.selection($1).applicationTokens)
    }
    let all = Self.adding(picked, to: named)
    _apps = State(initialValue: all)
    _picking = State(initialValue: all.isEmpty)
    self.finish = finish
  }

  private static func adding(_ tokens: Set<ApplicationToken>, to apps: [ChildControls.NamedApp]) -> [ChildControls.NamedApp] {
    let known = Set(apps.map(\.token))
    return apps + tokens.subtracting(known).map { token in
      let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
      return ChildControls.NamedApp(id: String(id), label: "", token: token)
    }
  }

  private func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

  /// What Kaydet keeps: every app, so those without a name are still in the list next time.
  private var tidy: [ChildControls.NamedApp] {
    apps.map { app in
      var a = app
      a.label = String(clean(app.label).prefix(80))
      return a
    }
  }

  private func suggestions(for text: String) -> [String] {
    let typed = clean(text)
    guard !typed.isEmpty, !Self.common.contains(typed) else { return [] }
    return Array(Self.common.filter {
      $0.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil
    }.prefix(4))
  }

  /// Apple's picker takes this sheet's place instead of opening over it: since iOS 18.4 the `familyActivityPicker`
  /// modifier also closes the sheet below when the parent taps Done.
  var body: some View {
    if picking {
      PickerSheet(selection: chosen, kind: nil) { picked in
        if let picked {
          // Unticked apps go, unless they have a name (cleared in the list).
          let kept = apps.filter { !clean($0.label).isEmpty || picked.applicationTokens.contains($0.token) }
          apps = Self.adding(picked.applicationTokens, to: kept)
        }
        if picked == nil && apps.isEmpty { finish(nil) } else { picking = false }
      }
    } else {
      names
    }
  }

  private var chosen: FamilyActivitySelection {
    var s = FamilyActivitySelection(includeEntireCategory: true)
    s.applicationTokens = Set(apps.map(\.token))
    return s
  }

  private var names: some View {
    let count = tidy.filter { !$0.label.isEmpty }.count
    let tooMany = count > ChildControls.maxNamed
    return NavigationView {
      List {
        Section {
          ForEach($apps) { $app in row($app) }
          Button {
            picking = true
          } label: {
            Label(turkish ? "Uygulama ekle" : "Add apps", systemImage: "plus.circle.fill").foregroundColor(cherry)
          }
        } header: {
          VStack(alignment: .leading, spacing: 6) {
            Text(turkish
              ? "Telefonunda görmek istediklerinin adını yaz. Boş bıraktıkların listede çıkmaz ama toplam süreye sayılmaya devam eder."
              : "Type a name for the apps you want on your phone. Those left empty don't show there but still count in the total.")
              .foregroundColor(.secondary)
            Text(tooMany
              ? (turkish ? "En fazla \(ChildControls.maxNamed) uygulama olabilir, \(count - ChildControls.maxNamed) adı sil."
                : "At most \(ChildControls.maxNamed) apps: clear \(count - ChildControls.maxNamed) names.")
              : (turkish ? "Adı yazılan: \(count) / \(ChildControls.maxNamed)" : "Named: \(count) / \(ChildControls.maxNamed)"))
              .foregroundColor(tooMany ? orange : .secondary)
          }
          .font(.footnote)
          .textCase(nil)
          .padding(.bottom, 6)
        }
      }
      .navigationTitle(turkish ? "Telefonda görünecekler" : "Shown on your phone")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(turkish ? "Vazgeç" : "Cancel") { finish(nil) }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(turkish ? "Kaydet" : "Save") { finish(tidy) }
            .foregroundColor(tooMany ? .secondary : cherry)
            .disabled(tooMany)
        }
      }
    }
    .navigationViewStyle(.stack)
  }

  private func row(_ app: Binding<ChildControls.NamedApp>) -> some View {
    HStack(spacing: 12) {
      Label(app.wrappedValue.token).labelStyle(.iconOnly)
      VStack(alignment: .leading, spacing: 4) {
        Label(app.wrappedValue.token).labelStyle(.titleOnly).font(.caption).foregroundColor(.secondary)
        TextField(turkish ? "Adını yaz" : "Type its name", text: app.label)
          .submitLabel(.done)
          .focused($focused, equals: app.wrappedValue.id)
        if focused == app.wrappedValue.id {
          HStack(spacing: 8) {
            ForEach(suggestions(for: app.wrappedValue.label), id: \.self) { name in
              Button(name) {
                app.wrappedValue.label = name
                focused = nil
              }
              .buttonStyle(.bordered)
              .tint(cherry)
              .font(.footnote)
              .lineLimit(1)
            }
          }
        }
      }
      if !app.wrappedValue.label.isEmpty {
        Button {
          app.wrappedValue.label = ""
        } label: {
          Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(turkish ? "Adı sil" : "Clear name")
      }
    }
  }
}

/// Apple's FamilyActivityPicker with Hally's title and Vazgeç / Kaydet.
@available(iOS 16.0, *)
private struct PickerSheet: View {
  @State var selection: FamilyActivitySelection
  /// Nil: the first step of [NamedAppsSheet].
  let kind: ChildControls.Pick?
  let finish: (FamilyActivitySelection?) -> Void

  private var turkish: Bool { Locale.preferredLanguages.first?.hasPrefix("tr") ?? false }

  private var title: String {
    switch kind {
    case .counted: return turkish ? "Süreye sayılacaklar" : "Apps that count"
    case .free: return turkish ? "Süre bitince de açık" : "Always open"
    case .blocked: return turkish ? "Her zaman kapalı" : "Always closed"
    case nil: return turkish ? "Telefonda görünecekler" : "Shown on your phone"
    }
  }

  private let orange = Color(red: 0xA3 / 255, green: 0x5A / 255, blue: 0x2E / 255)

  /// Why this pick can't be saved as it is.
  private var warning: String? {
    if kind == .free && ChildControls.tooOpen(selection) {
      return turkish ? "Hepsini seçersen süre bitince hiçbir uygulama kapanmaz. Yalnızca gerekli olanları seç (en fazla \(ChildControls.maxFree))."
        : "If you pick everything, no app closes when the time is up. Pick only what's needed (at most \(ChildControls.maxFree))."
    }
    if kind == .blocked && selection.applicationTokens.count > ChildControls.maxBlocked {
      return turkish ? "En fazla \(ChildControls.maxBlocked) uygulama tek tek kapatılabilir. Daha fazlası için kategoriyi seç."
        : "At most \(ChildControls.maxBlocked) single apps can be closed. Pick the category for more."
    }
    return nil
  }

  private var hint: String {
    switch kind {
    case .counted:
      return turkish ? "Hepsini saymak için her kategorinin yanındaki daireye dokun." : "Tap the circle next to each category to count everything."
    case .free:
      return turkish ? "Hally, Telefon, Mesajlar ve okul uygulamaları gibi." : "Like Hally, Phone, Messages and school apps."
    case .blocked:
      return turkish ? "Örneğin YouTube. Web sitelerini Hally'deki Siteler sayfasından engelle." : "For example YouTube. Block websites on Hally's Sites page."
    case nil:
      return turkish ? "Uygulamaları seç, sonraki adımda adlarını yaz. Tek tek seçmek için kategoriye dokunup aç."
        : "Pick the apps; you type their names next. Tap a category to open it and pick single apps."
    }
  }

  var body: some View {
    NavigationView {
      VStack(spacing: 0) {
        Text(warning ?? hint).font(.footnote).foregroundColor(warning == nil ? .secondary : orange)
          .padding(.horizontal).padding(.vertical, 8)
        FamilyActivityPicker(selection: $selection)
      }
      .navigationTitle(title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(turkish ? "Vazgeç" : "Cancel") { finish(nil) }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(kind == nil ? (turkish ? "Devam" : "Next") : (turkish ? "Kaydet" : "Save")) { finish(selection) }
            .foregroundColor(warning == nil ? Color(red: 0xAD / 255, green: 0x52 / 255, blue: 0x68 / 255) : .secondary)
            .disabled(warning != nil)
        }
      }
    }
    .navigationViewStyle(.stack)
  }
}

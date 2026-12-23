import FamilyControls
import Flutter
import ManagedSettings
import SwiftUI
import UIKit

/// `hally/child_lock` on iPhone/iPad: the same channel as Android's ChildLock.kt, backed by Apple's Screen Time API
/// (see HallyChild/ChildControls.swift). Methods:
/// - `status` → supported, authorized, running, counted/free/blocked (how many apps or categories each pick holds),
///   named (how many apps show on the parents' phones), namedSent (the server has the last saved names)
/// - `authorize` → asks for Screen Time access; on a child account in Family Sharing a parent approves with their
///   Apple ID. Errors: `notChild` (the device isn't signed in with a child account),
///   `managed` (a school's or company's device management forbids it), `denied`, `unavailable`.
/// - `pick` {kind: counted|free|blocked|named, token, baseUrl} → Apple's app picker (`named`: the apps with the names a
///   parent types); true when saved. Only opens within minutes
///   of the first Apple approval on this device, or after a parent said yes on their phone; otherwise `needsApproval`.
/// - `askPicks` {token, baseUrl} → asks the parents' phones for that yes; `picksState` → how it stands. Both return
///   None, Pending, Approved or Refused (`GET`/`POST /api/v1/child/asks/app-picks`), or a FlutterError (`offline`...).
/// - `start` {token, baseUrl}, `stop`, `sync`, `used` (today's counted seconds)
enum ChildLockChannel {
  /// When a parent approved the access for the first time on this installation (kept in memory only).
  private static var approvedAt: Date?
  private static let setupWindow: TimeInterval = 10 * 60
  /// Access was already seen as approved: `requestAuthorization` then returns without asking a parent.
  private static let approvedKey = "child.approvedBefore"

  private static let picksPath = "/api/v1/child/asks/app-picks"

  private static var freshlyApproved: Bool {
    approvedAt.map { Date().timeIntervalSince($0) < setupWindow } ?? false
  }

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "hally/child_lock", binaryMessenger: messenger)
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
      result(status())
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
          if saved {
            if kind != .blocked { ChildControls.startMonitoring() }
            ChildControls.apply()
          }
          result(saved)
        }
      }
    case "start":
      ChildControls.start(token: args["token"] as? String, baseUrl: args["baseUrl"] as? String)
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
    case "stop":
      ChildControls.stop()
      result(nil)
    case "used":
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
  private static func status() -> [String: Any] {
    func count(_ p: ChildControls.Pick) -> Int {
      let s = ChildControls.selection(p)
      return s.applicationTokens.count + s.categoryTokens.count + s.webDomainTokens.count
    }
    let approved = AuthorizationCenter.shared.authorizationStatus == .approved
    if approved { ChildControls.defaults.set(true, forKey: approvedKey) }
    return [
      "supported": true,
      "ios": true,
      "authorized": approved,
      "running": ChildControls.enabled,
      "counted": count(.counted),
      "free": count(.free),
      "blocked": count(.blocked),
      "named": ChildControls.named.count,
      "namedSent": ChildControls.namedSent,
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
    let view = NamedAppsSheet(apps: ChildControls.named) { apps in
      if let apps { ChildControls.named = apps }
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

/// "Telefonda görünecekler": the parent picks apps and types a name for each. Apple shows the icon and name only here, on
/// this device (`Label(token)`), so the typed name is what the parents' phones show.
@available(iOS 16.0, *)
private struct NamedAppsSheet: View {
  @State var apps: [ChildControls.NamedApp]
  let finish: ([ChildControls.NamedApp]?) -> Void
  @State private var picking: Bool
  @State private var tooMany = false
  /// Kaydet was tapped while an app had no name yet.
  @State private var missing = false
  @FocusState private var focused: String?

  private let cherry = Color(red: 0xAD / 255, green: 0x52 / 255, blue: 0x68 / 255)
  private let orange = Color(red: 0xC4 / 255, green: 0x6A / 255, blue: 0x2B / 255)
  private var turkish: Bool { Locale.preferredLanguages.first?.hasPrefix("tr") ?? false }

  init(apps: [ChildControls.NamedApp], finish: @escaping ([ChildControls.NamedApp]?) -> Void) {
    _apps = State(initialValue: apps)
    _picking = State(initialValue: apps.isEmpty)
    self.finish = finish
  }

  private func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

  /// Apple's picker takes this sheet's place instead of opening over it: since iOS 18.4 the `familyActivityPicker`
  /// modifier also closes the sheet below when the parent taps Done, and nothing was saved.
  var body: some View {
    if picking {
      PickerSheet(selection: chosen, kind: nil) { picked in
        if let picked { take(picked.applicationTokens) }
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
    NavigationView {
      List {
        Section {
          ForEach($apps) { $app in
            HStack(spacing: 12) {
              Label(app.token).labelStyle(.iconOnly)
              VStack(alignment: .leading, spacing: 2) {
                Label(app.token).labelStyle(.titleOnly).font(.caption).foregroundColor(.secondary)
                TextField(turkish ? "Telefonda görünecek ad" : "Name on your phone", text: $app.label)
                  .submitLabel(.done)
                  .focused($focused, equals: app.id)
                if missing && clean(app.label).isEmpty {
                  Label(turkish ? "Adını yaz ya da × ile çıkar" : "Type its name or remove it with ×", systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundColor(orange)
                }
              }
              Button {
                apps.removeAll { $0.id == app.id }
              } label: {
                Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
              }
              .buttonStyle(.borderless)
              .accessibilityLabel(turkish ? "Listeden çıkar" : "Remove")
            }
          }
          Button {
            picking = true
          } label: {
            Label(turkish ? "Uygulama seç" : "Choose apps", systemImage: "plus.circle.fill").foregroundColor(cherry)
          }
        } footer: {
          Text(tooMany
            ? (turkish ? "En fazla \(ChildControls.maxNamed) uygulama eklenebilir." : "Up to \(ChildControls.maxNamed) apps.")
            : (turkish ? "Apple uygulama adlarını Hally'ye vermiyor. Üstteki gri adı kutuya yaz; telefonunda o ad ve süresi görünür."
              : "Apple doesn't give Hally app names. Type the grey name into the box; your phone shows that name and its time."))
        }
      }
      .navigationTitle(turkish ? "Telefonda görünecekler" : "Shown on your phone")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(turkish ? "Vazgeç" : "Cancel") { finish(nil) }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(turkish ? "Kaydet" : "Save") {
            // A greyed-out button didn't say why nothing was saved.
            if let blank = apps.first(where: { clean($0.label).isEmpty }) {
              missing = true
              focused = blank.id
              return
            }
            finish(apps.map { app in
              var a = app
              a.label = String(clean(app.label).prefix(80))
              return a
            })
          }
          .foregroundColor(cherry)
        }
      }
    }
    .navigationViewStyle(.stack)
  }

  /// Keeps the names of the apps still chosen and adds the new ones without a name.
  private func take(_ tokens: Set<ApplicationToken>) {
    var next = apps.filter { tokens.contains($0.token) }
    for token in tokens where !next.contains(where: { $0.token == token }) {
      let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
      next.append(ChildControls.NamedApp(id: String(id), label: "", token: token))
    }
    tooMany = next.count > ChildControls.maxNamed
    apps = Array(next.prefix(ChildControls.maxNamed))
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
        Text(hint).font(.footnote).foregroundColor(.secondary).padding(.horizontal).padding(.vertical, 8)
        FamilyActivityPicker(selection: $selection)
      }
      .navigationTitle(title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(turkish ? "Vazgeç" : "Cancel") { finish(nil) }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(kind == nil ? (turkish ? "Devam" : "Next") : (turkish ? "Kaydet" : "Save")) { finish(selection) }.foregroundColor(Color(red: 0xAD / 255, green: 0x52 / 255, blue: 0x68 / 255))
        }
      }
    }
    .navigationViewStyle(.stack)
  }
}

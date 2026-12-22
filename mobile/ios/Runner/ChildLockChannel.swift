import FamilyControls
import Flutter
import SwiftUI
import UIKit

/// `hally/child_lock` on iPhone/iPad: the same channel as Android's ChildLock.kt, backed by Apple's Screen Time API
/// (see HallyChild/ChildControls.swift). Methods:
/// - `status` → supported, authorized, running, counted/free/blocked (how many apps or categories each pick holds)
/// - `authorize` → asks for Screen Time access; on a child account in Family Sharing a parent approves with their
///   Apple ID. Errors: `notChild` (the device isn't signed in with a child account),
///   `managed` (a school's or company's device management forbids it), `denied`, `unavailable`.
/// - `pick` {kind: counted|free|blocked, pin, token, baseUrl} → checks the parents' PIN (`POST /api/v1/child/pin-check`),
///   then Apple's app picker; true when saved. A wrong PIN is a FlutterError with the server's code
///   (`child.exit_pin_wrong` with details = tries left, `child.exit_blocked`, `child.exit_no_pin`).
/// - `canCreatePin` {token, baseUrl} → true when a parent approved the access in the last minutes and the family has no
///   PIN yet: only then may the first PIN be made on this device (a child must not be able to set their own).
/// - `createPin` {pin, token, baseUrl} → saves that first PIN; errors like `pick`, or `needsApproval`.
/// - `start` {token, baseUrl}, `stop`, `sync`, `used` (today's counted seconds)
enum ChildLockChannel {
  /// When a parent approved the access for the first time on this installation (kept in memory only).
  private static var approvedAt: Date?
  private static let pinWindow: TimeInterval = 10 * 60
  /// Access was already seen as approved: `requestAuthorization` then returns without asking a parent.
  private static let approvedKey = "child.approvedBefore"

  private static var freshlyApproved: Bool {
    approvedAt.map { Date().timeIntervalSince($0) < pinWindow } ?? false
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
    case "canCreatePin":
      guard freshlyApproved else {
        result(false)
        return
      }
      Task { @MainActor in
        let (code, body) = await send("/api/v1/child/pin", args)
        result(code == 200 && body?["isSet"] as? Bool == false)
      }
    case "createPin":
      guard freshlyApproved else {
        result(FlutterError(code: "needsApproval", message: nil, details: nil))
        return
      }
      Task { @MainActor in
        let refusal = await postPin("/api/v1/child/pin", args)
        if refusal == nil { approvedAt = nil }
        result(refusal)
      }
    case "pick":
      guard let kind = (args["kind"] as? String).flatMap(ChildControls.Pick.init(rawValue:)) else {
        result(FlutterError(code: "args", message: "kind", details: nil))
        return
      }
      // Only a parent changes the apps: the family's exit PIN is checked by the server first.
      Task { @MainActor in
        if let refusal = await postPin("/api/v1/child/pin-check", args) {
          result(refusal)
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
      ChildControls.token = args["token"] as? String
      ChildControls.baseUrl = args["baseUrl"] as? String
      ChildControls.enabled = true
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

  /// Sends the typed PIN to `path`; nil when the server accepted it, otherwise the error to return.
  private static func postPin(_ path: String, _ args: [String: Any]) async -> FlutterError? {
    guard let pin = args["pin"] as? String else { return FlutterError(code: "args", message: "pin", details: nil) }
    let (code, body) = await send(path, args, body: ["pin": pin])
    if (200..<300).contains(code) { return nil }
    return FlutterError(code: body?["code"] as? String ?? (code == 0 ? "offline" : "http\(code)"), message: nil, details: body?["triesLeft"])
  }

  /// A call as this child device (GET without a body, otherwise POST). Status 0 = no answer.
  private static func send(_ path: String, _ args: [String: Any], body: [String: Any]? = nil) async -> (Int, [String: Any]?) {
    guard let token = args["token"] as? String, let base = args["baseUrl"] as? String,
          let url = URL(string: base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else { return (0, nil) }
    var request = URLRequest(url: url, timeoutInterval: 15)
    request.setValue(token, forHTTPHeaderField: "X-Hally-Child")
    request.setValue("ios", forHTTPHeaderField: "X-Hally-Platform")
    if let body {
      request.httpMethod = "POST"
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.setValue(UUID().uuidString, forHTTPHeaderField: "Idempotency-Key")
      request.httpBody = try? JSONSerialization.data(withJSONObject: body)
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
      if let picked { ChildControls.save(picked, for: kind) }
      // After the picker is gone, so the next one can open.
      host?.dismiss(animated: true) { done(picked != nil) }
    }
    let controller = UIHostingController(rootView: view)
    controller.isModalInPresentation = true
    host = controller
    top.present(controller, animated: true)
  }

  private static func topController() -> UIViewController? {
    let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first { $0.isKeyWindow } }.first
    var top = window?.rootViewController
    while let next = top?.presentedViewController { top = next }
    return top
  }
}

/// Apple's FamilyActivityPicker with Hally's title and Vazgeç / Kaydet.
@available(iOS 16.0, *)
private struct PickerSheet: View {
  @State var selection: FamilyActivitySelection
  let kind: ChildControls.Pick
  let finish: (FamilyActivitySelection?) -> Void

  private var turkish: Bool { Locale.preferredLanguages.first?.hasPrefix("tr") ?? false }

  private var title: String {
    switch kind {
    case .counted: return turkish ? "Süreye sayılacaklar" : "Apps that count"
    case .free: return turkish ? "Süre bitince de açık" : "Always open"
    case .blocked: return turkish ? "Her zaman kapalı" : "Always closed"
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
          Button(turkish ? "Kaydet" : "Save") { finish(selection) }.foregroundColor(Color(red: 0xAD / 255, green: 0x52 / 255, blue: 0x68 / 255))
        }
      }
    }
    .navigationViewStyle(.stack)
  }
}

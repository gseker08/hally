import AVFoundation
import CallKit
import Flutter
import PushKit
import UIKit

/// Family calls on the iPhone's own call screen (CallKit), rung by VoIP pushes (PushKit), so a call rings like a
/// phone call also when Hally is closed or the phone is locked. The server sends the VoIP push straight to Apple
/// (backend VoipPush.cs); "the call ended" still comes as a normal push, because iOS requires every VoIP push to show
/// a new call.
///
/// Dart talks to it on `app.hally/callkit` (lib/features/calls/callkit.dart): `ready` (returns the VoIP token and
/// delivers what happened before Dart was running), `token`, `end`. Native → Dart: `event` with `action` = token,
/// incoming, accept, decline or hangup.
///
/// When the app was closed, iOS starts it in the background for the push, without the Flutter screen: Reddet then
/// runs in the background engine (BackgroundDart, `hally://call/decline`), and after Kabul et the call is joined as
/// soon as Hally opens (the Hally button on the call screen).
final class CallKitBridge: NSObject, FlutterPlugin, PKPushRegistryDelegate, CXProviderDelegate {
  static let shared = CallKitBridge()

  /// As long as a call rings on the server (CallInfo.ringFor in Dart, 45 s).
  private static let ringSeconds: TimeInterval = 45

  /// Answered while Hally was closed: how long the call screen waits for Hally to be opened before giving up.
  private static let openSeconds: TimeInterval = 60

  private let provider: CXProvider
  private var registry: PKPushRegistry?
  private var channel: FlutterMethodChannel?
  private var dartReady = false
  private var pending: [[String: Any]] = []
  private var voipToken: String?

  /// Calls on the CallKit screen: what Dart needs to join or decline them (callId, familyId, video...).
  private var calls: [UUID: [String: Any]] = [:]
  private var answered: Set<UUID> = []
  private var timers: [UUID: DispatchWorkItem] = [:]

  override init() {
    let config = CXProviderConfiguration()
    config.supportsVideo = true
    config.maximumCallGroups = 1
    config.maximumCallsPerCallGroup = 1
    config.supportedHandleTypes = [.generic]
    config.includesCallsInRecents = false
    provider = CXProvider(configuration: config)
    super.init()
    provider.setDelegate(self, queue: nil)
  }

  /// At app start (also a start in the background for a VoIP push): asks iOS for the VoIP token. A push that
  /// started the app is delivered right after this.
  func start() {
    guard registry == nil else { return }
    let r = PKPushRegistry(queue: .main)
    r.delegate = self
    r.desiredPushTypes = [.voIP]
    registry = r
  }

  /// The Flutter screen's engine is up (AppDelegate.didInitializeImplicitFlutterEngine, before the other plugins, so
  /// this sees "call ended" pushes before firebase_messaging takes them).
  static func register(with registrar: FlutterPluginRegistrar) {
    shared.register(with: registrar.messenger())
    registrar.addApplicationDelegate(shared)
  }

  func register(with messenger: FlutterBinaryMessenger) {
    dartReady = false
    let ch = FlutterMethodChannel(name: "app.hally/callkit", binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      let callId = (call.arguments as? [String: Any])?["callId"] as? String
      switch call.method {
      case "ready":
        self.dartReady = true
        let queued = self.pending
        self.pending.removeAll()
        for event in queued {
          self.channel?.invokeMethod("event", arguments: event)
        }
        // Dart took over a call answered while Hally was closed: it joins it now.
        for uuid in self.answered {
          self.timers.removeValue(forKey: uuid)?.cancel()
        }
        result(self.voipToken)
      case "token":
        result(self.voipToken)
      case "end":
        if let id = callId, let uuid = UUID(uuidString: id) {
          self.end(uuid, reason: .remoteEnded)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    channel = ch
  }

  private func emit(_ event: [String: Any]) {
    if dartReady, let channel {
      channel.invokeMethod("event", arguments: event)
    } else if event["action"] as? String != "token" {
      pending.append(event)
    }
  }

  private func event(_ action: String, _ uuid: UUID) -> [String: Any] {
    var e = calls[uuid] ?? [:]
    e["action"] = action
    e["callId"] = e["callId"] ?? uuid.uuidString.lowercased()
    return e
  }

  /// Takes a call off the call screen (it ended elsewhere, was answered in the app, or rang out).
  private func end(_ uuid: UUID, reason: CXCallEndedReason) {
    timers.removeValue(forKey: uuid)?.cancel()
    answered.remove(uuid)
    guard calls.removeValue(forKey: uuid) != nil else { return }
    provider.reportCall(with: uuid, endedAt: nil, reason: reason)
  }

  /// Reddet (or Kabul et, then hang up) while the Flutter screen is not running: the background engine tells the
  /// server, signed in as this phone's adult or child.
  private func declineInBackground(_ data: [String: Any]) {
    guard let family = data["familyId"] as? String, let call = data["callId"] as? String else { return }
    var c = URLComponents()
    c.scheme = "hally"
    c.host = "call"
    c.path = "/decline"
    c.queryItems = [URLQueryItem(name: "family", value: family), URLQueryItem(name: "call", value: call)]
    guard let url = c.url else { return }
    Task { @MainActor in
      _ = await BackgroundDart.shared.run(url)
    }
  }

  // MARK: Normal pushes

  /// "The call ended" / "missed call" pushes (background or with content-available): stop ringing at once, also
  /// when Hally runs only in the background for the call screen. Returns false so the other plugins get it too.
  func application(
    _ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) -> Bool {
    if let kind = userInfo["kind"] as? String, kind == "CallEnded" || kind == "CallMissed",
      let id = userInfo["callId"] as? String, let uuid = UUID(uuidString: id)
    {
      end(uuid, reason: kind == "CallMissed" ? .unanswered : .remoteEnded)
    }
    return false
  }

  // MARK: PushKit

  func pushRegistry(_ registry: PKPushRegistry, didUpdate credentials: PKPushCredentials, for type: PKPushType) {
    let token = credentials.token.map { String(format: "%02x", $0) }.joined()
    voipToken = token
    emit(["action": "token", "token": token])
  }

  func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
    voipToken = nil
    emit(["action": "token", "token": NSNull()])
  }

  func pushRegistry(
    _ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload, for type: PKPushType,
    completion: @escaping () -> Void
  ) {
    let info = payload.dictionaryPayload
    let id = info["callId"] as? String
    let uuid = id.flatMap(UUID.init(uuidString:)) ?? UUID()
    let title = (info["title"] as? String) ?? (info["callerName"] as? String) ?? "Hally"
    let update = CXCallUpdate()
    update.remoteHandle = CXHandle(type: .generic, value: title)
    update.localizedCallerName = title
    update.hasVideo = (info["video"] as? String) == "1"
    update.supportsHolding = false
    update.supportsGrouping = false
    update.supportsUngrouping = false
    update.supportsDTMF = false

    // iOS stops delivering VoIP pushes to an app that does not show a call for each one, so this always reports one.
    provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] error in
      defer { completion() }
      guard let self, error == nil else { return }  // already ringing, or silenced by Focus
      guard id != nil, info["kind"] as? String == "CallIncoming", info["familyId"] is String else {
        self.provider.reportCall(with: uuid, endedAt: nil, reason: .failed)
        return
      }
      var data: [String: Any] = [:]
      for key in ["callId", "familyId", "callKind", "callerName", "callerIdentity", "video", "title"] {
        if let value = info[key] {
          data[key] = value
        }
      }
      self.calls[uuid] = data
      let timeout = DispatchWorkItem { [weak self] in
        guard let self, self.calls[uuid] != nil, !self.answered.contains(uuid) else { return }
        self.end(uuid, reason: .unanswered)
      }
      self.timers[uuid] = timeout
      DispatchQueue.main.asyncAfter(deadline: .now() + Self.ringSeconds, execute: timeout)
      self.emit(self.event("incoming", uuid))
    }
  }

  // MARK: CallKit

  func providerDidReset(_ provider: CXProvider) {
    timers.values.forEach { $0.cancel() }
    timers.removeAll()
    calls.removeAll()
    answered.removeAll()
  }

  func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
    let uuid = action.callUUID
    guard calls[uuid] != nil else {
      action.fail()
      return
    }
    answered.insert(uuid)
    timers.removeValue(forKey: uuid)?.cancel()
    if !dartReady {
      // Hally is closed: the call is joined when it opens. Nobody opened it: hang up and tell the caller.
      let giveUp = DispatchWorkItem { [weak self] in
        guard let self, let data = self.calls[uuid], !self.dartReady else { return }
        self.declineInBackground(data)
        self.end(uuid, reason: .failed)
      }
      timers[uuid] = giveUp
      DispatchQueue.main.asyncAfter(deadline: .now() + Self.openSeconds, execute: giveUp)
    }
    emit(event("accept", uuid))
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
    let uuid = action.callUUID
    timers.removeValue(forKey: uuid)?.cancel()
    if let data = calls.removeValue(forKey: uuid) {
      let wasAnswered = answered.remove(uuid) != nil
      if dartReady {
        var e = data
        e["action"] = wasAnswered ? "hangup" : "decline"
        emit(e)
      } else {
        pending.removeAll { ($0["callId"] as? String) == (data["callId"] as? String) }
        declineInBackground(data)
      }
    }
    action.fulfill()
  }

  func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {}

  func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {}
}

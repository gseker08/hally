import Flutter
import GoogleMaps
import UIKit
import Vision
import UserNotifications
import flutter_local_notifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Notification taps and buttons reach the plugins (and handleMedicationAction below) through this delegate.
    UNUserNotificationCenter.current().delegate = self
    // Family map. An empty key still lets the app start; the map then draws blank.
    GMSServices.provideAPIKey(Bundle.main.object(forInfoDictionaryKey: "HallyMapsApiKey") as? String ?? "")
    // Durdur on a widget or Live Activity: stop the timer through Dart, then end the activity and redraw widgets.
    HallyIntentBridge.run = { url in
      _ = await BackgroundDart.shared.run(url)
      await LiveActivities.syncWithWidgetData()
    }
    // Calls ring on the iPhone's call screen (CallKit) through VoIP pushes, also when Hally is closed.
    CallKitBridge.shared.start()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // Buttons on the app's own notifications (Verdim while the app was open) run Dart in a separate isolate.
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    // First, so "call ended" pushes reach the iPhone call screen before firebase_messaging takes them.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HallyCallKit") {
      CallKitBridge.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HallyChildLockPush") {
      ChildLockPush.register(with: registrar)
    }
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HallyLiveActivities") {
      LiveActivities.register(with: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HallyTextReader") {
      TextReader.register(with: registrar.messenger())
    }
    // Child mode on iPad/iPhone: screen time lock, app blocking and site filter (Apple's Screen Time API).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HallyChildLock") {
      ChildLockChannel.register(with: registrar.messenger())
    }
  }

  /// "Verdim" on the medication reminder push (category `hally.med`, see PushSender.cs). The push comes from the
  /// server, not from flutter_local_notifications, so the app handles its button itself: Dart records the dose in
  /// the background; if it was not saved, a notice says why.
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let info = response.notification.request.content.userInfo
    if response.actionIdentifier == "ask.yes" || response.actionIdentifier == "ask.no" {
      handleAskAction(center, response: response, withCompletionHandler: completionHandler)
      return
    }
    if response.actionIdentifier == "study.continue" || response.actionIdentifier == "study.finish" {
      handleStudyAction(center, response: response, withCompletionHandler: completionHandler)
      return
    }
    guard response.actionIdentifier == "med.given", let family = info["familyId"] as? String,
      let medication = info["medicationId"] as? String
    else {
      super.userNotificationCenter(center, didReceive: response, withCompletionHandler: completionHandler)
      return
    }
    var c = URLComponents()
    c.scheme = "hally"
    c.host = "med"
    c.path = "/given"
    c.queryItems = [URLQueryItem(name: "family", value: family), URLQueryItem(name: "med", value: medication)]
    let identifier = response.notification.request.identifier
    Task { @MainActor in
      let notice = await BackgroundDart.shared.run(c.url!)
      center.removeDeliveredNotifications(withIdentifiers: [identifier])
      if let notice {
        let content = UNMutableNotificationContent()
        content.title = notice["title"] ?? ""
        content.body = notice["body"] ?? ""
        try? await center.add(UNNotificationRequest(identifier: "med-notice-\(medication)", content: content, trigger: nil))
      }
      completionHandler()
    }
  }

  /// Evet / Hayır on a child's request push (category `hally.ask`, see PushSender.cs): Dart answers in the
  /// background; if the other parent was faster, a notice says so.
  private func handleAskAction(
    _ center: UNUserNotificationCenter,
    response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let info = response.notification.request.content.userInfo
    guard let family = info["familyId"] as? String, let ask = info["askId"] as? String else {
      completionHandler()
      return
    }
    var c = URLComponents()
    c.scheme = "hally"
    c.host = "ask"
    c.path = "/answer"
    c.queryItems = [
      URLQueryItem(name: "family", value: family), URLQueryItem(name: "ask", value: ask),
      URLQueryItem(name: "yes", value: response.actionIdentifier == "ask.yes" ? "1" : "0"),
    ]
    let identifier = response.notification.request.identifier
    Task { @MainActor in
      let notice = await BackgroundDart.shared.run(c.url!)
      center.removeDeliveredNotifications(withIdentifiers: [identifier])
      if let notice {
        let content = UNMutableNotificationContent()
        content.title = notice["title"] ?? ""
        content.body = notice["body"] ?? ""
        try? await center.add(UNNotificationRequest(identifier: "ask-notice-\(ask)", content: content, trigger: nil))
      }
      completionHandler()
    }
  }

  /// Devam ediyor / Bitir on "Hâlâ okuyor mu?" (category `hally.study`, see PushSender.cs): Dart answers in the
  /// background; if it did not go through, a notice says why.
  private func handleStudyAction(
    _ center: UNUserNotificationCenter,
    response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let info = response.notification.request.content.userInfo
    guard let family = info["familyId"] as? String, let child = info["studyChildId"] as? String else {
      completionHandler()
      return
    }
    var c = URLComponents()
    c.scheme = "hally"
    c.host = "study"
    c.path = response.actionIdentifier == "study.finish" ? "/finish" : "/continue"
    c.queryItems = [URLQueryItem(name: "family", value: family), URLQueryItem(name: "child", value: child)]
    let identifier = response.notification.request.identifier
    Task { @MainActor in
      let notice = await BackgroundDart.shared.run(c.url!)
      center.removeDeliveredNotifications(withIdentifiers: [identifier])
      await LiveActivities.syncWithWidgetData()
      if let notice {
        let content = UNMutableNotificationContent()
        content.title = notice["title"] ?? ""
        content.body = notice["body"] ?? ""
        try? await center.add(UNNotificationRequest(identifier: "study-notice-\(child)", content: content, trigger: nil))
      }
      completionHandler()
    }
  }
}


/// `hally/text_reader`: reads the text of a photo on the iPhone (Vision), for the vaccine card and test results. The
/// photo never leaves the phone; Dart gets the lines with their boxes (pixels, top-left origin) and parses them.
enum TextReader {
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "hally/text_reader", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "read", let args = call.arguments as? [String: Any], let path = args["path"] as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        let lines = read(path)
        DispatchQueue.main.async {
          if let lines { result(lines) } else { result(FlutterError(code: "unreadable", message: nil, details: nil)) }
        }
      }
    }
  }

  static func read(_ path: String) -> [[String: Any]]? {
    guard let image = UIImage(contentsOfFile: path), let cg = image.cgImage else { return nil }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    let wanted = ["tr-TR", "en-US"]
    if let supported = try? request.supportedRecognitionLanguages() {
      let langs = wanted.filter { supported.contains($0) }
      if !langs.isEmpty { request.recognitionLanguages = langs }
    }
    let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation(image.imageOrientation), options: [:])
    do { try handler.perform([request]) } catch { return nil }
    let upright = [.left, .leftMirrored, .right, .rightMirrored].contains(image.imageOrientation)
    let w = Double(upright ? cg.height : cg.width)
    let h = Double(upright ? cg.width : cg.height)
    return (request.results ?? []).compactMap { o in
      guard let text = o.topCandidates(1).first?.string else { return nil }
      let b = o.boundingBox
      return [
        "text": text,
        "left": Int(b.minX * w), "right": Int(b.maxX * w),
        "top": Int((1 - b.maxY) * h), "bottom": Int((1 - b.minY) * h),
      ]
    }
  }

  private static func orientation(_ o: UIImage.Orientation) -> CGImagePropertyOrientation {
    switch o {
    case .up: return .up
    case .down: return .down
    case .left: return .left
    case .right: return .right
    case .upMirrored: return .upMirrored
    case .downMirrored: return .downMirrored
    case .leftMirrored: return .leftMirrored
    case .rightMirrored: return .rightMirrored
    @unknown default: return .up
    }
  }
}

import Flutter
import GoogleMaps
import UIKit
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
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HallyLiveActivities") {
      LiveActivities.register(with: registrar.messenger())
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

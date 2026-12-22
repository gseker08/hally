import ManagedSettings
import ManagedSettingsUI
import UIKit

/// The page iOS shows over a closed app: "Süren doldu" when today's time is up (or at bedtime), "Bu uygulama kapalı"
/// for an app the parents always close. Apple draws it; Hally only sets the colours, icon and words.
class HallyShieldConfiguration: ShieldConfigurationDataSource {
    private static let cherry = UIColor(red: 0xAD / 255, green: 0x52 / 255, blue: 0x68 / 255, alpha: 1)
    private static let ink = UIColor(red: 0x37 / 255, green: 0x4B / 255, blue: 0x45 / 255, alpha: 1)
    private static let cream = UIColor(red: 0xF8 / 255, green: 0xF4 / 255, blue: 0xEF / 255, alpha: 1)

    private var turkish: Bool { Locale.preferredLanguages.first?.hasPrefix("tr") ?? false }

    override func configuration(shielding application: Application) -> ShieldConfiguration {
        page(alwaysClosed: application.token.map { isBlocked($0) } ?? false)
    }

    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration {
        page(alwaysClosed: application.token.map { isBlocked($0) } ?? false)
    }

    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration {
        page(alwaysClosed: false)
    }

    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration {
        page(alwaysClosed: false)
    }

    private func isBlocked(_ token: ApplicationToken) -> Bool {
        guard #available(iOS 16.0, *) else { return false }
        return ChildControls.selection(.blocked).applicationTokens.contains(token)
    }

    private func page(alwaysClosed: Bool) -> ShieldConfiguration {
        let bedtime: Bool
        if #available(iOS 16.0, *) { bedtime = ChildControls.bedtime } else { bedtime = false }
        let title: String
        let subtitle: String
        if alwaysClosed {
            title = turkish ? "Bu uygulama kapalı" : "This app is closed"
            subtitle = turkish ? "Annen ya da baban bu uygulamayı kapattı. Açılmasını Hally'den isteyebilirsin."
                : "Your parents closed this app. You can ask for it in Hally."
        } else if bedtime {
            title = turkish ? "Uyku vakti" : "Bedtime"
            subtitle = turkish ? "Yarın görüşürüz. İyi geceler!" : "See you tomorrow. Good night!"
        } else {
            title = turkish ? "Süren doldu" : "Time is up"
            subtitle = turkish ? "Bugünkü ekran süren bitti. Ek süre için Hally'yi aç."
                : "Today's screen time is over. Open Hally to ask for more."
        }
        return ShieldConfiguration(
            backgroundBlurStyle: .systemUltraThinMaterialLight,
            backgroundColor: Self.cream,
            icon: UIImage(named: "ShieldCherry"),
            title: ShieldConfiguration.Label(text: title, color: Self.ink),
            subtitle: ShieldConfiguration.Label(text: subtitle, color: Self.ink),
            primaryButtonLabel: ShieldConfiguration.Label(text: turkish ? "Tamam" : "OK", color: .white),
            primaryButtonBackgroundColor: Self.cherry
        )
    }
}

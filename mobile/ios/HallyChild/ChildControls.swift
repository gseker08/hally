import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings

/// The child iPad/iPhone's screen time lock, app blocking and site filter (Apple's Screen Time API). Shared by the app
/// (method channel `hally/child_lock`, see ChildLockChannel.swift), the HallyActivity extension (counts the minutes and
/// locks at the limit while Hally is closed) and the HallyShield extension (the "time is up" page).
///
/// Everything lives in the app group, so the extensions see what the app last heard from the server:
/// - the parents' daily limit, bedtime and "locked" from `POST /api/v1/child/screen`,
/// - the site rules from `GET /api/v1/child/apps`,
/// - three app selections a parent made on this device in Apple's picker (tokens only, Hally never sees app names):
///   apps that count, apps that stay open when the time is up, apps that are always closed.
@available(iOS 16.0, *)
enum ChildControls {
    static let group = "group.app.hally"
    static let store = ManagedSettingsStore(named: ManagedSettingsStore.Name("hally.child"))
    static let activity = DeviceActivityName("hally.daily")
    /// Minutes between two "used so far" events; the ring on the child's screen moves in these steps.
    static let step = 5
    /// Events up to this many minutes a day (Apple keeps the number of events per schedule small).
    static let countUpTo = 8 * 60
    /// Apple's limit for domains in one web filter list.
    static let maxDomains = 50

    enum Pick: String, CaseIterable {
        /// Apps (or whole categories) whose time counts towards the daily limit.
        case counted
        /// Apps that stay open when the time is up (Hally, Phone, school apps...).
        case free
        /// Apps that are always closed.
        case blocked
    }

    static var defaults: UserDefaults { UserDefaults(suiteName: group) ?? .standard }

    /// Whether this build was signed with the Family Controls entitlement (set by mobile/ios/scripts/family_controls.rb).
    static var builtIn: Bool { Bundle.main.object(forInfoDictionaryKey: "HallyFamilyControls") as? Bool ?? false }

    // MARK: - Stored state

    static var enabled: Bool {
        get { defaults.bool(forKey: "child.enabled") }
        set { defaults.set(newValue, forKey: "child.enabled") }
    }

    static var token: String? {
        get { defaults.string(forKey: "child.token") }
        set { defaults.set(newValue, forKey: "child.token") }
    }

    static var baseUrl: String? {
        get { defaults.string(forKey: "child.baseUrl") }
        set { defaults.set(newValue, forKey: "child.baseUrl") }
    }

    /// The parents' limit for today in minutes; -1 = no limit.
    static var limitMinutes: Int {
        get { defaults.object(forKey: "child.limit") as? Int ?? -1 }
        set { defaults.set(newValue, forKey: "child.limit") }
    }

    /// The server says the device must be closed now (bedtime, or the parents' own timer counted past the limit).
    static var serverLocked: Bool {
        get { defaults.bool(forKey: "child.locked") }
        set { defaults.set(newValue, forKey: "child.locked") }
    }

    static var bedtime: Bool {
        get { defaults.bool(forKey: "child.bedtime") }
        set { defaults.set(newValue, forKey: "child.bedtime") }
    }

    /// Free plan: the lock days of this week are used up, so the device doesn't close on its own count.
    static var lockPaused: Bool {
        get { defaults.bool(forKey: "child.lockPaused") }
        set { defaults.set(newValue, forKey: "child.lockPaused") }
    }

    /// The limit the daily schedule was last started with (a new limit restarts it).
    static var monitoredLimit: Int {
        get { defaults.object(forKey: "child.monitoredLimit") as? Int ?? Int.min }
        set { defaults.set(newValue, forKey: "child.monitoredLimit") }
    }

    private static func today(_ date: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    /// Minutes counted today in the "counted" apps (in steps of [step]).
    static var usedMinutes: Int {
        defaults.string(forKey: "child.usedDay") == today() ? defaults.integer(forKey: "child.used") : 0
    }

    /// A threshold event fired: today's count is at least `minutes`.
    static func recordUsed(_ minutes: Int) {
        let used = max(usedMinutes, minutes)
        defaults.set(today(), forKey: "child.usedDay")
        defaults.set(used, forKey: "child.used")
    }

    static func startDayIfNew() {
        guard defaults.string(forKey: "child.usedDay") != today() else { return }
        defaults.set(today(), forKey: "child.usedDay")
        defaults.set(0, forKey: "child.used")
        defaults.set(0, forKey: "child.countBase")
        serverLocked = false
    }

    static var timeUp: Bool {
        serverLocked || (!lockPaused && limitMinutes >= 0 && usedMinutes >= limitMinutes)
    }

    // MARK: - App selections (made in Apple's picker on this device)

    static func selection(_ pick: Pick) -> FamilyActivitySelection {
        guard let data = defaults.data(forKey: "child.pick.\(pick.rawValue)"),
              let value = try? JSONDecoder().decode(FamilyActivitySelection.self, from: data) else {
            return FamilyActivitySelection(includeEntireCategory: pick != .blocked)
        }
        return value
    }

    static func save(_ selection: FamilyActivitySelection, for pick: Pick) {
        if let data = try? JSONEncoder().encode(selection) {
            defaults.set(data, forKey: "child.pick.\(pick.rawValue)")
        }
    }

    static func isEmpty(_ s: FamilyActivitySelection) -> Bool {
        s.applicationTokens.isEmpty && s.categoryTokens.isEmpty && s.webDomainTokens.isEmpty
    }

    // MARK: - Site rules (the parents' "Siteler" page)

    struct WebRules: Codable {
        var safe: Bool
        var allowListOnly: Bool
        var blocked: [String]
        var allowed: [String]
    }

    static var web: WebRules? {
        get {
            guard let data = defaults.data(forKey: "child.web") else { return nil }
            return try? JSONDecoder().decode(WebRules.self, from: data)
        }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "child.web") }
    }

    // MARK: - Applying

    /// Puts the current rules on the device. Safe to call any time, from the app or an extension.
    static func apply() {
        guard enabled else {
            store.clearAllSettings()
            return
        }
        // With the parent's Family Sharing approval the child can't delete Hally to get around the lock.
        store.application.denyAppRemoval = true

        let free = selection(.free)
        let blocked = selection(.blocked)
        if timeUp {
            store.shield.applicationCategories = .all(except: free.applicationTokens)
            store.shield.webDomainCategories = .all(except: free.webDomainTokens)
        } else {
            store.shield.applicationCategories = blocked.categoryTokens.isEmpty
                ? nil : .specific(blocked.categoryTokens, except: free.applicationTokens)
            store.shield.webDomainCategories = blocked.categoryTokens.isEmpty ? nil : .specific(blocked.categoryTokens)
        }
        store.shield.applications = blocked.applicationTokens.isEmpty ? nil : blocked.applicationTokens
        store.shield.webDomains = blocked.webDomainTokens.isEmpty ? nil : blocked.webDomainTokens

        store.webContent.blockedByFilter = webPolicy()
    }

    private static func domains(_ list: [String]) -> Set<WebDomain> {
        var seen = Set<String>()
        var out = Set<WebDomain>()
        for raw in list {
            let d = raw.trimmingCharacters(in: .whitespaces).lowercased()
            guard !d.isEmpty, seen.insert(d).inserted, out.count < maxDomains else { continue }
            out.insert(WebDomain(domain: d))
        }
        return out
    }

    private static func webPolicy() -> WebContentSettings.FilterPolicy? {
        guard let web else { return .auto() }
        if web.allowListOnly { return .all(except: domains(web.allowed)) }
        if web.safe { return .auto(domains(web.blocked), except: domains(web.allowed)) }
        return web.blocked.isEmpty ? nil : .specific(domains(web.blocked))
    }

    // MARK: - Counting

    /// (Re)starts the daily schedule whose events tell the HallyActivity extension how many minutes the counted apps
    /// were used. Called when the limit or the counted apps change.
    static func startMonitoring() {
        let center = DeviceActivityCenter()
        center.stopMonitoring([activity])
        guard enabled else { return }
        let counted = selection(.counted)
        guard !isEmpty(counted) else { return }
        startDayIfNew()
        // Hally and the other always-open apps never use up screen time. The picker lists the single apps of a chosen
        // category too (includeEntireCategory), so they can be left out; a category as a whole would count them.
        let apps = counted.applicationTokens.subtracting(selection(.free).applicationTokens)
        let categories = counted.applicationTokens.isEmpty ? counted.categoryTokens : []

        // Before iOS 17.4 a restarted schedule counts from zero again, so its events add to what was already used.
        let base: Int
        if #available(iOS 17.4, *) { base = 0 } else { base = usedMinutes }
        defaults.set(base, forKey: "child.countBase")
        var marks = Set(stride(from: step, through: countUpTo, by: step))
        if limitMinutes > base { marks.insert(limitMinutes - base) }
        var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
        for m in marks {
            let threshold = DateComponents(hour: m / 60, minute: m % 60)
            let event: DeviceActivityEvent
            if #available(iOS 17.4, *) {
                // Counts today's minutes from midnight even when the schedule starts later in the day.
                event = DeviceActivityEvent(applications: apps, categories: categories,
                                            webDomains: counted.webDomainTokens, threshold: threshold, includesPastActivity: true)
            } else {
                event = DeviceActivityEvent(applications: apps, categories: categories,
                                            webDomains: counted.webDomainTokens, threshold: threshold)
            }
            events[DeviceActivityEvent.Name("m\(m)")] = event
        }
        let day = DeviceActivitySchedule(intervalStart: DateComponents(hour: 0, minute: 0),
                                         intervalEnd: DateComponents(hour: 23, minute: 59, second: 59), repeats: true)
        do {
            try center.startMonitoring(activity, during: day, events: events)
            monitoredLimit = limitMinutes
        } catch {
            // The next sync (a minute later while Hally is open) tries again.
            monitoredLimit = Int.min
            NSLog("Hally child lock: counting did not start: \(error)")
        }
    }

    /// Today's minutes when an event fires ("m25" → 25, plus what was used before the schedule was restarted).
    static func usedMinutes(at event: DeviceActivityEvent.Name) -> Int? {
        Int(event.rawValue.dropFirst()).map { $0 + defaults.integer(forKey: "child.countBase") }
    }

    // MARK: - Server

    private static func request(_ path: String, method: String, body: [String: Any]? = nil) -> URLRequest? {
        guard let token, let base = baseUrl, let url = URL(string: base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else {
            return nil
        }
        var r = URLRequest(url: url, timeoutInterval: 10)
        r.httpMethod = method
        r.setValue(token, forHTTPHeaderField: "X-Hally-Child")
        r.setValue("ios", forHTTPHeaderField: "X-Hally-Platform")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.setValue(UUID().uuidString, forHTTPHeaderField: "Idempotency-Key")
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return r
    }

    private static func send(_ request: URLRequest) async -> (Int, [String: Any]?) {
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return (0, nil) }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (code, (try? JSONSerialization.jsonObject(with: data)) as? [String: Any])
    }

    /// Sends today's count, takes the parents' limit, bedtime and site rules, and applies them. Offline the last known
    /// rules stay. A 401 means a parent unpaired this device: everything opens again.
    static func sync() async {
        guard enabled else { return }
        if let r = request("/api/v1/child/screen", method: "POST", body: ["usedSeconds": usedMinutes * 60]) {
            let (code, body) = await send(r)
            if code == 401 {
                stop()
                return
            }
            if code == 200, let body {
                limitMinutes = body["limitMinutes"] as? Int ?? -1
                serverLocked = body["locked"] as? Bool ?? false
                bedtime = body["bedtime"] as? Bool ?? false
                lockPaused = body["lockPaused"] as? Bool ?? false
            }
        }
        if let r = request("/api/v1/child/apps", method: "GET"), case let (200, body?) = await send(r),
           let w = body["web"] as? [String: Any] {
            web = WebRules(safe: w["safe"] as? Bool ?? true, allowListOnly: w["allowListOnly"] as? Bool ?? false,
                           blocked: w["blocked"] as? [String] ?? [], allowed: w["allowed"] as? [String] ?? [])
        }
        if monitoredLimit != limitMinutes { startMonitoring() }
        apply()
    }

    static func stop() {
        enabled = false
        token = nil
        DeviceActivityCenter().stopMonitoring([activity])
        store.clearAllSettings()
    }
}

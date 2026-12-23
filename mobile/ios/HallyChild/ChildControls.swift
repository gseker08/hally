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
///   apps that stay open when the time is up and apps that are always closed (both optional; everything else counts and
///   closes),
/// - the apps a parent named here ([NamedApp]), so their own phone can show the time in each and open or close it.
@available(iOS 16.0, *)
enum ChildControls {
    static let group = "group.app.hally"
    static let store = ManagedSettingsStore(named: ManagedSettingsStore.Name("hally.child"))
    static let activity = DeviceActivityName("hally.daily")
    /// Minutes of use that send an event; the ring on the child's screen moves in these steps.
    private static let countMarks = Array(stride(from: 5, through: 120, by: 5)) + Array(stride(from: 135, through: 480, by: 15))
    /// Always-open apps a parent may pick. Apple takes 50 exceptions; far fewer keeps "everything" from being picked here.
    static let maxFree = 20
    /// Apple's limit for apps in one shield; one more and it closes none of them.
    static let maxBlocked = 50
    /// Apple's limit for domains in one web filter list.
    static let maxDomains = 50

    enum Pick: String, CaseIterable {
        /// Only from older builds, where the apps that count were picked. Everything counts now; the naming list still
        /// starts with these.
        case counted
        /// Apps that stay open when the time is up (Hally, Phone, school apps...).
        case free
        /// Apps that are always closed.
        case blocked
    }

    /// An app a parent picked and typed a name for. `id` is Hally's own; the token only means something on this device.
    struct NamedApp: Codable, Identifiable {
        var id: String
        var label: String
        var token: ApplicationToken
        /// A parent chose the rule here (or the device was paired again) and the server hasn't heard it yet.
        var tellRule = true
    }

    /// As many as the server takes (ChildApp.MaxNamed); each one runs its own schedule and Apple allows 20.
    static let maxNamed = 15
    private static let namedActivityPrefix = "hally.app."
    /// Minutes at which a named app's time moves on the parents' phone.
    private static let namedMarks = [1, 5, 10, 15, 20, 30, 45, 60, 75, 90, 120, 150, 180, 240, 300]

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

    /// The parents' limit for today in minutes as the server last said it; -1 = no limit.
    private static var serverLimit: Int {
        get { defaults.object(forKey: "child.limit") as? Int ?? -1 }
        set { defaults.set(newValue, forKey: "child.limit") }
    }

    /// The limit that counts now: the server's plus the time given with codes it hasn't heard of yet; -1 = no limit.
    static var limitMinutes: Int { serverLimit < 0 ? -1 : serverLimit + codeMinutes }

    /// Minutes added today by codes typed without internet.
    private static var codeMinutes: Int {
        defaults.string(forKey: "child.codeDay") == today() ? defaults.integer(forKey: "child.codeMinutes") : 0
    }

    /// Codes typed without internet that the server hasn't heard of: `code` and the counted seconds at that moment.
    private static var codes: [[String: Any]] {
        get { defaults.array(forKey: "child.codes") as? [[String: Any]] ?? [] }
        set { defaults.set(newValue, forKey: "child.codes") }
    }

    /// The app checked a parent's code (offline_code.dart): the child gets [minutes] from now on. The next [sync] that
    /// reaches the server reports the code, and the server's limit then includes the time. False without a limit or at night.
    static func addCode(_ code: String, minutes: Int) -> Bool {
        startDayIfNew()
        guard enabled, serverLimit >= 0, minutes > 0, !(bedtime && serverLocked) else { return false }
        let used = usedMinutes
        let extra = max(limitMinutes, used) + minutes - serverLimit
        defaults.set(today(), forKey: "child.codeDay")
        defaults.set(extra, forKey: "child.codeMinutes")
        codes.append(["code": code, "usedSeconds": used * 60])
        serverLocked = false
        startMonitoring()
        apply()
        return true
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
        get { defaults.object(forKey: "child.monitoredLimit2") as? Int ?? Int.min }
        set { defaults.set(newValue, forKey: "child.monitoredLimit2") }
    }

    private static func today(_ date: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    /// Minutes counted today (they move with the events, see [countMarks]).
    static var usedMinutes: Int {
        defaults.string(forKey: "child.usedDay") == today() ? defaults.integer(forKey: "child.used") : 0
    }

    /// Minutes in the always-open apps today; they don't count.
    static var freeMinutes: Int { defaults.integer(forKey: "child.freeUsed") }

    /// An event of the daily schedule: "m25" = the device was used 25 minutes today, "f10" = 10 of them in the always-open
    /// apps. What counts is the rest without Hally's own time. True when today's count went up.
    static func recordUsed(at event: DeviceActivityEvent.Name) -> Bool {
        guard let mark = Int(event.rawValue.dropFirst()) else { return false }
        startDayIfNew()
        if event.rawValue.hasPrefix("f") {
            defaults.set(max(freeMinutes, mark + defaults.integer(forKey: "child.freeBase")), forKey: "child.freeUsed")
            return false
        }
        let raw = mark + defaults.integer(forKey: "child.countBase")
        defaults.set(max(raw, defaults.integer(forKey: "child.raw")), forKey: "child.raw")
        let used = raw - ownMinutes - freeMinutes
        guard used > usedMinutes else { return false }
        defaults.set(used, forKey: "child.used")
        return true
    }

    static func startDayIfNew() {
        guard defaults.string(forKey: "child.usedDay") != today() else { return }
        defaults.set(today(), forKey: "child.usedDay")
        defaults.set(0, forKey: "child.used")
        for key in ["child.countBase", "child.freeBase", "child.raw", "child.own", "child.freeUsed"] { defaults.set(0, forKey: key) }
        defaults.removeObject(forKey: "child.namedUsed")
        defaults.removeObject(forKey: "child.namedBase")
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

    /// A parent saved a pick on this device: named apps it opened, closed or freed tell the server.
    static func savePick(_ selection: FamilyActivitySelection, for pick: Pick) {
        let before = named.map(rule(of:))
        save(selection, for: pick)
        var apps = named
        for i in apps.indices where rule(of: apps[i]) != before[i] { apps[i].tellRule = true }
        named = apps
    }

    // MARK: - Named apps (the parents' "Uygulamalar" list)

    static var named: [NamedApp] {
        get {
            guard let data = defaults.data(forKey: "child.named") else { return [] }
            return (try? JSONDecoder().decode([NamedApp].self, from: data)) ?? []
        }
        set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: "child.named")
            // Also when the last one was taken off: the server must hear the empty list.
            defaults.set(true, forKey: "child.namedReport")
        }
    }

    /// Picked for the parents' phones but not named yet: only kept here, so the next visit to the list starts with them.
    static var unnamed: [NamedApp] {
        get { defaults.data(forKey: "child.unnamed").flatMap { try? JSONDecoder().decode([NamedApp].self, from: $0) } ?? [] }
        set {
            let fresh = newValue.map { app in var a = app; a.tellRule = true; return a }
            defaults.set(try? JSONEncoder().encode(fresh), forKey: "child.unnamed")
        }
    }

    /// The server has the names and rules as they are now (false while a save waits for the connection).
    static var namedSent: Bool { !defaults.bool(forKey: "child.namedReport") }

    /// The picks on this device are the one place a rule lives; the parents' choice on their phone is written into them.
    static func rule(of app: NamedApp) -> String {
        if selection(.blocked).applicationTokens.contains(app.token) { return "Blocked" }
        return selection(.free).applicationTokens.contains(app.token) ? "Free" : "Allowed"
    }

    private static func setRule(_ rule: String, of app: NamedApp) {
        for (pick, name) in [(Pick.blocked, "Blocked"), (Pick.free, "Free")] {
            var s = selection(pick)
            let has = s.applicationTokens.contains(app.token)
            guard has != (rule == name) else { continue }
            if has { s.applicationTokens.remove(app.token) } else { s.applicationTokens.insert(app.token) }
            save(s, for: pick)
        }
    }

    private static func namedMinutes(_ key: String) -> [String: Int] {
        defaults.dictionary(forKey: key) as? [String: Int] ?? [:]
    }

    static func usedMinutes(of app: NamedApp) -> Int {
        defaults.string(forKey: "child.usedDay") == today() ? namedMinutes("child.namedUsed")[app.id] ?? 0 : 0
    }

    /// Records an event of a named app's own schedule; false when the event belongs to the daily one.
    static func recordNamed(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) -> Bool {
        guard activity.rawValue.hasPrefix(namedActivityPrefix) else { return false }
        guard let mark = Int(event.rawValue.dropFirst()) else { return true }
        startDayIfNew()
        let id = String(activity.rawValue.dropFirst(namedActivityPrefix.count))
        var used = namedMinutes("child.namedUsed")
        used[id] = max(used[id] ?? 0, mark + (namedMinutes("child.namedBase")[id] ?? 0))
        defaults.set(used, forKey: "child.namedUsed")
        return true
    }

    /// One schedule per named app. Those already running stay, so their count goes on.
    static func monitorNamed() {
        let center = DeviceActivityCenter()
        let running = center.activities.filter { $0.rawValue.hasPrefix(namedActivityPrefix) }
        let wanted = enabled ? named : []
        let gone = running.filter { a in !wanted.contains { namedActivityPrefix + $0.id == a.rawValue } }
        if !gone.isEmpty { center.stopMonitoring(gone) }
        startDayIfNew()
        for app in wanted {
            let name = DeviceActivityName(namedActivityPrefix + app.id)
            guard !running.contains(name) else { continue }
            var base = namedMinutes("child.namedBase")
            if #available(iOS 17.4, *) { base[app.id] = 0 } else { base[app.id] = usedMinutes(of: app) }
            defaults.set(base, forKey: "child.namedBase")
            var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
            for m in namedMarks { events[DeviceActivityEvent.Name("m\(m)")] = event([app.token], minutes: m) }
            do {
                try center.startMonitoring(name, during: wholeDay, events: events)
            } catch {
                // The next sync tries again.
                NSLog("Hally child lock: a named app is not counted: \(error)")
            }
        }
    }

    /// So many apps stay open that the lock would close (almost) nothing.
    static func tooOpen(_ s: FamilyActivitySelection) -> Bool { s.applicationTokens.count > maxFree || s.categoryTokens.count > 4 }

    /// Older builds let "everything" be picked as always open, so nothing closed when the time was up. Checked once.
    private static func dropOldFreePick() {
        guard !defaults.bool(forKey: "child.freeChecked") else { return }
        defaults.set(true, forKey: "child.freeChecked")
        if tooOpen(selection(.free)) { savePick(FamilyActivitySelection(includeEntireCategory: true), for: .free) }
    }

    /// Hally stays open for asking for more time. Apple usually gives no token for a bundle id; then this changes nothing.
    private static var hally: Set<ApplicationToken> {
        Application(bundleIdentifier: "app.hally").token.map { [$0] } ?? []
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
            store.shield.applicationCategories = .all(except: free.applicationTokens.union(hally))
            store.shield.webDomainCategories = .all(except: free.webDomainTokens)
        } else {
            store.shield.applicationCategories = blocked.categoryTokens.isEmpty
                ? nil : .specific(blocked.categoryTokens, except: free.applicationTokens)
            store.shield.webDomainCategories = blocked.categoryTokens.isEmpty ? nil : .specific(blocked.categoryTokens)
        }
        let closed = Set(blocked.applicationTokens.prefix(maxBlocked))
        store.shield.applications = closed.isEmpty ? nil : closed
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

    /// (Re)starts the daily schedule whose events tell the HallyActivity extension how many minutes the device was used.
    /// Nothing has to be picked: an event without apps counts everything (Apple's rule). Hally's own minutes and the
    /// always-open apps' are taken off in [recordUsed]. Called when the limit or the always-open apps change.
    static func startMonitoring() {
        let center = DeviceActivityCenter()
        center.stopMonitoring([activity])
        guard enabled else { return }
        startDayIfNew()

        // Before iOS 17.4 a restarted schedule counts from zero again, so its events add to what was already seen.
        let base: Int
        if #available(iOS 17.4, *) { base = 0 } else { base = defaults.integer(forKey: "child.raw") }
        defaults.set(base, forKey: "child.countBase")
        defaults.set(base == 0 ? 0 : freeMinutes, forKey: "child.freeBase")
        var marks = Set(countMarks)
        // The limit is reached this much later on the device's own clock.
        let target = limitMinutes + ownMinutes + freeMinutes - base
        if limitMinutes >= 0 && target > 0 && target < 24 * 60 { marks.insert(target) }
        var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
        for m in marks { events[DeviceActivityEvent.Name("m\(m)")] = event([], minutes: m) }
        let free = selection(.free).applicationTokens
        if !free.isEmpty {
            for m in countMarks { events[DeviceActivityEvent.Name("f\(m)")] = event(free, minutes: m) }
        }
        do {
            try center.startMonitoring(activity, during: wholeDay, events: events)
            monitoredLimit = limitMinutes
            monitoredOwn = ownMinutes
        } catch {
            // The next sync (a minute later while Hally is open) tries again.
            monitoredLimit = Int.min
            NSLog("Hally child lock: counting did not start: \(error)")
        }
    }

    /// Whether the daily count runs.
    static var counting: Bool { DeviceActivityCenter().activities.contains(activity) }

    // MARK: - Hally's own time (never screen time)

    private static var ownSeconds: Double {
        get { defaults.double(forKey: "child.own") }
        set { defaults.set(newValue, forKey: "child.own") }
    }

    /// Minutes Hally itself was in front today. While it is open the app adds them every few seconds ([ownTick]).
    static var ownMinutes: Int { Int(ownSeconds / 60) }

    private static var monitoredOwn: Int {
        get { defaults.integer(forKey: "child.monitoredOwn") }
        set { defaults.set(newValue, forKey: "child.monitoredOwn") }
    }

    /// Called by the app only while it is in front: adds the time since the last call. A longer gap means Hally was away.
    static func ownTick(first: Bool = false) {
        startDayIfNew()
        let now = Date().timeIntervalSince1970
        let gap = now - defaults.double(forKey: "child.ownAt")
        if !first && gap > 0 && gap < 90 { ownSeconds += gap }
        defaults.set(now, forKey: "child.ownAt")
    }

    /// Hally left the screen: the limit now comes later on the device's clock, so its event moves.
    static func ownEnded() {
        guard enabled else { return }
        ownTick()
        // Earlier systems would lose the minutes since the last event; the 5-minute marks still close the apps there.
        if #available(iOS 17.4, *), limitMinutes >= 0, !timeUp, monitoredOwn != ownMinutes { startMonitoring() }
    }

    private static var wholeDay: DeviceActivitySchedule {
        DeviceActivitySchedule(intervalStart: DateComponents(hour: 0, minute: 0),
                               intervalEnd: DateComponents(hour: 23, minute: 59, second: 59), repeats: true)
    }

    private static func event(_ apps: Set<ApplicationToken>, categories: Set<ActivityCategoryToken> = [],
                              webDomains: Set<WebDomainToken> = [], minutes: Int) -> DeviceActivityEvent {
        let threshold = DateComponents(hour: minutes / 60, minute: minutes % 60)
        if #available(iOS 17.4, *) {
            // Counts today's minutes from midnight even when the schedule starts later in the day.
            return DeviceActivityEvent(applications: apps, categories: categories, webDomains: webDomains,
                                       threshold: threshold, includesPastActivity: true)
        }
        return DeviceActivityEvent(applications: apps, categories: categories, webDomains: webDomains, threshold: threshold)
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
        await reportAccess()
        let sentCodes = codes
        if let r = request("/api/v1/child/screen", method: "POST", body: ["usedSeconds": usedMinutes * 60, "codes": sentCodes]) {
            let (code, body) = await send(r)
            if code == 401 {
                stop()
                return
            }
            // A code typed while the request was under way: this answer doesn't know it, the next one will.
            if code == 200, let body, codes.count == sentCodes.count {
                codes = []
                defaults.set(0, forKey: "child.codeMinutes")
                serverLimit = body["limitMinutes"] as? Int ?? -1
                serverLocked = body["locked"] as? Bool ?? false
                bedtime = body["bedtime"] as? Bool ?? false
                lockPaused = body["lockPaused"] as? Bool ?? false
            }
        }
        var body = await reportNamed()
        if body == nil, let r = request("/api/v1/child/apps", method: "GET"), case let (200, answer?) = await send(r) { body = answer }
        if let w = body?["web"] as? [String: Any] {
            web = WebRules(safe: w["safe"] as? Bool ?? true, allowListOnly: w["allowListOnly"] as? Bool ?? false,
                           blocked: w["blocked"] as? [String] ?? [], allowed: w["allowed"] as? [String] ?? [])
        }
        dropOldFreePick()
        if monitoredLimit != limitMinutes || !counting { startMonitoring() }
        monitorNamed()
        apply()
    }

    /// Tells the parents when Hally's Screen Time access was turned off in Settings, because nothing locks then. The
    /// status can be wrong for a moment after launch, so only the second look, at least a minute later, counts.
    private static func reportAccess() async {
        let key = "child.accessLostAt"
        guard AuthorizationCenter.shared.authorizationStatus != .approved else {
            defaults.removeObject(forKey: key)
            return
        }
        let now = Date().timeIntervalSince1970
        let first = defaults.double(forKey: key)
        if first == 0 {
            defaults.set(now, forKey: key)
        } else if now - first > 60, let r = request("/api/v1/child/protection-off", method: "POST", body: ["what": "screen"]) {
            // The server tells them once a day.
            _ = await send(r)
        }
    }

    /// Sends the named apps with today's time in each and takes the parents' Açık / Kapalı / Serbest for them. The
    /// answer carries the site rules too; nil when there is nothing to report or the server didn't take it.
    private static func reportNamed() async -> [String: Any]? {
        let apps = named
        guard !apps.isEmpty || defaults.bool(forKey: "child.namedReport") else { return nil }
        let sent = apps.map(rule(of:))
        let list: [[String: Any]] = zip(apps, sent).map { app, rule in
            var item: [String: Any] = ["id": app.id, "label": app.label, "seconds": usedMinutes(of: app) * 60]
            if app.tellRule { item["rule"] = rule }
            return item
        }
        guard let r = request("/api/v1/child/apps/named", method: "POST", body: ["apps": list]),
              case let (200, body?) = await send(r) else { return nil }
        var answer: [String: String] = [:]
        for r in body["rules"] as? [[String: Any]] ?? [] {
            if let id = r["package"] as? String { answer[id] = r["rule"] as? String }
        }
        // A pick or name saved on the device while the request was under way wins; the next report tells it.
        var now = named
        guard now.map(\.id) == apps.map(\.id) else { return body }
        var freeChanged = false
        for (i, app) in apps.enumerated() where rule(of: now[i]) == sent[i] {
            let rule = answer[app.id] ?? "Allowed"
            if rule != sent[i] {
                setRule(rule, of: app)
                freeChanged = freeChanged || rule == "Free" || sent[i] == "Free"
            }
            now[i].tellRule = false
        }
        named = now
        defaults.set(false, forKey: "child.namedReport")
        // "Serbest" apps leave the count.
        if freeChanged { startMonitoring() }
        return body
    }

    /// Pairing: a new token is a new device for the server, which then has to hear every rule again.
    static func start(token newToken: String?, baseUrl url: String?) {
        if token != newToken { named = named.map { app in var a = app; a.tellRule = true; return a } }
        token = newToken
        baseUrl = url
        enabled = true
    }

    /// What the lock does right now, for the line on the iPad's "Uygulama seçimi" list.
    static var state: String {
        if bedtime && serverLocked { return "bedtime" }
        if timeUp { return "up" }
        if limitMinutes < 0 { return "noLimit" }
        if lockPaused { return "paused" }
        return counting ? "open" : "notCounting"
    }

    static func stop() {
        enabled = false
        token = nil
        codes = []
        defaults.set(0, forKey: "child.codeMinutes")
        monitorNamed()
        DeviceActivityCenter().stopMonitoring([activity])
        store.clearAllSettings()
    }
}

import HeyGendaKit
import Combine
import Foundation
import Observation
import SwiftUI

/// What the app shows for an object opened from search, a link or a notification.
public enum Route: Hashable, Sendable {
    case task(String), note(String), event(String)
}

/// The undo snackbar (complete, delete, trash).
public struct UndoAction: Identifiable {
    public let id = UUID()
    public let message: String
    public let undo: () -> Void
}

/// Build-time environment: "dev" (the Todelora Dev app) or "prod" (D-041), named by the bundle's HeyGendaEnvironment key.
public struct BuildEnvironment: Sendable {
    public let name: String
    /// A fixed API address (the local devserver); when nil, signed discovery of the environment is used.
    public let fixedAPI: URL?
    public let feedbackURL: URL?
    public let platform: String
    /// Fixture, demo, screenshot or UI-test run (HEYGENDA_FIXTURES, HEYGENDA_SCREENSHOT, HEYGENDA_PROFILE): usage
    /// statistics are unavailable and nothing is ever recorded or sent.
    public let demo: Bool
    /// The public website of this environment (heygenda-www `environments.<env>.siteUrl`): legal pages and plans. The DEV
    /// build links only the Dev website, never production; prod links todelora.com.
    public let website: URL?
    /// App Store subscriptions in the sandbox (AL1-SPEC-0002, D-036): only with HEYGENDA_STORE_BILLING=sandbox, never in
    /// demo runs. Even then nothing is offered until the server can verify App Store transactions.
    public let storeBilling: Bool

    public init(name: String, fixedAPI: URL?, feedbackURL: URL?, platform: String, demo: Bool = false, website: URL? = nil,
                storeBilling: Bool = false) {
        self.name = name; self.feedbackURL = feedbackURL; self.platform = platform; self.demo = demo
        // Production never talks to a fixed address (D-041): only its signed discovery.
        self.fixedAPI = BuildEnvironment.allowsFixedAPI(name) ? fixedAPI : nil
        self.website = website ?? BuildEnvironment.website(for: name)
        self.storeBilling = storeBilling && !demo && name == "dev"
    }

    /// The environment named by the bundle's `HeyGendaEnvironment` key: "prod" only when it says exactly that. Anything
    /// else (missing, empty, unknown) is "dev", never prod by accident; a PROD binary carries no Dev keys or sources, so
    /// there it means no cloud at all (Discovery.trust(for:)).
    public static func environmentName(bundleValue: Any?) -> String {
        (bundleValue as? String) == "prod" ? "prod" : "dev"
    }

    /// A fixed API address (devserver, HEYGENDA_API_BASE_URL) is a DEV-only tool: never in the prod environment and never
    /// in a binary built for prod, whatever its bundle says.
    public static func allowsFixedAPI(_ environment: String) -> Bool {
        environment == "dev" && Discovery.compiledEnvironment == "dev"
    }

    /// The public website of the environment: legal pages and plans. DEV links only the Dev website, prod only
    /// todelora.com (D-041); an unknown environment has none.
    public static func website(for environment: String) -> URL? {
        switch environment {
        case "dev": URL(string: "https://todelora.dev")
        case "prod": URL(string: "https://todelora.com")
        default: nil
        }
    }

    /// Privacy policy (AL1-SPEC-0023 §11.2 route /privacy/).
    public var privacyURL: URL? { website?.appendingPathComponent("privacy/") }
    /// Terms of service (route /terms/).
    public var termsURL: URL? { website?.appendingPathComponent("terms/") }
    /// Legal notice: the operator's identity and contact (AL1-SPEC-0023 §11.2 route /legal/).
    public var legalNoticeURL: URL? { website?.appendingPathComponent("legal/") }

    /// A fixed address must be loopback or a host of the dev environment (same rule as Android CLOUD-CFG-01), and only
    /// where a fixed address is allowed at all (allowsFixedAPI).
    public static func fixedAPI(_ raw: String?, environment: String) -> URL? {
        guard allowsFixedAPI(environment), let raw, let url = URL(string: raw), let host = url.host,
              ["127.0.0.1", "localhost"].contains(host) || ["todelora.dev", "heygenda.dev", "alondra1.dev"].contains(where: { host == "api.\($0)" || host.hasSuffix("-api.\($0)") })
        else { return nil }
        return url
    }

    public static func current(platform: String, bundle: Bundle = .main) -> BuildEnvironment {
        let env = ProcessInfo.processInfo.environment
        let name = environmentName(bundleValue: bundle.object(forInfoDictionaryKey: "HeyGendaEnvironment"))
        let fixed = fixedAPI(env["HEYGENDA_API_BASE_URL"] ?? (bundle.object(forInfoDictionaryKey: "HeyGendaAPIBaseURL") as? String), environment: name)
        let set = { (key: String) in !(env[key] ?? "").isEmpty }
        let demo = env["HEYGENDA_FIXTURES"] == "1" || set("HEYGENDA_SCREENSHOT") || set("HEYGENDA_PROFILE")
        // Prod has no public feedback channel yet (as Android's prod flavor): Settings shows no feedback link there.
        return BuildEnvironment(name: name, fixedAPI: fixed,
                                feedbackURL: name == "dev" ? URL(string: "https://github.com/todelora/www/issues/new/choose") : nil,
                                platform: platform, demo: demo,
                                storeBilling: env["HEYGENDA_STORE_BILLING"] == "sandbox")
    }
}

@MainActor
@Observable
public final class AppModel {
    // Data snapshots (reloaded after every committed write)
    public private(set) var tasks: [TodoTask] = []
    public private(set) var lists: [TaskList] = []
    public private(set) var groups: [ListGroup] = []
    public private(set) var notes: [Note] = []
    public private(set) var folders: [NoteFolder] = []
    public private(set) var events: [CalendarEvent] = []
    public private(set) var tags: [Tag] = []
    public private(set) var tagLinks: [TagLink] = []
    public private(set) var syncIssues: [SyncIssue] = []
    public private(set) var outboxCount = 0
    public private(set) var revision = 0

    // State
    public var syncStatus = SyncStatus()
    public var route: Route?
    public var undo: UndoAction?
    public var toast: String?
    public var session: SessionInfo?
    public var entitlements: JSONObject?
    /// Shared lists (AL1-SPEC-0010 §3): the lists, their offline copy, invitations from links.
    public let shared = SharedListsModel()
    /// What the space's plan allows for task files (T18), from `GET /v1/task-files/limits`; `.local` without an account.
    public internal(set) var fileLimits: TaskFileLimits = .local

    // Settings (device-local preferences)
    public var theme: ThemeMode { didSet { prefs.set(theme.rawValue, forKey: "theme") } }
    public var firstWeekday: Int { didSet { prefs.set(firstWeekday, forKey: "firstWeekday") } } // 1 = Sunday, 2 = Monday
    public var use24h: Bool { didSet { prefs.set(use24h, forKey: "use24h") } }
    public var showBackground: Bool { didSet { prefs.set(showBackground, forKey: "showBackground") } }
    public var lockScreenPrivacy: Bool { didSet { prefs.set(lockScreenPrivacy, forKey: "lockScreenPrivacy"); notifier.privacy = lockScreenPrivacy } }
    public var onboarded: Bool { didSet { prefs.set(onboarded, forKey: "onboarded") } }
    public var sortByView: [String: TaskSort] = [:]
    /// Navigation preferences (AL1-SPEC-0024 §4): pinned, hidden and More views; kept on this device.
    public var nav: NavPrefs { didSet { if nav != oldValue { prefs.set(nav.encoded(), forKey: NavPrefs.storageKey) } } }
    /// A Settings page to show next (set before opening the Settings window, e.g. from the navigation's menu).
    public var settingsRequest: SettingsPage?
    /// Planned's last mode on this device (AL1-SPEC-0023 §5.1): Month on the Mac, List on the iPhone until chosen.
    public var plannedMode: PlannedCalendar.Mode { didSet { prefs.set(plannedMode.rawValue, forKey: PlannedCalendar.modeKey) } }
    /// Planned shows completed tasks too (subdued).
    public var plannedShowDone: Bool { didSet { prefs.set(plannedShowDone, forKey: PlannedCalendar.doneKey) } }

    // Optional modules (Todo-first desktop spec): Mail and Notes on the Mac, chosen per macOS user; none on iOS.
    /// The Mac has optional modules; iOS has To-do only (no standalone Notes or Mail, no Features page).
    public let optionalModulesSupported: Bool
    public private(set) var features: FeatureState
    /// Standalone Notes are shown and active.
    public var notesOn: Bool { optionalModulesSupported && features.notes }
    /// The Mail module is shown (on Apple it is the "not available yet" page: there is no mail client there).
    public var mailOn: Bool { optionalModulesSupported && features.mail }
    /// A new Mac installation that has not chosen yet: the first-run setup asks (Choose your features).
    public var featureChoicePending: Bool { optionalModulesSupported && features.origin == .default && !onboarded }
    public var statusFilter: StatusFilter = .open

    public let environment: BuildEnvironment
    public let partitions: Partitions
    public private(set) var workspace: Workspace
    public private(set) var api: APIClient
    public private(set) var sync: SyncEngine
    let prefs: UserDefaults
    let secrets: SecretStore
    public let notifier: NotificationScheduler
    /// Optional usage statistics (AL1-SPEC-0011): off unless turned on in Settings → Privacy & data; unavailable in
    /// fixture, demo, screenshot and UI-test runs.
    public let telemetry: Telemetry
    /// App Store subscriptions (sandbox only, AL1-SPEC-0002); inert unless `environment.storeBilling`.
    public let storeBilling: AppStoreBilling
    /// Mirrors `telemetry.enabled` for the Settings toggle.
    public private(set) var usageStatistics = false
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var observer: NSObjectProtocol?
    private var syncTask: Task<Void, Never>?
    private var reloadScheduled = false

    /// `root` holds the partitions; `now` and `zone` are fixed for screenshots and UI tests.
    /// `features`: the modules for this run only, never saved (screenshots and UI tests); nil uses the saved choice.
    /// `telemetryTransport`: a fake for tests (then nothing is sent on its own: tests call `telemetry.flush()`).
    public init(root: URL, environment: BuildEnvironment, secrets: SecretStore, prefs: UserDefaults = .standard,
                now: (() -> Date)? = nil, zone: TimeZone = .current, features sessionFeatures: FeatureState? = nil,
                notesEditorDirectory: URL? = NotesEditorFiles.bundled, telemetryTransport: TelemetryTransport? = nil,
                transport: HTTPTransport = URLSessionTransport()) {
        self.notesEditorDirectory = notesEditorDirectory
        self.environment = environment
        self.prefs = prefs
        self.secrets = secrets
        theme = ThemeMode(rawValue: prefs.string(forKey: "theme") ?? "") ?? .dark
        firstWeekday = prefs.object(forKey: "firstWeekday") as? Int ?? Calendar.current.firstWeekday
        use24h = prefs.object(forKey: "use24h") as? Bool ?? !(DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "").contains("a")
        showBackground = prefs.object(forKey: "showBackground") as? Bool ?? true
        lockScreenPrivacy = prefs.object(forKey: "lockScreenPrivacy") as? Bool ?? true
        onboarded = prefs.bool(forKey: "onboarded")
        nav = NavPrefs.decode(prefs.data(forKey: NavPrefs.storageKey))
        #if os(macOS)
        plannedMode = PlannedCalendar.Mode(rawValue: prefs.string(forKey: PlannedCalendar.modeKey) ?? "") ?? .month
        #else
        plannedMode = PlannedCalendar.Mode(rawValue: prefs.string(forKey: PlannedCalendar.modeKey) ?? "") ?? .list
        #endif
        plannedShowDone = prefs.bool(forKey: PlannedCalendar.doneKey)
        partitions = Partitions(root: root)
        let client = APIClient(baseURLs: environment.fixedAPI.map { [$0] } ?? [], secrets: secrets, transport: transport, platform: environment.platform)
        AppModel.reconcile(partitions, with: client)
        notifier = NotificationScheduler()
        notifier.privacy = prefs.object(forKey: "lockScreenPrivacy") as? Bool ?? true
        let store = (try? Store(directory: partitions.directory(partitions.active.name))) ?? (try! Store(directory: nil))
        let ws = Workspace(store: store, reminders: notifier, now: now ?? Date.init, zone: zone)
        // Decided before any view or sync runs. An earlier installation (onboarded) keeps Notes if it has notes.
        optionalModulesSupported = environment.platform == "macos"
        if !optionalModulesSupported {
            features = .todoOnly(.session)
        } else if let sessionFeatures {
            features = sessionFeatures
        } else {
            features = FeatureBootstrap.resolve(store: FeatureStore(prefs: prefs), existingInstall: prefs.bool(forKey: "onboarded"),
                                                noteCount: { ws.notes().count })
        }
        workspace = ws
        api = client
        sync = SyncEngine(workspace: ws, api: client, space: partitions.active.tenantId)
        let cacheURL = partitions.root.appendingPathComponent("discovery-cache.json")
        let telemetryTx = telemetryTransport ?? APITelemetryTransport(api: client) {
            if client.baseURLs.isEmpty { client.baseURLs = await EndpointResolver(environment: environment.name, cacheURL: cacheURL).resolve() }
        }
        telemetry = Telemetry(store: DefaultsTelemetryStore(prefs), transport: telemetryTx, platform: environment.platform,
                              now: now ?? Date.init, account: { client.signedIn ? client.session?.userId : nil },
                              available: !environment.demo, autoFlush: telemetryTransport == nil)
        storeBilling = AppStoreBilling(enabled: environment.storeBilling)
        usageStatistics = telemetry.enabled
        session = api.session
        fileLimits = cachedFileLimits()
        workspace.ensureDefaultList()
        // Emptying old notes from Trash is Notes work: only while Notes is on (Todo-first desktop spec LIFE-01, T20).
        if notesOn { workspace.purgeOldTrash() }
        OpenedCopies.removeAll() // attachment copies handed to other apps last time (CTRL-13)
        shared.app = self
        storeBilling.app = self
        storeBilling.start()
        observe()
        reload()
        startTelemetry()
        Task { await configureSync() }
    }

    // MARK: - Usage statistics (AL1-SPEC-0011 §3–§6, §4 crash-free sessions)

    /// Records one registry event when usage statistics are on (never otherwise).
    public func track(_ event: TelemetryEvent) { telemetry.track(event) }

    /// Settings → Privacy & data → Share usage statistics.
    public func setUsageStatistics(_ on: Bool) {
        telemetry.setEnabled(on)
        usageStatistics = telemetry.enabled
    }

    /// At launch: the previous run's crash (a running marker without a clean exit) is counted, this launch recorded and a
    /// last-resort handler installed. The marker is cleared on a clean exit (Mac: quitting; iPhone: the background, where
    /// the system may end the app without a crash) and set again in the foreground.
    private func startTelemetry() {
        guard telemetry.available else { return }
        telemetry.start()
        telemetry.installCrashHandler()
        let center = NotificationCenter.default
        let t = telemetry
        #if os(macOS)
        lifecycleObservers.append(center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in t.cleanExit() })
        #elseif canImport(UIKit)
        lifecycleObservers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in t.cleanExit() })
        lifecycleObservers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { _ in t.resume() })
        #endif
    }

    /// The registry's name for the view a task is added in.
    static func telemetryView(_ source: TaskSource) -> TelemetryEvent.TaskView {
        switch source {
        case .view(.myDay): return .myday
        case .view(.important): return .important
        case .view(.planned): return .planned
        case .list: return .list
        default: return .other
        }
    }

    /// Creates a list (sidebar, menu) and counts it.
    @discardableResult
    public func addList(name: String, groupId: String? = nil) throws -> TaskList {
        let l = try workspace.addList(name: name, groupId: groupId)
        track(.listCreated)
        return l
    }

    /// Deletes a list (its tasks moved to the default list or deleted, as chosen) and counts it.
    public func deleteList(_ id: String, moveTasksToDefault: Bool) throws {
        try workspace.deleteList(id, moveTasksToDefault: moveTasksToDefault)
        track(.listDeleted)
    }

    /// Puts a tag on a task, note or event and counts it; a color tag on a task also counts its canonical color (never the
    /// tag's name).
    public func assignTag(_ tagId: String, objectType: String, ref: String) throws {
        try workspace.assign(tagId: tagId, objectType: objectType, ref: ref)
        if let o = TelemetryEvent.TagObject(rawValue: objectType) { track(.tagApplied(o)) }
        if objectType == "task", let name = tags.first(where: { $0.id == tagId })?.name ?? workspace.tags().first(where: { $0.id == tagId })?.name,
           let color = ColorTag(tagName: name) {
            track(.colorTagApplied(color))
        }
    }

    /// A task added somewhere other than the composer (Planned agenda, Calendar day).
    public func taskAdded(in view: TelemetryEvent.TaskView) { track(.taskCreated(view)) }

    /// Links the app handles itself before the shell's own routes: an invitation to a shared list
    /// (`heygenda://shared/join#<code>`, the legacy schemes, or the Web join link). The invitation is previewed, never
    /// joined by the link alone. Returns false for any other link.
    @discardableResult
    public func openLink(_ url: URL) -> Bool {
        guard let token = SharedListRules.inviteToken(from: url, environment: environment.name) else { return false }
        shared.showInvite(token)
        return true
    }

    private func observe() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = NotificationCenter.default.addObserver(forName: .heygendaStoreChanged, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, (note.object as? Store) === self.workspace.store else { return }
                self.scheduleReload()
                self.scheduleSync()
            }
        }
    }

    private func scheduleReload() {
        guard !reloadScheduled else { return }
        reloadScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.reloadScheduled = false
            self?.reload()
        }
    }

    public func reload() {
        tasks = workspace.tasks()
        lists = workspace.lists()
        groups = workspace.groups()
        notes = workspace.notes()
        folders = workspace.folders()
        events = workspace.events()
        tags = workspace.tags()
        tagLinks = workspace.links()
        syncIssues = workspace.store.syncIssues()
        outboxCount = workspace.store.outbox().count
        revision += 1
    }

    public var palette: Palette { Palette.current(dark: theme == .dark || (theme == .system && systemIsDark)) }
    public var systemIsDark = true
    public var now: Date { workspace.now() }
    public var today: CalendarDate { workspace.today }
    public var zone: TimeZone { workspace.zone }

    // MARK: - Undo and messages

    public func offerUndo(_ message: String, _ undo: @escaping () -> Void) {
        self.undo = UndoAction(message: message, undo: undo)
    }

    public func show(_ message: String) { toast = message }

    public func attempt(_ body: () throws -> Void) {
        do { try body() } catch { show(error.localizedDescription) }
    }

    // MARK: - Common task actions (with Undo)

    public func complete(_ task: TodoTask) {
        let before = task.json
        let completing = !task.completed
        workspace.setCompleted(task.id, completing)
        track(completing ? .taskCompleted : .taskReopened)
        if completing {
            offerUndo(task.recurrence != nil && task.dueDate != nil ? "Moved to the next occurrence" : "Completed") { [weak self] in
                guard let self else { return }
                self.workspace.restore(.task, before)
                if !completing { return }
                try? self.workspace.store.write { try $0.execute(sql: "DELETE FROM completions WHERE id = (SELECT id FROM completions WHERE task_id = ? AND sent = 0 ORDER BY rowid DESC LIMIT 1)", arguments: [task.id]) }
            }
        }
    }

    /// Reschedules a task to another due date (Planned drag and drop, Move to previous/next day, Move to date…, the Mac
    /// Task menu): the same write as changing the due date in the task details (`Workspace.save`), with the rule of
    /// ``PlannedCalendar/reschedule(_:to:)``; Undo puts the task back exactly as it was. Returns false when nothing moved.
    @discardableResult
    public func reschedule(_ taskId: String, to date: CalendarDate) -> Bool {
        guard let task = workspace.task(taskId), let moved = PlannedCalendar.reschedule(task, to: date) else { return false }
        return applyReschedule(task, moved)
    }

    /// Moves a dated task's due date by whole days (-1 previous day, +1 next day), with Undo.
    @discardableResult
    public func reschedule(_ taskId: String, byDays days: Int) -> Bool {
        guard let task = workspace.task(taskId), let moved = PlannedCalendar.reschedule(task, byDays: days) else { return false }
        return applyReschedule(task, moved)
    }

    private func applyReschedule(_ task: TodoTask, _ moved: TodoTask) -> Bool {
        let before = task.json
        workspace.save(moved)
        offerUndo("Moved to " + Format.relativeDay(moved.dueDate ?? today, today: today)) { [weak self] in
            self?.workspace.restore(.task, before)
        }
        return true
    }

    public func delete(_ task: TodoTask) {
        guard let json = workspace.deleteTask(task.id) else { return }
        track(.taskDeleted)
        offerUndo("Task deleted") { [weak self] in self?.workspace.restore(.task, json) }
    }

    public func trash(_ note: Note) {
        workspace.setTrashed(note.id, true)
        offerUndo("Moved to Trash") { [weak self] in self?.workspace.setTrashed(note.id, false) }
    }

    public func delete(_ event: CalendarEvent) {
        guard let json = workspace.deleteEvent(event.id) else { return }
        offerUndo("Event deleted") { [weak self] in self?.workspace.restore(.event, json) }
    }

    /// Turns an optional module on or off for this macOS user, at once (no restart). Off hides it and stops its work
    /// (Notes: no picture downloads); nothing is deleted, and on again brings everything back.
    public func setModule(_ module: OptionalModule, on: Bool) {
        Task { await switchModule(module, on: on) }
    }

    /// Saves the note open in the editor (the notes view registers it while it shows a note). Called before Notes is
    /// turned off, so nothing typed is lost (spec SET-03, T10).
    public var saveOpenNote: (@MainActor () async -> Void)?

    /// ``setModule(_:on:)`` that finishes when the change is in effect. Turning Notes off saves the open note first.
    public func switchModule(_ module: OptionalModule, on: Bool) async {
        guard optionalModulesSupported, features.isOn(module) != on || features.origin == .recovered else { return }
        if module == .notes, !on, let saveOpenNote { await saveOpenNote() }
        features = features.with(module, on, origin: features.origin == .session ? .session : .settings)
        if features.origin != .session { FeatureStore(prefs: prefs).save(features) }
        if case .note = route, !notesOn { route = nil }
        await sync.setNotesActive(notesOn)
    }

    /// Where the notes editor's files are (a test points elsewhere to simulate a damaged app).
    let notesEditorDirectory: URL?

    /// Notes is on but cannot start (spec SET-02, T21): what the user is told, or nil. To-do is not affected; Settings →
    /// Features offers to turn Notes off.
    public var notesProblem: String? {
        guard notesOn, let missing = NotesEditorFiles.problem(in: notesEditorDirectory) else { return nil }
        return "Notes could not start: \(missing) Reinstall Todelora to repair it, or turn Notes off in Settings → Features. To-do works as usual."
    }

    /// The first-run setup's choice (Choose your features). Never called again once chosen.
    public func chooseFeatures(mail: Bool, notes: Bool) {
        guard optionalModulesSupported else { return }
        features = FeatureState(mail: mail, notes: notes, origin: .setup)
        FeatureStore(prefs: prefs).save(features)
        let active = notesOn
        Task { await sync.setNotesActive(active) }
    }

    public func list(_ id: String) -> TaskList? { lists.first { $0.id == id } }
    public func task(_ id: String) -> TodoTask? { tasks.first { $0.id == id } }
    public func note(_ id: String) -> Note? { notes.first { $0.id == id } }
    public func event(_ id: String) -> CalendarEvent? { events.first { $0.id == id } }

    public func tags(on type: String, _ ref: String) -> [Tag] {
        let ids = Set(tagLinks.filter { $0.objectType == type && $0.objectRef == ref }.map(\.tagId))
        return tags.filter { ids.contains($0.id) }
    }

    public func counts() -> [SmartView: Int] { TaskRules.counts(tasks, now: now, zone: zone) }

    // MARK: - Cloud account

    public var cloudAvailable: Bool { true }

    private func configureSync() async {
        if api.baseURLs.isEmpty, api.signedIn {
            api.baseURLs = await EndpointResolver(environment: environment.name, cacheURL: partitions.root.appendingPathComponent("discovery-cache.json")).resolve()
        }
        await sync.setStatusHandler { status in
            Task { @MainActor [weak self] in self?.syncStatusChanged(status) }
        }
        await sync.setNotesActive(notesOn)
        if api.signedIn { scheduleSync(delay: 0.5) }
        // Signed in while the space list was incomplete (AL1-SPEC-0022 section 13): look for the space again.
        if api.signedIn, api.session?.tenantId == nil { try? await resolveSpace() }
        else if api.signedIn { await refreshSpaces() }
        await refreshFileLimits()
    }

    /// Endpoints are looked up only once the user starts using the cloud (opt-in, ADR 0001).
    func ensureEndpoints() async throws {
        if api.baseURLs.isEmpty {
            api.baseURLs = await EndpointResolver(environment: environment.name, cacheURL: partitions.root.appendingPathComponent("discovery-cache.json")).resolve()
        }
        if api.baseURLs.isEmpty { throw APIError.network("The Todelora cloud can't be reached. Check the connection and try again.") }
    }

    public func scheduleSync(delay: TimeInterval = 1.5) {
        guard api.signedIn, api.session?.syncEnabled == true else { return }
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            await self.sync.syncNow()
        }
    }

    /// Stops scheduled background work and store observation, as when the process ends. Tests call it before opening a
    /// second model on the same folder (an app restart), so the closed model does not keep syncing the same database.
    func close() {
        syncTask?.cancel(); syncTask = nil
        if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
    }

    public func syncNow() async {
        let s = await sync.syncNow()
        syncStatusChanged(s)
    }

    public func startSignIn(email: String) async throws -> APIClient.Challenge {
        try await ensureEndpoints()
        let challenge = try await api.startSignIn(email: email)
        track(.registrationStarted) // recorded as a guest
        return challenge
    }

    /// After the code is verified: switch to this account's partition (isolation), then load the plan. The identity
    /// bridge (analytics spec §3.2–3.3): `registration_done` is recorded signed in right after the verification, so it
    /// goes with the account's token and links this installation; events recorded before stay a guest's.
    public func verify(email: String, code: String, challenge: APIClient.Challenge) async throws {
        let before = api.session
        let created = try await api.verify(email: email, code: code, challengeId: challenge.id, deviceName: deviceName)
        guard let s = api.session else { return }
        track(.registrationDone(newAccount: created))
        // A sign-in always opens the account's Personal space (AL1-SPEC-0011 MIG-10): its partition, or this device's
        // unbound local data, which joins it only after the merge preview. Other spaces are chosen afterwards.
        let entry = partitions.select(forUser: s.userId)
        if workspace.store.directory?.lastPathComponent != entry.name { try switchPartition(to: entry.name) }
        session = s
        // The space this device already knows for the account (its partition, or the session it is signing in again to).
        knownSpace = entry.tenantId ?? (before?.userId == s.userId && before?.inPersonalSpace == true ? before?.tenantId : nil)
        try await resolveSpace()
    }

    /// The space this account's data on this device belongs to, kept while the space list is incomplete.
    private var knownSpace: String?
    private var spaceRetry: Task<Void, Never>?

    /// Finds (or, from a complete list only, creates) the personal space and loads its plan. When the space list is
    /// incomplete (AL1-SPEC-0022 §13) and no space is known here yet, the account stays signed in without a space,
    /// says so plainly and tries again later; nothing is created and nothing on this device changes.
    func resolveSpace(attempt: Int = 0) async throws {
        guard var info = api.session else { return }
        let space: APIClient.Space
        do {
            let list = try await api.spaceList()
            noteSpaces(list)
            space = try await api.personalSpace(in: list, known: info.tenantId ?? knownSpace)
        } catch let e as APIError where e.isSpacesIncomplete {
            syncStatus = SyncStatus(state: .errorRetryable, message: e.message)
            retrySpaceLater(attempt: attempt)
            await refreshFileLimits()
            return
        }
        spaceRetry?.cancel()
        spaceRetry = nil
        guard api.session?.userId == info.userId else { return }
        info.tenantId = space.id
        info.tenantName = space.name
        info.tenantType = "personal"
        api.session = info
        session = info
        if !spaces.contains(where: { $0.id == space.id }) { spaces.insert(space, at: 0) }
        entitlements = try? await api.entitlements(tenant: space.id)
        if !info.syncEnabled { syncStatus = SyncStatus(state: .readyOff) }
        shared.reset()
        Task { await shared.refresh() }
        await refreshFileLimits()
    }

    private func retrySpaceLater(attempt: Int) {
        spaceRetry?.cancel()
        guard attempt < 6 else { return }
        spaceRetry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(min(30 << attempt, 900)) * 1_000_000_000)
            guard !Task.isCancelled, let self, self.api.signedIn, self.api.session?.tenantId == nil else { return }
            do { try await self.resolveSpace(attempt: attempt + 1) } catch { self.retrySpaceLater(attempt: attempt + 1) }
        }
    }

    public func mergePreview() async -> MergePreview { await sync.preview() }

    public func enableSync() async {
        guard let s = api.session, let tenant = s.tenantId else { return }
        // Only this account's own partition is ever merged into its space (MIG-09).
        let entry = partitions.active
        guard entry.userId == s.userId, workspace.store.directory?.lastPathComponent == entry.name else { return }
        // Only into the space this partition belongs to: local data not bound yet joins the Personal space only (MIG-10),
        // and a partition made for a shared space syncs with that space alone. A Personal partition bound to an earlier
        // Personal space may join the account's current one (the existing rule; the user turns Cloud Sync on again).
        if entry.isPersonal ? !s.inPersonalSpace : entry.tenantId != tenant {
            syncStatus = SyncStatus(state: .errorPermanent, message: "This space's data on this device belongs to another space. Nothing was merged.")
            return
        }
        partitions.bind(tenantId: tenant)
        if await sync.space.map({ $0 != tenant }) == true {
            // A Personal partition bound to an earlier Personal space: its engine is replaced by one for this space.
            await sync.close()
            installEngine(workspace)
        }
        syncStatus = await sync.enable(tenantId: tenant)
        session = api.session
        partitions.setSyncOn(session?.syncEnabled == true)
        if session?.syncEnabled == true { track(.syncEnabled) }
        await refreshFileLimits()
    }

    public func pauseSync() async {
        await sync.pause()
        session = api.session
        partitions.setSyncOn(false)
        syncStatus = SyncStatus(state: .paused)
    }

    public func refreshAccount() async {
        guard let tenant = api.session?.tenantId else {
            if api.signedIn { try? await resolveSpace() }
            return
        }
        entitlements = try? await api.entitlements(tenant: tenant)
        await refreshSpaces()
        await refreshFileLimits()
    }

    /// Ends the session on the server and here. `removeData` deletes this account's local copy (user-controlled).
    public func signOut(removeData: Bool) async {
        // The shared lists' copy never outlives the sign-in on this device (§3.5): queued changes are sent first. A copy
        // left in another of the account's partitions (a space switch stopped half-way) goes too.
        await shared.forgetThisDevice()
        if let user = api.session?.userId {
            for entry in partitions.entries(forUser: user) where entry.name != partitions.active.name
                && FileManager.default.fileExists(atPath: partitions.directory(entry.name).path) {
                if let other = try? Store(directory: partitions.directory(entry.name)) {
                    other.postsChanges = false
                    SharedListsRepository.forget(account: user, in: other)
                }
            }
        }
        await api.signOut()
        session = nil
        entitlements = nil
        fileLimits = .local
        spaces = []
        spacesPartial = false
        spaceRetry?.cancel()
        knownSpace = nil
        syncTask?.cancel(); syncTask = nil
        await sync.close()
        partitions.signedOut(removeData: removeData)
        try? switchPartition(to: partitions.active.name)
        syncStatus = SyncStatus(state: .signInRequired)
    }

    /// Settings → Delete local data: removes this partition's database and files, then starts empty.
    public func deleteLocalData() {
        let name = partitions.active.name
        notifier.cancelAll()
        shared.reset()
        workspace = Workspace(store: try! Store(directory: nil), reminders: notifier)
        partitions.wipe(name)
        try? switchPartition(to: name)
    }

    /// Before anything is opened (AL1-SPEC-0011 MIG-09): the partition shown must belong to the signed-in account, and
    /// none bound to an account is shown without one. The two are written at different moments (the session at sign-in
    /// and sign-out, the partition registry just after), so an app stopped in between would otherwise open one account's
    /// data under another account's session (and sync it into that account's space), or show it signed out.
    static func reconcile(_ partitions: Partitions, with api: APIClient) {
        if api.signedIn, var s = api.session {
            // The space the session names decides (a space switch writes the partition registry first, then the
            // session): a shared space opens its own partition, the Personal space the account's Personal partition.
            if let t = s.tenantId, !s.inPersonalSpace, let type = s.tenantType {
                partitions.select(forUser: s.userId, space: t, type: type)
            } else if partitions.active.userId != s.userId || !partitions.active.isPersonal {
                partitions.select(forUser: s.userId)
            }
            // Bound to another space of this account: never merge into it silently; Cloud Sync is turned on again by the user.
            if let bound = partitions.active.tenantId, s.syncEnabled, s.tenantId != bound {
                s.syncEnabled = false
                api.session = s
            }
        } else if partitions.active.userId != nil {
            partitions.signedOut(removeData: false)
        }
    }

    private func switchPartition(to name: String) throws {
        open(try Store(directory: partitions.directory(name)))
    }

    /// Shows the active partition's database, with a sync engine bound to its space.
    private func open(_ store: Store) {
        let previous = sync
        Task { await previous.close() } // the partition left behind never syncs again from this model
        let ws = Workspace(store: store, reminders: notifier, now: workspace.now, zone: workspace.zone)
        workspace = ws
        installEngine(ws)
        ws.ensureDefaultList()
        observe()
        reload()
        notifier.rescheduleAll(tasks: ws.tasks(), events: ws.events())
    }

    /// A sync engine for the active partition, bound to its space.
    private func installEngine(_ ws: Workspace) {
        let engine = SyncEngine(workspace: ws, api: api, space: partitions.active.tenantId)
        sync = engine
        let notesActive = notesOn
        Task { await engine.setStatusHandler { status in Task { @MainActor [weak self] in self?.syncStatusChanged(status) } }; await engine.setNotesActive(notesActive) }
    }

    /// A sync run's state; the session follows when the run changed it (Cloud Sync stopped after access ended).
    private func syncStatusChanged(_ status: SyncStatus) {
        syncStatus = status
        if status.state == .errorPermanent, let s = api.session, s != session { session = s; if !s.syncEnabled { partitions.setSyncOn(false) } }
        reload()
    }

    // MARK: - Spaces (CLOUD-SPACE-01)

    /// The account's spaces as the server last listed them (personal, family, organization), for the space switcher.
    public internal(set) var spaces: [APIClient.Space] = []
    /// The last list was incomplete (AL1-SPEC-0022 §13): a space missing from it is not known to be gone.
    public internal(set) var spacesPartial = false
    /// The active space is no longer one of the account's spaces (a complete list without it): sync stopped, the copy
    /// on this device is kept and readable (ADR 0005 rule 7 as on every Apple sync path: nothing is deleted).
    public internal(set) var lostActiveSpace = false
    /// A space switch is running.
    public private(set) var switchingSpace = false

    /// What the switcher shows: the account's spaces, and the active one even when access to it ended.
    public var spaceChoices: [APIClient.Space] {
        guard let s = session, let t = s.tenantId else { return spaces }
        if spaces.contains(where: { $0.id == t }) { return spaces }
        return spaces + [APIClient.Space(id: t, type: s.tenantType ?? "personal", name: s.tenantName ?? "Space", role: "")]
    }

    /// The switcher is shown only to an account with more than one space (a single-space account sees no change).
    public var showsSpaceSwitcher: Bool { api.signedIn && session?.tenantId != nil && spaceChoices.count > 1 }

    /// The result of ``switchSpace(to:keepingUnsynced:)``.
    public enum SpaceSwitch: Equatable, Sendable {
        case switched, unchanged
        /// Refused: this many changes of the current space are not synced yet. Nothing changed; asking again with
        /// `keepingUnsynced` switches and keeps them in this space's database, sent when the space is opened again.
        case unsyncedChanges(Int)
        case failed(String)
    }

    /// Changes of the active space that have not reached the cloud (its sync queue). Queued shared-list changes are
    /// the account's, not a space's: their copy moves with the account to the space that is opened.
    public func unsyncedChanges() -> Int { workspace.store.outbox().count }

    func noteSpaces(_ list: APIClient.SpaceList) {
        spacesPartial = list.partial
        if list.partial {
            // Keep the spaces known here; add the ones this answer has.
            var merged = list.spaces
            for old in spaces where !merged.contains(where: { $0.id == old.id }) { merged.append(old) }
            spaces = merged
        } else {
            spaces = list.spaces
        }
        spaces = spaces.sorted { (APIClient.Space.order($0.type), $0.name.lowercased()) < (APIClient.Space.order($1.type), $1.name.lowercased()) }
    }

    /// Reads the account's spaces again. When a complete list no longer has the active space, Cloud Sync stops and
    /// says so; the data on this device stays (it is never deleted without the user's choice).
    public func refreshSpaces() async {
        guard api.signedIn, let list = try? await api.spaceList(), api.signedIn else { return }
        noteSpaces(list)
        guard let s = api.session, let t = s.tenantId else { return }
        if let current = list.spaces.first(where: { $0.id == t }) {
            lostActiveSpace = false
            if current.name != s.tenantName, !current.name.isEmpty {
                var renamed = s
                renamed.tenantName = current.name
                api.session = renamed
                session = renamed
            }
        } else if !list.partial {
            lostActiveSpace = true
            if s.syncEnabled {
                var stopped = s
                stopped.syncEnabled = false
                api.session = stopped
                session = stopped
                partitions.setSyncOn(false)
            }
            syncStatus = SyncStatus(state: .errorPermanent,
                                    message: "You no longer have access to this space. Sync stopped; your local data is kept.")
        }
    }

    /// Opens another of the account's spaces: syncs the current one first, closes its database and sync, opens the
    /// other space's own database (made empty on first use), binds the API to that space and syncs it. Changes that
    /// could not be sent refuse the switch unless `keepingUnsynced` (the user confirmed): they stay in this space's
    /// database and are sent when it is opened again. No task, list, note or event is ever moved, merged or deleted between
    /// spaces; only the account's shared-lists copy follows the account.
    @discardableResult
    public func switchSpace(to target: APIClient.Space, keepingUnsynced: Bool = false) async -> SpaceSwitch {
        guard api.signedIn, let start = api.session, let from = start.tenantId else { return .failed("Sign in to choose a space.") }
        if from == target.id { return .unchanged }
        guard spaces.contains(where: { $0.id == target.id }), !target.id.isEmpty else { return .failed("This space is not available to your account.") }
        guard !switchingSpace else { return .failed("Another space is opening. Try again in a moment.") }
        switchingSpace = true
        defer { switchingSpace = false }

        // 1. Sync first: what can be sent now is sent.
        if !keepingUnsynced {
            if unsyncedChanges() > 0, start.syncEnabled { await syncNow() }
            let left = unsyncedChanges()
            if left > 0 { return .unsyncedChanges(left) }
        }

        // 2. Close the current space: no scheduled sync, a run in progress ends first, the engine accepts no more.
        syncTask?.cancel(); syncTask = nil
        await sync.close()
        guard var s = api.session, s.userId == start.userId, s.tenantId == from else { return .failed("The account changed. Nothing was switched.") }
        partitions.setSyncOn(s.syncEnabled)
        let source = workspace.store
        let wasSyncing = s.syncEnabled

        // 3. The target's partition and database (the registry is written before the session, so an app stopped in
        //    between reopens the space the session still names: `reconcile`). A database that cannot be opened leaves
        //    everything as it was.
        let sourceName = partitions.active.name
        let (entry, created) = partitions.select(forUser: s.userId, space: target.id, type: target.type)
        let store: Store
        do {
            store = try Store(directory: partitions.directory(entry.name))
        } catch {
            partitions.activate(sourceName)
            installEngine(workspace)
            scheduleSync(delay: 0)
            return .failed("This space could not be opened on this device. Nothing was changed.")
        }
        let targetSync: Bool = created ? wasSyncing : (entry.syncOn ?? false)

        // 4. Bind the API to the target space.
        s.tenantId = target.id
        s.tenantName = target.name
        s.tenantType = target.type
        s.syncEnabled = targetSync && (entry.tenantId == nil || entry.tenantId == target.id)
        api.session = s
        session = s
        lostActiveSpace = false

        // 5. Open its database and sync there. The shared lists' copy (the account's, not a space's) moves along.
        shared.reset()
        open(store)
        SharedListsRepository.move(account: s.userId, from: source, to: store)
        entitlements = nil
        fileLimits = cachedFileLimits()
        syncStatus = SyncStatus(state: s.syncEnabled ? .syncing : .readyOff)
        entitlements = try? await api.entitlements(tenant: target.id)
        Task { await shared.refresh() }
        await refreshFileLimits()
        if s.syncEnabled {
            if created { syncStatus = await sync.enable(tenantId: target.id); session = api.session; partitions.setSyncOn(session?.syncEnabled == true) }
            else { await syncNow() }
        }
        return .switched
    }

    var deviceName: String {
        #if os(macOS)
        return "Todelora for Mac"
        #else
        return "Todelora for iPhone"
        #endif
    }

    // MARK: - Diagnostics (no email address, ids or contents)

    public func diagnostics() -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let c = workspace.store.counts()
        return """
        Todelora \(info["CFBundleShortVersionString"] as? String ?? "dev") (\(info["CFBundleVersion"] as? String ?? "0")) · \(environment.platform) · environment \(environment.name)
        OS \(ProcessInfo.processInfo.operatingSystemVersionString)
        Cloud: \(api.signedIn ? "signed in" : "not signed in"), sync \(syncStatus.state.rawValue), \(outboxCount) waiting, \(syncIssues.count) issues
        Items: \(c[.task] ?? 0) tasks, \(c[.list] ?? 0) lists, \(c[.note] ?? 0) notes, \(c[.event] ?? 0) events, \(c[.tag] ?? 0) tags
        """
    }
}

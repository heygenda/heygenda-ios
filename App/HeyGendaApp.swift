import HeyGendaKit
import HeyGendaUI
import BackgroundTasks
import SwiftUI
import UIKit
import UserNotifications

/// Launch options from the environment (HEYGENDA_*), set by the UI tests. HEYGENDA_FIXTURES=1 runs on synthetic data
/// in a temporary folder with a fixed clock and in-memory secrets; it never touches the user's data or Keychain.
struct LaunchOptions {
    let fixtures: Bool
    let theme: ThemeMode?
    let tab: Tab?
    let select: String?
    let showOnboarding: Bool

    static let current: LaunchOptions = {
        let env = ProcessInfo.processInfo.environment
        return LaunchOptions(fixtures: env["HEYGENDA_FIXTURES"] == "1", theme: env["HEYGENDA_THEME"].flatMap { ThemeMode(rawValue: $0.capitalized) },
                             tab: env["HEYGENDA_TAB"].flatMap(Tab.init(rawValue:)), select: env["HEYGENDA_SELECT"],
                             showOnboarding: env["HEYGENDA_ONBOARDING"] == "1")
    }()
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// `<bundle id>.sync` (Info.plist BGTaskSchedulerPermittedIdentifiers): com.alondra1.ios.dev.sync in the DEV app.
    static let refreshTask = (Bundle.main.bundleIdentifier ?? "com.alondra1.ios.dev") + ".sync"
    @MainActor static weak var model: AppModel?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // Best-effort background sync: the system decides if and when this runs (no guaranteed background sync).
        BGTaskScheduler.shared.register(forTaskWithIdentifier: AppDelegate.refreshTask, using: nil) { task in
            AppDelegate.scheduleRefresh()
            let work = Task { @MainActor in await AppDelegate.model?.syncNow() }
            task.expirationHandler = { work.cancel() }
            Task { _ = await work.value; task.setTaskCompleted(success: true) }
        }
        return true
    }

    static func scheduleRefresh() {
        let req = BGAppRefreshTaskRequest(identifier: refreshTask)
        req.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        try? BGTaskScheduler.shared.submit(req)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let route = response.notification.request.content.userInfo["route"] as? String
        await MainActor.run { if let route, let url = URL(string: route) { AppDelegate.open(url) } }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }

    /// Deep links alondra1://task|note|event/{id} (SHELL-NAV-03).
    @MainActor static func open(_ url: URL) {
        // Shared-list invitations (heygenda://shared/join#<code>, legacy schemes, the Web join link) are previewed by
        // the app model, never joined by the link alone (AL1-SPEC-0010 §3.3).
        if model?.openLink(url) == true { return }
        let id = url.lastPathComponent
        switch url.host {
        case "task": model?.route = .task(id)
        case "note": model?.route = .note(id)
        case "event": model?.route = .event(id)
        default: break
        }
    }
}

@main
struct HeyGendaApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @Environment(\.scenePhase) var phase
    @State private var model: AppModel
    let contacts: ContactsSource

    init() {
        #if TODELORA_PROD
        // The Release-prod app target was compiled for prod; the HeyGendaKit package must be too, or it would carry
        // no prod signer (no cloud). Build with scripts/build-prod.sh, which passes TODELORA_PROD to every target.
        precondition(Discovery.compiledEnvironment == "prod", "HeyGendaKit was built without TODELORA_PROD: use scripts/build-prod.sh")
        #endif
        AppTypeface.register() // bundled Manrope, process scope, before the first view (D-046)
        let options = LaunchOptions.current
        let model: AppModel
        if options.fixtures {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("heygenda-fixtures-\(UUID().uuidString)")
            let prefs = UserDefaults(suiteName: "heygenda.fixtures.\(UUID().uuidString)")!
            prefs.set(!options.showOnboarding, forKey: "onboarded")
            prefs.set(2, forKey: "firstWeekday")
            prefs.set(true, forKey: "use24h")
            model = AppModel(root: root, environment: .current(platform: "ios"), secrets: MemorySecrets(), prefs: prefs, now: { Fixtures.now }, zone: Fixtures.zone)
            if !options.showOnboarding { Fixtures.seed(model.workspace) }
            model.reload()
            contacts = FixtureContacts(Fixtures.contacts)
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Alondra1")  // data folder of existing installs (D-021)
            // DEV keeps the keychain service of existing installs; prod (D-041) uses its own bundle identifier.
            let environment = BuildEnvironment.current(platform: "ios")
            let service = environment.name == "prod" ? (Bundle.main.bundleIdentifier ?? "com.alondra1.ios.dev") : "com.alondra1.ios.dev"
            model = AppModel(root: support, environment: environment, secrets: KeychainSecrets(service: service))
            contacts = AppleContacts()
        }
        if let t = options.theme { model.theme = t }
        _model = State(initialValue: model)
        AppDelegate.model = model
    }

    var body: some Scene {
        WindowGroup {
            PhoneRoot(contacts: contacts, initialTab: LaunchOptions.current.tab ?? .myDay, select: LaunchOptions.current.select)
                .environment(model)
                .font(.app(.body))
                .onOpenURL { AppDelegate.open($0) }
        }
        .onChange(of: phase) { _, p in
            if p == .background { AppDelegate.scheduleRefresh() }
            if p == .active {
                model.scheduleSync(delay: 0.3)
                // Re-reads the space's file plan (T18) and retries a space that could not be reached (AL1-SPEC-0022 §13).
                Task { await model.refreshAccount() }
            }
        }
    }
}

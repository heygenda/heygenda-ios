import HeyGendaKit
import HeyGendaUI
import SwiftUI

/// The tabs: My Day, Planned, Lists (SHELL-NAV-01). Standalone Notes are not part of the iPhone app (Todo-first
/// desktop spec §8: Notes and Mail are optional desktop modules only); the case stays for the shared code and is shown
/// only where the app has Notes on (never on iOS). Notes data is kept and synced, just not shown.
enum Tab: String, CaseIterable, Identifiable {
    case myDay = "myday", planned = "planned", lists = "lists", notes = "notes"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .myDay: return "My Day"
        case .planned: return "Planned"
        case .lists: return "Lists"
        case .notes: return "Notes"
        }
    }
    var symbol: String {
        switch self {
        case .myDay: return "sun.max"
        case .planned: return "calendar"
        case .lists: return "list.bullet"
        case .notes: return "note.text"
        }
    }
}

/// Modules beyond To-do, reached from the module switcher in every tab's toolbar. Mail is a desktop module: not shown
/// on the iPhone.
enum PhoneModule: String, Identifiable, CaseIterable {
    case mail = "Mail", calendar = "Calendar", contacts = "Contacts"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .mail: return "envelope"
        case .calendar: return "calendar"
        case .contacts: return "person.crop.circle"
        }
    }
}

struct PhoneRoot: View {
    @Environment(AppModel.self) var model
    @Environment(\.colorScheme) var scheme
    let contacts: ContactsSource
    @State var tab: Tab
    @State private var module: PhoneModule?
    @State private var showSearch = false
    @State private var showSettings = false
    @State private var showPlan = false
    @State private var openTask: String?
    @State private var openNote: String?
    let select: String?

    init(contacts: ContactsSource, initialTab: Tab, select: String?) {
        self.contacts = contacts
        _tab = State(initialValue: initialTab)
        self.select = select
    }

    var tabs: [Tab] { Tab.allCases.filter { $0 != .notes || model.notesOn } }
    var modules: [PhoneModule] { PhoneModule.allCases.filter { $0 != .mail || model.mailOn } }

    var body: some View {
        let p = model.palette
        TabView(selection: $tab) {
            ForEach(tabs) { t in
                NavigationStack {
                    screen(t)
                        .background(WorkspaceBackground(enabled: model.showBackground && t != .notes))
                        .toolbar { toolbar }
                        .navigationDestination(item: $openTask) { id in TaskDetailView(taskId: id).navigationTitle("Task").navigationBarTitleDisplayMode(.inline) }
                        .navigationDestination(item: $openNote) { id in NoteScreen(noteId: id, touch: true).navigationBarTitleDisplayMode(.inline) }
                }
                .tabItem { Label(t.title, systemImage: t.symbol) }
                .tag(t)
                .accessibilityIdentifier("tab-\(t.rawValue)")
            }
        }
        .tint(p.accent)
        .overlay(alignment: .bottom) { UndoBar().padding(.bottom, 52) }
        .environment(\.palette, p)
        .preferredColorScheme(model.theme.colorScheme)
        .onAppear {
            model.systemIsDark = scheme == .dark
            if !tabs.contains(tab) { tab = .myDay }
            applySelection()
        }
        .onChange(of: scheme) { _, s in model.systemIsDark = s == .dark }
        .onChange(of: model.route) { _, r in route(r) }
        .sharedInvites { model.settingsRequest = .account; showSettings = true }
        .onChange(of: model.shared.openRequest) { _, id in if id != nil { module = nil; tab = .lists } }
        // Presented sheets do not inherit the tab view's tint: each gets the link token (D-046), not system blue.
        .sheet(item: $module) { m in moduleSheet(m).environment(model).environment(\.palette, p).tint(p.accent).preferredColorScheme(model.theme.colorScheme) }
        .sheet(isPresented: $showSearch) {
            NavigationStack { SearchSheet { hit in showSearch = false; open(hit) } }
                .environment(model).environment(\.palette, p).tint(p.accent).preferredColorScheme(model.theme.colorScheme)
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack { SettingsView(compact: true).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } } } }
                .environment(model).environment(\.palette, p).tint(p.accent).preferredColorScheme(model.theme.colorScheme)
        }
        .sheet(isPresented: $showPlan) { PlanForMeView().environment(model).environment(\.palette, p).tint(p.accent).preferredColorScheme(model.theme.colorScheme) }
        .fullScreenCover(isPresented: Binding(get: { !model.onboarded }, set: { _ in })) {
            WelcomeView().environment(model).environment(\.palette, p).tint(p.accent).preferredColorScheme(model.theme.colorScheme)
        }
    }

    @ViewBuilder func screen(_ t: Tab) -> some View {
        switch t {
        case .myDay:
            TaskListView(source: .view(.myDay), selection: $openTask, compact: true)
        case .planned:
            // Planned: Month and List (agenda) of the dated tasks (AL1-SPEC-0023 §5); events stay in the Calendar module.
            PlannedView(compact: true) { id in openTask = id }
        case .lists:
            ListsTab(openTask: $openTask, plan: { showPlan = true })
        case .notes:
            NotesTab(openNote: $openNote)
        }
    }

    @ToolbarContentBuilder var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Button { module = nil } label: { Label(model.notesOn ? "To-do and Notes" : "To-do", systemImage: "checklist") }
                ForEach(modules) { m in Button { module = m } label: { Label(m.rawValue, systemImage: m.symbol) } }
            } label: {
                HStack(spacing: 6) {
                    // Compact toolbar: the lowercase two-tone wordmark only (D-046), 22 pt scaling with Dynamic Type;
                    // the leaves are the app icon, the welcome and About.
                    Wordmark()
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                }
            }
            .accessibilityLabel("Switch module")
            .accessibilityHint(modules.map(\.rawValue).joined(separator: ", "))
            .accessibilityIdentifier("module-switcher")
            .accessibilityShowsLargeContentViewer() // bar items do not grow with Dynamic Type (HIG)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { showPlan = true } label: { Image(systemName: "sparkles") }.accessibilityLabel("Plan for me")
            Button { showSearch = true } label: { Image(systemName: "magnifyingglass") }.accessibilityLabel("Search").accessibilityIdentifier("search")
            Button { showSettings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Settings").accessibilityIdentifier("settings")
        }
    }

    @ViewBuilder func moduleSheet(_ m: PhoneModule) -> some View {
        NavigationStack {
            Group {
                switch m {
                case .mail: MailUnavailableView()
                case .calendar: CalendarView(compact: true) { id in module = nil; openTask = id }
                case .contacts: ContactsView(source: contacts, compact: true)
                }
            }
            .background(model.palette.chrome)
            .navigationTitle(m.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { module = nil } } }
        }
    }

    func open(_ hit: SearchHit) {
        switch hit.kind {
        case .task: tab = .lists; openTask = hit.objectId
        case .note: if model.notesOn { tab = .notes; openNote = hit.objectId }
        case .event: module = .calendar; model.route = .event(hit.objectId)
        default: break
        }
    }

    func route(_ r: Route?) {
        guard let r else { return }
        switch r {
        case .task(let id): openTask = id; model.route = nil
        case .note(let id):
            // A link or notification to a note never opens it where Notes are not shown (LIFE-02).
            model.route = nil
            if model.notesOn { tab = .notes; openNote = id }
        case .event: if module != .calendar { module = .calendar }
        }
    }

    /// UI tests open a screen directly: a task or note by title, a module, Settings, search or the calendar.
    func applySelection() {
        guard let select else { return }
        if select == "calendar" { tab = .planned; model.plannedMode = .month }
        else if let m = modules.first(where: { $0.rawValue.lowercased() == select }) { module = m }
        else if select == "settings" { showSettings = true }
        else if select == "plan" { showPlan = true }
        else if select == "search" { showSearch = true }
        else if let t = model.tasks.first(where: { $0.title == select }) { openTask = t.id }
        else if model.notesOn, let n = model.notes.first(where: { $0.title == select }) { tab = .notes; openNote = n.id }
    }
}

/// Lists tab (AL1-SPEC-0024 §4): the views, My lists and groups, Shared lists, Plan for me and More views; a view or
/// list opens its tasks (TODO-LIST-01…03). Settings → Navigation and sign-in open as sheets.
struct ListsTab: View {
    @Environment(AppModel.self) var model
    @Binding var openTask: String?
    let plan: () -> Void
    @State private var source: TaskSource?
    @State private var settingsPage: SettingsPage?
    var body: some View {
        TodoNavigation(selected: source, touch: true, open: { source = $0 }, plan: plan, settings: { settingsPage = $0 })
            .navigationTitle("Lists")
            .navigationDestination(item: $source) { s in
                TaskListView(source: s, selection: $openTask, compact: true)
                    .background(WorkspaceBackground(enabled: model.showBackground))
                    .navigationBarTitleDisplayMode(.inline)
            }
            .sheet(item: $settingsPage) { page in
                NavigationStack {
                    SettingsPageView(page: page)
                        .navigationTitle(page.rawValue)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { settingsPage = nil } } }
                }
                .environment(model).environment(\.palette, model.palette).tint(model.palette.accent).preferredColorScheme(model.theme.colorScheme)
            }
    }
}

/// Notes tab: the chooser (All notes, Favorites, folders, Archive, Trash) as a menu above the list.
struct NotesTab: View {
    @Environment(AppModel.self) var model
    @Environment(\.palette) var p
    @Binding var openNote: String?
    @State private var scope: NotesScope = .all
    @State private var showScopes = false
    var body: some View {
        NotesList(scope: scope, selection: $openNote, compact: true)
            .background(p.chrome)
            .safeAreaInset(edge: .top) {
                HStack {
                    Button { showScopes = true } label: {
                        Label(model.scopeTitle(scope), systemImage: "folder").font(.app(.subheadline, weight: .medium))
                    }
                    .accessibilityIdentifier("notes-scope")
                    Spacer()
                }
                .padding(.horizontal, Space.screen).padding(.top, 4)
            }
            .sheet(isPresented: $showScopes) {
                NavigationStack {
                    NotesScopes(scope: $scope) { showScopes = false }
                        .navigationTitle("Notes")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showScopes = false } } }
                }
                .environment(model).environment(\.palette, p).tint(p.accent)
                .presentationDetents([.medium, .large])
            }
    }
}

struct SearchSheet: View {
    @Environment(\.dismiss) var dismiss
    @State private var query = ""
    let open: (SearchHit) -> Void
    var body: some View {
        SearchView(query: $query, open: open)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search tasks and events")
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .onAppear { if let q = ProcessInfo.processInfo.environment["HEYGENDA_QUERY"] { query = q } }
    }
}

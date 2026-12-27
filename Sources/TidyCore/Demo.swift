import Foundation

/// A made-up Mac for `--demo`: what each page would find on it, its apps, its readings and what "removing" gives. Nothing
/// here exists, so nothing is read, changed or deleted. Storage Map and History have their own, `SpaceLensDemo` and
/// `HistoryDemo`.
public enum Demo {
    /// Names and sentences of things that do not exist. They are not texts of the app, so they stay out of the
    /// translations, which are for what everyone reads.
    public static func text(_ english: String, _ french: String) -> String {
        (Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en").hasPrefix("fr") ? french : english
    }

    static func gb(_ v: Double) -> Int64 { Int64((v * 1_000_000_000).rounded()) }
    private static let home = URL(fileURLWithPath: "/Users/demo")

    // MARK: The disk

    public static let storage = SystemMonitor.Storage(name: "Macintosh HD", total: gb(494.4), available: gb(142.8))
    public static let purgeable: Int64 = gb(18.3)
    public static let parts: [StorageBreakdown.Part] = [
        .init(kind: .applications, bytes: gb(46.2)), .init(kind: .documents, bytes: gb(43)), .init(kind: .media, bytes: gb(38.4)),
        .init(kind: .photos, bytes: gb(6.1)),
    ]

    /// What hides in System Data, as `SystemData.measure` gives it.
    public static let systemData: [SystemData.Entry] = [
        .init(kind: .snapshots, size: nil, count: 2, removable: 1),
        .init(kind: .swap, size: gb(17.4)), .init(kind: .developer, size: gb(13.4)), .init(kind: .caches, size: gb(8.2)),
        .init(kind: .appleIntelligence, size: gb(7.2),
              models: [.init(kind: .core, bytes: gb(4.6)), .init(kind: .image, bytes: gb(1.8)), .init(kind: .photosCleanUp, bytes: gb(0.8))]),
    ]

    // MARK: What the pages find

    private static func item(_ id: String, _ title: String, _ subtitle: String, _ size: Double? = nil, at path: String? = nil, safe: Bool = false,
                             ticked: Bool = false, forGood: Bool = false, badge: String? = nil, action: ItemAction? = nil) -> ResultItem {
        let url = home.appendingPathComponent(path ?? "Demo/\(id)")
        return ResultItem(id: "demo:\(id)", title: title, subtitle: subtitle, size: size.map(gb), url: url,
                          action: action ?? (forGood ? .delete(url) : .trash(url)), selectedByDefault: ticked, badge: badge, costsNothing: safe)
    }

    private static func group(_ id: String, _ title: String, _ items: [ResultItem]) -> ResultGroup {
        ResultGroup(id: id, title: title, description: "", symbol: "", items: items)
    }

    private static func title(_ category: String) -> String { CleanupEngine.categories.first { $0.id == category }?.title ?? category }

    public static func cleanup() -> [ResultGroup] {
        func safe(_ id: String, _ name: String, _ line: String, _ size: Double, _ path: String) -> ResultItem {
            item(id, name, line, size, at: path, safe: true, ticked: true)
        }
        return [
            group("xcode", title("xcode"), [
                safe("x1", "DerivedData", text("Build products, made again on the next build", "Produits de compilation, refaits à la prochaine compilation"), 4.2, "Library/Developer/Xcode/DerivedData"),
            ]),
            group("user-cache", title("user-cache"), [
                safe("c1", "Partition", text("Previews and songs already played", "Aperçus et morceaux écoutés"), 1.4, "Library/Caches/com.partition.player"),
                safe("c2", "Relais", text("Pictures and videos already seen", "Images et vidéos déjà vues"), 0.9, "Library/Caches/com.relais.messages"),
                safe("c3", "Esquisse", text("Document thumbnails", "Vignettes de documents"), 0.6, "Library/Caches/com.esquisse.mac"),
                safe("c4", "Carnet", text("Search index", "Index de recherche"), 0.4, "Library/Caches/com.carnet.notes"),
            ]),
            group("dev-tools", title("dev-tools"), [
                safe("d1", "npm", text("Packages already downloaded", "Paquets déjà téléchargés"), 2.1, ".npm/_cacache"),
                safe("d2", "Homebrew", text("Archives of installed formulae", "Archives des formules installées"), 0.7, "Library/Caches/Homebrew"),
                safe("d3", "pip", text("Python packages already downloaded", "Paquets Python déjà téléchargés"), 0.5, "Library/Caches/pip"),
            ]),
            group("incomplete-downloads", title("incomplete-downloads"), [
                safe("p1", "sauvegarde-site.zip.crdownload", text("Last written 5 weeks ago", "Dernière écriture il y a 5 semaines"), 1.2, "Downloads/sauvegarde-site.zip.crdownload"),
            ]),
            group("user-logs", title("user-logs"), [
                safe("l1", text("App logs", "Journaux d’apps"), text("412 files", "412 fichiers"), 0.31, "Library/Logs/Apps"),
                safe("l2", text("Crash reports", "Rapports de plantage"), text("18 files", "18 fichiers"), 0.09, "Library/Logs/DiagnosticReports"),
            ]),
            group("local-models", title("local-models"), [
                item("m1", "qwen2.5:14b", text("Ollama, used 3 months ago", "Ollama, utilisé il y a 3 mois"), 9, at: ".ollama/qwen", forGood: true),
                item("m2", "llama3.1:8b", text("Ollama, used last week", "Ollama, utilisé la semaine dernière"), 4.9, at: ".ollama/llama", forGood: true),
                item("m3", "mistral:7b", text("Ollama, used 5 months ago", "Ollama, utilisé il y a 5 mois"), 4.1, at: ".ollama/mistral", forGood: true),
                item("m4", "nomic-embed-text", text("Ollama, used yesterday", "Ollama, utilisé hier"), 0.2, at: ".ollama/nomic", forGood: true),
            ]),
            group("ios-backups", title("ios-backups"), [
                item("b1", "iPhone", text("Backup of 14 March 2025", "Sauvegarde du 14 mars 2025"), 14.6, at: "Library/Application Support/MobileSync/Backup/iPhone"),
            ]),
            group("docker", title("docker"), [
                item("k1", "docker system prune", text("Stopped containers, unused images, build cache", "Conteneurs arrêtés, images orphelines, cache de compilation"), 6.8, forGood: true),
            ]),
            group("app-caches", title("app-caches"), [
                item("w1", "Safari", text("Safari is open", "Safari est ouverte"), 2.6, at: "Library/Containers/com.apple.Safari", badge: text("Open", "Ouverte")),
                item("w2", "Boussole", text("Closed", "Fermée"), 1.9, at: "Library/Application Support/Boussole"),
            ]),
            group("trash", title("trash"), [
                item("t1", text("Trash", "Corbeille"), text("31 items", "31 éléments"), 2.4, at: ".Trash/items", forGood: true),
            ]),
        ]
    }

    public static func clutter() -> [ResultGroup] {
        let old = text("Old", "Ancien")
        let sizes = [0.0081, 0.0079, 0.0078, 0.0076, 0.0075]
        return [
            group("large-old", String(localized: "Large & Old Files"), [
                item("f1", text("wedding-2023.mov", "mariage-2023.mov"), text("~/Movies, opened 1 year ago", "~/Vidéos, ouvert il y a 1 an"), 14.2, badge: old),
                item("f2", text("holiday.mov", "vacances.mov"), text("~/Movies, opened 2 years ago", "~/Vidéos, ouvert il y a 2 ans"), 11.6, badge: old),
                item("f3", "Final Cut Backups", text("~/Movies, opened 1 year ago", "~/Vidéos, ouvert il y a 1 an"), 4.8, badge: old),
                item("f4", "Backup 2024.zip", text("~/Downloads, opened 10 months ago", "~/Téléchargements, ouvert il y a 10 mois"), 3.1),
            ]),
            group("project-artifacts", String(localized: "Project Build Folders"), [
                item("n1", "shop-web/node_modules", text("Rebuilds with npm install", "Se refait avec npm install"), 6.9),
                item("n2", "experiments/target", text("Project untouched for 13 months", "Projet inactif depuis 13 mois"), 4.1),
                item("n3", "shop-web/.next", text("Made by a build", "Produit par une compilation"), 0.58),
            ]),
            group("downloads", String(localized: "Downloads"), [
                item("i1", "Installer.dmg", text("Disk image, opened 4 months ago", "Image disque, ouverte il y a 4 mois"), 1.8),
                item("i2", "Xcode-beta.xip", text("Archive, opened 6 months ago", "Archive, ouverte il y a 6 mois"), 1.2),
            ]),
            group("duplicates", String(localized: "Duplicates"), [
                item("u1", "talk-recording (1).mp4", text("Copy of talk-recording.mp4", "Copie de talk-recording.mp4"), 1.6),
            ]),
            group("similar", String(localized: "Similar Images"), sizes.enumerated().map { i, size in
                item("s\(i + 2)", "IMG_418\(i + 2)", text("Looks like IMG_4181", "Ressemble à IMG_4181"), size, at: "Pictures/IMG_418\(i + 2).jpg")
            }),
            group("icloud-downloads", String(localized: "Keep Only in iCloud"), [
                item("o1", "Archives 2023", text("iCloud Drive, opened 1 year ago", "iCloud Drive, ouvert il y a 1 an"), 3.4, action: .evict(home.appendingPathComponent("iCloud/Archives 2023"))),
                item("o2", text("Team presentation.key", "Présentation équipe.key"), text("iCloud Drive, opened 7 months ago", "iCloud Drive, ouvert il y a 7 mois"), 0.42, action: .evict(home.appendingPathComponent("iCloud/Presentation.key"))),
            ]),
            group("git-worktrees", String(localized: "Finished Git Worktrees"), [
                item("j1", text("shop-web, branch payment-v2", "shop-web, branche paiement-v2"), text("Merged 3 weeks ago", "Fusionnée il y a 3 semaines"), 1.2),
                item("j2", text("mobile-app, branch fix-login", "mobile-app, branche fix-login"), text("Merged 2 months ago", "Fusionnée il y a 2 mois"), 0.8),
            ]),
        ]
    }

    public static func loginItems() -> ResultGroup {
        let line = text("Opens when you log in", "S’ouvre à l’ouverture de session")
        return group("login-items", String(localized: "Login Items"), ["Relais", "Carnet", "Studio Audio"].enumerated().map { i, name in
            item("a\(i + 1)", name, line, action: .removeLoginItem(name: name, path: "/Applications/\(name).app"))
        })
    }

    public static func performance() -> [ResultGroup] {
        func agent(_ id: String, _ label: String, _ line: String, badge: String? = nil) -> ResultItem {
            item(id, label, line, badge: badge, action: .removeLaunchItem(home.appendingPathComponent("Library/LaunchAgents/\(label).plist"), admin: false))
        }
        return [
            group("background-items", String(localized: "Background Items"), [
                agent("e1", "com.relais.helper", String(localized: "User agent")),
                agent("e2", "com.boussole.updater", String(localized: "Agent for all users")),
                agent("e3", "com.vieille-app.sync", text("Its app is no longer installed", "Introuvable : l’app n’est plus installée"), badge: String(localized: "Broken")),
            ]),
            group("maintenance", String(localized: "Maintenance Tasks"), [
                item("q1", String(localized: "Flush DNS Cache"), text("When a site no longer opens. Last run 2 months ago.", "Quand un site ne s’ouvre plus. Dernière exécution il y a 2 mois.")),
                item("q2", String(localized: "Reindex Spotlight"), text("When search no longer finds your files.", "Quand la recherche ne trouve plus vos fichiers.")),
                item("q3", String(localized: "Repair Disk Permissions"), text("When your files refuse to open.", "Quand vos fichiers refusent de s’ouvrir.")),
                item("q4", String(localized: "Run Maintenance Scripts"), String(localized: "Runs the daily, weekly and monthly system scripts.")),
            ]),
            group("snapshots", String(localized: "Time Machine Snapshots"), [
                item("h2", text("25 December, 21:40", "25 décembre, 21:40"), String(localized: "Local Time Machine snapshot"), action: .deleteSnapshot(uuid: "demo", name: "demo")),
            ]),
        ]
    }

    public static func protection(firewallOff: Bool = true) -> [ResultGroup] {
        let settings = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension")!
        var firewall = ResultItem(id: "security:firewall", title: String(localized: "Firewall"),
                                  subtitle: String(localized: "Incoming connections are not filtered. Turn it on in Network › Firewall."),
                                  action: .open(settings), selectedByDefault: false, badge: String(localized: "Off"))
        firewall.category = "security-settings"
        func permission(_ id: String, _ app: String, _ line: String) -> ResultItem { item(id, app, line, action: .run(Command("/usr/bin/true"), admin: false)) }
        return [
            group("security-settings", String(localized: "Security Settings"), firewallOff ? [firewall] : []),
            group("privacy", String(localized: "Privacy"), [
                item("z1", text("Safari, browsing history", "Safari, historique de navigation"), text("Safari is open", "Safari est ouverte"), 0.024, badge: text("Open", "Ouverte")),
                item("z2", text("Boussole, cookies", "Boussole, cookies"), text("You will have to sign in to sites again", "Vous devrez vous reconnecter aux sites"), 0.011),
                item("z3", text("Recent documents of apps", "Documents récents des apps"), text("14 apps", "14 apps"), 0.002),
                item("z4", text("Recent servers", "Serveurs récents"), text("3 servers", "3 serveurs"), 0.001),
            ]),
            group("permissions", String(localized: "Application Permissions"), [
                permission("y1", "Relais", text("Camera, microphone", "Caméra, micro")),
                permission("y2", "Montage", text("Documents folder, removable volumes", "Dossier Documents, volumes amovibles")),
                permission("y3", "Terminal+", text("Full Disk Access", "Accès complet au disque")),
            ]),
        ].filter { !$0.isEmpty }
    }

    public static func updates() -> [ResultGroup] {
        func update(_ id: String, _ app: String, _ now: String, _ next: String, brew: Bool = false) -> ResultItem {
            let line = brew ? text("\(now), \(next) is available in Homebrew", "\(now), la \(next) est disponible dans Homebrew")
                : text("\(now), \(next) is available", "\(now), la \(next) est disponible")
            return ResultItem(id: "update:/Applications/\(app).app", title: app, subtitle: line, url: URL(fileURLWithPath: "/Applications/\(app).app"),
                              action: .open(home), selectedByDefault: false, badge: next)
        }
        return [
            group("updates", String(localized: "App Updater"), [
                update("g1", "Montage", "11.0.1", "11.1"), update("g2", "Forge", "4.8.2", "4.9"), update("g3", "Relais", "25.11", "25.12"),
                update("g4", "ripgrep", "14.1.1", "15.0", brew: true), update("g5", "Boussole", "131", "132"),
            ]),
            group("leftovers", String(localized: "App Leftovers"), [
                item("r1", "com.vieille-app", text("Application Support, preferences", "Application Support, préférences"), 0.62),
                item("r2", "io.panorama.viewer", text("Container", "Conteneur"), 0.31),
                item("r3", "Atelier 3", text("Found by its name. Check that you do not need it.", "Trouvé par son nom. Vérifiez qu’il vous est inutile."), 1.1, badge: text("To check", "À vérifier")),
            ]),
        ]
    }

    // MARK: Apps

    /// A made-up app, with the coloured tile that stands for its icon.
    public struct App: Sendable, Identifiable {
        public var id: String { bundleID }
        public let name, version, bundleID, symbol: String
        public let size: Double, daysAgo: Int
        public let color: UInt32
        public let source: String
        public var url: URL { URL(fileURLWithPath: "/Applications/\(name).app") }
    }

    private static func app(_ name: String, _ version: String, _ size: Double, _ daysAgo: Int, _ color: UInt32, _ symbol: String, _ bundleID: String, _ source: String) -> App {
        App(name: name, version: version, bundleID: bundleID, symbol: symbol, size: size, daysAgo: daysAgo, color: color, source: source)
    }

    public static let apps: [App] = [
        app("Atelier Photo", "27.1", 6.45, 1, 0x3557C9, "photo", "com.atelier.photo", "App Store"),
        app("Montage", "11.0.1", 5.36, 61, 0x7A3FB5, "film", "com.montage.studio", "App Store"),
        app("Studio Audio", "8.2", 4.9, 214, 0xC4632B, "waveform", "fr.studioaudio.app", ""),
        app("Forge", "4.8.2", 4.39, 0, 0x31363F, "chevron.left.forwardslash.chevron.right", "com.forge.build", "App Store"),
        app("Base+", "2.4", 3.46, 1, 0x0F7F79, "cylinder.split.1x2", "io.baseplus.client", ""),
        app("Planète", "7.3", 3.4, 336, 0x1F7F4A, "globe", "org.planete.globe", ""),
        app("Esquisse", "104", 3.02, 8, 0xD14B6A, "pencil", "com.esquisse.mac", ""),
        app("Classeur", "16.9", 2.82, 3, 0x2C8A4B, "tablecells", "com.classeur.app", "App Store"),
        app("Boussole", "131", 2.34, 0, 0x2673D9, "magnifyingglass", "com.boussole.browser", "Homebrew"),
        app("Conteneurs", "4.37", 2.28, 0, 0x1C6FB0, "shippingbox", "io.conteneurs.desktop", "Homebrew"),
        app("Orbite", "1.8", 2.2, 275, 0x57489C, "gamecontroller", "com.orbite.jeu", "Steam"),
        app("Traduction", "5.0", 2.1, 15, 0x8A6A1F, "bubble.left", "com.traduction.mac", "App Store"),
        app("Relais", "25.11", 1.44, 0, 0x5A4FCF, "bubble.left", "com.relais.messages", ""),
        app("Partition", "1.2", 1.1, 0, 0xC23B4B, "music.note", "com.partition.player", "App Store"),
        app("Coffre", "8.10", 0.36, 1, 0x3B4A63, "lock", "com.coffre.app", ""),
        app("Carnet", "3.4", 0.35, 0, 0xB98A1D, "book", "com.carnet.notes", "App Store"),
        app("Lecteur", "3.0", 0.2, 153, 0x44505F, "play.rectangle", "org.lecteur.player", "Homebrew"),
        app("Terminal+", "1.9", 0.07, 0, 0x1F2329, "terminal", "dev.terminalplus", "Homebrew"),
    ]

    public static func installedApps(now: Date = Date()) -> [InstalledApp] {
        apps.map { a in
            var app = InstalledApp(url: a.url, name: a.name, bundleID: a.bundleID, size: gb(a.size * 0.9))
            app.store = InstalledApp.Store(rawValue: a.source) ?? .other
            app.lastUsed = now.addingTimeInterval(-Double(a.daysAgo) * 86_400 - 60)
            return app
        }
    }

    public static func cask(of app: InstalledApp) -> HomebrewCask? {
        guard let found = apps.first(where: { $0.url == app.url }), found.source == "Homebrew" else { return nil }
        return HomebrewCask(token: found.name.lowercased(), prefix: URL(fileURLWithPath: "/nonexistent/homebrew"))
    }

    public static func leftovers(of app: InstalledApp) -> [Leftover] {
        guard let found = apps.first(where: { $0.url == app.url }) else { return [] }
        let library = home.appendingPathComponent("Library"), id = found.bundleID
        func file(_ path: String, _ share: Double, _ kind: Leftover.Kind, selected: Bool = true, note: String? = nil) -> Leftover {
            let url = library.appendingPathComponent(path)
            return Leftover(url: url, size: gb(found.size * share), kind: kind, action: .trash(url), selected: selected, note: note)
        }
        return [
            file("Application Support/\(found.name)", 0.07, .supportingFiles), file("Caches/\(id)", 0.025, .caches),
            file("Preferences/\(id).plist", 0.0005, .preferences),
            file("Group Containers/\(id).shared", 0.0045, .container, selected: false,
                 note: text("Found by a similar identifier. Check it.", "Trouvé par un identifiant proche. Vérifiez.")),
        ]
    }

    // MARK: Readings

    /// `strained` is a Mac that is short on memory, with a worn battery.
    public static func memory(strained: Bool = false) -> SystemMonitor.Memory {
        strained ? .init(total: gb(24), active: gb(14.9), wired: gb(4.1), compressed: gb(4.1), available: gb(0.9), swapUsed: gb(6.2), pressureLevel: 4)
            : .init(total: gb(24), active: gb(10.2), wired: gb(4.1), compressed: gb(4.1), available: gb(5.6), swapUsed: gb(1.2), pressureLevel: 1)
    }

    public static func cpu(strained: Bool = false) -> SystemMonitor.CPU {
        strained ? .init(user: 0.45, system: 0.19, idle: 0.36, uptime: 34 * 86_400) : .init(user: 0.11, system: 0.09, idle: 0.8, uptime: 12 * 86_400 + 4 * 3_600)
    }

    public static func battery(strained: Bool = false) -> SystemMonitor.Battery {
        .init(percent: 80, isCharging: false, isPluggedIn: true, isCharged: false, minutesRemaining: nil, minutesToFull: nil,
              cycleCount: strained ? 1_042 : 142, healthPercent: strained ? 68 : 94, temperature: 31)
    }

    public static let network = SystemMonitor.Network(download: 2_100_000, upload: 200_000, interface: "en0", connected: true, received: gb(18.4), sent: gb(3.1))
    public static let networkInfo = SystemMonitor.NetworkInfo(kind: .wifi, interface: "en0", name: text("Home 5G", "Maison 5G"), security: .init(coreWLAN: 11))
    public static let speed: (download: Double, upload: Double) = (39_000_000, 6_000_000)

    public static let consumers: [SystemMonitor.Consumer] = [
        .init(name: "Boussole", pid: nil, memory: gb(3.3), cpu: 3.1), .init(name: "Forge", pid: nil, memory: gb(2.7), cpu: 8.4),
        .init(name: "Relais", pid: nil, memory: gb(1.2), cpu: 0.9), .init(name: "Atelier Photo", pid: nil, memory: gb(0.9), cpu: 1.6),
        .init(name: "Partition", pid: nil, memory: gb(0.4), cpu: 0.3),
    ]

    public static let drives: [SystemMonitor.Drive] = [
        .init(url: URL(fileURLWithPath: "/Volumes/Sauvegarde T7"), name: text("Backup T7", "Sauvegarde T7"), total: gb(1_000), available: gb(258), format: "APFS", isDiskImage: false),
        .init(url: URL(fileURLWithPath: "/Volumes/Photos"), name: text("Photo key", "Clé photos"), total: gb(64), available: gb(2.1), format: "exFAT", isDiskImage: false),
    ]

    public static func bluetooth(low: Bool = false) -> [SystemMonitor.BluetoothDevice] {
        [
            .init(name: text("Mouse", "Souris"), kind: "Mouse", batteries: [.init(label: "", percent: low ? 8 : 64)]),
            .init(name: text("Headphones", "Casque"), kind: "Headphones",
                  batteries: [.init(label: "Left", percent: 82), .init(label: "Right", percent: 85), .init(label: "Case", percent: 40)]),
            .init(name: text("Keyboard", "Clavier"), kind: "Keyboard", batteries: []),
        ]
    }

    public static let trash = TrashSize.Reading(size: gb(2.4), apps: 0)

    public static func health(strained: Bool = false, facts: Bool = true, skipped: Set<String> = []) -> MacHealth {
        let updates = facts && !strained ? AppFacts(updates: ["Montage", "Forge", "Relais", "ripgrep", "Boussole"], unused: []) : nil
        let checked = History.Entry(date: Date(), items: 1, trashed: 1, scanned: 1, threats: 0)
        let all = MacHealth.current(entries: [checked], hasFullDiskAccess: true, screenCleaningDue: false, uptime: strained ? 0 : 12 * 86_400,
                                    driveHealth: strained ? .failing : .good, apps: updates, skipped: SkippedRecommendations(), trash: trash,
                                    limits: { var l = HealthAlerts.Settings(); l.trashLimit = gb(5); return l }(), storage: storage,
                                    batteryHealth: .some(strained ? 68 : 94), memoryPressure: strained ? 4 : 1)
        return MacHealth(recommendations: all.recommendations.filter { !skipped.contains($0.id) })
    }

    // MARK: Doing nothing

    /// What a run would say after "processing" `items`: nothing was touched, the figures are the items' own.
    public static func run(_ items: [ResultItem]) -> ActionReport {
        var report = ActionReport()
        report.succeeded = items
        // Any identity will do: a move that never happened is never put back for real.
        guard let identity = FileIdentity.read(URL(fileURLWithPath: "/")) else { return report }
        report.moved = items.filter { $0.removal == .trash }.map { item in
            TrashMove(receipt: report.receipt, itemID: item.id, title: item.title, original: item.url?.path ?? "/Users/demo/\(item.title)",
                      trashed: "/Users/demo/.Trash/\(item.title)", identity: identity, folder: "demo", bytes: item.size ?? 0, category: item.category)
        }
        return report
    }

    public static func putBack(_ moves: [TrashMove]) -> PutBackReport {
        var report = PutBackReport()
        report.restored = moves
        return report
    }

    /// A run that could not do everything: an app in the way, a file changed since the scan, a folder macOS protects.
    public static func runWithFailures(_ items: [ResultItem]) -> ActionReport {
        let reasons: [String: String] = [
            "demo:c2": text("Relais is open and uses its cache", "Relais est ouverte et utilise son cache"),
            "demo:p1": text("Changed since the scan. Left in place to be safe.", "Modifié depuis l’analyse. Laissé en place par prudence."),
            "demo:l2": text("macOS protects it. Allow TidyMac to read the whole disk.", "macOS en protège l’accès. Autorisez TidyMac à lire tout le disque."),
        ]
        var report = run(items.filter { reasons[$0.id] == nil })
        for item in items { if let reason = reasons[item.id] { report.failed.append((item, reason)) } }
        report.needsAccess = items.filter { $0.id == "demo:l2" }
        return report
    }

    public static func uninstall(_ app: InstalledApp, leftovers: [Leftover], cask: HomebrewCask?) -> ParentFirstReport {
        let parent = ResultItem(title: app.name, size: app.size, url: app.url,
                                action: cask.map { .homebrewUninstall(app: app.url, cask: $0) } ?? .trash(app.url))
        let files = leftovers.map { ResultItem(title: $0.url.lastPathComponent, size: $0.size, url: $0.url, action: $0.action) }
        // One app stands for those macOS does not let go of.
        if app.bundleID == "org.planete.globe" {
            var report = ActionReport()
            report.failed = [(parent, "")]
            report.needsAccess = [parent]
            return ParentFirstReport(report: report, parentRemoved: false)
        }
        return ParentFirstReport(report: run([parent] + files), parentRemoved: true)
    }
}

extension Demo {
    /// `run`, with the moment a real one takes.
    public static func pretend(_ items: [ResultItem]) async -> ActionReport {
        try? await Task.sleep(nanoseconds: 400_000_000)
        return run(items)
    }
}

extension Demo {
    public static func gigabytes(_ v: Double) -> Int64 { gb(v) }
}

extension SystemMonitor.Storage {
    /// A made-up disk.
    public static func made(name: String, total: Int64, available: Int64) -> SystemMonitor.Storage { .init(name: name, total: total, available: available) }
}

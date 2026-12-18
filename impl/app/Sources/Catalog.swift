import UIKit

final class AppIcons {
    static let shared = AppIcons()
    private let cache = NSCache<NSString, UIImage>()
    private var pending: [String: [(UIImage?) -> Void]] = [:]
    private var missing = Set<String>()
    private init() { cache.countLimit = 200; cache.totalCostLimit = 16 * 1024 * 1024 }
    private func key(_ app: InstalledApp) -> String { "\(app.bundleID)\n\(app.path)\n\(app.version)" }
    func load(_ app: InstalledApp, completion: @escaping (UIImage?) -> Void) {
        let identity = key(app)
        if let image = cache.object(forKey: identity as NSString) { completion(image); return }
        if missing.contains(identity) { completion(nil); return }
        if pending[identity] != nil { pending[identity]?.append(completion); return }
        pending[identity] = [completion]
        let scale = UIScreen.main.scale
        DispatchQueue.global(qos: .utility).async {
            let root = Paths.url(app.path)
            let info = NSDictionary(contentsOf: root.appendingPathComponent("Info.plist"))
            let icons = info?["CFBundleIcons"] as? [String: Any]
            let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
            let declared = primary?["CFBundleIconFiles"] as? [String] ?? info?["CFBundleIconFiles"] as? [String] ?? []
            // Prefer declared primary icons (larger entries first), then legacy
            // metadata, then generic filenames that may also be unrelated assets.
            var names = Array(declared.reversed())
            if let name = info?["CFBundleIconFile"] as? String { names.append(name) }
            names += ["AppIcon60x60", "Icon", "icon"]
            var found = app.bundleID.withCString { hd_application_icon($0, Double(scale)) }
            if found == nil {
                for name in names {
                    let stem = (name as NSString).deletingPathExtension
                    let candidates = ["@3x.png", "@2x.png", ".png"].map { stem + $0 } + [name]
                    for candidate in candidates {
                        if let image = UIImage(contentsOfFile: root.appendingPathComponent(candidate).path) { found = image; break }
                    }
                    if found != nil { break }
                }
            }
            if let image = found {
                // Decode and downsample away from the scrolling thread.
                let format = UIGraphicsImageRendererFormat(); format.scale = scale
                let renderer = UIGraphicsImageRenderer(size: CGSize(width: 44, height: 44), format: format)
                found = renderer.image { _ in
                    UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 44, height: 44), cornerRadius: 10).addClip()
                    image.draw(in: CGRect(x: 0, y: 0, width: 44, height: 44))
                }
            }
            DispatchQueue.main.async {
                if let image = found { self.cache.setObject(image, forKey: identity as NSString, cost: Int(44 * scale) * Int(44 * scale) * 4) }
                else { self.missing.insert(identity) }
                let completions = self.pending.removeValue(forKey: identity) ?? []
                for completion in completions { completion(found) }
            }
        }
    }
}

final class CatalogController: HouseTableController, UISearchResultsUpdating {
    private let system: Bool
    private let search = UISearchController(searchResultsController: nil)
    private var apps: [InstalledApp] = []; private var filteredApps: [InstalledApp] = []
    private var images: [DumpImage] = []; private var filteredImages: [DumpImage] = []
    private var loading = false; private var problem: String?; private var note: String?
    private var filterRevision = 0
    private let filterQueue: OperationQueue = {
        let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated; return queue
    }()
    init(system: Bool) { self.system = system; super.init() }
    required init?(coder: NSCoder) { fatalError("Use init(system:)") }
    deinit { filterQueue.cancelAllOperations() }
    override func viewDidLoad() {
        super.viewDidLoad(); title = L(system ? "tab_system" : "tab_apps")
        search.searchResultsUpdater = self; search.obscuresBackgroundDuringPresentation = false
        search.searchBar.placeholder = L(system ? "search_system" : "search_apps")
        navigationItem.searchController = search; definesPresentationContext = true
        refreshControl = UIRefreshControl(); refreshControl?.addTarget(self, action: #selector(reload), for: .valueChanged)
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "arrow.clockwise"), style: .plain, target: self, action: #selector(reload))
        navigationItem.rightBarButtonItem?.accessibilityLabel = L("refresh")
        reload()
    }
    @objc private func reload() {
        guard !loading else { return }; loading = true; problem = nil
        navigationItem.rightBarButtonItem?.isEnabled = false
        // Search can leave no visible rows while the retained inventory is
        // nonempty. Refresh must replace that old no-results/retry state too.
        let empty = system ? filteredImages.isEmpty : filteredApps.isEmpty
        if empty { showEmpty(L("loading")) }
        if system {
            HDumpClient.shared.systemImages { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .success(let images):
                    self.images = images; self.note = images.contains { $0.kind == "shared-cache" } ? nil : L("cache_unavailable")
                    if images.isEmpty { self.problem = self.note }
                case .failure(let error): self.problem = error.localizedDescription
                }
                self.finish()
            }
        } else {
            HDumpClient.shared.apps { [weak self] result in
                guard let self = self else { return }
                switch result { case .success(let apps): self.apps = apps; case .failure(let error): self.problem = error.localizedDescription }
                self.finish()
            }
        }
    }
    private func finish() { loading = false; navigationItem.rightBarButtonItem?.isEnabled = true; refreshControl?.endRefreshing(); filter() }
    func updateSearchResults(for searchController: UISearchController) { filter() }
    private func filter() {
        let query = search.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        filterRevision += 1; let revision = filterRevision
        filterQueue.cancelAllOperations()
        guard !query.isEmpty else {
            filteredApps = apps; filteredImages = images; displayResults(); return
        }
        let apps = self.apps; let images = self.images
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let operation = operation, !operation.isCancelled else { return }
            var matchedApps: [InstalledApp] = []; var matchedImages: [DumpImage] = []
            for app in apps {
                if operation.isCancelled { return }
                if "\(app.name) \(app.bundleID) \(app.version)".localizedCaseInsensitiveContains(query) { matchedApps.append(app) }
            }
            for image in images {
                if operation.isCancelled { return }
                if "\(image.name) \(image.path)".localizedCaseInsensitiveContains(query) { matchedImages.append(image) }
            }
            if operation.isCancelled { return }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.filterRevision == revision else { return }
                self.filteredApps = matchedApps; self.filteredImages = matchedImages; self.displayResults()
            }
        }
        filterQueue.addOperation(operation)
    }
    private func displayResults() {
        tableView.reloadData()
        let empty = system ? filteredImages.isEmpty : filteredApps.isEmpty
        if empty { showEmpty(problem ?? L(loading ? "loading" : "no_results"), action: loading ? nil : { [weak self] in self?.reload() }) }
        else { showEmpty(nil) }
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { system ? filteredImages.count : filteredApps.count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        LF("item_count", system ? filteredImages.count : filteredApps.count)
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        // Refresh may finish while another tab/detail is visible. Retain the
        // failure alongside the last inventory instead of losing an offscreen alert.
        let messages: [String?] = system ? [problem, note] : [problem, L("apps_footer")]
        if system && problem == note { return problem }
        return messages.compactMap { $0 }.joined(separator: "\n\n")
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if system {
            let image = filteredImages[indexPath.row]
            return row(title: image.name, detail: image.path, symbol: "shippingbox", badge: image.kind == "shared-cache" ? L("cache_badge") : nil)
        }
        let app = filteredApps[indexPath.row]
        let cell = row(title: app.name, detail: "\(app.bundleID)\n\(L("version")) \(app.version)", symbol: "app", badge: encryptionBadge(app.encrypted))
        let identity = "\(app.bundleID)\n\(app.path)\n\(app.version)"; (cell as? HouseCell)?.representedIdentifier = identity
        AppIcons.shared.load(app) { [weak cell] image in
            guard let cell = cell as? HouseCell, cell.representedIdentifier == identity,
                  let image = image, var config = cell.contentConfiguration as? UIListContentConfiguration else { return }
            config.image = image; cell.contentConfiguration = config
        }
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let detail: ExportController = system ? ExportController(image: filteredImages[indexPath.row]) : ExportController(app: filteredApps[indexPath.row])
        navigationController?.pushViewController(detail, animated: true)
    }
}

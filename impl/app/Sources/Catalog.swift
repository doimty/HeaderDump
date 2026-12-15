import UIKit

enum SystemCatalog {
    static func load(completion: @escaping ([DumpImage], String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let json = Paths.copy(hd_copy_cache_paths_json())
            let cached = (try? JSONDecoder().decode([String].self, from: Data(json.utf8))) ?? []
            var images: [String: DumpImage] = [:]
            for path in cached {
                images[path] = DumpImage(name: (path as NSString).lastPathComponent, path: path, kind: "shared-cache", encrypted: false)
            }
            for root in ["/System/Library/Frameworks", "/System/Library/PrivateFrameworks", "/usr/lib"] {
                let host = Paths.url(root)
                guard let walker = FileManager.default.enumerator(at: host, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [.skipsHiddenFiles]) else { continue }
                for case let url as URL in walker {
                    let relative = String(url.path.dropFirst(host.path.count))
                    if relative.split(separator: "/").count > 8 { walker.skipDescendants(); continue }
                    if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true { walker.skipDescendants(); continue }
                    if url.pathExtension == "framework" {
                        let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist"))
                        let name = info?["CFBundleExecutable"] as? String ?? url.deletingPathExtension().lastPathComponent
                        let binary = url.appendingPathComponent(name)
                        let real = root + relative + "/" + name
                        if images[real] == nil { images[real] = DumpImage(name: name, path: real, kind: "framework", encrypted: false) }
                        // Some public frameworks contain nested frameworks, so retain traversal.
                        _ = binary
                    } else if url.pathExtension == "dylib" {
                        let path = root + relative
                        if images[path] == nil { images[path] = DumpImage(name: url.lastPathComponent, path: path, kind: "dylib", encrypted: false) }
                    }
                }
            }
            let sorted = images.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            let note = cached.isEmpty ? L("cache_unavailable") : nil
            DispatchQueue.main.async { completion(sorted, note) }
        }
    }
}

final class AppIcons {
    static let shared = AppIcons()
    private let cache = NSCache<NSString, UIImage>()
    func load(_ app: InstalledApp, completion: @escaping (UIImage?) -> Void) {
        if let image = cache.object(forKey: app.path as NSString) { completion(image); return }
        DispatchQueue.global(qos: .utility).async {
            let root = Paths.url(app.path)
            let info = NSDictionary(contentsOf: root.appendingPathComponent("Info.plist"))
            let icons = info?["CFBundleIcons"] as? [String: Any]
            let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
            var names = primary?["CFBundleIconFiles"] as? [String] ?? info?["CFBundleIconFiles"] as? [String] ?? []
            if let name = info?["CFBundleIconFile"] as? String { names.append(name) }
            names += ["AppIcon60x60", "Icon", "icon"]
            var found: UIImage?
            for name in names.reversed() {
                let stem = (name as NSString).deletingPathExtension
                for suffix in ["@3x.png", "@2x.png", ".png", ""] {
                    if let image = UIImage(contentsOfFile: root.appendingPathComponent(stem + suffix).path) { found = image; break }
                }
                if found != nil { break }
            }
            if let image = found {
                // Decode and downsample away from the scrolling thread.
                let renderer = UIGraphicsImageRenderer(size: CGSize(width: 44, height: 44))
                found = renderer.image { _ in
                    UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 44, height: 44), cornerRadius: 10).addClip()
                    image.draw(in: CGRect(x: 0, y: 0, width: 44, height: 44))
                }
            }
            if let image = found { self.cache.setObject(image, forKey: app.path as NSString) }
            DispatchQueue.main.async { completion(found) }
        }
    }
}

final class CatalogController: HouseTableController, UISearchResultsUpdating {
    private let system: Bool
    private let search = UISearchController(searchResultsController: nil)
    private var apps: [InstalledApp] = []; private var filteredApps: [InstalledApp] = []
    private var images: [DumpImage] = []; private var filteredImages: [DumpImage] = []
    private var loading = false; private var problem: String?; private var note: String?
    init(system: Bool) { self.system = system; super.init() }
    required init?(coder: NSCoder) { fatalError("Use init(system:)") }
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
        if apps.isEmpty && images.isEmpty { showEmpty(L("loading")) }
        if system {
            SystemCatalog.load { [weak self] images, note in
                guard let self = self else { return }; self.images = images; self.note = note; self.finish()
            }
        } else {
            HDumpClient.shared.apps { [weak self] result in
                guard let self = self else { return }
                switch result { case .success(let apps): self.apps = apps; case .failure(let error): self.problem = error.localizedDescription }
                self.finish()
            }
        }
    }
    private func finish() { loading = false; refreshControl?.endRefreshing(); filter() }
    func updateSearchResults(for searchController: UISearchController) { filter() }
    private func filter() {
        let query = search.searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        filteredApps = apps.filter { query.isEmpty || "\($0.name) \($0.bundleID) \($0.version)".localizedCaseInsensitiveContains(query) }
        filteredImages = images.filter { query.isEmpty || "\($0.name) \($0.path)".localizedCaseInsensitiveContains(query) }
        tableView.reloadData()
        let empty = system ? filteredImages.isEmpty : filteredApps.isEmpty
        if empty { showEmpty(problem ?? L(loading ? "loading" : "no_results"), action: loading ? nil : { [weak self] in self?.reload() }) }
        else { showEmpty(nil) }
        if let problem = problem, !empty { showError(HDError(problem)); self.problem = nil }
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { system ? filteredImages.count : filteredApps.count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        LF("item_count", system ? filteredImages.count : filteredApps.count)
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { system ? note : L("apps_footer") }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if system {
            let image = filteredImages[indexPath.row]
            return row(title: image.name, detail: image.path, symbol: "shippingbox", badge: image.kind == "shared-cache" ? L("cache_badge") : nil)
        }
        let app = filteredApps[indexPath.row]
        let cell = row(title: app.name, detail: "\(app.bundleID)\n\(L("version")) \(app.version)", symbol: "app", badge: app.encrypted ? L("encrypted") : nil)
        AppIcons.shared.load(app) { [weak cell] image in
            guard let cell = cell, let image = image, var config = cell.contentConfiguration as? UIListContentConfiguration else { return }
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

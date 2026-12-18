import UIKit
import Darwin

struct ExportItem {
    let url: URL
    let directory: Bool
    let date: Date?
    let size: Int?
    var name: String { url.lastPathComponent }
}

enum ExportFiles {
    // Published on the main queue before archive completion; all share-sheet
    // cleanup runs on that queue too. Names alone never establish ownership.
    private static var temporaryShares: [URL: URL] = [:]
    // Reserved before dispatching a recursive removal and released by its main
    // queue completion. Export starts use the same queue, so a new job cannot
    // create files inside a tree that is still being removed in the background.
    private static var pendingDeletions: [UUID: String] = [:]
    private static func resolvedPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }
    private static func overlaps(_ first: String, _ second: String) -> Bool {
        first == second || first == "/" || second == "/" || first.hasPrefix(second + "/") || second.hasPrefix(first + "/")
    }
    static func isBeingDeleted(_ url: URL) -> Bool {
        let path = resolvedPath(url)
        return pendingDeletions.values.contains { overlaps(path, $0) }
    }
    static func beginDeletion(_ url: URL) throws -> UUID {
        guard canDelete(url) else { throw HDError(L("export_in_progress")) }
        guard !isBeingDeleted(url) else { throw HDError(L("deletion_in_progress")) }
        let token = UUID(); pendingDeletions[token] = resolvedPath(url); return token
    }
    static func finishDeletion(_ token: UUID) { pendingDeletions.removeValue(forKey: token) }
    static func checkShareAllowed(_ url: URL) throws {
        // Share entry and archive completion use the same main-queue deletion
        // reservations as export starts. Check the source again after archiving.
        guard canDelete(url) else { throw HDError(L("export_in_progress")) }
        guard !isBeingDeleted(url) else { throw HDError(L("deletion_in_progress")) }
    }
    static func checkShareFile(_ url: URL) throws {
        // The file may have changed since a directory scan or a failed preview.
        // Inspect the current final component without following a link.
        var metadata = stat()
        guard lstat(url.path, &metadata) == 0 else { throw HDError(String(cString: strerror(errno))) }
        guard (metadata.st_mode & S_IFMT) == S_IFREG else { throw HDError(L("unsupported_export_file")) }
    }
    static func removeTemporaryShare(_ url: URL) {
        guard let directory = temporaryShares.removeValue(forKey: url.standardizedFileURL) else { return }
        try? FileManager.default.removeItem(at: directory)
    }
    static func openInFilza(_ url: URL, from controller: UIViewController) {
        let path = Paths.real(url.path)
        var allowed = CharacterSet.urlPathAllowed; allowed.remove(charactersIn: "?#%")
        guard let encoded = path.addingPercentEncoding(withAllowedCharacters: allowed), let link = URL(string: "filza://view" + encoded) else { return }
        UIApplication.shared.open(link, options: [:]) { opened in
            if !opened { controller.showError(HDError(L("filza_missing"))) }
        }
    }
    static func archive(_ item: URL, completion: @escaping (Result<URL, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var temporary: URL?
            do {
                let fm = FileManager.default
                let values = try item.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard values.isSymbolicLink != true, values.isDirectory == true || values.isRegularFile == true else {
                    throw HDError(L("unsupported_export_file"))
                }
                if values.isDirectory != true { DispatchQueue.main.async { completion(.success(item)) }; return }
                // A sibling ZIP is a snapshot from export time. The user may
                // have deleted/edited headers since then; share the current tree.
                let cache = fm.temporaryDirectory.appendingPathComponent("HeaderDump-Share-" + UUID().uuidString, isDirectory: true)
                temporary = cache
                try fm.createDirectory(at: cache, withIntermediateDirectories: true)
                // A valid 255-byte folder name cannot take a four-byte suffix.
                // This UUID directory owns one archive, so no digest is needed
                // to distinguish truncated names. Preserve complete scalars.
                var archiveName = ""; var nameBytes = 0
                for scalar in item.lastPathComponent.unicodeScalars {
                    let piece = String(scalar); let length = piece.utf8.count
                    guard nameBytes + length <= 251 else { break }
                    archiveName += piece; nameBytes += length
                }
                let target = cache.appendingPathComponent(archiveName + ".zip")
                var coordinationError: NSError?; var copyError: Error?; var copied = false
                NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: item, options: .forUploading, error: &coordinationError) { archive in
                    do { try fm.copyItem(at: archive, to: target); copied = true } catch { copyError = error }
                }
                if let error = coordinationError { throw error }; if let error = copyError { throw error }
                guard copied else { throw HDError(L("archive_failed")) }
                DispatchQueue.main.async {
                    temporaryShares[target.standardizedFileURL] = cache
                    completion(.success(target))
                }
            } catch {
                if let temporary = temporary { try? FileManager.default.removeItem(at: temporary) }
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }
    static func canDelete(_ url: URL) -> Bool {
        let job = ExportJob.shared
        guard job.running, let output = job.output else { return true }
        let active = Paths.url(output).resolvingSymlinksInPath().standardizedFileURL.path
        let candidate = url.resolvingSymlinksInPath().standardizedFileURL.path
        let archive = active + ".zip"
        // The CLI writes a sibling ZIP.UUID.tmp before publishing the final ZIP.
        // It can appear in a directory scan while the export is still running.
        let archiveTemporary = (candidate as NSString).deletingLastPathComponent == (archive as NSString).deletingLastPathComponent
            && candidate.hasPrefix(archive + ".") && candidate.hasSuffix(".tmp")
        return !(active == candidate || active.hasPrefix(candidate + "/") || candidate.hasPrefix(active + "/") || candidate == archive || archiveTemporary)
    }
}

final class ExportsController: HouseTableController, UISearchResultsUpdating {
    private let directory: URL?
    private let search = UISearchController(searchResultsController: nil)
    private var items: [ExportItem] = []; private var filtered: [ExportItem] = []
    private var loading = false; private var reloadPending = false; private var errorMessage: String?
    private var deletionError: String?
    private var archiveError: String?
    private var lastRunning: Bool?
    private var archiving = false
    private var filterRevision = 0
    private let filterQueue: OperationQueue = {
        let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated; return queue
    }()
    init(directory: URL? = nil) { self.directory = directory; super.init() }
    required init?(coder: NSCoder) { fatalError("Use init(directory:)") }
    deinit { filterQueue.cancelAllOperations() }
    override func viewDidLoad() {
        super.viewDidLoad(); title = directory?.lastPathComponent ?? L("tab_exports")
        navigationItem.largeTitleDisplayMode = directory == nil ? .always : .never
        search.searchResultsUpdater = self; search.obscuresBackgroundDuringPresentation = false
        search.searchBar.placeholder = L("search_exports"); navigationItem.searchController = search; definesPresentationContext = true
        refreshControl = UIRefreshControl(); refreshControl?.addTarget(self, action: #selector(reload), for: .valueChanged)
        if directory != nil {
            navigationItem.rightBarButtonItem = UIBarButtonItem(title: nil, image: UIImage(systemName: "ellipsis.circle"), primaryAction: nil, menu: UIMenu(children: directoryActions()))
            navigationItem.rightBarButtonItem?.accessibilityLabel = L("actions")
        }
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: .exportsChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: .settingsChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateActions), name: .jobChanged, object: nil)
    }
    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); updateActions(); reload() }
    @objc private func updateActions() {
        let running = ExportJob.shared.running
        if lastRunning != running {
            lastRunning = running
            if directory != nil { navigationItem.rightBarButtonItem?.menu = UIMenu(children: directoryActions()) }
        }
        // Progress changes while running remains true. Refresh the visible
        // overview footer without rescanning files or replacing its rows.
        guard directory == nil, isViewLoaded, view.window != nil,
              let footer = tableView.footerView(forSection: 0) else { return }
        let text = tableView(tableView, titleForFooterInSection: 0)
        guard footer.textLabel?.text != text else { return }
        footer.textLabel?.text = text
        UIView.performWithoutAnimation { tableView.beginUpdates(); tableView.endUpdates() }
    }
    @objc private func reload() {
        // Settings/export notifications can arrive while the filesystem is being
        // read. Coalesce them into a fresh scan instead of dropping the new state.
        guard !loading else { reloadPending = true; return }; loading = true
        let roots = Array(Set((directory.map { [$0] } ?? Preferences.knownRoots.map { Paths.url($0) })
            .map { $0.resolvingSymlinksInPath().standardizedFileURL }))
        DispatchQueue.global(qos: .userInitiated).async {
            var entries: [ExportItem] = []; var errors: [String] = []; var seen = Set<URL>()
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]
            for root in roots {
                do {
                    let urls = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
                    for url in urls {
                        do {
                            let value = try url.resourceValues(forKeys: keys)
                            guard value.isSymbolicLink != true, value.isDirectory == true || value.isRegularFile == true else { continue }
                            guard seen.insert(url.standardizedFileURL).inserted else { continue }
                            entries.append(ExportItem(url: url, directory: value.isDirectory == true, date: value.contentModificationDate, size: value.fileSize))
                        } catch {
                            // A temporary ZIP or externally deleted entry can
                            // disappear mid-scan. Keep reading its siblings.
                            if (error as NSError).code != NSFileReadNoSuchFileError { errors.append(error.localizedDescription) }
                        }
                    }
                } catch {
                    // Overview roots may not have been created yet. A directory
                    // the user is already browsing must report that it vanished,
                    // rather than presenting it as a successfully read empty tree.
                    if self.directory != nil || (error as NSError).code != NSFileReadNoSuchFileError { errors.append(error.localizedDescription) }
                }
            }
            entries.sort { a, b in
                if a.directory != b.directory { return a.directory }
                if self.directory == nil { return (a.date ?? .distantPast) > (b.date ?? .distantPast) }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            DispatchQueue.main.async {
                self.loading = false
                if self.reloadPending { self.reloadPending = false; self.reload(); return }
                self.items = entries; self.errorMessage = errors.isEmpty ? nil : errors.joined(separator: "\n")
                self.refreshControl?.endRefreshing(); self.filter()
            }
        }
    }
    func updateSearchResults(for searchController: UISearchController) { filter() }
    private func filter() {
        let query = search.searchBar.text ?? ""
        filterRevision += 1; let revision = filterRevision
        filterQueue.cancelAllOperations()
        guard !query.isEmpty else { filtered = items; displayResults(); return }
        let items = self.items
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let operation = operation, !operation.isCancelled else { return }
            var matches: [ExportItem] = []
            for item in items {
                if operation.isCancelled { return }
                if item.name.localizedCaseInsensitiveContains(query) { matches.append(item) }
            }
            guard !operation.isCancelled else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.filterRevision == revision else { return }
                self.filtered = matches; self.displayResults()
            }
        }
        filterQueue.addOperation(operation)
    }
    private func displayResults() {
        tableView.reloadData(); showEmpty(filtered.isEmpty ? (archiveError ?? deletionError ?? errorMessage ?? L(items.isEmpty ? "no_exports" : "no_results")) : nil)
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { filtered.count }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        let job = ExportJob.shared
        let location = directory.map { Paths.real($0.path) }
            ?? ((job.running ? "\(job.title) · \(job.message)\n" : "") + Preferences.outputRoot)
        // Scan results must not erase an operation failure that arrived offscreen.
        // Historical root errors also remain visible alongside available files.
        return [archiveError, deletionError, errorMessage, location].compactMap { $0 }.joined(separator: "\n\n")
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let item = filtered[indexPath.row]
        var details: [String] = []
        if let date = item.date { details.append(DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short)) }
        if !item.directory, let size = item.size { details.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) }
        return row(title: item.name, detail: details.joined(separator: " · "),
                   symbol: item.directory ? "folder" : (item.url.pathExtension == "zip" ? "doc.zipper" : "doc.text"))
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true); let item = filtered[indexPath.row]
        if item.directory { navigationController?.pushViewController(ExportsController(directory: item.url), animated: true) }
        else if ["h", "hpp", "json", "txt"].contains(item.url.pathExtension.lowercased()) {
            navigationController?.pushViewController(HeaderViewer(url: item.url), animated: true)
        } else { share(item.url) }
    }
    private func directoryActions() -> [UIMenuElement] {
        guard let directory = directory else { return [] }; return actions(for: directory)
    }
    private func actions(for url: URL) -> [UIMenuElement] {
        let available: UIMenuElement.Attributes = ExportFiles.canDelete(url) ? [] : .disabled
        return [UIAction(title: L("share_zip"), image: UIImage(systemName: "square.and.arrow.up"), attributes: available) { [weak self] _ in self?.shareArchive(url) },
         UIAction(title: L("open_filza"), image: UIImage(systemName: "folder")) { [weak self] _ in
            guard let self = self else { return }; ExportFiles.openInFilza(url, from: self)
         },
         UIAction(title: L("delete"), image: UIImage(systemName: "trash"), attributes: available.union(.destructive)) { [weak self] _ in self?.confirmDelete(url) }]
    }
    override func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        let url = filtered[indexPath.row].url
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in UIMenu(children: self?.actions(for: url) ?? []) }
    }
    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let url = filtered[indexPath.row].url
        let action = UIContextualAction(style: .destructive, title: L("delete")) { [weak self] _, _, done in self?.confirmDelete(url); done(false) }
        let config = UISwipeActionsConfiguration(actions: [action]); config.performsFirstActionWithFullSwipe = false; return config
    }
    private func shareArchive(_ url: URL) {
        guard !archiving else { return }
        do { try ExportFiles.checkShareAllowed(url) }
        catch { showError(error); return }
        archiveError = nil; displayResults(); archiving = true
        let spinner = UIActivityIndicatorView(style: .medium); spinner.startAnimating()
        navigationItem.titleView = spinner
        ExportFiles.archive(url) { [weak self] result in
            guard let self = self else {
                if case .success(let archive) = result { ExportFiles.removeTemporaryShare(archive) }; return
            }
            self.archiving = false
            self.navigationItem.titleView = nil
            let canPresent = self.isViewLoaded && self.view.window != nil
                && self.navigationController?.topViewController === self
                && self.presentedViewController == nil
            switch result {
            case .success(let archive):
                // A directory archive can finish after navigation or another
                // presentation. Discard its temporary snapshot in that case.
                guard canPresent else { ExportFiles.removeTemporaryShare(archive); return }
                do { try ExportFiles.checkShareAllowed(url) }
                catch {
                    ExportFiles.removeTemporaryShare(archive); self.showError(error); return
                }
                self.share(archive)
            case .failure(let error):
                let message = LF("archive_failed_for", url.lastPathComponent, error.localizedDescription)
                self.archiveError = message; self.displayResults()
                // Keep an offscreen failure visible on return, independently
                // of a later successful scan or another presented controller.
                if canPresent { self.showError(HDError(message)) }
            }
        }
    }
    private func confirmDelete(_ url: URL) {
        guard ExportFiles.canDelete(url) else { showError(HDError(L("export_in_progress"))); return }
        let alert = UIAlertController(title: L("delete"), message: LF("delete_confirm", url.lastPathComponent), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L("cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: L("delete"), style: .destructive) { [weak self] _ in
            let deletion: UUID
            do { deletion = try ExportFiles.beginDeletion(url) }
            catch { self?.showError(error); return }
            self?.deletionError = nil; self?.displayResults()
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try FileManager.default.removeItem(at: url)
                    DispatchQueue.main.async {
                        ExportFiles.finishDeletion(deletion)
                        NotificationCenter.default.post(name: .exportsChanged, object: nil)
                        guard let self = self else { return }
                        // Removal may finish after the user opens a child or
                        // switches tabs. Never pop a later page on that user's
                        // behalf; an offscreen deleted directory can show its
                        // read error when it is visited again.
                        if self.directory == url, self.isViewLoaded, self.view.window != nil,
                           self.navigationController?.topViewController === self {
                            self.navigationController?.popViewController(animated: true)
                        } else { self.reload() }
                    }
                } catch {
                    let message = LF("delete_failed", url.lastPathComponent, error.localizedDescription)
                    DispatchQueue.main.async {
                        ExportFiles.finishDeletion(deletion)
                        guard let self = self else { return }
                        self.deletionError = message; self.displayResults(); self.reload()
                        // A recursive removal may have made partial progress.
                        // Refresh that state, while retaining the error for a
                        // later visit when an alert cannot be presented now.
                        if self.isViewLoaded, self.view.window != nil,
                           self.navigationController?.topViewController === self,
                           self.presentedViewController == nil { self.showError(HDError(message)) }
                    }
                }
            }
        })
        present(alert, animated: true)
    }
}

final class HeaderViewer: UIViewController {
    private let url: URL
    private let textView = UITextView()
    private let statusLabel = Theme.label(L("loading"), color: Glass.secondary)
    private var source = ""
    private var renderRevision = 0
    private let renderQueue: OperationQueue = {
        let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated; return queue
    }()
    init(url: URL) { self.url = url; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("Use init(url:)") }
    deinit { renderQueue.cancelAllOperations() }
    override func viewDidLoad() {
        super.viewDidLoad(); title = url.lastPathComponent; navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = Glass.base
        textView.backgroundColor = Glass.panel; textView.isEditable = false; textView.isSelectable = true
        textView.font = Theme.font(); textView.adjustsFontForContentSizeCategory = true
        textView.textContainerInset = UIEdgeInsets(top: 20, left: 16, bottom: 24, right: 16)
        textView.alwaysBounceVertical = true; view.addSubview(textView); textView.pin(to: view)
        statusLabel.textAlignment = .center; statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            statusLabel.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor)])
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(image: UIImage(systemName: "square.and.arrow.up"), style: .plain, target: self, action: #selector(shareHeader)),
            UIBarButtonItem(image: UIImage(systemName: "folder"), style: .plain, target: self, action: #selector(filza))]
        navigationItem.rightBarButtonItems?[0].accessibilityLabel = L("share_header")
        navigationItem.rightBarButtonItems?[1].accessibilityLabel = L("open_filza")
        NotificationCenter.default.addObserver(self, selector: #selector(render), name: UIContentSizeCategory.didChangeNotification, object: nil)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let descriptor = open(self.url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
                guard descriptor >= 0 else { throw HDError(String(cString: strerror(errno))) }
                let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true); defer { try? handle.close() }
                var metadata = stat()
                guard fstat(descriptor, &metadata) == 0, (metadata.st_mode & S_IFMT) == S_IFREG else { throw HDError(L("unsupported_export_file")) }
                guard metadata.st_size >= 0, metadata.st_size <= 8 * 1024 * 1024 else { throw HDError(L("header_too_large")) }
                let expected = Int(metadata.st_size)
                var data = Data(); data.reserveCapacity(expected)
                while data.count < expected {
                    guard let part = try handle.read(upToCount: min(65536, expected - data.count)), !part.isEmpty else {
                        throw HDError(L("header_changed"))
                    }
                    data.append(part)
                }
                let extra = try handle.read(upToCount: 1) ?? Data()
                var finished = stat()
                guard extra.isEmpty, fstat(descriptor, &finished) == 0, finished.st_size == metadata.st_size else {
                    throw HDError(L("header_changed"))
                }
                guard let text = String(data: data, encoding: .utf8) else { throw HDError(L("invalid_text")) }
                DispatchQueue.main.async { self.statusLabel.isHidden = true; self.source = text; self.render() }
            } catch {
                // Reading can finish while another tab/page or share sheet is
                // visible. Keep the failure on the preview instead of losing
                // an alert that cannot be presented from an offscreen page.
                DispatchQueue.main.async {
                    self.statusLabel.text = error.localizedDescription; self.statusLabel.textColor = Glass.danger
                }
            }
        }
    }
    @objc private func render() {
        renderRevision += 1; let revision = renderRevision
        renderQueue.cancelAllOperations()
        let source = self.source; let font = Theme.font()
        let foreground = Glass.text.resolvedColor(with: traitCollection)
        let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 4
        let rules: [(String, UIColor)] = [
            (#"\b(?:void|id|BOOL|bool|int|float|double|char|long|short|unsigned|signed|const|struct|enum|typedef|nonatomic|atomic|strong|weak|copy|assign|readonly|readwrite|nullable|nonnull|instancetype|Class|SEL)\b"#, Theme.accent),
            (#"@(?:interface|implementation|end|protocol|property|class|optional|required|public|private|protected|selector)\b|^\s*#\s*(?:import|include|define|pragma|if|endif|ifdef|ifndef)\b"#, Glass.dyn(Glass.rgb(0x7A3389), Glass.rgb(0xE0B3F4))),
            (#"@?\"(?:\\.|[^\"\\])*\""#, Glass.dyn(Glass.rgb(0x17633E), Glass.rgb(0x8FD8B6))),
            (#"//[^\n]*|/\*[\s\S]*?\*/"#, Glass.secondary)]
            .map { ($0.0, $0.1.resolvedColor(with: traitCollection)) }
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let operation = operation, !operation.isCancelled else { return }
            let result = NSMutableAttributedString(string: source, attributes: [.font: font, .foregroundColor: foreground, .paragraphStyle: paragraph])
            // Retain the entire preview while bounding attributed runs for unusually
            // large dumps. Matching and colour construction never run on the UI thread.
            let range = NSRange(location: 0, length: min(result.length, 1024 * 1024))
            var runs = 0
            for (pattern, color) in rules {
                if operation.isCancelled { return }
                if let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) {
                    regex.enumerateMatches(in: source, options: [.reportProgress], range: range) { match, _, stop in
                        if operation.isCancelled || runs >= 50_000 { stop.pointee = true; return }
                        if let match = match { result.addAttribute(.foregroundColor, value: color, range: match.range); runs += 1 }
                    }
                }
            }
            guard !operation.isCancelled else { return }
            let rendered = NSAttributedString(attributedString: result)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.renderRevision == revision else { return }
                let selection = self.textView.selectedRange; let offset = self.textView.contentOffset
                self.textView.attributedText = rendered
                if NSMaxRange(selection) <= rendered.length { self.textView.selectedRange = selection }
                self.textView.setContentOffset(offset, animated: false)
            }
        }
        renderQueue.addOperation(operation)
    }
    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous); if isViewLoaded && previous?.userInterfaceStyle != traitCollection.userInterfaceStyle { render() }
    }
    @objc private func shareHeader() { share(url, anchor: navigationItem.rightBarButtonItems?.first) }
    @objc private func filza() { ExportFiles.openInFilza(url, from: self) }
}

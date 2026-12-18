import UIKit

final class ExportController: HouseTableController {
    private let app: InstalledApp?
    private let systemImage: DumpImage?
    private var images: [DumpImage] = []
    private var selected: Int? = nil
    private var mode = Preferences.mode
    private var loading = false
    private var loadError: String?
    private var lastRunning: Bool?
    private let exportButton = Theme.button(L("export"), symbol: "square.and.arrow.up", primary: true)
    private let progress = UIProgressView(progressViewStyle: .default)
    private let progressLabel = Theme.label(nil, color: Glass.secondary)
    private let openButton = Theme.button(L("view_export"), symbol: "folder")
    private let cancelButton = Theme.button(L("cancel_export"), symbol: "xmark.circle")
    init(app: InstalledApp) { self.app = app; self.systemImage = nil; super.init() }
    init(image: DumpImage) { self.app = nil; self.systemImage = image; self.images = [image]; super.init() }
    required init?(coder: NSCoder) { fatalError("Use init(app:) or init(image:)") }
    override func viewDidLoad() {
        super.viewDidLoad(); title = app?.name ?? systemImage?.name
        navigationItem.largeTitleDisplayMode = .never
        exportButton.addTarget(self, action: #selector(startExport), for: .touchUpInside)
        openButton.addTarget(self, action: #selector(openOutput), for: .touchUpInside)
        cancelButton.addTarget(self, action: #selector(cancelExport), for: .touchUpInside)
        NotificationCenter.default.addObserver(self, selector: #selector(updateJob), name: .jobChanged, object: nil)
        buildFooter(); updateJob(); loadImages()
    }
    private func buildFooter() {
        let footer = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 360))
        let card = HDGlassCard(); card.translatesAutoresizingMaskIntoConstraints = false; footer.addSubview(card)
        let heading = Theme.label(L("export_headers"), size: 22, weight: .bold)
        let hint = Theme.label(L("export_hint"), color: Glass.secondary)
        let stack = UIStackView(arrangedSubviews: [heading, hint, exportButton, progress, progressLabel, cancelButton, openButton])
        stack.axis = .vertical; stack.spacing = 16; stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([card.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 20),
            card.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -20), card.topAnchor.constraint(equalTo: footer.topAnchor, constant: 12),
            card.bottomAnchor.constraint(equalTo: footer.bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20), stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 20), stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -20)])
        tableView.tableFooterView = footer
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let footer = tableView.tableFooterView else { return }
        let width = tableView.bounds.width
        let height = footer.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        if abs(footer.frame.height - height) > 1 || footer.frame.width != width {
            footer.frame.size = CGSize(width: width, height: height); tableView.tableFooterView = footer
        }
    }
    private func loadImages() {
        guard let app = app, !loading else { return }
        loading = true; loadError = nil
        tableView.reloadSections(IndexSet(integer: 2), with: .none); updateJob()
        HDumpClient.shared.images(app) { [weak self] result in
            guard let self = self else { return }; self.loading = false
            switch result { case .success(let images): self.images = images; self.loadError = nil; self.selected = nil
            case .failure(let error): self.loadError = error.localizedDescription }
            self.tableView.reloadData(); self.updateJob()
        }
    }
    override func numberOfSections(in tableView: UITableView) -> Int { 3 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? 1 : (section == 1 ? 2 : (images.isEmpty ? 1 : images.count + (app == nil ? 0 : 1)))
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        [L("target"), L("export_mode"), L("images")][section]
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 1 ? L(mode == .runtime ? "runtime_help" : "ipsw_help") : nil
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 0 {
            return row(title: app?.name ?? systemImage?.name ?? "", detail: app.map { "\($0.bundleID)\n\($0.path)" } ?? systemImage?.path,
                       symbol: app == nil ? "shippingbox" : "app", badge: app.flatMap { encryptionBadge($0.encrypted) }, disclosure: false)
        }
        if indexPath.section == 1 {
            let choice = DumpMode.allCases[indexPath.row]
            let cell = row(title: choice.title, symbol: choice == .runtime ? "bolt" : "doc.text.magnifyingglass", disclosure: false)
            markSelected(mode == choice, on: cell)
            cell.isUserInteractionEnabled = !ExportJob.shared.running
            cell.contentView.alpha = ExportJob.shared.running ? 0.5 : 1
            return cell
        }
        if images.isEmpty {
            let cell = row(title: L(loading ? "loading" : "retry"), detail: loading ? nil : (loadError ?? L("no_images")), symbol: "arrow.clockwise", disclosure: false)
            cell.isUserInteractionEnabled = !loading
            if loading {
                let spinner = UIActivityIndicatorView(style: .medium); spinner.startAnimating(); cell.accessoryView = spinner
            } else { cell.accessibilityTraits.insert(.button) }
            return cell
        }
        if app != nil && indexPath.row == 0 {
            let cell = row(title: L("all_images"), detail: LF("item_count", images.count), symbol: "square.stack.3d.up", disclosure: false)
            markSelected(selected == nil, on: cell); return cell
        }
        let offset = app == nil ? 0 : 1
        let i = indexPath.row - offset; let image = images[i]
        let status = [image.roleTitle, encryptionBadge(image.encrypted)].compactMap { $0 }.joined(separator: " · ")
        let cell = row(title: image.name, detail: "\(status)\n\(image.path)", symbol: "doc.text", disclosure: false)
        markSelected(selected == i || app == nil, on: cell)
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true); guard !ExportJob.shared.running else { return }
        if indexPath.section == 1 { mode = DumpMode.allCases[indexPath.row] }
        else if indexPath.section == 2 {
            if images.isEmpty { loadImages(); return }
            selected = app != nil ? (indexPath.row == 0 ? nil : indexPath.row - 1) : 0
        }
        tableView.reloadData()
    }
    @objc private func updateJob() {
        let job = ExportJob.shared
        exportButton.isEnabled = !job.running && !loading && !images.isEmpty
        progress.isHidden = job.output == nil; progress.progress = job.fraction
        progressLabel.isHidden = job.output == nil
        let warnings = job.warnings.isEmpty ? "" : "\n" + job.warnings.joined(separator: "\n")
        progressLabel.text = job.output == nil ? nil : "\(job.title)\n\(job.message)\(warnings)"
        progressLabel.textColor = !job.running && !job.succeeded ? Glass.danger : Glass.secondary
        openButton.isHidden = job.output == nil || job.running
        cancelButton.isHidden = !job.running
        cancelButton.isEnabled = !job.cancelling
        if lastRunning != job.running {
            lastRunning = job.running; tableView.reloadSections(IndexSet(integer: 1), with: .none)
        }
        tableView.setNeedsLayout(); view.setNeedsLayout()
    }
    @objc private func startExport() {
        guard !ExportJob.shared.running, !loading, !images.isEmpty else { return }
        if let selected = selected, !images.indices.contains(selected) { self.selected = nil }
        let chosen = selected.map { [images[$0]] } ?? images
        if mode == .ipsw && chosen.contains(where: { $0.encrypted == true }) {
            showError(HDError(L("encrypted_static"))); return
        }
        let message = mode == .runtime && app != nil ? L("runtime_confirm") : L("export_confirm")
        let alert = UIAlertController(title: L("export_headers"), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L("cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: L("export"), style: .default) { [weak self] _ in
            guard let self = self else { return }
            do {
                let target = self.app?.bundleID ?? self.systemImage!.path
                try ExportJob.shared.start(target: target, name: self.app?.name ?? self.systemImage!.name,
                                           mode: self.mode, image: self.app != nil ? self.selected.map { self.images[$0].path } : nil)
            } catch { self.showError(error) }
        })
        present(alert, animated: true)
    }
    @objc private func openOutput() {
        guard let output = ExportJob.shared.output else { return }
        navigationController?.pushViewController(ExportsController(directory: Paths.url(output)), animated: true)
    }
    @objc private func cancelExport() { ExportJob.shared.cancel() }
}

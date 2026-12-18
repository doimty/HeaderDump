import UIKit

func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }
func LF(_ key: String, _ args: CVarArg...) -> String { String(format: L(key), arguments: args) }

enum Feedback {
    static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    static func result(_ success: Bool) { UINotificationFeedbackGenerator().notificationOccurred(success ? .success : .error) }
}

final class HouseButton: UIButton {
    private var glassSurface: HDGlassCard?
    private var pressFlash: UIView?

    func applyGlassStyle(primary: Bool) {
        let surface = HDGlassCard(cornerRadius: nil, mode: primary ? .frosted : .clear,
                                  tint: primary ? Theme.accentFill.withAlphaComponent(0.82) : nil,
                                  allowsRefraction: false)
        surface.isUserInteractionEnabled = false
        insertSubview(surface, at: 0)
        glassSurface = surface
        if primary {
            let flash = UIView()
            flash.isUserInteractionEnabled = false
            flash.backgroundColor = UIColor.white.withAlphaComponent(0.28)
            flash.layer.cornerCurve = .continuous
            flash.alpha = 0
            insertSubview(flash, at: 1)
            pressFlash = flash
        }
        setNeedsLayout()
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            if isHighlighted { Feedback.selection() }
            let changes = { self.alpha = self.isHighlighted ? 0.72 : 1 }
            if UIAccessibility.isReduceMotionEnabled { changes() }
            else { UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: changes, completion: nil) }
            if isHighlighted, let pressFlash = pressFlash {
                pressFlash.layer.removeAllAnimations()
                pressFlash.alpha = 0.28
                if UIAccessibility.isReduceMotionEnabled { pressFlash.alpha = 0 }
                else {
                    UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                        pressFlash.alpha = 0
                    }
                }
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glassSurface?.frame = bounds
        pressFlash?.frame = bounds
        pressFlash?.layer.cornerRadius = bounds.height / 2
    }
}

enum Glass {
    static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    static func dyn(_ light: UIColor, _ dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }
    static let base = dyn(rgb(0xF3F5FB), rgb(0x0D0D14))
    static let panel = dyn(.white, rgb(0x151F43, 0.88))
    static let text = dyn(rgb(0x141A33), rgb(0xEEF1FF))
    static let secondary = dyn(rgb(0x58607E), rgb(0xABB5D7))
    static let separator = dyn(rgb(0xDDE1EC), rgb(0x394467))
    static let warning = dyn(rgb(0x805000), rgb(0xF4CC85))
    static let danger = dyn(rgb(0xAF251E), rgb(0xFF9B90))

    static func install(on window: UIWindow) {
        window.tintColor = Theme.accent
        window.backgroundColor = base
        // At the top the large title sits directly on the app background (no band);
        // once content scrolls under it the bar turns into thin glass with no hairline.
        let edge = UINavigationBarAppearance()
        edge.configureWithTransparentBackground()
        edge.titleTextAttributes = [.foregroundColor: text]
        edge.largeTitleTextAttributes = [.foregroundColor: text]
        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        nav.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterial)
        nav.backgroundColor = dyn(UIColor.white.withAlphaComponent(0.18), UIColor.black.withAlphaComponent(0.12))
        nav.titleTextAttributes = [.foregroundColor: text]
        nav.largeTitleTextAttributes = [.foregroundColor: text]
        nav.shadowColor = .clear
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = edge
        UISearchTextField.appearance().backgroundColor = dyn(UIColor.white.withAlphaComponent(0.55), UIColor.white.withAlphaComponent(0.08))
    }
}

enum Theme {
    /// Grouped-list surface: system thin material plus a faint wash, light and dark.
    static func sectionGlass() -> UIBackgroundConfiguration {
        var background = UIBackgroundConfiguration.listGroupedCell()
        if UIAccessibility.isReduceTransparencyEnabled {
            background.backgroundColor = Glass.dyn(.white, Glass.rgb(0x1A1F33))
        } else {
            background.visualEffect = UIBlurEffect(style: .systemThinMaterial)
            background.backgroundColor = Glass.dyn(UIColor.white.withAlphaComponent(0.45), UIColor.white.withAlphaComponent(0.05))
        }
        return background
    }
    // Icon gradient starts at #2C49AE. White on this fill is 7.86:1;
    // #2C49AE on white is 7.86:1; dark-mode #B7C8FF on #151F43 exceeds 9:1.
    static let accent = Glass.dyn(Glass.rgb(0x2C49AE), Glass.rgb(0xB7C8FF))
    static let accentFill = Glass.rgb(0x2C49AE)
    static func font(_ size: CGFloat = 17, _ weight: UIFont.Weight = .regular,
                     _ style: UIFont.TextStyle = .body) -> UIFont {
        UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: size, weight: weight))
    }
    static func label(_ text: String? = nil, size: CGFloat = 17, weight: UIFont.Weight = .regular,
                      color: UIColor = Glass.text) -> UILabel {
        let label = UILabel()
        label.text = text; label.font = font(size, weight); label.textColor = color
        label.numberOfLines = 0; label.adjustsFontForContentSizeCategory = true
        return label
    }
    static func button(_ title: String, symbol: String? = nil, primary: Bool = false) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.title = title; config.cornerStyle = .capsule
        config.baseForegroundColor = primary ? .white : accent
        config.baseBackgroundColor = .clear
        config.background.backgroundColor = .clear
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 18, bottom: 12, trailing: 18)
        if let symbol = symbol { config.image = UIImage(systemName: symbol); config.imagePadding = 8 }
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var attrs = incoming; attrs.font = font(17, .semibold); return attrs
        }
        let button = HouseButton(frame: .zero); button.configuration = config
        button.applyGlassStyle(primary: primary)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }
}

final class GlassBackgroundView: UIView {
    private let blobs = (0..<3).map { _ in CAGradientLayer() }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = Glass.base
        for blob in blobs {
            blob.type = .radial
            blob.startPoint = CGPoint(x: 0.5, y: 0.5)
            blob.endPoint = CGPoint(x: 1, y: 1)
            blob.locations = [0, 1]
            layer.addSublayer(blob)
        }
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        let height = bounds.height
        let dark = traitCollection.userInterfaceStyle == .dark
        let frames = dark
            ? [CGRect(x: -width * 0.18, y: -height * 0.08, width: width * 0.92, height: height * 0.46),
               CGRect(x: width * 0.42, y: height * 0.12, width: width * 0.82, height: height * 0.52),
               CGRect(x: width * 0.04, y: height * 0.67, width: width * 0.96, height: height * 0.44)]
            : [CGRect(x: -width * 0.16, y: -height * 0.10, width: width * 0.90, height: height * 0.48),
               CGRect(x: width * 0.44, y: height * 0.14, width: width * 0.78, height: height * 0.50),
               CGRect(x: width * 0.06, y: height * 0.68, width: width * 0.94, height: height * 0.42)]
        for (blob, frame) in zip(blobs, frames) { blob.frame = frame }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            updateColors()
            setNeedsLayout()
        }
    }

    private func updateColors() {
        let dark = traitCollection.userInterfaceStyle == .dark
        let colors: [(UIColor, CGFloat)] = dark
            ? [(Glass.rgb(0x7188FF), 0.20), (Glass.rgb(0x39C4DC), 0.16), (Glass.rgb(0x506EDB), 0.12)]
            : [(Glass.rgb(0x2C49AE), 0.14), (Glass.rgb(0x48BFD2), 0.12), (Glass.rgb(0x6679D0), 0.08)]
        for (blob, item) in zip(blobs, colors) {
            blob.colors = [item.0.withAlphaComponent(item.1).cgColor, UIColor.clear.cgColor]
        }
    }
}

// MntKit's mist paper / navy glass, quiet glows, 24-point cards and gradient edges.
final class Backdrop: UIView {
    private let gradient = CAGradientLayer()
    private let glow = CAGradientLayer()
    override init(frame: CGRect) {
        super.init(frame: frame); isUserInteractionEnabled = false
        layer.addSublayer(gradient); layer.addSublayer(glow)
        gradient.startPoint = .zero; gradient.endPoint = CGPoint(x: 1, y: 1)
        glow.type = .radial; glow.startPoint = CGPoint(x: 0.7, y: 0.1); glow.endPoint = CGPoint(x: 1, y: 1)
        recolor()
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override func layoutSubviews() { super.layoutSubviews(); gradient.frame = bounds; glow.frame = bounds }
    private func recolor() {
        let dark = traitCollection.userInterfaceStyle == .dark
        gradient.colors = (dark ? [0x11121D, 0x0B111B] : [0xF8F9FE, 0xEBF2F5]).map { Glass.rgb(UInt32($0)).cgColor }
        glow.colors = [Glass.rgb(0x4F6DF0, dark ? 0.14 : 0.08).cgColor, UIColor.clear.cgColor]
    }
    override func traitCollectionDidChange(_ previous: UITraitCollection?) { super.traitCollectionDidChange(previous); recolor() }
}

private final class BadgeLabel: UILabel {
    override var intrinsicContentSize: CGSize {
        let text = super.intrinsicContentSize
        return CGSize(width: ceil(text.width) + 16, height: max(30, ceil(text.height) + 10))
    }
    override func drawText(in rect: CGRect) { super.drawText(in: rect.insetBy(dx: 8, dy: 5)) }
}

final class HouseCell: UITableViewCell {
    static let reuseIdentifier = "HouseCell"
    var representedIdentifier: String?
    override func prepareForReuse() {
        super.prepareForReuse(); representedIdentifier = nil
        accessoryView = nil; accessoryType = .none
        contentView.alpha = 1; isUserInteractionEnabled = true
        accessibilityTraits = .none
    }
}

class HouseTableController: UITableViewController {
    init() { super.init(style: .insetGrouped) }
    required init?(coder: NSCoder) { fatalError("Use init()") }
    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundView = GlassBackgroundView(frame: tableView.bounds)
        tableView.backgroundColor = .clear; tableView.separatorColor = Glass.dyn(UIColor.black.withAlphaComponent(0.10), UIColor.white.withAlphaComponent(0.10))
        tableView.rowHeight = UITableView.automaticDimension; tableView.estimatedRowHeight = 84
        tableView.cellLayoutMarginsFollowReadableWidth = true
        tableView.register(HouseCell.self, forCellReuseIdentifier: HouseCell.reuseIdentifier)
        navigationController?.navigationBar.prefersLargeTitles = true
    }
    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if isViewLoaded && previous?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            tableView.reloadData(); tableView.setNeedsLayout()
        }
    }
    func row(title: String, detail: String? = nil, symbol: String? = nil, image: UIImage? = nil,
             badge: String? = nil, disclosure: Bool = true) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: HouseCell.reuseIdentifier) as? HouseCell
            ?? HouseCell(style: .default, reuseIdentifier: HouseCell.reuseIdentifier)
        cell.representedIdentifier = nil; cell.accessoryView = nil
        cell.contentView.alpha = 1; cell.isUserInteractionEnabled = true
        cell.accessibilityTraits = disclosure ? .button : .none
        var content = UIListContentConfiguration.subtitleCell()
        content.text = title; content.secondaryText = detail
        content.textProperties.font = Theme.font(17, .semibold)
        content.textProperties.color = Glass.text; content.textProperties.numberOfLines = 0
        content.textProperties.adjustsFontForContentSizeCategory = true
        content.secondaryTextProperties.font = Theme.font(14, .regular, .footnote)
        content.secondaryTextProperties.color = Glass.secondary; content.secondaryTextProperties.numberOfLines = 0
        content.secondaryTextProperties.adjustsFontForContentSizeCategory = true
        content.image = image ?? symbol.flatMap { UIImage(systemName: $0) }
        content.imageProperties.tintColor = Theme.accent
        content.imageProperties.maximumSize = CGSize(width: 44, height: 44)
        content.imageToTextPadding = 14
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        // One frosted surface per section (inset grouped corners come from UIKit),
        // hairline separators inside: no per-row cards, rims or stacked borders.
        cell.backgroundView = nil; cell.selectedBackgroundView = nil
        cell.backgroundColor = .clear
        cell.backgroundConfiguration = Theme.sectionGlass()
        cell.configurationUpdateHandler = { cell, state in
            var background = Theme.sectionGlass()
            if state.isHighlighted || state.isSelected { background.backgroundColor = Theme.accent.withAlphaComponent(0.14) }
            cell.backgroundConfiguration = background
        }
        cell.accessoryType = disclosure ? .disclosureIndicator : .none
        if let badge = badge {
            if traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
                content.secondaryText = [detail, badge].compactMap { $0 }.joined(separator: "\n")
            } else {
                let label = BadgeLabel(); label.text = badge; label.font = Theme.font(13, .semibold, .caption1)
                label.textColor = Glass.warning; label.adjustsFontForContentSizeCategory = true
                label.backgroundColor = Glass.warning.withAlphaComponent(0.10)
                label.layer.cornerRadius = 8; label.clipsToBounds = true; label.textAlignment = .center
                label.frame = CGRect(origin: .zero, size: label.intrinsicContentSize); cell.accessoryView = label
            }
        }
        cell.contentConfiguration = content
        cell.accessibilityLabel = [title, detail, badge].compactMap { $0 }.joined(separator: ", ")
        return cell
    }
    override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        Feedback.selection(); return indexPath
    }
    func markSelected(_ selected: Bool, on cell: UITableViewCell) {
        cell.accessoryType = selected ? .checkmark : .none; cell.tintColor = Theme.accent
        if selected { cell.accessibilityTraits.insert(.selected) }
        else { cell.accessibilityTraits.remove(.selected) }
    }
    func showEmpty(_ text: String?, action: (() -> Void)? = nil) {
        guard let text = text else { tableView.backgroundView = GlassBackgroundView(frame: tableView.bounds); return }
        let background = GlassBackgroundView(frame: tableView.bounds)
        // Backdrop itself ignores touches; a container owns the actionable empty state.
        let container = UIView(); container.addSubview(background); background.pin(to: container)
        let label = Theme.label(text, color: Glass.secondary); label.textAlignment = .center
        let stack = UIStackView(arrangedSubviews: [label]); stack.axis = .vertical; stack.spacing = 18
        if let action = action {
            let button = Theme.button(L("retry"), symbol: "arrow.clockwise")
            button.addAction(UIAction { _ in action() }, for: .touchUpInside); stack.addArrangedSubview(button)
        }
        container.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, constant: -48)])
        tableView.backgroundView = container
    }
}

extension UIView {
    func pin(to other: UIView, inset: CGFloat = 0) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([leadingAnchor.constraint(equalTo: other.leadingAnchor, constant: inset),
            trailingAnchor.constraint(equalTo: other.trailingAnchor, constant: -inset),
            topAnchor.constraint(equalTo: other.topAnchor, constant: inset),
            bottomAnchor.constraint(equalTo: other.bottomAnchor, constant: -inset)])
    }
}
extension UIViewController {
    func showError(_ error: Error) {
        let alert = UIAlertController(title: L("error"), message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L("done"), style: .default)); present(alert, animated: true)
    }
    func share(_ url: URL, anchor: UIBarButtonItem? = nil) {
        guard ExportFiles.canDelete(url) else { showError(HDError(L("export_in_progress"))); return }
        do { try ExportFiles.checkShareFile(url) } catch {
            ExportFiles.removeTemporaryShare(url); showError(error); return
        }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.barButtonItem = anchor
        if anchor == nil {
            sheet.popoverPresentationController?.sourceView = view
            sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
        sheet.completionWithItemsHandler = { _, _, _, _ in
            ExportFiles.removeTemporaryShare(url)
        }
        present(sheet, animated: true)
    }
}

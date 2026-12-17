import UIKit

func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }
func LF(_ key: String, _ args: CVarArg...) -> String { String(format: L(key), arguments: args) }

enum Feedback {
    static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    static func result(_ success: Bool) { UINotificationFeedbackGenerator().notificationOccurred(success ? .success : .error) }
}

final class HouseButton: UIButton {
    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            if isHighlighted { Feedback.selection() }
            let changes = { self.alpha = self.isHighlighted ? 0.72 : 1 }
            if UIAccessibility.isReduceMotionEnabled { changes() }
            else { UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: changes, completion: nil) }
        }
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
        let nav = UINavigationBarAppearance()
        nav.configureWithDefaultBackground()
        nav.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterial)
        nav.backgroundColor = dyn(rgb(0xF6F7FC, 0.75), rgb(0x162248, 0.75))
        nav.titleTextAttributes = [.foregroundColor: text]
        nav.largeTitleTextAttributes = [.foregroundColor: text]
        nav.shadowColor = separator
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        let tab = UITabBarAppearance()
        tab.configureWithDefaultBackground()
        tab.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterial)
        tab.backgroundColor = panel
        for item in [tab.stackedLayoutAppearance, tab.inlineLayoutAppearance, tab.compactInlineLayoutAppearance] {
            item.normal.iconColor = secondary
            item.normal.titleTextAttributes = [.foregroundColor: secondary]
            item.selected.iconColor = Theme.accent
            item.selected.titleTextAttributes = [.foregroundColor: Theme.accent]
        }
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }
}

enum Theme {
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
        var config = primary ? UIButton.Configuration.filled() : UIButton.Configuration.tinted()
        config.title = title; config.cornerStyle = .large
        config.baseForegroundColor = primary ? .white : accent
        config.baseBackgroundColor = primary ? accentFill : accent.withAlphaComponent(0.10)
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 18, bottom: 12, trailing: 18)
        if let symbol = symbol { config.image = UIImage(systemName: symbol); config.imagePadding = 8 }
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var attrs = incoming; attrs.font = font(17, .semibold); return attrs
        }
        let button = HouseButton(frame: .zero); button.configuration = config
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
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

final class NavyCard: UIView {
    private let edge = CAGradientLayer()
    private let shape = CAShapeLayer()
    init() {
        super.init(frame: .zero); translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = Glass.panel; layer.cornerRadius = 24; layer.cornerCurve = .circular
        shape.fillColor = nil; shape.strokeColor = UIColor.black.cgColor; shape.lineWidth = 1
        edge.mask = shape; layer.addSublayer(edge)
    }
    required init?(coder: NSCoder) { fatalError("Use init()") }
    override func layoutSubviews() {
        super.layoutSubviews(); edge.frame = bounds; shape.frame = bounds
        shape.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 23.5, cornerHeight: 23.5, transform: nil)
        edge.colors = [Glass.separator.resolvedColor(with: traitCollection).cgColor,
                       Glass.separator.resolvedColor(with: traitCollection).withAlphaComponent(0.3).cgColor]
    }
    override func traitCollectionDidChange(_ previous: UITraitCollection?) { super.traitCollectionDidChange(previous); setNeedsLayout() }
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
        tableView.backgroundView = Backdrop(frame: tableView.bounds)
        tableView.backgroundColor = .clear; tableView.separatorColor = Glass.separator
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
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: 18, bottom: 16, trailing: 18)
        cell.backgroundColor = Glass.panel
        let selection = UIView(); selection.backgroundColor = Theme.accent.withAlphaComponent(0.10)
        cell.selectedBackgroundView = selection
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
        guard let text = text else { tableView.backgroundView = Backdrop(frame: tableView.bounds); return }
        let background = Backdrop(frame: tableView.bounds)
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

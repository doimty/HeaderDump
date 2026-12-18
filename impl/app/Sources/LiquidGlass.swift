import UIKit
import ObjectiveC.runtime

enum LiquidGlass {
    static let backdropOutset: CGFloat = 14

    static var reduceTransparency: Bool { UIAccessibility.isReduceTransparencyEnabled }
    static var constrained: Bool {
        ProcessInfo.processInfo.isLowPowerModeEnabled ||
            ProcessInfo.processInfo.thermalState.rawValue > ProcessInfo.ThermalState.fair.rawValue
    }

    static func panelTint(for traits: UITraitCollection) -> UIColor {
        Theme.accentFill.withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.16 : 0.06)
    }

    static func solidPanel(for traits: UITraitCollection) -> UIColor {
        Glass.panel.resolvedColor(with: traits).withAlphaComponent(1)
    }

    static func separator(for traits: UITraitCollection) -> CGColor {
        Glass.separator.resolvedColor(with: traits).cgColor
    }
}

final class HDRimView: UIView {
    var cornerRadius: CGFloat = 24 { didSet { setNeedsLayout() } }

    private let rim = CAGradientLayer()
    private let rimMask = CAShapeLayer()
    private let sheen = CAGradientLayer()
    private let sheenMask = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        rim.locations = [0, 0.35, 0.65, 1]
        rim.startPoint = CGPoint(x: 0, y: 0)
        rim.endPoint = CGPoint(x: 1, y: 1)
        rimMask.fillColor = UIColor.clear.cgColor
        rimMask.strokeColor = UIColor.black.cgColor
        rimMask.lineWidth = 1
        rim.mask = rimMask
        sheen.startPoint = CGPoint(x: 0.5, y: 0)
        sheen.endPoint = CGPoint(x: 0.5, y: 0.55)
        sheen.mask = sheenMask
        layer.addSublayer(sheen)
        layer.addSublayer(rim)
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private func updateColors() {
        let dark = traitCollection.userInterfaceStyle == .dark
        let rimAlphas: [CGFloat] = dark ? [0.34, 0.10, 0.025, 0.20] : [0.52, 0.12, 0.04, 0.30]
        rim.colors = rimAlphas.map { UIColor(white: 1, alpha: $0).cgColor }
        sheen.colors = [UIColor(white: 1, alpha: dark ? 0.10 : 0.15).cgColor,
                        UIColor(white: 1, alpha: 0).cgColor]
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateColors()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let radius = min(cornerRadius, bounds.height / 2, bounds.width / 2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rim.frame = bounds
        sheen.frame = bounds
        rimMask.path = UIBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                    cornerRadius: max(0, radius - 0.5)).cgPath
        sheenMask.path = UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath
        CATransaction.commit()
    }
}

final class HDBackdropView: UIView {
    enum Mode: Equatable {
        case frosted
        case clear
        case lens
    }

    private static let backdropLayerClass = NSClassFromString("CABackdropLayer") as? CALayer.Type

    var rimRadius: CGFloat = 0 { didSet { setNeedsLayout() } }
    var refractionZoom: CGFloat = 1 { didSet { setNeedsLayout() } }

    private let mode: Mode
    private let allowsRefraction: Bool
    private let fallbackEffect = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    private var privateBackdropLayer: CALayer?
    private var privateBackdropReady = false
    private var privateFilters: [NSObject] = []
    private var meshSize = CGSize.zero
    private var meshRadius: CGFloat = -1
    private var meshZoom: CGFloat = -1
    private var meshInstalled = false

    init(mode: Mode = .frosted, allowsRefraction: Bool = true) {
        self.mode = mode
        self.allowsRefraction = allowsRefraction
        super.init(frame: .zero)
        isOpaque = false
        isUserInteractionEnabled = false
        fallbackEffect.isUserInteractionEnabled = false
        fallbackEffect.frame = bounds
        addSubview(fallbackEffect)
        configurePrivateBackdrop()
        NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged),
                                               name: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
                                               object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged),
                                               name: Notification.Name("NSProcessInfoPowerStateDidChangeNotification"),
                                               object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged),
                                               name: Notification.Name("NSProcessInfoThermalStateDidChangeNotification"),
                                               object: nil)
        updateEnvironment()
    }

    required init?(coder: NSCoder) { fatalError("Use init(mode:allowsRefraction:)") }

    private func configurePrivateBackdrop() {
        guard let backdropClass = Self.backdropLayerClass else { return }
        let backdropLayer = backdropClass.init()
        layer.insertSublayer(backdropLayer, at: 0)
        guard backdropLayer.responds(to: NSSelectorFromString("setScale:")),
              backdropLayer.responds(to: NSSelectorFromString("setFilters:")),
              let filters = Self.makeFilters(for: mode) else {
            backdropLayer.removeFromSuperlayer()
            return
        }
        backdropLayer.setValue(1.0, forKey: "scale")
        if backdropLayer.responds(to: NSSelectorFromString("setGroupName:")) {
            backdropLayer.setValue(UUID().uuidString, forKey: "groupName")
        }
        if backdropLayer.responds(to: NSSelectorFromString("setAllowsInPlaceFiltering:")) {
            backdropLayer.setValue(false, forKey: "allowsInPlaceFiltering")
        }
        privateBackdropLayer = backdropLayer
        privateFilters = filters
        privateBackdropReady = true
    }

    private static func makeFilters(for mode: Mode) -> [NSObject]? {
        guard let saturation = makeFilter("colorSaturate"),
              setInput(1.5, key: "inputAmount", on: saturation) else { return nil }
        var filters = [saturation]
        let blurRadius: Double?
        switch mode {
        case .frosted: blurRadius = 12
        case .clear: blurRadius = 3
        case .lens: blurRadius = nil
        }
        if let blurRadius = blurRadius {
            guard let blur = makeFilter("gaussianBlur"),
                  setInput(blurRadius, key: "inputRadius", on: blur) else { return nil }
            setInput(true, key: "inputNormalizeEdges", on: blur)
            filters.insert(blur, at: 0)
        }
        return filters
    }

    private static func makeFilter(_ type: String) -> NSObject? {
        let factory = NSSelectorFromString("filterWithType:")
        guard let filterClass = NSClassFromString("CAFilter"),
              let receiver = filterClass as AnyObject as? NSObject,
              receiver.responds(to: factory) else { return nil }
        return receiver.perform(factory, with: type as NSString)?.takeUnretainedValue() as? NSObject
    }

    @discardableResult
    private static func setInput(_ value: Any, key: String, on filter: NSObject) -> Bool {
        guard let filterClass = NSClassFromString("CAFilter"), filter.isKind(of: filterClass) else { return false }
        filter.setValue(value, forKey: key)
        return true
    }

    @objc private func environmentChanged() { updateEnvironment() }

    private func updateEnvironment() {
        let reduce = LiquidGlass.reduceTransparency
        let constrained = LiquidGlass.constrained
        let usePrivate = privateBackdropReady && !reduce && !constrained
        let useFallback = !reduce && !(constrained && mode == .lens) &&
            (!privateBackdropReady || constrained)
        fallbackEffect.isHidden = !useFallback
        privateBackdropLayer?.isHidden = !usePrivate
        if privateBackdropReady {
            privateBackdropLayer?.setValue(usePrivate ? privateFilters : nil, forKey: "filters")
        }
        if !usePrivate, meshInstalled {
            clearMesh()
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fallbackEffect.frame = bounds
        privateBackdropLayer?.frame = bounds
        guard privateBackdropReady, allowsRefraction,
              !LiquidGlass.reduceTransparency, !LiquidGlass.constrained,
              bounds.width > LiquidGlass.backdropOutset * 2,
              bounds.height > LiquidGlass.backdropOutset * 2 else {
            if meshInstalled { clearMesh() }
            return
        }
        let clip = CGRect(origin: .zero, size: bounds.size)
            .insetBy(dx: LiquidGlass.backdropOutset, dy: LiquidGlass.backdropOutset)
        let radius = min(rimRadius, clip.width / 2, clip.height / 2)
        guard radius > 0,
              bounds.size != meshSize || radius != meshRadius || refractionZoom != meshZoom else { return }
        meshSize = bounds.size
        meshRadius = radius
        meshZoom = refractionZoom
        applyRefraction(in: clip, size: bounds.size, radius: radius, zoom: refractionZoom)
    }

    private typealias MeshVertex = (from: CGPoint, to: (CGFloat, CGFloat, CGFloat))
    private typealias MeshFace = (indices: (UInt32, UInt32, UInt32, UInt32), weights: (Float, Float, Float, Float))
    private typealias MeshFactory = @convention(c) (AnyObject, Selector, UInt, UnsafeRawPointer,
                                                     UInt, UnsafeRawPointer, NSString) -> Unmanaged<NSObject>?

    private func applyRefraction(in clip: CGRect, size: CGSize, radius: CGFloat, zoom: CGFloat) {
        let factory = NSSelectorFromString("meshTransformWithVertexCount:vertices:faceCount:faces:depthNormalization:")
        guard let backdropLayer = privateBackdropLayer,
              backdropLayer.responds(to: NSSelectorFromString("setMeshTransform:")),
              let meshClass: AnyClass = NSClassFromString("CAMeshTransform"),
              let receiver = meshClass as AnyObject as? NSObject, receiver.responds(to: factory),
              let method = class_getClassMethod(meshClass, factory), method_getNumberOfArguments(method) == 7,
              MemoryLayout<MeshVertex>.stride == 40, MemoryLayout<MeshFace>.stride == 32 else { return }
        let makeMesh = unsafeBitCast(method_getImplementation(method), to: MeshFactory.self)
        let columns = meshStops(along: size.width, inset: LiquidGlass.backdropOutset)
        let rows = meshStops(along: size.height, inset: LiquidGlass.backdropOutset)
        let innerWidth = clip.width / 2 - radius
        let innerHeight = clip.height / 2 - radius
        var vertices: [MeshVertex] = []
        for row in rows {
            for column in columns {
                let dx = column - clip.midX
                let dy = row - clip.midY
                let edgeX = abs(dx) - innerWidth
                let edgeY = abs(dy) - innerHeight
                let outsideX = max(0, edgeX)
                let outsideY = max(0, edgeY)
                let distance = hypot(outsideX, outsideY) + min(0, max(edgeX, edgeY)) - radius
                let normal: CGPoint
                if outsideX > 0 || outsideY > 0 {
                    let length = max(0.001, hypot(outsideX, outsideY))
                    normal = CGPoint(x: (edgeX < 0 ? -1 : 1) * outsideX / length,
                                     y: (edgeY < 0 ? -1 : 1) * outsideY / length)
                } else if edgeX > edgeY {
                    normal = CGPoint(x: dx < 0 ? -1 : 1, y: 0)
                } else {
                    normal = CGPoint(x: 0, y: dy < 0 ? -1 : 1)
                }
                let edgeProgress = distance <= 0
                    ? min(1, max(0, 1 + distance / 12))
                    : min(1, max(0, 1 - distance / LiquidGlass.backdropOutset))
                let displacement = 9 * edgeProgress * edgeProgress
                let zoomedX = clip.midX + (column - clip.midX) / max(1, zoom)
                let zoomedY = clip.midY + (row - clip.midY) / max(1, zoom)
                let source = CGPoint(x: zoomedX + normal.x * displacement,
                                     y: zoomedY + normal.y * displacement)
                vertices.append((CGPoint(x: source.x / size.width, y: source.y / size.height),
                                (column / size.width, row / size.height, 0)))
            }
        }

        var faces: [MeshFace] = []
        let rowWidth = UInt32(columns.count)
        for row in 0..<(rows.count - 1) {
            for column in 0..<(columns.count - 1) {
                let first = UInt32(row) * rowWidth + UInt32(column)
                faces.append(((first, first + 1, first + rowWidth + 1, first + rowWidth), (0, 0, 0, 0)))
            }
        }
        let mesh: NSObject? = vertices.withUnsafeBufferPointer { vertexBuffer in
            faces.withUnsafeBufferPointer { faceBuffer in
                guard let vertexData = vertexBuffer.baseAddress, let faceData = faceBuffer.baseAddress else { return nil }
                return makeMesh(receiver, factory, UInt(vertexBuffer.count), UnsafeRawPointer(vertexData),
                                UInt(faceBuffer.count), UnsafeRawPointer(faceData), "none" as NSString)?.takeUnretainedValue()
            }
        }
        guard let mesh = mesh else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropLayer.setValue(mesh, forKey: "meshTransform")
        CATransaction.commit()
        meshInstalled = true
    }

    private func meshStops(along extent: CGFloat, inset: CGFloat) -> [CGFloat] {
        let visibleLength = extent - inset * 2
        let divisions = extent > 240 ? 30 : 12
        let stops = (0...divisions).map { index in
            let progress = CGFloat(index) / CGFloat(divisions)
            let cosine = (1 - cos(progress * .pi)) / 2
            return inset + visibleLength * cosine
        }
        return Set([0, extent] + stops).sorted()
    }

    private func clearMesh() {
        guard let backdropLayer = privateBackdropLayer,
              backdropLayer.responds(to: NSSelectorFromString("setMeshTransform:")) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropLayer.setValue(nil, forKey: "meshTransform")
        CATransaction.commit()
        meshInstalled = false
        meshSize = .zero
        meshRadius = -1
        meshZoom = -1
    }
}

final class HDGlassCard: UIView {
    let contentView = UIView()

    private let radius: CGFloat?
    private let tintView = UIView()
    private let backdrop: HDBackdropView
    private let rimView = HDRimView()

    init(cornerRadius: CGFloat? = 24, mode: HDBackdropView.Mode = .frosted,
         tint: UIColor? = nil, allowsRefraction: Bool = true) {
        radius = cornerRadius
        backdrop = HDBackdropView(mode: mode, allowsRefraction: allowsRefraction)
        super.init(frame: .zero)
        clipsToBounds = true
        layer.cornerCurve = .continuous
        if let radius = cornerRadius { layer.cornerRadius = radius }
        tintView.isUserInteractionEnabled = false
        contentView.backgroundColor = .clear
        rimView.cornerRadius = cornerRadius ?? 999
        addSubview(backdrop)
        addSubview(tintView)
        addSubview(contentView)
        addSubview(rimView)
        self.tint = tint
        updateAppearance()
        NotificationCenter.default.addObserver(self, selector: #selector(updateAppearance),
                                               name: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
                                               object: nil)
    }

    required init?(coder: NSCoder) { fatalError("Use init(cornerRadius:mode:tint:allowsRefraction:)") }

    private var tint: UIColor?

    @objc private func updateAppearance() {
        let reduce = LiquidGlass.reduceTransparency
        let reducedTint = tint?.resolvedColor(with: traitCollection).withAlphaComponent(1)
        tintView.backgroundColor = reduce ? (reducedTint ?? LiquidGlass.solidPanel(for: traitCollection)) : (tint ?? LiquidGlass.panelTint(for: traitCollection))
        rimView.isHidden = reduce
        layer.borderWidth = reduce ? 0.75 : 0
        layer.borderColor = LiquidGlass.separator(for: traitCollection)
        setNeedsLayout()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateAppearance()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let visibleRadius = radius ?? min(bounds.width, bounds.height) / 2
        if radius == nil { layer.cornerRadius = visibleRadius }
        backdrop.frame = bounds.insetBy(dx: -LiquidGlass.backdropOutset, dy: -LiquidGlass.backdropOutset)
        backdrop.rimRadius = visibleRadius
        tintView.frame = bounds
        contentView.frame = bounds
        rimView.frame = bounds
        if radius == nil { rimView.cornerRadius = visibleRadius }
    }
}

private final class GlassTabAccessibilityElement: UIAccessibilityElement {
    weak var owner: GlassTabBar?
    let tabIndex: Int

    init(owner: GlassTabBar, index: Int, title: String) {
        self.owner = owner
        tabIndex = index
        super.init(accessibilityContainer: owner)
        accessibilityLabel = title
        accessibilityTraits = [.button]
    }

    override func accessibilityActivate() -> Bool {
        owner?.selectTab(tabIndex, animated: true)
        return true
    }
}

private final class GlassTabItemView: UIView {
    private let icon = UIImageView()
    private let title = UILabel()
    private let symbol: String

    init(title: String, symbol: String) {
        self.symbol = symbol
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        icon.contentMode = .scaleAspectFit
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 22, weight: .medium)
        self.title.text = title
        self.title.font = UIFont.systemFont(ofSize: 11, weight: .medium)
        self.title.textAlignment = .center
        self.title.adjustsFontForContentSizeCategory = true
        addSubview(icon)
        addSubview(self.title)
        setSelected(false)
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:symbol:)") }

    func setSelected(_ selected: Bool) {
        let filled = symbol + ".fill"
        icon.image = UIImage(systemName: selected && UIImage(systemName: filled) != nil ? filled : symbol)
        icon.tintColor = selected ? Theme.accent : Glass.secondary
        title.textColor = selected ? Theme.accent : Glass.secondary
        title.font = UIFont.systemFont(ofSize: 11, weight: selected ? .semibold : .medium)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let iconSize: CGFloat = 22
        let titleHeight: CGFloat = 14
        let spacing: CGFloat = 2
        let groupHeight = iconSize + spacing + titleHeight
        let groupTop = (bounds.height - groupHeight) / 2
        icon.frame = CGRect(x: (bounds.width - iconSize) / 2, y: groupTop,
                            width: iconSize, height: iconSize)
        title.frame = CGRect(x: 2, y: groupTop + iconSize + spacing,
                             width: bounds.width - 4, height: titleHeight)
    }
}

final class GlassTabBar: UIView {
    static let barHeight: CGFloat = 64
    static let contentClearance: CGFloat = barHeight + 12

    private let titles: [String]
    private let capsule = UIView()
    private let backdrop = HDBackdropView(mode: .frosted)
    private let tintView = UIView()
    private let rimView = HDRimView()
    private let lens = UIView()
    private let lensBackdrop = HDBackdropView(mode: .lens)
    private let restingLensBackdrop = HDBackdropView(mode: .lens, allowsRefraction: false)
    private let lensTint = UIView()
    private let lensRim = HDRimView()
    private var itemViews: [GlassTabItemView] = []
    private var accessibilityItems: [GlassTabAccessibilityElement] = []

    private var selectedIndex = 0
    private var positionX: CGFloat = 0
    private var targetX: CGFloat = 0
    private var velocity: CGFloat = 0
    private var springK: CGFloat = 340
    private var dampingRatio: CGFloat = 0.78
    private var pressed = false
    private var grow: CGFloat = 0
    private var dragging = false
    private var reducedMotionAnimating = false
    private var activeTouch: UITouch?
    private var touchStartX: CGFloat = 0
    private var dragOffset: CGFloat = 0
    private var lastFrameTimestamp: CFTimeInterval = 0
    private var displayLink: CADisplayLink?
    private var laidOutSize = CGSize.zero

    var onSelectionChanged: ((Int) -> Void)?

    init(items: [(title: String, symbol: String)]) {
        titles = items.map(\.title)
        super.init(frame: .zero)
        isMultipleTouchEnabled = false
        clipsToBounds = false
        capsule.isUserInteractionEnabled = false
        capsule.clipsToBounds = true
        capsule.layer.cornerCurve = .continuous
        backdrop.isUserInteractionEnabled = false
        tintView.isUserInteractionEnabled = false
        rimView.isUserInteractionEnabled = false
        lens.isUserInteractionEnabled = false
        lens.clipsToBounds = true
        lens.layer.cornerCurve = .continuous
        lensBackdrop.isUserInteractionEnabled = false
        restingLensBackdrop.isUserInteractionEnabled = false
        lensTint.isUserInteractionEnabled = false
        lensRim.isUserInteractionEnabled = false
        addSubview(capsule)
        capsule.addSubview(backdrop)
        capsule.addSubview(tintView)
        capsule.addSubview(rimView)
        lens.addSubview(restingLensBackdrop)
        lens.addSubview(lensBackdrop)
        lens.addSubview(lensTint)
        lens.addSubview(lensRim)
        capsule.addSubview(lens)
        for (index, item) in items.enumerated() {
            let view = GlassTabItemView(title: item.title, symbol: item.symbol)
            view.setSelected(index == selectedIndex)
            capsule.addSubview(view)
            itemViews.append(view)
            let element = GlassTabAccessibilityElement(owner: self, index: index, title: item.title)
            accessibilityItems.append(element)
        }
        lensBackdrop.isHidden = true
        accessibilityElements = accessibilityItems
        NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged),
                                               name: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
                                               object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged),
                                               name: UIAccessibility.reduceMotionStatusDidChangeNotification,
                                               object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged),
                                               name: Notification.Name("NSProcessInfoPowerStateDidChangeNotification"),
                                               object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged),
                                               name: Notification.Name("NSProcessInfoThermalStateDidChangeNotification"),
                                               object: nil)
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError("Use init(items:)") }

    @objc private func environmentChanged() {
        updateAppearance()
        if UIAccessibility.isReduceMotionEnabled, displayLink != nil {
            displayLink?.invalidate()
            displayLink = nil
            grow = 0
            pressed = false
            positionX = targetX
            velocity = 0
            layoutLens()
        }
        setNeedsLayout()
    }

    private func updateAppearance() {
        let reduce = LiquidGlass.reduceTransparency
        let dark = traitCollection.userInterfaceStyle == .dark
        tintView.backgroundColor = dark
            ? UIColor.black.withAlphaComponent(0.16)
            : UIColor.white.withAlphaComponent(0.40)
        lensTint.backgroundColor = dark
            ? UIColor.white.withAlphaComponent(0.14)
            : Theme.accent.withAlphaComponent(0.12)
        capsule.layer.borderWidth = reduce ? 0.75 : 0
        capsule.layer.borderColor = LiquidGlass.separator(for: traitCollection)
        lens.backgroundColor = .clear
        lens.layer.borderWidth = reduce ? 0.75 : 0
        lens.layer.borderColor = LiquidGlass.separator(for: traitCollection)
        rimView.isHidden = reduce
        lensRim.isHidden = reduce
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = dark ? 0.25 : 0.12
        layer.shadowRadius = 16
        layer.shadowOffset = CGSize(width: 0, height: 6)
        setNeedsLayout()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateAppearance()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        capsule.frame = bounds
        capsule.layer.cornerRadius = bounds.height / 2
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height / 2).cgPath
        backdrop.frame = bounds.insetBy(dx: -LiquidGlass.backdropOutset, dy: -LiquidGlass.backdropOutset)
        backdrop.rimRadius = bounds.height / 2
        tintView.frame = bounds
        rimView.frame = bounds
        let itemWidth = bounds.width / CGFloat(max(1, itemViews.count))
        for (index, item) in itemViews.enumerated() {
            item.frame = CGRect(x: CGFloat(index) * itemWidth, y: 0, width: itemWidth, height: bounds.height)
            accessibilityItems[index].accessibilityFrameInContainerSpace =
                item.frame.offsetBy(dx: capsule.frame.minX, dy: capsule.frame.minY)
            accessibilityItems[index].accessibilityTraits = index == selectedIndex ? [.button, .selected] : [.button]
        }
        if laidOutSize != bounds.size || positionX == 0 {
            laidOutSize = bounds.size
            positionX = centerX(for: selectedIndex)
            targetX = positionX
            layoutLens()
        }
        capsule.bringSubviewToFront(lens)
        for item in itemViews { capsule.bringSubviewToFront(item) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard activeTouch == nil, let touch = touches.first, bounds.contains(touch.location(in: self)) else {
            super.touchesBegan(touches, with: event)
            return
        }
        activeTouch = touch
        let x = touch.location(in: self).x
        touchStartX = x
        dragOffset = abs(x - positionX) <= 32 ? x - positionX : 0
        dragging = false
        pressed = true
        if !UIAccessibility.isReduceMotionEnabled { startDisplayLink() }
        else { grow = 0 }
        layoutLens()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { super.touchesMoved(touches, with: event); return }
        let x = touch.location(in: self).x
        if !dragging, abs(x - touchStartX) > 6 { dragging = true }
        guard dragging else { return }
        targetX = clampedCenter(x - dragOffset)
        springK = 520
        dampingRatio = 0.9
        if UIAccessibility.isReduceMotionEnabled {
            positionX = targetX
            velocity = 0
            layoutLens()
        } else {
            startDisplayLink()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTouch(cancelled: false)
        super.touchesEnded(touches, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTouch(cancelled: true)
        super.touchesCancelled(touches, with: event)
    }

    private func finishTouch(cancelled: Bool) {
        guard activeTouch != nil else { return }
        let touch = activeTouch
        let endX = touch?.location(in: self).x ?? touchStartX
        let wasDragging = dragging
        activeTouch = nil
        pressed = false
        if cancelled {
            targetX = centerX(for: selectedIndex)
        } else if dragging {
            let projected = positionX + velocity * 0.08
            let index = nearestIndex(to: projected)
            selectTab(index, animated: !UIAccessibility.isReduceMotionEnabled)
            targetX = centerX(for: index)
        } else {
            selectTab(index(at: endX), animated: !UIAccessibility.isReduceMotionEnabled)
            targetX = centerX(for: selectedIndex)
        }
        dragging = false
        if UIAccessibility.isReduceMotionEnabled {
            animateReducedMotion(to: targetX)
        } else {
            springK = wasDragging ? 520 : 340
            dampingRatio = wasDragging ? 0.9 : 0.78
            startDisplayLink()
        }
    }

    func selectTab(_ index: Int, animated: Bool) {
        guard !titles.isEmpty else { return }
        let clamped = max(0, min(titles.count - 1, index))
        guard clamped != selectedIndex else { return }
        selectedIndex = clamped
        for (itemIndex, item) in itemViews.enumerated() { item.setSelected(itemIndex == selectedIndex) }
        for (itemIndex, element) in accessibilityItems.enumerated() {
            element.accessibilityTraits = itemIndex == selectedIndex ? [.button, .selected] : [.button]
        }
        Feedback.selection()
        onSelectionChanged?(selectedIndex)
        targetX = centerX(for: selectedIndex)
        if UIAccessibility.isReduceMotionEnabled {
            if animated { animateReducedMotion(to: targetX) }
            else {
                positionX = targetX
                velocity = 0
                layoutLens()
            }
        } else if animated {
            springK = 340
            dampingRatio = 0.78
            startDisplayLink()
        } else {
            positionX = targetX
            velocity = 0
            layoutLens()
        }
    }

    private func animateReducedMotion(to x: CGFloat) {
        targetX = clampedCenter(x)
        velocity = 0
        grow = 0
        reducedMotionAnimating = true
        layoutLens()
        positionX = targetX
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut], animations: {
            self.lens.center = CGPoint(x: self.targetX, y: self.bounds.midY)
        }, completion: { _ in
            self.reducedMotionAnimating = false
            self.layoutLens()
        })
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        lastFrameTimestamp = 0
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        }
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func step(_ link: CADisplayLink) {
        let elapsed = lastFrameTimestamp == 0 ? link.duration : link.timestamp - lastFrameTimestamp
        lastFrameTimestamp = link.timestamp
        let delta = CGFloat(min(1.0 / 30.0, max(1.0 / 240.0, elapsed)))
        let substep = delta / 4
        let stiffness = springK
        let damping = 2 * dampingRatio * sqrt(stiffness)
        for _ in 0..<4 {
            let acceleration = stiffness * (targetX - positionX) - damping * velocity
            velocity += acceleration * substep
            positionX += velocity * substep
        }
        let growTarget: CGFloat = pressed && !UIAccessibility.isReduceMotionEnabled ? 1 : 0
        grow += (growTarget - grow) * min(1, delta * 14)
        if abs(targetX - positionX) < 0.15 && abs(velocity) < 2 && abs(growTarget - grow) < 0.005 {
            positionX = targetX
            velocity = 0
            grow = growTarget
            layoutLens()
            displayLink?.invalidate()
            displayLink = nil
            lastFrameTimestamp = 0
            return
        }
        layoutLens()
    }

    private func layoutLens() {
        let itemWidth = bounds.width / CGFloat(max(1, itemViews.count))
        let baseWidth = max(1, itemWidth - 8)
        let baseHeight = max(1, bounds.height - 10)
        let stretch = UIAccessibility.isReduceMotionEnabled ? 0 : min(0.42, abs(velocity) / 1400)
        let lead = UIAccessibility.isReduceMotionEnabled ? 0 : (velocity < 0 ? -1 : 1) * stretch * baseWidth * 0.08
        let pressedScale: CGFloat = UIAccessibility.isReduceMotionEnabled ? 1 : 1 + 0.22 * grow
        let width = baseWidth * (1 + stretch) * pressedScale
        let height = baseHeight * (1 - 0.38 * stretch) * pressedScale
        lens.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        lens.center = CGPoint(x: clampedCenter(positionX + lead), y: bounds.midY)
        lens.layer.cornerRadius = height / 2
        let backdropFrame = lens.bounds.insetBy(dx: -LiquidGlass.backdropOutset, dy: -LiquidGlass.backdropOutset)
        let shouldRefract = pressed || dragging || reducedMotionAnimating ||
            abs(targetX - positionX) > 0.15 || abs(velocity) > 2
        if shouldRefract {
            restingLensBackdrop.isHidden = true
            lensBackdrop.isHidden = false
            lensBackdrop.frame = backdropFrame
            lensBackdrop.rimRadius = height / 2
            lensBackdrop.refractionZoom = 1 + 0.16 * grow
            lensBackdrop.layoutIfNeeded()
        } else {
            lensBackdrop.isHidden = true
            lensBackdrop.frame = .zero
            lensBackdrop.layoutIfNeeded()
            restingLensBackdrop.isHidden = false
            restingLensBackdrop.frame = backdropFrame
            restingLensBackdrop.rimRadius = height / 2
        }
        lensTint.frame = lens.bounds
        lensRim.frame = lens.bounds
        lensRim.cornerRadius = height / 2
    }

    private func centerX(for index: Int) -> CGFloat {
        guard !itemViews.isEmpty else { return bounds.midX }
        return (CGFloat(index) + 0.5) * bounds.width / CGFloat(itemViews.count)
    }

    private func clampedCenter(_ x: CGFloat) -> CGFloat {
        let halfItem = bounds.width / CGFloat(max(1, itemViews.count)) / 2
        return min(bounds.width - halfItem, max(halfItem, x))
    }

    private func index(at x: CGFloat) -> Int {
        guard !itemViews.isEmpty, bounds.width > 0 else { return selectedIndex }
        return max(0, min(itemViews.count - 1, Int(x / (bounds.width / CGFloat(itemViews.count)))))
    }

    private func nearestIndex(to x: CGFloat) -> Int {
        guard !itemViews.isEmpty, bounds.width > 0 else { return selectedIndex }
        let itemWidth = bounds.width / CGFloat(itemViews.count)
        return max(0, min(itemViews.count - 1,
                          Int((x / itemWidth - 0.5).rounded())))
    }
}

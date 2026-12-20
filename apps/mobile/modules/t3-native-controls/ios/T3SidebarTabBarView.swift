import ExpoModulesCore
import UIKit

private final class WorkspaceTabBar: UITabBar {
  var onContentLayout: ((CGRect) -> Void)?

  override func layoutSubviews() {
    super.layoutSubviews()
    // iOS 26.6 doesn't copy item identifiers onto its tab buttons; the bar holds no other controls.
    let identified = tabButtons(in: self) { $0.accessibilityIdentifier?.hasPrefix("workspace-tab-") == true }
    let candidates = identified.isEmpty ? tabButtons(in: self) { _ in true } : identified
    // Pressing a tab adds a magnified copy of the row for the glass lens, without identifiers.
    // Sizing compose from it leaves compose enlarged until the bar lays out again.
    // The copy is many points larger; the tolerance only absorbs conversion rounding.
    let buttons = candidates.filter {
      let size = convert($0.bounds, from: $0).size
      return abs(size.width - $0.bounds.width) < 1 && abs(size.height - $0.bounds.height) < 1
    }
    let row = buttons.reduce(CGRect.null) { $0.union(convert($1.bounds, from: $1)) }
    if !row.isNull { onContentLayout?(row) }
  }

  override func safeAreaInsetsDidChange() {
    super.safeAreaInsetsDidChange()
    invalidateIntrinsicContentSize()
  }

  private func tabButtons(in view: UIView, matching match: (UIView) -> Bool) -> [UIView] {
    view.subviews.filter { !$0.isHidden }.flatMap { subview in
      if subview is UIControl, match(subview) { return [subview] }
      return tabButtons(in: subview, matching: match)
    }
  }
}

final class T3SidebarTabBarView: ExpoView, UITabBarDelegate {
  private final class LegacyPillChrome: UIView {
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))

    override init(frame: CGRect) {
      super.init(frame: frame)
      isUserInteractionEnabled = false
      clipsToBounds = false
      layer.shadowColor = UIColor.black.cgColor
      layer.shadowRadius = 14
      layer.shadowOffset = CGSize(width: 0, height: 4)

      blurView.isUserInteractionEnabled = false
      blurView.clipsToBounds = true
      blurView.layer.cornerCurve = .continuous
      blurView.layer.borderWidth = 1
      addSubview(blurView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(surface: UIColor?, border: UIColor?, dark: Bool, traits: UITraitCollection) {
      blurView.contentView.backgroundColor = surface
      blurView.layer.borderColor = (border ?? UIColor.separator).resolvedColor(with: traits).cgColor
      layer.shadowOpacity = dark ? 0.3 : 0.12
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      blurView.frame = bounds
      let radius = bounds.height / 2
      blurView.layer.cornerRadius = radius
      layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath
    }
  }

  let onSelectionChange = EventDispatcher()
  let onCompose = EventDispatcher()
  private let tabBar = WorkspaceTabBar()
  private let composeButton = UIButton(type: .system)
  private var legacyTabBarPill: LegacyPillChrome?
  private var legacyComposePill: LegacyPillChrome?
  private var lastBoundsSize: CGSize = .zero
  private lazy var tabBarLeading = tabBar.leadingAnchor.constraint(equalTo: leadingAnchor)
  private lazy var tabBarTrailing = tabBar.trailingAnchor.constraint(equalTo: trailingAnchor)
  private lazy var tabBarBottom = tabBar.bottomAnchor.constraint(equalTo: bottomAnchor)
  private var itemsByTab: [String: UITabBarItem] = [:]
  var tabs = ["threads", "pullRequests", "issues", "usage", "settings"] {
    didSet { if tabs != oldValue { updateItems() } }
  }
  var selectedTab = "threads" { didSet { updateSelection() } }
  var selectedColor: UIColor = .systemBlue { didSet { tabBar.tintColor = selectedColor } }
  var surfaceColor: UIColor? { didSet { updateLegacyChromeColors() } }
  var borderColor: UIColor? { didSet { updateLegacyChromeColors() } }
  var compact = false {
    didSet {
      updateTabBarConstraints()
      tabBar.setNeedsLayout()
    }
  }
  var showsCompose = false {
    didSet {
      composeButton.isHidden = !showsCompose
      legacyComposePill?.isHidden = !showsCompose
      updateTabBarConstraints()
      setNeedsLayout()
      // JS moves this view's edge by the same amount, so the bar keeps its frame and won't lay
      // itself out; compose is placed only from that layout.
      tabBar.setNeedsLayout()
    }
  }

  private var legacyMargin: CGFloat { compact ? 6 : 12 }
  private var legacyPillHeight: CGFloat { compact ? 52 : 56 }
  private var legacyGap: CGFloat { compact ? 8 : 10 }
  private var legacyPillHorizontalInset: CGFloat { 4 }

  private func updateTabBarConstraints() {
    if legacyTabBarPill != nil {
      tabBarLeading.constant = legacyMargin + legacyPillHorizontalInset
      tabBarTrailing.constant = showsCompose
        ? -(legacyMargin + legacyPillHeight + legacyGap + legacyPillHorizontalInset)
        : -(legacyMargin + legacyPillHorizontalInset)
      tabBarBottom.constant = safeAreaInsets.bottom < 12 ? -(12 - safeAreaInsets.bottom) : 0
    } else {
      tabBarLeading.constant = 0
      tabBarTrailing.constant = showsCompose ? (compact ? -64 : -74) : 0
      tabBarBottom.constant = 0
    }
  }
  var composeLabel = "" {
    didSet { composeButton.accessibilityLabel = composeLabel }
  }
  var appearance = "light" {
    didSet {
      overrideUserInterfaceStyle = appearance == "dark" ? .dark : .light
      updateLegacyChromeColors()
    }
  }

  required init(appContext: AppContext? = nil) {
    super.init(appContext: appContext)
    tabBar.itemPositioning = .fill
    // iPad's regular bar uses a compressed inline row even with fill positioning.
    // This floating sidebar control needs the same full-size items as a phone bar.
    if #available(iOS 17.0, *) {
      tabBar.traitOverrides.horizontalSizeClass = .compact
    }
    tabBar.delegate = self
    tabBar.translatesAutoresizingMaskIntoConstraints = false
    if #available(iOS 26.0, *) {
      addSubview(tabBar)
      NSLayoutConstraint.activate([
        tabBarLeading,
        tabBarTrailing,
        tabBarBottom,
      ])
    } else {
      configureLegacyBarChrome()
    }
    // UIKit's floating row changes with window geometry. Follow its laid-out items
    // instead of estimating their position from a second set of safe-area updates.
    tabBar.onContentLayout = { [weak self] frame in self?.layoutCompose(alongside: frame) }
    composeButton.addAction(UIAction { [weak self] _ in self?.onCompose() }, for: .touchUpInside)
    composeButton.isHidden = true
    addSubview(composeButton)
    configureCompose()
    prepareItems()
    updateItems()
  }

  // Before iOS 26 UITabBar draws an opaque full-bleed rectangle; wrap its laid-out item row and
  // compose button in matched frosted pills so the dock mirrors iOS 26's floating chrome.
  private func configureLegacyBarChrome() {
    let tabAppearance = UITabBarAppearance()
    tabAppearance.configureWithTransparentBackground()
    tabBar.standardAppearance = tabAppearance
    tabBar.scrollEdgeAppearance = tabAppearance
    tabBar.isTranslucent = true

    let pill = LegacyPillChrome()
    legacyTabBarPill = pill
    addSubview(pill)
    addSubview(tabBar)

    let composePill = LegacyPillChrome()
    composePill.isHidden = true
    legacyComposePill = composePill
    addSubview(composePill)

    NSLayoutConstraint.activate([
      tabBarLeading,
      tabBarTrailing,
      tabBarBottom,
    ])
    updateTabBarConstraints()
    updateLegacyChromeColors()
  }

  private func updateLegacyChromeColors() {
    let dark = appearance == "dark"
    legacyTabBarPill?.apply(surface: surfaceColor, border: borderColor, dark: dark, traits: traitCollection)
    legacyComposePill?.apply(surface: surfaceColor, border: borderColor, dark: dark, traits: traitCollection)
  }

  override func safeAreaInsetsDidChange() {
    super.safeAreaInsetsDidChange()
    if legacyTabBarPill != nil {
      updateTabBarConstraints()
      tabBar.setNeedsLayout()
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if legacyTabBarPill != nil {
      if bounds.size != lastBoundsSize {
        lastBoundsSize = bounds.size
        updateTabBarConstraints()
        tabBar.setNeedsLayout()
      }
      updateLegacyChromeColors()
    }
  }

  private func configureCompose() {
    var configuration: UIButton.Configuration
    if #available(iOS 26.0, *) {
      configuration = .glass()
    } else {
      configuration = .plain()
    }
    configuration.cornerStyle = .capsule
    configuration.baseForegroundColor = .label
    configuration.image = tabIcon(UIImage(systemName: "square.and.pencil"))
    composeButton.configuration = configuration
  }

  private func prepareItems() {
    let iconBundle = Bundle(for: Self.self).url(forResource: "T3NativeControlIcons", withExtension: "bundle").flatMap(Bundle.init(url:))
    let pullRequestIcon = UIImage(named: "pull-request", in: iconBundle, compatibleWith: nil)?.withRenderingMode(.alwaysTemplate)
    let labels = [
      "threads": "Chats", "pullRequests": "PRs", "issues": "Issues", "workflows": "Workflows",
      "usage": "Usage", "settings": "Settings",
    ]
    let issueIcon = UIImage(named: "issue", in: iconBundle, compatibleWith: nil)?.withRenderingMode(.alwaysTemplate)
    let symbols = [
      "threads": "text.bubble", "workflows": "point.3.connected.trianglepath.dotted",
      "usage": "chart.bar.xaxis", "settings": "gearshape",
    ]
    for (tab, label) in labels {
      let icon = tab == "pullRequests" ? pullRequestIcon : tab == "issues" ? issueIcon : UIImage(systemName: symbols[tab] ?? "circle")
      let item = UITabBarItem(title: nil, image: tabIcon(icon), tag: 0)
      if #unavailable(iOS 26.0) {
        // Pre-iOS-26 UITabBar reserves bottom label space even for nil-titled items.
        item.imageInsets = UIEdgeInsets(top: 5, left: 0, bottom: -5, right: 0)
      }
      item.accessibilityLabel = label
      item.accessibilityIdentifier = "workspace-tab-\(tab)"
      if tab == "threads" { item.selectedImage = tabIcon(UIImage(systemName: "text.bubble.fill")) }
      itemsByTab[tab] = item
    }
  }

  private func updateItems() {
    tabBar.items = tabs.enumerated().compactMap { index, tab in
      guard let item = itemsByTab[tab] else { return nil }
      item.tag = index
      return item
    }
    updateSelection()
  }

  private func layoutCompose(alongside frame: CGRect) {
    guard frame.height > 0 else { return }
    let row = convert(frame, from: tabBar)
    if let pill = legacyTabBarPill {
      let height = legacyPillHeight
      let pillWidth = max(0, bounds.width - (showsCompose ? legacyMargin * 2 + height + legacyGap : legacyMargin * 2))
      let pillFrame = CGRect(x: legacyMargin, y: row.midY - height / 2, width: pillWidth, height: height)
      pill.frame = pillFrame
      guard showsCompose else { return }
      let composeFrame = CGRect(x: pillFrame.maxX + legacyGap, y: pillFrame.minY, width: height, height: height)
      composeButton.frame = composeFrame
      legacyComposePill?.frame = composeFrame
      return
    }
    guard showsCompose else { return }
    let size = row.height + 8
    composeButton.frame = CGRect(x: row.maxX + 16, y: row.midY - size / 2, width: size, height: size)
  }

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    if showsCompose, let target = composeButton.hitTest(convert(point, to: composeButton), with: event) {
      return target
    }
    return tabBar.hitTest(convert(point, to: tabBar), with: event)
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    updateSelection()
  }

  // Give symbols and bitmap assets the same image box; UIKit otherwise scales symbols independently.
  private func tabIcon(_ image: UIImage?) -> UIImage? {
    guard let image else { return nil }
    let canvas = CGSize(width: 28, height: 28)
    let scale = min(24 / image.size.width, 24 / image.size.height)
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    return UIGraphicsImageRenderer(size: canvas).image { _ in
      image.draw(in: CGRect(x: (canvas.width - size.width) / 2, y: (canvas.height - size.height) / 2, width: size.width, height: size.height))
    }.withRenderingMode(.alwaysTemplate)
  }

  private func updateSelection() {
    guard let item = itemsByTab[selectedTab], tabBar.items?.contains(item) == true else { return }
    guard tabBar.selectedItem !== item else { return }
    tabBar.selectedItem = item
  }

  func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
    guard tabs.indices.contains(item.tag) else { return }
    onSelectionChange(["tab": tabs[item.tag]])
  }
}

import ExpoModulesCore
import UIKit

final class WorkspaceTabBar: UITabBar {
  var onContentLayout: ((CGRect) -> Void)?

  override func layoutSubviews() {
    super.layoutSubviews()
    // iOS 26.6 doesn't copy item identifiers onto its tab buttons; the bar holds no other controls.
    let identified = Self.tabButtons(in: self) { $0.accessibilityIdentifier?.hasPrefix("workspace-tab-") == true }
    let candidates = identified.isEmpty ? Self.tabButtons(in: self) { _ in true } : identified
    // Pressing a tab adds a magnified copy of the row for the glass lens, without identifiers.
    // Sizing compose from it leaves compose enlarged until the bar lays out again.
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

  static func tabButtons(in view: UIView, matching match: (UIView) -> Bool) -> [UIView] {
    view.subviews.filter { !$0.isHidden }.flatMap { subview in
      if subview is UIControl, match(subview) { return [subview] }
      return tabButtons(in: subview, matching: match)
    }
  }
}

final class T3SidebarTabBarView: ExpoView, UITabBarDelegate {
  let onSelectionChange = EventDispatcher()
  let onCompose = EventDispatcher()

  private let tabBar = WorkspaceTabBar()
  private let composeButton = UIButton(type: .system)
  private let catalog = SidebarTabCatalog(bundleHost: T3SidebarTabBarView.self)
  private let chrome: any SidebarTabBarChrome
  private var lastBoundsSize: CGSize = .zero

  var tabs = ["threads", "pullRequests", "issues", "usage", "settings"] {
    didSet { if tabs != oldValue { syncItems() } }
  }
  var selectedTab = "threads" { didSet { syncSelection() } }
  var tabLabels: [String: String] = [:] {
    didSet { catalog.itemsByTab.forEach { tab, item in item.accessibilityLabel = tabLabels[tab] } }
  }
  var selectedColor: UIColor = .systemBlue { didSet { tabBar.tintColor = selectedColor } }
  var surfaceColor: UIColor? { didSet { syncAppearance() } }
  var borderColor: UIColor? { didSet { syncAppearance() } }
  var backdropColor: UIColor? { didSet { syncAppearance() } }
  var composeLabel = "" { didSet { composeButton.accessibilityLabel = composeLabel } }
  var appearance = "light" {
    didSet {
      overrideUserInterfaceStyle = appearance == "dark" ? .dark : .light
      syncAppearance()
    }
  }
  var compact = false { didSet { syncLayout() } }
  var showsCompose = false {
    didSet {
      composeButton.isHidden = !showsCompose
      syncLayout()
      setNeedsLayout()
    }
  }

  required init(appContext: AppContext? = nil) {
    if #available(iOS 26.0, *) {
      chrome = LiquidGlassTabBarChrome()
    } else {
      chrome = LegacyPillTabBarChrome()
    }
    super.init(appContext: appContext)

    tabBar.itemPositioning = .fill
    // iPad's regular bar uses a compressed inline row even with fill positioning.
    // This floating sidebar control needs the same full-size items as a phone bar.
    tabBar.traitOverrides.horizontalSizeClass = .compact
    tabBar.delegate = self
    tabBar.translatesAutoresizingMaskIntoConstraints = false
    // UIKit's floating row changes with window geometry. Follow its laid-out items
    // instead of estimating their position from a second set of safe-area updates.
    tabBar.onContentLayout = { [weak self] frame in
      guard let self, frame.height > 0 else { return }
      let row = self.convert(frame, from: self.tabBar)
      self.chrome.layoutCompose(alongside: row, in: self, showsCompose: self.showsCompose, compact: self.compact)
    }

    composeButton.addAction(UIAction { [weak self] _ in self?.onCompose() }, for: .touchUpInside)
    composeButton.isHidden = true

    chrome.install(tabBar: tabBar, composeButton: composeButton, in: self)
    registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
      self.syncAppearance()
    }
    syncLayout()
    syncAppearance()
    syncItems()
  }

  override func safeAreaInsetsDidChange() {
    super.safeAreaInsetsDidChange()
    syncLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.size != lastBoundsSize else { return }
    lastBoundsSize = bounds.size
    syncLayout()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    syncSelection()
    syncAppearance()
  }

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    if showsCompose, let target = composeButton.hitTest(convert(point, to: composeButton), with: event) {
      return target
    }
    return tabBar.hitTest(convert(point, to: tabBar), with: event)
  }

  func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
    guard tabs.indices.contains(item.tag) else { return }
    onSelectionChange(["tab": tabs[item.tag]])
  }

  private func syncLayout() {
    chrome.updateLayout(compact: compact, showsCompose: showsCompose, safeAreaInsets: safeAreaInsets)
    tabBar.setNeedsLayout()
  }

  private func syncAppearance() {
    chrome.applyAppearance(
      surface: surfaceColor,
      border: borderColor,
      backdrop: backdropColor,
      dark: appearance == "dark",
      traits: traitCollection
    )
  }

  private func syncItems() {
    tabBar.items = catalog.items(for: tabs)
    syncSelection()
  }

  private func syncSelection() {
    guard let item = catalog.itemsByTab[selectedTab], tabBar.items?.contains(item) == true else { return }
    guard tabBar.selectedItem !== item else { return }
    tabBar.selectedItem = item
  }
}

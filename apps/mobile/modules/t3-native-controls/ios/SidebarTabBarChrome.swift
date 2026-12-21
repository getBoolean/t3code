import UIKit

/// Abstracts OS-specific chrome and layout for the sidebar tab bar + compose button.
protocol SidebarTabBarChrome: AnyObject {
  func install(tabBar: UITabBar, composeButton: UIButton, in container: UIView)
  func updateLayout(compact: Bool, showsCompose: Bool, safeAreaInsets: UIEdgeInsets)
  func applyAppearance(
    surface: UIColor?,
    border: UIColor?,
    backdrop: UIColor?,
    dark: Bool,
    traits: UITraitCollection
  )
  func layoutCompose(alongside rowFrame: CGRect, in container: UIView, showsCompose: Bool, compact: Bool)
}

@available(iOS 26.0, *)
final class LiquidGlassTabBarChrome: SidebarTabBarChrome {
  private weak var composeButton: UIButton?
  private var tabBarTrailing: NSLayoutConstraint?

  func install(tabBar: UITabBar, composeButton: UIButton, in container: UIView) {
    container.addSubview(tabBar)
    let trailing = tabBar.trailingAnchor.constraint(equalTo: container.trailingAnchor)
    tabBarTrailing = trailing
    NSLayoutConstraint.activate([
      tabBar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      trailing,
      tabBar.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])

    var configuration = UIButton.Configuration.glass()
    configuration.cornerStyle = .capsule
    configuration.baseForegroundColor = .label
    configuration.image = SidebarTabCatalog.renderIcon(UIImage(systemName: "square.and.pencil"))
    composeButton.configuration = configuration
    container.addSubview(composeButton)
    self.composeButton = composeButton
  }

  func updateLayout(compact: Bool, showsCompose: Bool, safeAreaInsets: UIEdgeInsets) {
    tabBarTrailing?.constant = showsCompose ? (compact ? -64 : -74) : 0
  }

  func applyAppearance(
    surface: UIColor?,
    border: UIColor?,
    backdrop: UIColor?,
    dark: Bool,
    traits: UITraitCollection
  ) {}

  func layoutCompose(alongside rowFrame: CGRect, in container: UIView, showsCompose: Bool, compact: Bool) {
    guard showsCompose, let composeButton else { return }
    let size = rowFrame.height + 8
    composeButton.frame = CGRect(x: rowFrame.maxX + 16, y: rowFrame.midY - size / 2, width: size, height: size)
  }
}

/// Single source of truth for pre-iOS-26 floating pill geometry, shared by constraints and frames.
struct LegacyTabBarMetrics {
  let margin: CGFloat
  let pillHeight: CGFloat
  let gap: CGFloat
  let pillHorizontalInset: CGFloat = 4

  init(compact: Bool) {
    margin = compact ? 6 : 12
    pillHeight = compact ? 52 : 56
    gap = compact ? 8 : 10
  }

  var tabBarLeading: CGFloat { margin + pillHorizontalInset }

  func tabBarTrailing(showsCompose: Bool) -> CGFloat {
    let trailingEdge = showsCompose ? (margin + pillHeight + gap) : margin
    return -(trailingEdge + pillHorizontalInset)
  }

  func bottomOffset(safeAreaBottom: CGFloat) -> CGFloat {
    safeAreaBottom < 12 ? -(12 - safeAreaBottom) : 0
  }

  func pillFrame(containerWidth: CGFloat, rowMidY: CGFloat, showsCompose: Bool) -> CGRect {
    let reserved = showsCompose ? (margin * 2 + pillHeight + gap) : (margin * 2)
    return CGRect(
      x: margin,
      y: rowMidY - pillHeight / 2,
      width: max(0, containerWidth - reserved),
      height: pillHeight
    )
  }

  func composeFrame(alongside pillFrame: CGRect) -> CGRect {
    CGRect(x: pillFrame.maxX + gap, y: pillFrame.minY, width: pillHeight, height: pillHeight)
  }
}

final class LegacyPillView: UIView {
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

/// Fades scrolled sidebar rows into the drawer color behind the floating pre-iOS-26 pills so rows
/// never poke out below or between the pills.
final class LegacyDockBackdropView: UIView {
  override class var layerClass: AnyClass { CAGradientLayer.self }

  private var gradientLayer: CAGradientLayer { layer as! CAGradientLayer }

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    gradientLayer.startPoint = CGPoint(x: 0.5, y: 0)
    gradientLayer.endPoint = CGPoint(x: 0.5, y: 1)
    gradientLayer.locations = [0, 0.38, 1]
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func apply(color: UIColor?, traits: UITraitCollection) {
    let resolved = (color ?? .systemBackground).resolvedColor(with: traits)
    gradientLayer.colors = [
      resolved.withAlphaComponent(0).cgColor,
      resolved.cgColor,
      resolved.cgColor,
    ]
  }
}

/// Before iOS 26 UITabBar draws an opaque full-bleed rectangle; wraps the tab row and compose
/// button in matched frosted pills so the dock mirrors iOS 26's floating chrome.
final class LegacyPillTabBarChrome: SidebarTabBarChrome {
  private let backdropView = LegacyDockBackdropView()
  private let tabBarPill = LegacyPillView()
  private let composePill = LegacyPillView()
  private weak var composeButton: UIButton?
  private var tabBarLeading: NSLayoutConstraint?
  private var tabBarTrailing: NSLayoutConstraint?
  private var tabBarBottom: NSLayoutConstraint?

  func install(tabBar: UITabBar, composeButton: UIButton, in container: UIView) {
    let tabAppearance = UITabBarAppearance()
    tabAppearance.configureWithTransparentBackground()
    tabBar.standardAppearance = tabAppearance
    tabBar.scrollEdgeAppearance = tabAppearance
    tabBar.isTranslucent = true

    composePill.isHidden = true
    container.addSubview(backdropView)
    container.addSubview(tabBarPill)
    container.addSubview(tabBar)
    container.addSubview(composePill)

    var configuration = UIButton.Configuration.plain()
    configuration.cornerStyle = .capsule
    configuration.baseForegroundColor = .label
    configuration.image = SidebarTabCatalog.renderIcon(UIImage(systemName: "square.and.pencil"))
    composeButton.configuration = configuration
    container.addSubview(composeButton)
    self.composeButton = composeButton

    let leading = tabBar.leadingAnchor.constraint(equalTo: container.leadingAnchor)
    let trailing = tabBar.trailingAnchor.constraint(equalTo: container.trailingAnchor)
    let bottom = tabBar.bottomAnchor.constraint(equalTo: container.bottomAnchor)
    tabBarLeading = leading
    tabBarTrailing = trailing
    tabBarBottom = bottom
    NSLayoutConstraint.activate([leading, trailing, bottom])
  }

  func updateLayout(compact: Bool, showsCompose: Bool, safeAreaInsets: UIEdgeInsets) {
    let metrics = LegacyTabBarMetrics(compact: compact)
    tabBarLeading?.constant = metrics.tabBarLeading
    tabBarTrailing?.constant = metrics.tabBarTrailing(showsCompose: showsCompose)
    tabBarBottom?.constant = metrics.bottomOffset(safeAreaBottom: safeAreaInsets.bottom)
    composePill.isHidden = !showsCompose
  }

  func applyAppearance(
    surface: UIColor?,
    border: UIColor?,
    backdrop: UIColor?,
    dark: Bool,
    traits: UITraitCollection
  ) {
    backdropView.apply(color: backdrop, traits: traits)
    tabBarPill.apply(surface: surface, border: border, dark: dark, traits: traits)
    composePill.apply(surface: surface, border: border, dark: dark, traits: traits)
  }

  func layoutCompose(alongside rowFrame: CGRect, in container: UIView, showsCompose: Bool, compact: Bool) {
    let metrics = LegacyTabBarMetrics(compact: compact)
    let pillFrame = metrics.pillFrame(
      containerWidth: container.bounds.width,
      rowMidY: rowFrame.midY,
      showsCompose: showsCompose
    )
    let backdropTop = max(0, pillFrame.minY - 12)
    backdropView.frame = CGRect(
      x: 0,
      y: backdropTop,
      width: container.bounds.width,
      height: max(0, container.bounds.maxY - backdropTop)
    )
    tabBarPill.frame = pillFrame
    guard showsCompose else { return }
    let composeFrame = metrics.composeFrame(alongside: pillFrame)
    composeButton?.frame = composeFrame
    composePill.frame = composeFrame
  }
}

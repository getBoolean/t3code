import UIKit

/// Owns workspace tab metadata, normalized template icon rendering, and UITabBarItem creation.
struct SidebarTabCatalog {
  private struct TabSpec {
    let label: String
    let iconName: String
    let selectedSymbol: String?
    let usesBundleAsset: Bool
  }

  private static let specs: [String: TabSpec] = [
    "threads": TabSpec(label: "Chats", iconName: "text.bubble", selectedSymbol: "text.bubble.fill", usesBundleAsset: false),
    "pullRequests": TabSpec(label: "PRs", iconName: "pull-request", selectedSymbol: nil, usesBundleAsset: true),
    "issues": TabSpec(label: "Issues", iconName: "issue", selectedSymbol: nil, usesBundleAsset: true),
    "workflows": TabSpec(label: "Workflows", iconName: "point.3.connected.trianglepath.dotted", selectedSymbol: nil, usesBundleAsset: false),
    "usage": TabSpec(label: "Usage", iconName: "chart.bar.xaxis", selectedSymbol: nil, usesBundleAsset: false),
    "settings": TabSpec(label: "Settings", iconName: "gearshape", selectedSymbol: nil, usesBundleAsset: false),
  ]

  let itemsByTab: [String: UITabBarItem]

  init(bundleHost: AnyClass) {
    let iconBundle = Bundle(for: bundleHost)
      .url(forResource: "T3NativeControlIcons", withExtension: "bundle")
      .flatMap(Bundle.init(url:))

    var built: [String: UITabBarItem] = [:]
    for (tab, spec) in Self.specs {
      let rawIcon = spec.usesBundleAsset
        ? UIImage(named: spec.iconName, in: iconBundle, compatibleWith: nil)?.withRenderingMode(.alwaysTemplate)
        : UIImage(systemName: spec.iconName)
      let item = UITabBarItem(title: nil, image: Self.renderIcon(rawIcon), tag: 0)
      if #unavailable(iOS 26.0) {
        // Pre-iOS-26 UITabBar reserves bottom label space even for nil-titled items.
        item.imageInsets = UIEdgeInsets(top: 5, left: 0, bottom: -5, right: 0)
      }
      item.accessibilityLabel = spec.label
      item.accessibilityIdentifier = "workspace-tab-\(tab)"
      if let selectedSymbol = spec.selectedSymbol {
        item.selectedImage = Self.renderIcon(UIImage(systemName: selectedSymbol))
      }
      built[tab] = item
    }
    itemsByTab = built
  }

  func items(for tabs: [String]) -> [UITabBarItem] {
    tabs.enumerated().compactMap { index, tab in
      guard let item = itemsByTab[tab] else { return nil }
      item.tag = index
      return item
    }
  }

  // Give symbols and bitmap assets the same image box; UIKit otherwise scales symbols independently.
  static func renderIcon(_ image: UIImage?) -> UIImage? {
    guard let image, image.size.width > 0, image.size.height > 0 else { return nil }
    let canvas = CGSize(width: 28, height: 28)
    let scale = min(24 / image.size.width, 24 / image.size.height)
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let origin = CGPoint(x: (canvas.width - size.width) / 2, y: (canvas.height - size.height) / 2)
    return UIGraphicsImageRenderer(size: canvas).image { _ in
      image.draw(in: CGRect(origin: origin, size: size))
    }.withRenderingMode(.alwaysTemplate)
  }
}

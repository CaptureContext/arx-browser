import AppKit
import SwiftUI

/// The app artwork in the introduction, browser picker and hands-on lessons.
/// Known icons are available before any app is installed or running.
public struct OnboardingIcon: View {
	private static let artwork: [String: NSImage] = {
		let names: [String] = [
			"Search", "Yab", "Safari", "Arc", "Chrome", "Helium", "Ardia", "Cra", "Dia",
			"Arx", "Mail", "Messages", "Slack",
		]
		var icons: [String: NSImage] = [:]
		for name in names {
			let url = Bundle.module.url(forResource: name, withExtension: "png")
			?? Bundle.module.url(
				forResource: name,
				withExtension: "png",
				subdirectory: "OnboardingIcons"
			)
			if let url {
				icons[name.lowercased()] = NSImage(contentsOf: url)
			}
		}
		return icons
	}()

	private let icon: NSImage?
	private let size: CGFloat

	public init(
		_ name: String,
		_ size: CGFloat
	) {
		self.init(icon: Self.image(for: name), size: size)
	}

	internal init(
		icon: NSImage?,
		size: CGFloat
	) {
		self.icon = icon
		self.size = size
	}

	public var body: some View {
		Group {
			if let icon {
				Image(nsImage: icon)
					.resizable()
					.interpolation(.high)
					.scaledToFit()
			} else {
				Image(systemName: "globe")
					.font(.system(size: size * 0.60, weight: .medium))
					.foregroundStyle(.secondary)
			}
		}
		.frame(width: size, height: size)
		.accessibilityHidden(true)
	}

	/// Accept the migration service's source IDs as well as display names.
	public static func image(for name: String) -> NSImage? {
		let key = name.lowercased()
		return artwork[key == "google chrome" ? "chrome" : key]
	}
}

import AppKit
import SwiftUI

/// The icons of the sign-in sources and the autofill list's rows (DEV-1487, Max's Figma frame
/// "Icons"): an app's icon, the Passwords app's or Arx's, with an optional badge at its bottom
/// trailing corner naming what the row is.
public enum SignInIcon: CaseIterable, Equatable, Hashable, Sendable {
	/// Whether Arx draws this set (DEV-1487): the autofill list's store-leading and type-trailing
	/// icons and the sign-in settings' badged ones. On in every build (Max: the set isn't part of the
	/// Apple Passwords experiment); false brings back the symbols everywhere, the one switch for it.
	public static let isInUse: Bool = true

	case passwords
	case passwordsPassword
	case passwordsICloud
	case passwordsPasskey
	case passwordsUsed
	case arx
	case arxSettings
	case arxPassword
	case arxPasskey
	case arxUsed
	case arxOtherDevice

	/// The app whose icon it is.
	public enum Base: Equatable, Sendable {
		/// Apple's Passwords app, found at run time; nothing of Apple's is bundled.
		case passwordsApp

		/// Arx's own icon, its dark variant.
		case arx
	}

	public var base: Base {
		switch self {
		case .passwords, .passwordsPassword, .passwordsICloud, .passwordsPasskey, .passwordsUsed: .passwordsApp
		case .arx, .arxSettings, .arxPassword, .arxPasskey, .arxUsed, .arxOtherDevice: .arx
		}
	}

	public var badge: SignInIconBadge? {
		switch self {
		case .passwords, .arx: nil
		case .passwordsPassword, .arxPassword: .password
		case .passwordsICloud: .iCloud
		case .passwordsPasskey, .arxPasskey: .passkey
		case .passwordsUsed, .arxUsed: .used
		case .arxSettings: .settings
		case .arxOtherDevice: .otherDevice
		}
	}
}

/// What a badge says, and its glyph: the one table of glyphs, so a swap is one line.
public enum SignInIconBadge: CaseIterable, Equatable, Sendable {
	case password
	case iCloud
	case passkey
	case used
	case settings
	case otherDevice

	/// As Max's frames name them: "Password" carries the fingerprint, "Passkey" the key.
	public var symbol: String {
		switch self {
		case .password: "touchid"
		case .iCloud: "icloud.fill"
		case .passkey: "key.fill"
		case .used: "clock.arrow.circlepath"
		case .settings: "gearshape"
		case .otherDevice: "laptopcomputer.and.iphone"
		}
	}
}

/// Max's frame, 44 pt (his second version): the app's icon 40 pt at the top leading corner, the
/// badge 26 pt at (18, 18), over the icon's corner by 4 pt, its glyph about 16 pt. An icon without a
/// badge fills the frame. Drawn at any size by scaling the frame.
public enum SignInIconMetrics {
	public static let frame: CGFloat = 44
	public static let base: CGFloat = 40
	public static let badge: CGFloat = 26
	public static let badgeOrigin: CGFloat = 18
	public static let glyph: CGFloat = 15

	/// An app icon's corner, as macOS draws its rounded square.
	public static let cornerRatio: CGFloat = 0.225

	/// How much of an app icon's image macOS gives its tile: the rest is the system's margin.
	public static let passwordsTile: CGFloat = 0.805

	/// The badge's glyph at `size`.
	public static func glyph(at size: CGFloat) -> CGFloat {
		glyph * size / frame
	}
}

/// The Passwords app's icon as macOS draws the installed app's; nil when it can't be found.
public enum PasswordsAppIcon {
	public static let bundleID = "com.apple.Passwords"

	@MainActor
	public static func image(workspace: NSWorkspace = .shared) -> NSImage? {
		workspace.urlForApplication(withBundleIdentifier: bundleID).map { workspace.icon(forFile: $0.path) }
	}
}

/// One sign-in icon at `size`: the app's icon, and the badge when the icon has one. Where the
/// Passwords app can't be found, `fallback`, a symbol, as the row drew it before.
public struct SignInIconView: View {
	private let icon: SignInIcon
	private let size: CGFloat
	private let fallback: String

	@Environment(\.colorScheme)
	private var colorScheme

	public init(
		_ icon: SignInIcon,
		size: CGFloat,
		fallback: String
	) {
		self.icon = icon
		self.size = size
		self.fallback = fallback
	}

	public var body: some View {
		let scale: CGFloat = size / SignInIconMetrics.frame
		let base: CGFloat = icon.badge == nil ? size : SignInIconMetrics.base * scale
		if let image = baseImage {
			ZStack(alignment: .topLeading) {
				tile(image, side: base)
				if let badge = icon.badge {
					badgeView(badge, scale: scale)
						.offset(x: SignInIconMetrics.badgeOrigin * scale, y: SignInIconMetrics.badgeOrigin * scale)
				}
			}
			.frame(width: size, height: size, alignment: .topLeading)
		} else {
			Image(systemName: fallback)
				.foregroundStyle(.secondary)
				.frame(width: size, height: size)
		}
	}

	private var baseImage: NSImage? {
		switch icon.base {
		case .passwordsApp: PasswordsAppIcon.image()
		case .arx: NSImage.resource(.appIcon.dark)
		}
	}

	/// The app's rounded square, `side` wide: the Passwords app's image is scaled past its margin,
	/// Arx's fills it, and both are clipped to the icon's shape.
	private func tile(_ image: NSImage, side: CGFloat) -> some View {
		let drawn: CGFloat = icon.base == .passwordsApp ? side / SignInIconMetrics.passwordsTile : side
		return Image(nsImage: image)
			.resizable()
			.interpolation(.high)
			.frame(width: drawn, height: drawn)
			.frame(width: side, height: side)
			.clipShape(.rect(cornerRadius: side * SignInIconMetrics.cornerRatio, style: .continuous))
	}

	/// Max's badge is a glass tile: the icon shows blurred through it, with a soft light edge. A
	/// translucent fill under the material stands in where a material can't draw (offscreen); his
	/// #141414 and #D0D0D0 in dark mode, the window's background and the label's colour in light.
	private func badgeView(_ badge: SignInIconBadge, scale: CGFloat) -> some View {
		let side: CGFloat = SignInIconMetrics.badge * scale
		let dark: Bool = colorScheme == .dark
		let shape: RoundedRectangle = .init(cornerRadius: side * SignInIconMetrics.cornerRatio, style: .continuous)
		return shape
			.fill(dark ? Color(white: 0x14 / 255, opacity: 0.55) : Color(nsColor: .windowBackgroundColor).opacity(0.55))
			.background(.ultraThinMaterial, in: shape)
			.overlay {
				shape.strokeBorder(Color.white.opacity(dark ? 0.22 : 0.6), lineWidth: max(0.5, scale))
			}
			.overlay {
				Image(systemName: badge.symbol)
					.font(.system(size: SignInIconMetrics.glyph * scale, weight: .medium))
					.foregroundStyle(dark ? Color(white: 0xD0 / 255) : Color.primary)
			}
			.frame(width: side, height: side)
	}
}

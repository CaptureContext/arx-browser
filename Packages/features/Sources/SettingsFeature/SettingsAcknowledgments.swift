import AppUI
import Foundation
import SwiftUI
import _ComposableArchitecture

/// Settings › Arx › Acknowledgments: the products and projects that inspired or enabled Arx, each
/// with what Arx owes it and its site. A thank-you, apart from the license credits that About Arx
/// shows (`Containers/macOS/Credits.rtf`, `make credits`).
internal struct SettingsAcknowledgment: Identifiable, Equatable, Sendable {
	internal let id: String
	internal let name: String
	internal let reason: String
	internal let url: URL

	/// The project's mark, or nil for the letter tile.
	internal let logo: Logo?

	internal init(
		id: String,
		name: String,
		reason: String,
		url: URL,
		logo: Logo? = nil
	) {
		self.id = id
		self.name = name
		self.reason = reason
		self.url = url
		self.logo = logo
	}

	/// The site as the row shows it: the host without `www.`.
	internal var site: String {
		let host = url.host() ?? url.absoluteString
		return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
	}
}

extension SettingsAcknowledgment {
	/// A mark bundled in AppUI's `Images.xcassets` (`acknowledgment.*`), as its owner publishes
	/// it: `THIRD_PARTY_NOTICES.md` and `TRADEMARKS.md` say where each came from.
	internal enum Logo: Equatable, Sendable {
		/// Arc's site icon, the largest arc.net declares.
		case arc

		/// Ardia's colour mark, the same in both appearances.
		case ardia

		/// Chromium's site icon, its logo on a white square.
		case chromium

		/// Craft's one-colour mark, drawn in the label colour of each appearance.
		case craft

		/// Helium's mark, dark on light and light on dark.
		case helium

		/// Raycast's mark, in its drawing for a light or a dark background.
		case raycast

		/// Radian's app icon, its own rounded square.
		case radian

		/// Point-Free's site icon, a square with its own background.
		case pointFree

		/// Yab's icon, the same in both appearances.
		case yab

		/// Orbit Browser's pixel-art mark, light on dark and, inverted, dark on light.
		case orbit

		internal var image: Image {
			switch self {
			case .arc: .resource(decorative: .acknowledgment.arc)
			case .ardia: .resource(decorative: .acknowledgment.ardia)
			case .chromium: .resource(decorative: .acknowledgment.chromium)
			case .craft: .resource(decorative: .acknowledgment.craft)
			case .helium: .resource(decorative: .acknowledgment.helium)
			case .raycast: .resource(decorative: .acknowledgment.raycast)
			case .radian: .resource(decorative: .acknowledgment.radian)
			case .pointFree: .resource(decorative: .acknowledgment.pointFree)
			case .yab: .resource(decorative: .acknowledgment.yab)
			case .orbit: .resource(decorative: .acknowledgment.orbit)
			}
		}

		/// Whether it fills the tile: an icon with its own background does, a bare mark sits
		/// inside with the tile's padding.
		internal var fillsTile: Bool {
			switch self {
			case .pointFree, .chromium, .radian: true
			case .arc, .ardia, .craft, .helium, .raycast, .yab, .orbit: false
			}
		}

		/// How it's scaled: pixel art keeps its pixels' edges, everything else is smoothed.
		internal var interpolation: Image.Interpolation {
			switch self {
			case .orbit: .none
			case .arc, .ardia, .chromium, .craft, .helium, .raycast, .radian, .pointFree, .yab: .high
			}
		}
	}

	/// A heading on the page, in the order the page lists them.
	internal enum Group: String, CaseIterable, Sendable {
		case design
		case agents
		case engineering
		case engine
		case alternatives

		internal var title: String {
			switch self {
			case .design: String.localized(.appUI.settings.acknowledgments.section.design)
			case .agents: String.localized(.appUI.settings.acknowledgments.section.agents)
			case .engineering: String.localized(.appUI.settings.acknowledgments.section.engineering)
			case .engine: String.localized(.appUI.settings.acknowledgments.section.engine)
			case .alternatives: String.localized(.appUI.settings.acknowledgments.section.alternatives)
			}
		}

		internal var caption: String? {
			switch self {
			case .alternatives: String.localized(.appUI.settings.acknowledgments.section.alternativesCaption)
			case .design, .agents, .engineering, .engine: nil
			}
		}

		/// Yab is listed once, under Agents, with both reasons in its sentence: it inspired Arx's
		/// agent features and is one of the browsers Arx follows.
		internal var entries: [SettingsAcknowledgment] {
			switch self {
			case .design: [.arc, .craft, .raycast, .radian]
			case .agents: [.yab]
			case .engineering: [.composableArchitecture, .pointFree]
			case .engine: [.chromium, .helium]
			case .alternatives: [.ardia, .orbit]
			}
		}
	}

	// Each site was checked by hand on 29 November 2026.

	internal static var arc: Self {
		.init(
			id: "arc",
			name: String.localized(.appUI.settings.acknowledgments.arc.name),
			reason: String.localized(.appUI.settings.acknowledgments.arc.reason),
			url: URL(string: "https://arc.net")!,
			logo: .arc
		)
	}

	internal static var craft: Self {
		.init(
			id: "craft",
			name: String.localized(.appUI.settings.acknowledgments.craft.name),
			reason: String.localized(.appUI.settings.acknowledgments.craft.reason),
			url: URL(string: "https://www.craft.do")!,
			logo: .craft
		)
	}

	internal static var raycast: Self {
		.init(
			id: "raycast",
			name: String.localized(.appUI.settings.acknowledgments.raycast.name),
			reason: String.localized(.appUI.settings.acknowledgments.raycast.reason),
			url: URL(string: "https://www.raycast.com")!,
			logo: .raycast
		)
	}

	internal static var radian: Self {
		.init(
			id: "radian",
			name: String.localized(.appUI.settings.acknowledgments.radian.name),
			reason: String.localized(.appUI.settings.acknowledgments.radian.reason),
			url: URL(string: "https://radian.to")!,
			logo: .radian
		)
	}

	internal static var yab: Self {
		.init(
			id: "yab",
			name: String.localized(.appUI.settings.acknowledgments.yab.name),
			reason: String.localized(.appUI.settings.acknowledgments.yab.reason),
			url: URL(string: "https://yetanotherbrowser.com")!,
			logo: .yab
		)
	}

	internal static var composableArchitecture: Self {
		.init(
			id: "composableArchitecture",
			name: String.localized(.appUI.settings.acknowledgments.composableArchitecture.name),
			reason: String.localized(.appUI.settings.acknowledgments.composableArchitecture.reason),
			url: URL(string: "https://github.com/pointfreeco/swift-composable-architecture")!,
			logo: .pointFree
		)
	}

	internal static var pointFree: Self {
		.init(
			id: "pointFree",
			name: String.localized(.appUI.settings.acknowledgments.pointFree.name),
			reason: String.localized(.appUI.settings.acknowledgments.pointFree.reason),
			url: URL(string: "https://www.pointfree.co")!,
			logo: .pointFree
		)
	}

	internal static var chromium: Self {
		.init(
			id: "chromium",
			name: String.localized(.appUI.settings.acknowledgments.chromium.name),
			reason: String.localized(.appUI.settings.acknowledgments.chromium.reason),
			url: URL(string: "https://www.chromium.org")!,
			logo: .chromium
		)
	}

	internal static var helium: Self {
		.init(
			id: "helium",
			name: String.localized(.appUI.settings.acknowledgments.helium.name),
			reason: String.localized(.appUI.settings.acknowledgments.helium.reason),
			url: URL(string: "https://helium.computer")!,
			logo: .helium
		)
	}

	internal static var ardia: Self {
		.init(
			id: "ardia",
			name: String.localized(.appUI.settings.acknowledgments.ardia.name),
			reason: String.localized(.appUI.settings.acknowledgments.ardia.reason),
			url: URL(string: "https://ardia.dev")!,
			logo: .ardia
		)
	}

	internal static var orbit: Self {
		.init(
			id: "orbit",
			name: String.localized(.appUI.settings.acknowledgments.orbit.name),
			reason: String.localized(.appUI.settings.acknowledgments.orbit.reason),
			url: URL(string: "https://browsewithorbit.com")!,
			logo: .orbit
		)
	}
}

/// The Acknowledgments page: a section per group, each entry a row that opens its site in a new
/// tab, and a note that points to the license credits.
internal struct SettingsAcknowledgmentsView: View {
	internal let store: StoreOf<SettingsArx>

	internal var body: some View {
		VStack(alignment: .leading, spacing: SettingsMetrics.cardSpacing) {
			ForEach(SettingsAcknowledgment.Group.allCases, id: \.self) { group in
				SettingsSection(group.title, caption: group.caption) {
					ForEach(group.entries) { entry in
						SettingsAcknowledgmentRow(entry: entry) {
							store.send(.ui(.openAcknowledgment(entry.url)))
						}
					}
				}
			}
			VStack(alignment: .leading, spacing: 6) {
				Text(localized: .appUI.settings.acknowledgments.logosNote)
				Text(localized: .appUI.settings.acknowledgments.licensesNote)
			}
			.font(SettingsTypography.caption)
			.foregroundStyle(.secondary)
			.fixedSize(horizontal: false, vertical: true)
			.padding(.horizontal, 14)
		}
	}
}

/// One entry: its tile, its name, what Arx owes it, and its site with an arrow on the trailing
/// edge. The whole row opens the site.
private struct SettingsAcknowledgmentRow: View {
	internal let entry: SettingsAcknowledgment
	internal let open: () -> Void

	internal var body: some View {
		Button(action: open) {
			HStack(spacing: 12) {
				SettingsAcknowledgmentTile(name: entry.name, logo: entry.logo)
				HStack(alignment: .firstTextBaseline, spacing: 12) {
					VStack(alignment: .leading, spacing: 2) {
						Text(entry.name)
						Text(entry.reason)
							.font(SettingsTypography.caption)
							.foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
					}
					Spacer(minLength: 16)
					HStack(spacing: 4) {
						Text(entry.site)
						Image(systemName: "arrow.up.right")
							.font(.system(size: 10, weight: .semibold))
							.accessibilityHidden(true)
					}
					.font(SettingsTypography.caption)
					.foregroundStyle(.secondary)
					.lineLimit(1)
				}
			}
			.settingsRow()
			.contentShape(.rect)
		}
		.buttonStyle(.settingsGroupRow)
		.help(entry.url.absoluteString)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(Text(entry.name))
		.accessibilityValue(Text(entry.reason))
		.accessibilityHint(Text(localized: .appUI.settings.acknowledgments.openHint))
		.accessibilityAddTraits(.isLink)
	}
}

/// An entry's mark on the quiet tile Settings' extension list draws (``ExtensionIconTile``), or
/// the first letter of its name when Arx bundles no mark for it.
private struct SettingsAcknowledgmentTile: View {
	internal let name: String
	internal let logo: SettingsAcknowledgment.Logo?

	/// The tile's side in points; a bare mark fills five-eighths of it, as an extension's icon.
	private let side: CGFloat = 32

	internal var body: some View {
		Group {
			if let logo, logo.fillsTile {
				logo.image
					.resizable()
					.interpolation(.high)
					.scaledToFill()
					.frame(width: side, height: side)
					.clipShape(ArxControlShape())
			} else if let logo {
				// Template marks, such as Craft's, take the tile's label colour; the rest keep
				// their own (their imagesets say which).
				logo.image
					.resizable()
					.interpolation(logo.interpolation)
					.foregroundStyle(.primary)
					.scaledToFit()
					.frame(width: (side * 5 / 8).rounded(), height: (side * 5 / 8).rounded())
			} else {
				Text(ExtensionIconImage.initial(name))
					.font(.system(size: (side * 13 / 32).rounded(), weight: .semibold, design: .rounded))
					.foregroundStyle(.secondary)
			}
		}
		.frame(width: side, height: side)
		.background(.quaternary, in: ArxControlShape())
		.accessibilityHidden(true)
	}
}

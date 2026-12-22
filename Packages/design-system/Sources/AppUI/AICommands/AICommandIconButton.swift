import BrowserCore
import SwiftUI

/// An AI command's icon in its form: a square before the name, as tall as the name field, as the
/// App Links app button is (DEV-862). It opens the shared icon picker with symbols only, since
/// menus and rows draw a command's icon as a symbol. Reset goes back to
/// ``BrowserCore/AICommand/defaultSymbol``, stored as no symbol.
public struct AICommandIconButton: View {
	/// Nil while the default symbol shows.
	private let symbol: String?
	private let onChange: (String?) -> Void

	@SwiftUI.State
	private var isPicking: Bool

	public init(
		symbol: String?,
		onChange: @escaping (String?) -> Void
	) {
		self.symbol = symbol
		self.onChange = onChange
		self._isPicking = .init(initialValue: false)
	}

	public var body: some View {
		Button {
			isPicking = true
		} label: {
			Image(systemName: shownSymbol)
				.font(.system(size: 20, weight: .regular))
				.foregroundStyle(.primary)
				.frame(width: 52, height: 52)
				.background(SettingsGroupMetrics.fill, in: ArxControlShape())
				.overlay {
					ArxControlShape().strokeBorder(SettingsGroupMetrics.hairline, lineWidth: 0.5)
				}
				.contentShape(ArxControlShape())
		}
		.buttonStyle(.plain)
		.help(String.localized(.appUI.management.icon))
		.accessibilityLabel(Text(localized: .appUI.management.icon))
		.accessibilityValue(SpaceIconCatalog.title(ofSymbol: shownSymbol))
		.popover(isPresented: $isPicking, arrowEdge: .bottom) {
			SpaceIconPicker(
				selection: symbol.map(SpaceIcon.init(symbol:)),
				allowsEmoji: false,
				onReset: {
					isPicking = false
					onChange(nil)
				}
			) { icon in
				isPicking = false
				onChange(icon.rawValue == AICommand.defaultSymbol ? nil : icon.rawValue)
			}
		}
	}

	private var shownSymbol: String {
		symbol ?? AICommand.defaultSymbol
	}
}

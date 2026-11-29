import SwiftUI

/// A key drawn as a raised cap (DEV-1416), for showing a keyboard shortcut one key at a time, as
/// Settings › Shortcuts' panel does: the glass surface of a raised button, ``ArxKeyCap/side``
/// tall and at least as wide, widening for a named key such as F5.
///
/// A cap only shows a key. Wrap a row of them in a button to make them act, and give that button
/// its accessibility label: the caps themselves are hidden from VoiceOver.
///
/// ```swift
/// HStack(spacing: ArxKeyCap.spacing) {
///     ForEach(shortcut.keyCaps, id: \.self) { ArxKeyCap($0) }
/// }
/// ```
public struct ArxKeyCap: View {
	/// A cap's height, and its width for a one-character key.
	public static let side: CGFloat = 36

	/// Between the caps of one shortcut.
	public static let spacing: CGFloat = 6

	private let label: String
	private let isDimmed: Bool

	/// `isDimmed` draws a key that isn't pressed yet, as the modifiers do while a shortcut is
	/// being recorded. An empty label draws a blank cap, for a shortcut that isn't set.
	public init(
		_ label: String,
		isDimmed: Bool = false
	) {
		self.label = label
		self.isDimmed = isDimmed
	}

	public var body: some View {
		Text(label)
			.font(.system(size: 17, weight: .medium))
			.foregroundStyle(.primary.opacity(0.85))
			.lineLimit(1)
			.fixedSize()
			.padding(.horizontal, label.count > 1 ? 9 : 0)
			.frame(minWidth: Self.side, minHeight: Self.side)
			.opacity(isDimmed ? ArxControlPalette.disabledOpacity : 1)
			.background {
				ArxGlassTile(cornerRadius: ArxControlShape.cornerRadius(forSide: Self.side))
					.opacity(isDimmed ? 0.6 : 1)
			}
			.accessibilityHidden(true)
	}
}

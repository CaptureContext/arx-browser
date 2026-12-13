import BrowserCore
import SwiftUI

/// Hide Element's toast (DEV-1298), at the page's bottom right while the mode is on, on raised
/// glass: what a click does, Undo (⌘Z) and Done (Escape). Return, or its chevron, opens it into
/// the list of the elements hidden on the site, the same entries the site menu's Hidden Elements
/// lists, each with a button that shows it again.
///
/// The list grows upward from the bar, so the bar stays where the pointer left it. Its rows
/// touch, and its highlight is concentric with the toast's corners (DESIGN.md).
///
/// With transparent pages on (DEV-1555), a Hide and Background switch above the bar chooses what
/// a click does: Background picks the element instead, and a slider sets how much of its
/// background it keeps on the site, saved to the site's Boost. The list then also shows the
/// site's adjusted elements, each with a button that resets it.
public struct HideElementToast: View {
	/// An element hidden on the site.
	public struct Entry: Equatable, Identifiable, Sendable {
		/// Its line of My filters, `site##selector`.
		public var id: String

		/// What the outline's label called it, else its selector.
		public var title: String

		/// Its kind and its selector.
		public var detail: String

		/// An SF Symbol for its kind.
		public var symbol: String

		public init(
			id: String,
			title: String,
			detail: String,
			symbol: String
		) {
			self.id = id
			self.title = title
			self.detail = detail
			self.symbol = symbol
		}
	}

	/// Adjusting backgrounds (DEV-1555): what the toast shows and does for it.
	public struct Background {
		/// The element picked to adjust: its name, its kind and selector, a symbol, and its factor,
		/// nil while Arx's own rules decide.
		public struct Picked: Equatable, Sendable {
			public var title: String
			public var detail: String
			public var symbol: String
			public var factor: Double?

			public init(
				title: String,
				detail: String,
				symbol: String,
				factor: Double?
			) {
				self.title = title
				self.detail = detail
				self.symbol = symbol
				self.factor = factor
			}
		}

		/// Whether a click picks an element to adjust instead of hiding it.
		public var isAdjusting: Bool
		public var picked: Picked?

		/// Where the slider starts for an element with no factor of its own.
		public var defaultFactor: Double

		/// The site's adjusted elements, each `detail` saying its factor.
		public var entries: [Entry]
		public var setAdjusting: (Bool) -> Void
		public var setFactor: (Double) -> Void
		public var reset: () -> Void
		public var remove: (Entry.ID) -> Void

		public init(
			isAdjusting: Bool,
			picked: Picked?,
			defaultFactor: Double,
			entries: [Entry],
			setAdjusting: @escaping (Bool) -> Void,
			setFactor: @escaping (Double) -> Void,
			reset: @escaping () -> Void,
			remove: @escaping (Entry.ID) -> Void
		) {
			self.isAdjusting = isAdjusting
			self.picked = picked
			self.defaultFactor = defaultFactor
			self.entries = entries
			self.setAdjusting = setAdjusting
			self.setFactor = setFactor
			self.reset = reset
			self.remove = remove
		}

		/// A factor as the toast writes it, such as "Background 60%".
		public static func value(_ factor: Double) -> String {
			String.localized(.appUI.hideElement.toast.backgroundValue(factor.formatted(.percent.precision(.fractionLength(0)))))
		}
	}

	/// The names of the toast's smoke markers (`smokeMarker`): the toast, and each of its
	/// buttons, which all start with `control`.
	public enum Marker {
		public static let toast: String = "dev.capturecontext.arx.hideElementToast"
		public static let control: String = toast + ".control."
		public static let hiddenElements: String = control + "hiddenElements"
		public static let undo: String = control + "undo"
		public static let done: String = control + "done"
		public static let mode: String = control + "mode"
		public static let slider: String = control + "slider"
		public static let reset: String = control + "reset"

		/// The eye that shows the element `id` again.
		public static func show(_ id: Entry.ID) -> String { control + "show." + id }

		/// The button that resets the adjusted element `id`.
		public static func resetEntry(_ id: Entry.ID) -> String { control + "reset." + id }
	}

	/// A line under what a click does, in place of the hint.
	public enum Note: Equatable, Sendable {
		/// The last pick went from the page but couldn't be saved.
		case refused
	}

	private let site: String
	private let entries: [Entry]
	private let isExpanded: Bool
	private let selection: Entry.ID?
	private let canUndo: Bool
	private let note: Note?
	private let reloadsWhenDone: Bool
	private let undo: () -> Void
	private let done: () -> Void
	private let toggle: () -> Void
	private let show: (Entry.ID) -> Void
	private let background: Background?

	@State
	private var hovered: Entry.ID?

	public init(
		site: String,
		entries: [Entry],
		isExpanded: Bool,
		selection: Entry.ID? = nil,
		canUndo: Bool,
		note: Note? = nil,
		reloadsWhenDone: Bool = false,
		undo: @escaping () -> Void,
		done: @escaping () -> Void,
		toggle: @escaping () -> Void,
		show: @escaping (Entry.ID) -> Void,
		background: Background? = nil
	) {
		self.site = site
		self.entries = entries
		self.isExpanded = isExpanded
		self.selection = selection
		self.canUndo = canUndo
		self.note = note
		self.reloadsWhenDone = reloadsWhenDone
		self.undo = undo
		self.done = done
		self.toggle = toggle
		self.show = show
		self.background = background
	}

	public var body: some View {
		VStack(spacing: 0) {
			if isExpanded {
				list
				if let background, !background.entries.isEmpty {
					adjustedList(background)
				}
				Divider()
					.padding(.horizontal, Metrics.inset)
			}
			if let background {
				if background.isAdjusting, let picked = background.picked {
					adjustmentRow(picked, background: background)
				}
				modeRow(background)
			}
			bar
		}
		.frame(width: Metrics.width)
		.arxFloatingGlass(cornerRadius: Metrics.cornerRadius)
		.smokeMarker(Marker.toast)
		.focusEffectDisabled()
		.accessibilityElement(children: .contain)
		.accessibilityLabel(Text(localized: .appUI.hideElement.command))
	}

	// MARK: - Bar

	private var bar: some View {
		HStack(spacing: Metrics.spacing) {
			FigmaSymbol(.scope, pointSize: 15)
				.foregroundStyle(Self.red)
			VStack(alignment: .leading, spacing: 1) {
				Text(localized: background?.isAdjusting == true
					? .appUI.hideElement.toast.backgroundTitle
					: .appUI.hideElement.toast.title)
					.font(.system(size: 13, weight: .semibold))
					.foregroundStyle(BrowserTheme.text)
				Text(hint)
					.font(.system(size: 11))
					.foregroundStyle(BrowserTheme.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			HStack(spacing: 4) {
				Button(action: toggle) {
					Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
						.font(.system(size: 11, weight: .semibold))
				}
				.buttonStyle(.arxRaised(.square, size: .small))
				.help(String.localized(.appUI.siteMenu.hiddenElements))
				.accessibilityLabel(Text(localized: .appUI.siteMenu.hiddenElements))
				.accessibilityAddTraits(isExpanded ? .isSelected : [])
				.smokeMarker(Marker.hiddenElements)
				Button(action: undo) {
					keyLabel(String.localized(.appUI.menu.undo), key: "⌘Z")
				}
				.buttonStyle(.arxRaised(size: .small))
				.disabled(!canUndo)
				.smokeMarker(Marker.undo)
				Button(action: done) {
					keyLabel(String.localized(.appUI.common.done), key: "esc")
				}
				.buttonStyle(.arxRaised(size: .small))
				.smokeMarker(Marker.done)
			}
			.fixedSize()
		}
		.padding(.leading, Metrics.leadingPadding)
		.padding(.trailing, Metrics.trailingPadding)
		.padding(.vertical, 8)
		.frame(minHeight: Metrics.barHeight)
	}

	private var hint: String {
		if note == .refused { return String.localized(.appUI.hideElement.toast.refused) }
		if background?.isAdjusting == true, !isExpanded { return String.localized(.appUI.hideElement.toast.backgroundHint) }
		return isExpanded
		? String.localized(.appUI.hideElement.toast.closeListHint)
		: String.localized(.appUI.hideElement.toast.listHint)
	}

	/// A button's title with its key after it, dimmer, as a menu shows a shortcut.
	private func keyLabel(
		_ title: String,
		key: String
	) -> some View {
		HStack(spacing: 5) {
			Text(verbatim: title)
			Text(verbatim: key)
				.foregroundStyle(BrowserTheme.secondary)
				.accessibilityHidden(true)
		}
		.font(.system(size: 12, weight: .medium))
	}

	// MARK: - Backgrounds (DEV-1555)

	/// Hide or Background: what a click on the page does.
	private func modeRow(_ background: Background) -> some View {
		Picker(selection: Binding(get: { background.isAdjusting }, set: { background.setAdjusting($0) })) {
			Text(localized: .appUI.hideElement.toast.mode.hide).tag(false)
			Text(localized: .appUI.hideElement.toast.mode.background).tag(true)
		} label: {
			Text(localized: .appUI.hideElement.command)
		}
		.pickerStyle(.segmented)
		.labelsHidden()
		.controlSize(.small)
		.padding(.horizontal, Metrics.leadingPadding)
		.padding(.top, 10)
		.smokeMarker(Marker.mode)
	}

	/// The picked element and the slider that sets how much of its background it keeps.
	private func adjustmentRow(
		_ picked: Background.Picked,
		background: Background
	) -> some View {
		let factor = picked.factor ?? background.defaultFactor
		return VStack(alignment: .leading, spacing: 6) {
			HStack(spacing: 8) {
				Image(systemName: picked.symbol)
					.font(.system(size: 12))
					.foregroundStyle(BrowserTheme.secondary)
					.frame(width: 18)
					.accessibilityHidden(true)
				VStack(alignment: .leading, spacing: 1) {
					Text(verbatim: picked.title)
						.font(.system(size: 12, weight: .medium))
						.foregroundStyle(BrowserTheme.text)
						.lineLimit(1)
					Text(verbatim: picked.detail)
						.font(.system(size: 10.5))
						.foregroundStyle(BrowserTheme.secondary)
						.lineLimit(1)
						.truncationMode(.middle)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				Button(String.localized(.appUI.hideElement.toast.resetBackground), action: background.reset)
					.buttonStyle(.arxRaised(size: .small))
					.disabled(picked.factor == nil)
					.smokeMarker(Marker.reset)
			}
			HStack(spacing: 8) {
				Slider(
					value: Binding(get: { factor }, set: { background.setFactor($0) }),
					in: 0 ... 1,
					step: 0.05
				)
				.controlSize(.small)
				.accessibilityLabel(Text(localized: .appUI.hideElement.toast.backgroundSlider))
				.accessibilityValue(Text(verbatim: factor.formatted(.percent.precision(.fractionLength(0)))))
				.smokeMarker(Marker.slider)
				Text(verbatim: factor.formatted(.percent.precision(.fractionLength(0))))
					.font(.system(size: 11).monospacedDigit())
					.foregroundStyle(picked.factor == nil ? BrowserTheme.secondary : BrowserTheme.text)
					.frame(width: 38, alignment: .trailing)
					.accessibilityHidden(true)
			}
		}
		.padding(.horizontal, Metrics.leadingPadding)
		.padding(.top, 10)
	}

	/// The site's adjusted elements, each with a button that resets it.
	private func adjustedList(_ background: Background) -> some View {
		VStack(alignment: .leading, spacing: 0) {
			Text(localized: .appUI.hideElement.toast.adjustedTitle(site))
				.font(.system(size: 11, weight: .semibold))
				.foregroundStyle(BrowserTheme.secondary)
				.lineLimit(1)
				.padding(.horizontal, Metrics.leadingPadding)
				.padding(.top, 6)
				.padding(.bottom, 4)
				.accessibilityAddTraits(.isHeader)
			ScrollView {
				VStack(spacing: 0) {
					ForEach(background.entries) { entry in
						row(entry, action: .init(
							symbol: "arrow.counterclockwise",
							help: String.localized(.appUI.hideElement.toast.resetBackgroundNamed(entry.title)),
							marker: Marker.resetEntry(entry.id),
							perform: { background.remove(entry.id) }
						))
					}
				}
				.padding(.horizontal, Metrics.inset)
				.padding(.bottom, Metrics.inset / 2)
			}
			.scrollBounceBehavior(.basedOnSize)
			.frame(maxHeight: Metrics.rowHeight * 3)
			.fixedSize(horizontal: false, vertical: true)
		}
	}

	// MARK: - List

	private var list: some View {
		VStack(alignment: .leading, spacing: 0) {
			Text(localized: .appUI.hideElement.toast.listTitle(site))
				.font(.system(size: 11, weight: .semibold))
				.foregroundStyle(BrowserTheme.secondary)
				.lineLimit(1)
				.padding(.horizontal, Metrics.leadingPadding)
				.padding(.top, 10)
				.padding(.bottom, 4)
				.accessibilityAddTraits(.isHeader)
			if entries.isEmpty {
				Text(localized: .appUI.hideElement.toast.empty)
					.font(.system(size: 12))
					.foregroundStyle(BrowserTheme.secondary)
					.padding(.horizontal, Metrics.leadingPadding)
					.padding(.vertical, 8)
			} else {
				ScrollViewReader { proxy in
					ScrollView {
						VStack(spacing: 0) {
							ForEach(entries) { entry in
								row(entry)
									.id(entry.id)
							}
						}

						// The list's inset is its content's padding, so the last row scrolls clear.
						.padding(.horizontal, Metrics.inset)
						.padding(.bottom, Metrics.inset / 2)
					}
					.scrollBounceBehavior(.basedOnSize)
					.frame(maxHeight: Metrics.rowHeight * Metrics.visibleRows)
					.fixedSize(horizontal: false, vertical: true)
					.onChange(of: selection) { _, selection in
						guard let selection else { return }
						withAnimation(.snappy(duration: 0.2)) { proxy.scrollTo(selection) }
					}
				}
				Text(localized: .appUI.hideElement.toast.listKeys)
					.font(.system(size: 11))
					.foregroundStyle(BrowserTheme.secondary)
					.padding(.horizontal, Metrics.leadingPadding)
					.padding(.top, 2)
					.padding(.bottom, reloadsWhenDone ? 2 : 8)
					.accessibilityHidden(true)
			}
			if reloadsWhenDone {
				Text(localized: .appUI.hideElement.toast.reloadNote)
					.font(.system(size: 11))
					.foregroundStyle(BrowserTheme.secondary)
					.fixedSize(horizontal: false, vertical: true)
					.padding(.horizontal, Metrics.leadingPadding)
					.padding(.bottom, 8)
			}
		}
	}

	/// A row's trailing button.
	private struct RowAction {
		var symbol: String
		var help: String
		var marker: String
		var perform: () -> Void
	}

	private func row(_ entry: Entry) -> some View {
		row(entry, action: .init(
			symbol: "eye",
			help: String.localized(.appUI.siteMenu.showHiddenElementNamed(entry.title)),
			marker: Marker.show(entry.id),
			perform: { show(entry.id) }
		))
	}

	private func row(
		_ entry: Entry,
		action: RowAction
	) -> some View {
		let isHighlighted = entry.id == selection || entry.id == hovered
		return HStack(spacing: 8) {
			Image(systemName: entry.symbol)
				.font(.system(size: 12))
				.foregroundStyle(BrowserTheme.secondary)
				.frame(width: 18)
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 1) {
				Text(verbatim: entry.title)
					.font(.system(size: 12, weight: .medium))
					.foregroundStyle(BrowserTheme.text)
					.lineLimit(1)
				Text(verbatim: entry.detail)
					.font(.system(size: 10.5))
					.foregroundStyle(BrowserTheme.secondary)
					.lineLimit(1)
					.truncationMode(.middle)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			Button(action: action.perform) {
				Image(systemName: action.symbol)
					.font(.system(size: 11, weight: .medium))
			}
			.buttonStyle(.arxRaised(.square, size: .small))
			.help(action.symbol == "eye" ? String.localized(.appUI.hideElement.toast.showAgain) : action.help)
			.accessibilityLabel(Text(verbatim: action.help))
			.smokeMarker(action.marker)
		}
		.padding(.horizontal, Metrics.rowPadding)
		.frame(height: Metrics.rowHeight - Metrics.rowGap)
		.background {
			// Concentric with the toast's corners: its radius less the list's inset.
			RoundedRectangle(cornerRadius: Metrics.cornerRadius - Metrics.inset, style: .continuous)
				.fill(isHighlighted ? BrowserTheme.hover : .clear)
		}

		// Rows touch: the gap between highlights is padding inside each row.
		.padding(.vertical, Metrics.rowGap / 2)
		.contentShape(Rectangle())
		.onHover { isHovering in
			if isHovering {
				hovered = entry.id
			} else if hovered == entry.id {
				hovered = nil
			}
		}
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(entry.id == selection ? .isSelected : [])
	}

	/// Hide Element's red: the design system's red accent preset, which reads on light and dark
	/// pages without looking like an error.
	public static let red: Color = {
		let rgb = ChromeAccent.Preset.red.accent
		return Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
	}()

	public enum Metrics {
		public static let width: CGFloat = 430
		public static let cornerRadius: CGFloat = 14
		public static let barHeight: CGFloat = 48

		/// The list's inset from the toast's edges.
		public static let inset: CGFloat = 6
		public static let rowHeight: CGFloat = 42
		public static let rowGap: CGFloat = 2
		public static let visibleRows: CGFloat = 6
		internal static let rowPadding: CGFloat = 8
		internal static let spacing: CGFloat = 10
		internal static let leadingPadding: CGFloat = 14
		internal static let trailingPadding: CGFloat = 8

		/// Between the toast and the page's edges.
		public static let edgeInset: CGFloat = 14

		/// How close the outline may come before the toast moves away.
		public static let clearance: CGFloat = 12

		/// How faint the toast gets when the outline is under it in either corner.
		public static let fadedOpacity: Double = 0.6
	}
}

/// Where Hide Element's toast sits (DEV-1298): the bottom right, unless the outlined element is
/// there, when it moves to the bottom left; with the outline at both, it stays and fades, so it
/// never covers what's being chosen. While the pointer is over it, it holds still and solid
/// (DEV-1315), so it never moves out from under a click or fades while it's being read.
public enum HideElementToastPlacement: Equatable, Sendable {
	case trailing
	case leading
	case faded

	/// - Parameters:
	///   - target: The outline's box in the page's points, top-left origin.
	///   - toast: The toast's size.
	///   - page: The page's size.
	///   - current: Where it is now, which it keeps while that's still clear.
	///   - isPointerOver: Whether the pointer is over the toast, which then keeps its place,
	///     solid, whatever is outlined.
	public static func resolve(
		target: CGRect?,
		toast: CGSize,
		page: CGSize,
		current: Self = .trailing,
		isPointerOver: Bool = false
	) -> Self {
		// A faded toast sits at the bottom right, so solid it's there too.
		if isPointerOver { return current == .faded ? .trailing : current }
		guard let target, !target.isEmpty else { return current == .faded ? .trailing : current }

		typealias Metrics = HideElementToast.Metrics
		let y = page.height - Metrics.edgeInset - toast.height
		let trailing = CGRect(x: page.width - Metrics.edgeInset - toast.width, y: y, width: toast.width, height: toast.height)
		let leading = CGRect(x: Metrics.edgeInset, y: y, width: toast.width, height: toast.height)
		func isClear(_ frame: CGRect) -> Bool {
			!frame.insetBy(dx: -Metrics.clearance, dy: -Metrics.clearance).intersects(target)
		}

		if current == .leading, isClear(leading) { return .leading }
		if isClear(trailing) { return .trailing }
		if isClear(leading) { return .leading }
		return .faded
	}
}

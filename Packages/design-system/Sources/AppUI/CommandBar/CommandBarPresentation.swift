import AppKit
import BrowserCore
import SwiftUI

/// The surfaces a command bar can attach to, published from separate parts of the window.
internal struct CommandBarAnchors {
	internal var url: Anchor<CGRect>?
	internal var pane: Anchor<CGRect>?

	internal init(
		url: Anchor<CGRect>? = nil,
		pane: Anchor<CGRect>? = nil
	) {
		self.url = url
		self.pane = pane
	}
}

internal struct CommandBarAnchorsKey: PreferenceKey {
	internal static let defaultValue: CommandBarAnchors = .init()

	internal static func reduce(
		value: inout CommandBarAnchors,
		nextValue: () -> CommandBarAnchors
	) {
		let next = nextValue()
		if let url = next.url { value.url = url }
		if let pane = next.pane { value.pane = pane }
	}
}

extension View {
	/// Marks the pane a new-pane command bar centers over.
	public func commandBarPaneAnchor(isActive: Bool) -> some View {
		anchorPreference(
			key: CommandBarAnchorsKey.self,
			value: .bounds
		) { .init(pane: isActive ? $0 : nil) }
	}

	/// Presents address editing over the URL field, or a centered command palette.
	///
	/// Address editing grows with `urlFieldText`, and by the "Ask an agent ⇥" hint's room while
	/// `urlFieldShowsAgentHint`, so the hint never takes the text's room (DEV-954).
	public func commandBarPresentation<Content: View>(
		isPresented: Bool,
		anchoredToURL: Bool,
		centeredOverPane: Bool = false,
		urlFieldText: String = "",
		urlFieldShowsAgentHint: Bool = false,
		onDismiss: @escaping () -> Void,
		@ViewBuilder content: @escaping (CGFloat) -> Content
	) -> some View {
		overlayPreferenceValue(CommandBarAnchorsKey.self) { anchors in
			// The palette is split and closes in steps; the address field is one panel that gives
			// its place back to the address at once.
			CommandBarPresenter(isPresented: isPresented, animates: !anchoredToURL) {
				GeometryReader { geometry in
					let metrics = BrowserMetrics.CommandBar.self
					let field = anchoredToURL ? anchors.url.map { geometry[$0] } : nil
					let pane = centeredOverPane ? anchors.pane.map { geometry[$0] } : nil
					let paletteWidth = min(
						metrics.width,
						(pane?.width ?? geometry.size.width) - 2 * metrics.margin,
						pane == nil ? geometry.size.width * metrics.maximumWidthFraction : .infinity
					)
					let maximumWidth = max(0, paletteWidth)
					let urlField = metrics.URLField.self
					let width = field.map { field in
						let font: NSFont = .systemFont(ofSize: urlField.inputFontSize, weight: .medium)
						let textWidth = (urlFieldText as NSString).size(withAttributes: [.font: font]).width
						let hint = CommandBarKeyHintButton.self
						let hintWidth = urlFieldShowsAgentHint
						? hint.width(title: hint.agentTitle, key: hint.agentKey) + metrics.inputSpacing
						: 0
						let wanted = max(
							urlField.minimumWidth,
							field.width + 2 * urlField.outset,
							ceil(textWidth) + urlField.textChromeWidth + hintWidth
						)
						return min(
							wanted,
							urlField.maximumWidth,
							geometry.size.width - 2 * urlField.outset
						)
					} ?? maximumWidth
					let inputHeight = field == nil ? metrics.inputHeight : urlField.inputHeight
					let top = field.map { max(urlField.outset, $0.midY - inputHeight / 2) }
					?? max(metrics.margin, (geometry.size.height * metrics.topFraction).rounded())
					let left = field.map { field in
						let maximumLeft = geometry.size.width - width - urlField.outset
						return min(max(urlField.outset, field.minX - urlField.outset), maximumLeft)
					}
					?? pane.map { ($0.midX - width / 2).rounded() }
					?? ((geometry.size.width - width) / 2).rounded()

					// The palette's content sits inside its bezels, split into two panels (DEV-1277,
					// 4 Dec); the address field's doesn't.
					let chromeHeight = field == nil
					? CommandBarStyle.palette.chromeHeight
					: inputHeight + BrowserMetrics.Section.dividerThickness
					let availableHeight = geometry.size.height - top - metrics.margin

					ZStack(alignment: .topLeading) {
						// Clear still has to catch the click that dismisses the bar.
						Color.black.opacity(0.001)
							.contentShape(.rect)
							.onTapGesture(perform: onDismiss)

						let resultsHeight = max(0, min(metrics.maximumResultsHeight, availableHeight - chromeHeight))

						content(resultsHeight)
							.frame(width: width)
							.padding(.leading, left)
							.padding(.top, top)
					}
				}
				.onAppear(perform: InteractionSignposts.commandBarAppeared)
			}
		}
	}
}

/// Keeps a closing palette on screen while it closes the way it opened, in reverse (5 Dec): the
/// results panel goes back under the field, then the field fades out. While it's on screen it
/// passes the bar its `CommandBarEntrance`, and while it closes it takes no clicks, so the window
/// under it already has them. Presented again while closing, the bar stays and its results come
/// back out. Without `animates`, it shows and goes at once, as the address field does.
private struct CommandBarPresenter<Content: View>: View {
	private let isPresented: Bool
	private let animates: Bool
	private let content: () -> Content

	@State
	private var isShown: Bool

	@State
	private var isClosing: Bool = false

	@State
	private var closing: Task<Void, Never>?

	internal init(
		isPresented: Bool,
		animates: Bool,
		@ViewBuilder content: @escaping () -> Content
	) {
		self.isPresented = isPresented
		self.animates = animates
		self.content = content
		self._isShown = .init(initialValue: isPresented)
	}

	private var entrance: CommandBarEntrance {
		guard animates else { return .immediate }
		return isClosing ? .closing : .revealed
	}

	internal var body: some View {
		ZStack {
			if isShown {
				content()
					.environment(\.commandBarEntrance, entrance)
					.allowsHitTesting(!isClosing)
					.transition(animates ? .opacity : .identity)
			}
		}
		.onChange(of: isPresented) { _, isPresented in
			closing?.cancel()
			closing = nil
			if isPresented {
				isClosing = false
				isShown = true
				return
			}
			guard animates else {
				isShown = false
				return
			}
			isClosing = true
			closing = Task { @MainActor in
				try? await Task.sleep(for: CommandBarEntrance.retractDuration)
				guard !Task.isCancelled else { return }
				withAnimation(CommandBarEntrance.fadeAnimation) { isShown = false }
				isClosing = false
			}
		}
	}
}

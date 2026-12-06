import BrowserCore
import SwiftUI

/// An MCP client the sidebar's Agents list shows (DEV-867): one with background tabs, or one
/// acting on the person's tabs now.
public struct SidebarAgent: Equatable, Identifiable, Sendable {
	/// The client's ID.
	public var id: UUID

	/// The client's name, as the person set it in Settings.
	public var name: String
	public var tabs: [Tab]

	public init(
		id: UUID,
		name: String,
		tabs: [Tab]
	) {
		self.id = id
		self.name = name
		self.tabs = tabs
	}

	/// A tab the agent works in.
	public struct Tab: Equatable, Identifiable, Sendable {
		public var id: BrowserCore.Tab.ID
		public var title: String
		public var host: String?

		/// In the agent's background space, rather than one of the person's spaces.
		public var isBackground: Bool

		/// Whether the agent is acting on it, and until when the indicator stays: nil while an
		/// operation runs, a date while it lingers after one (DEV-868).
		public var drivenUntil: Date?
		public var isDriven: Bool

		/// A request of the agent's about this tab waits for the person's yes (DEV-1464).
		public var needsYou: Bool

		public init(
			id: BrowserCore.Tab.ID,
			title: String,
			host: String?,
			isBackground: Bool,
			isDriven: Bool,
			drivenUntil: Date? = nil,
			needsYou: Bool = false
		) {
			self.id = id
			self.title = title
			self.host = host
			self.isBackground = isBackground
			self.isDriven = isDriven
			self.drivenUntil = drivenUntil
			self.needsYou = needsYou
		}
	}
}

/// A live, low-rate picture of the background tab a window's Agents list looks at (DEV-867).
public struct SidebarAgentPreview: Equatable, Sendable {
	public var tabID: BrowserCore.Tab.ID

	/// The latest frame, PNG or JPEG; nil until the first one arrives.
	public var image: Data?

	public init(
		tabID: BrowserCore.Tab.ID,
		image: Data? = nil
	) {
		self.tabID = tabID
		self.image = image
	}
}

/// What the Agents list asks of the app.
public enum SidebarAgentAction: Equatable, Sendable {
	/// Shows a background tab's live preview, or hides it with nil.
	case preview(BrowserCore.Tab.ID?)

	/// Moves a background tab into the window's current space.
	case takeOver(BrowserCore.Tab.ID)

	/// Pauses the client and closes its background tabs.
	case stop(UUID)
}

/// The sidebar footer's Agents pill (DEV-867), beside Update and +, while an agent works in the
/// background or acts on the person's tabs. Its popover lists each agent with its tabs: a live
/// preview and Take Over for background tabs, and Stop for the agent.
public struct SidebarAgentsButton: View {
	private let agents: [SidebarAgent]
	private let preview: SidebarAgentPreview?
	private let send: @MainActor (SidebarAgentAction) -> Void

	@SwiftUI.State
	private var isOpen: Bool = false

	public init(
		agents: [SidebarAgent],
		preview: SidebarAgentPreview?,
		send: @escaping @MainActor (SidebarAgentAction) -> Void
	) {
		self.agents = agents
		self.preview = preview
		self.send = send
	}

	public var body: some View {
		Button { isOpen.toggle() } label: {
			HStack(spacing: 4) {
				if needsYouCount > 0 {
					// Waiting tabs come first: a hand, and how many (DEV-1464).
					Image(systemName: "hand.raised.fill")
						.foregroundStyle(Color.orange)
						.symbolEffect(.pulse, options: .repeating)
					Text(needsYouCount, format: .number)
						.monospacedDigit()
				} else {
					Image(systemName: isDriving ? "cursorarrow.rays" : "square.stack.3d.down.right")
						.symbolEffect(.pulse, isActive: isDriving)
				}
				if needsYouCount == 0, backgroundTabCount > 0 {
					Text(backgroundTabCount, format: .number)
						.monospacedDigit()
				}
			}
			.font(.system(size: BrowserMetrics.SpaceSwitcher.updateFontSize, weight: .semibold))
			.lineLimit(1)
			.padding(.horizontal, BrowserMetrics.SpaceSwitcher.updateHorizontalPadding)
			.frame(height: BrowserMetrics.SpaceSwitcher.updateHeight)
			.contentShape(Capsule())
		}
		.buttonStyle(SidebarAgentsButtonStyle())
		.fixedSize()
		.help(String.localized(.appUI.agents.help))
		.accessibilityLabel(String.localized(.appUI.agents.title))
		.accessibilityValue(
			needsYouCount > 0
			? String.localized(.appUI.agents.needsYou(needsYouCount))
			: String.localized(.appUI.agents.backgroundTabs(backgroundTabCount))
		)
		.accessibilityIdentifier("sidebar-agents")
		.popover(isPresented: $isOpen, arrowEdge: .top) {
			SidebarAgentsList(agents: agents, preview: preview, send: send)
		}
		.onChange(of: isOpen) { _, isOpen in
			if !isOpen, preview != nil { send(.preview(nil)) }
		}
	}

	private var backgroundTabCount: Int {
		agents.reduce(0) { $0 + $1.tabs.count(where: \.isBackground) }
	}

	private var needsYouCount: Int {
		agents.reduce(0) { $0 + $1.tabs.count(where: \.needsYou) }
	}

		private var isDriving: Bool {
		agents.contains { $0.tabs.contains(where: \.isDriven) }
	}
}

/// The Agents popover: each agent's name with Stop, then its tabs.
internal struct SidebarAgentsList: View {
	internal let agents: [SidebarAgent]
	internal let preview: SidebarAgentPreview?
	internal let send: @MainActor (SidebarAgentAction) -> Void

	internal static let width: CGFloat = 320

	/// The list's inset, as content padding inside the scroll view (DESIGN.md › Lists).
	private static let inset: CGFloat = 8

	internal var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			Text(localized: .appUI.agents.title)
				.font(.headline)
				.padding(.horizontal, 16)
				.padding(.top, 14)
				.padding(.bottom, 6)
			ScrollView {
				VStack(alignment: .leading, spacing: 0) {
					ForEach(agents) { agent in
						agentHeader(agent)
						ForEach(agent.tabs) { tab in
							SidebarAgentTabRow(
								tab: tab,
								preview: preview?.tabID == tab.id ? preview : nil,
								send: send
							)
						}
					}
				}
				.padding(Self.inset)
			}
			.frame(maxHeight: 460)
		}
		.frame(width: Self.width, alignment: .leading)
		.popoverOpensWithoutFocus()
		.accessibilityIdentifier("sidebar-agents-list")
	}

	private func agentHeader(_ agent: SidebarAgent) -> some View {
		HStack(spacing: 8) {
			Text(agent.name)
				.font(.system(size: 12, weight: .semibold))
				.lineLimit(1)
				.truncationMode(.tail)
			Spacer(minLength: 0)
			Button { send(.stop(agent.id)) } label: {
				Text(localized: .appUI.agents.stop).padding(.horizontal, 3)
			}
			.buttonStyle(.arxRaised(size: .small))
			.help(String.localized(.appUI.agents.stopHelp(agent.name)))
			.accessibilityIdentifier("sidebar-agents-stop")
		}
		.padding(.horizontal, 8)
		.padding(.top, 8)
		.padding(.bottom, 4)
	}
}

/// One tab of an agent: its title and site, whether the agent drives it, and, for a background
/// tab, Preview and Take Over.
private struct SidebarAgentTabRow: View {
	internal let tab: SidebarAgent.Tab
	internal let preview: SidebarAgentPreview?
	internal let send: @MainActor (SidebarAgentAction) -> Void

	/// Rows touch; the gap between highlights is padding inside each row (DESIGN.md › Lists).
	private static let gap: CGFloat = 2

	internal var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			HStack(spacing: 8) {
				if tab.needsYou {
					Image(systemName: "hand.raised.fill")
						.font(.system(size: 9, weight: .semibold))
						.foregroundStyle(Color.orange)
						.frame(width: 6)
						.accessibilityLabel(String.localized(.appUI.agents.needsYou(1)))
				} else {
					SidebarAgentDrivingDot(isDriven: tab.isDriven, drivenUntil: tab.drivenUntil)
				}
				VStack(alignment: .leading, spacing: 1) {
					Text(tab.title.isEmpty ? (tab.host ?? "") : tab.title)
						.font(.system(size: 12, weight: .medium))
						.lineLimit(1)
						.truncationMode(.tail)
					Text(subtitle)
						.font(.system(size: 11))
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.truncationMode(.middle)
				}
				Spacer(minLength: 0)
				if tab.isBackground {
					Button { send(.preview(isPreviewing ? nil : tab.id)) } label: {
						Image(systemName: isPreviewing ? "eye.fill" : "eye")
							.frame(width: 22, height: 22)
					}
					.buttonStyle(.plain)
					.help(String.localized(isPreviewing ? .appUI.agents.hidePreview : .appUI.agents.preview))
					.accessibilityLabel(String.localized(isPreviewing ? .appUI.agents.hidePreview : .appUI.agents.preview))
					Button { send(.takeOver(tab.id)) } label: {
						Text(localized: .appUI.agents.takeOver).padding(.horizontal, 3)
					}
					.buttonStyle(.arxRaised(size: .small))
					.help(String.localized(.appUI.agents.takeOverHelp))
					.accessibilityIdentifier("sidebar-agents-take-over")
				}
			}
			if let preview {
				previewImage(preview)
			}
		}
		.padding(.horizontal, 8)
		.padding(.vertical, 6)
		.background {
			RoundedRectangle(cornerRadius: ArxListRowMetrics.cornerRadius, style: .continuous)
				.fill(.primary.opacity(isPreviewing ? 0.06 : 0))
		}
		.padding(.vertical, Self.gap / 2)
		.accessibilityElement(children: .contain)
	}

	private var isPreviewing: Bool { preview != nil }

	private var subtitle: String {
		let place = String.localized(tab.isBackground ? .appUI.agents.inBackground : .appUI.agents.inYourSpace)
		guard let host = tab.host, !host.isEmpty else { return place }
		return String.localized(.appUI.agents.tabSubtitle(host, place))
	}

	@ViewBuilder
	private func previewImage(_ preview: SidebarAgentPreview) -> some View {
		let shape = RoundedRectangle(cornerRadius: ArxListRowMetrics.cornerRadius - 2, style: .continuous)
		Group {
			if let data = preview.image, let image = NSImage(data: data) {
				Image(nsImage: image)
					.resizable()
					.aspectRatio(contentMode: .fit)
			} else {
				Text(localized: .appUI.agents.previewLoading)
					.font(.system(size: 11))
					.foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, minHeight: 120)
			}
		}
		.frame(maxWidth: .infinity, maxHeight: 200)
		.clipShape(shape)
		.overlay { shape.strokeBorder(.primary.opacity(0.1)) }
		.accessibilityLabel(String.localized(.appUI.agents.previewLabel(tab.title)))
	}
}

/// The dot that says an agent is driving a tab now (DEV-868), as the sidebar row's badge does;
/// it fades with the page's indicator.
private struct SidebarAgentDrivingDot: View {
	internal let isDriven: Bool
	internal let drivenUntil: Date?

	internal var body: some View {
		TimelineView(.periodic(from: .now, by: 1)) { context in
			let isShown = isDriven && (drivenUntil.map { context.date < $0 } ?? true)
			Circle()
				.fill(isShown ? Color.accentColor : Color.secondary.opacity(0.25))
				.frame(width: 6, height: 6)
				.accessibilityLabel(isShown ? String.localized(.appUI.agents.driving) : "")
				.accessibilityHidden(!isShown)
		}
		.frame(width: 6)
	}
}

/// The pill's surface, as the Update pill's beside it.
private struct SidebarAgentsButtonStyle: ButtonStyle {
	func makeBody(configuration: Configuration) -> some View {
		SidebarAgentsButtonBody(label: configuration.label, isPressed: configuration.isPressed)
	}
}

private struct SidebarAgentsButtonBody<Label: View>: View {
	internal let label: Label
	internal let isPressed: Bool

	@Environment(\.arxControlStateOverride)
	private var stateOverride

	@SwiftUI.State
	private var isHovered: Bool = false

	internal var body: some View {
		let hovered = stateOverride.isHovered ?? isHovered
		let pressed = stateOverride.isPressed ?? isPressed
		label
			.foregroundStyle(BrowserTheme.text)
			.modifier(SidebarControlSurface(fill: SidebarControlFill.tint(hovered: hovered, pressed: pressed), shape: Capsule()))
			.onHover { isHovered = $0 }
			.animation(.easeOut(duration: 0.12), value: hovered)
			.animation(.easeOut(duration: 0.08), value: pressed)
	}
}

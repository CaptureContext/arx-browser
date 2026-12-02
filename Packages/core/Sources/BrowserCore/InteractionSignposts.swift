import os

/// The phases of a new tab's command bar and of a tab switch, as signposts (subsystem
/// `dev.capturecontext.arx`, category `Interaction`), read by `make benchmark`'s native step and
/// visible in Instruments. It lives here, beside the domain values, because each phase happens in
/// a different layer: AppFeature's key monitor, the features' reducers, AppUI's views and the
/// services' page hosts all import BrowserCore.
///
/// ⌘T: `KeyReceived` (Arx's key monitor), `CommandDispatched` (its command is sent to the store),
/// `CommandBarPresented` (the reducer set the bar's `isPresented`), `CommandReduced` (the send
/// returned), `CommandBarAppeared` (the bar's overlay appeared), `CommandFieldInWindow` (its field
/// joined the window), `FocusRequested` and `FieldFocused` (the field became first responder, a
/// main-queue hop later).
///
/// Tab switch: `KeyReceived` and the command's marks for ⌃Tab, or `RowHovered`, `MouseDown` and
/// `SidebarPressReduced` for a press on a sidebar tab; `TabSelected` (a window's space selected
/// it), `PageAttached` (the page's native view went into a host) and `SurfaceVisible` (that host
/// is on screen), `IncomingFrame` (the page's layers show it drew since it came into the window, as
/// a host keeping the old page or the stage waits for) and `OutgoingHidden` (the page shown before
/// left the window). The page reports itself visible and painted to the benchmark's fixture, since
/// the engine marks neither.
///
/// Space transition (DEV-1433): `SpaceTransition` is an interval from the first frame a window's
/// page area moves with its sidebar to the live page coming back, with `SpaceTransitionIncomingDrawn`
/// (the page coming in was mirrored) and `SpaceTransitionLanded` (the sidebar came to rest) inside.
///
/// `Action` is an interval around each action the app's store reduces, named by its cases, so the
/// actions between a key and what it shows can be counted and timed. Each mark costs about as much
/// as a log call while nothing records, so the signposts stay in Release builds.
public enum InteractionSignposts {
	private static let signposter: OSSignposter = .init(
		subsystem: "dev.capturecontext.arx",
		category: "Interaction"
	)

	/// A key with ⌘ or ⌃ reached Arx's key monitor.
	public static func keyReceived() {
		signposter.emitEvent("KeyReceived")
	}

	/// The pointer is over a sidebar tab row, which either took or declined the next press
	/// (a selected or renaming row, or the row's own buttons, wait for the click's release).
	public static func rowHovered(registered: Bool) {
		signposter.emitEvent("RowHovered", "\(registered ? "registered" : "declined", privacy: .public)")
	}

	/// A left mouse button went down in one of Arx's windows with a sidebar.
	public static func mouseDown() {
		signposter.emitEvent("MouseDown")
	}

	public static func commandDispatched(_ name: String) {
		signposter.emitEvent("CommandDispatched", "\(name, privacy: .public)")
	}

	/// The store returned from the command's action, its synchronous effects included.
	public static func commandReduced(_ name: String) {
		signposter.emitEvent("CommandReduced", "\(name, privacy: .public)")
	}

	public static func commandBarPresented() {
		signposter.emitEvent("CommandBarPresented")
	}

	public static func commandBarAppeared() {
		signposter.emitEvent("CommandBarAppeared")
	}

	public static func commandFieldInWindow() {
		signposter.emitEvent("CommandFieldInWindow")
	}

	public static func focusRequested() {
		signposter.emitEvent("FocusRequested")
	}

	public static func fieldFocused() {
		signposter.emitEvent("FieldFocused")
	}

	/// The store returned from the action a press on a sidebar tab sent.
	public static func sidebarPressReduced() {
		signposter.emitEvent("SidebarPressReduced")
	}

	public static func tabSelected() {
		signposter.emitEvent("TabSelected")
	}

	public static func pageAttached() {
		signposter.emitEvent("PageAttached")
	}

	public static func surfaceVisible() {
		signposter.emitEvent("SurfaceVisible")
	}

	/// A page that came into a window was first seen drawing there.
	public static func incomingFrame() {
		signposter.emitEvent("IncomingFrame")
	}

	/// A page left the window it was shown in.
	public static func outgoingHidden() {
		signposter.emitEvent("OutgoingHidden")
	}

	/// A space transition (DEV-1433) being drawn: from the first frame the page area moves to the
	/// live page coming back under it, so the dropped frames inside it can be counted.
	public struct SpaceTransition {
		fileprivate let state: OSSignpostIntervalState
	}

	/// The page area began to move with the sidebar, in `style` (`scroll`, `lightweight` or
	/// `magnetic`): a `SpaceTransition` interval.
	public static func spaceTransitionBegan(_ style: String) -> SpaceTransition {
		.init(state: signposter.beginInterval(
			"SpaceTransition",
			id: signposter.makeSignpostID(),
			"\(style, privacy: .public)"
		))
	}

	/// The page coming in had drawn and was mirrored into the transition.
	public static func spaceTransitionIncomingDrawn() {
		signposter.emitEvent("SpaceTransitionIncomingDrawn")
	}

	/// The sidebar's track came to rest on the space coming in.
	public static func spaceTransitionLanded() {
		signposter.emitEvent("SpaceTransitionLanded")
	}

	/// The live page is back under the window: the transition is over.
	public static func spaceTransitionEnded(_ transition: SpaceTransition) {
		signposter.endInterval("SpaceTransition", transition.state)
	}

	/// Reduces one action of the app's store inside an `Action` interval.
	public static func reducing<Action, Result>(
		_ action: Action,
		_ body: () throws -> Result
	) rethrows -> Result {
		let state: OSSignpostIntervalState = signposter.beginInterval(
			"Action",
			id: signposter.makeSignpostID(),
			"\(actionName(action), privacy: .public)"
		)
		defer { signposter.endInterval("Action", state) }
		return try body()
	}

	/// The action's case names, outermost first, such as `windows.ui.command`: identified
	/// elements and their IDs are skipped, and payloads stop the path after `depth` cases, so a
	/// name never describes the state an action carries.
	public static func actionName(
		_ action: Any,
		depth: Int = 4
	) -> String {
		var names: [String] = []
		var value: Any = action
		while names.count < depth {
			let mirror: Mirror = .init(reflecting: value)
			guard mirror.displayStyle == .enum else { break }

			guard let child = mirror.children.first, let label = child.label else {
				names.append(String(describing: value))
				break
			}
			if label != "element" { names.append(label) }
			value = Self.nestedAction(in: child.value)
		}
		return names.joined(separator: ".")
	}

	/// The action inside a case's payload: the payload itself, or a tuple's `action` element.
	private static func nestedAction(in payload: Any) -> Any {
		let mirror: Mirror = .init(reflecting: payload)
		guard mirror.displayStyle == .tuple else { return payload }

		return mirror.children.first { $0.label == "action" }?.value
		?? mirror.children.first { Mirror(reflecting: $0.value).displayStyle == .enum }?.value
		?? payload
	}
}

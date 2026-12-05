import AppKit
@testable import AppUI
import SwiftUI
import Testing

/// A hover card never outlives its row's place in a window (5 Dec): one left behind when a tab
/// was torn off into Little Arx stayed on screen, on every Space, until Arx quit.
@MainActor
@Suite(.serialized)
internal struct SidebarHoverPanelLifetimeTests {
	private func window(canBecomeKey: Bool = true) -> NSWindow {
		let window = canBecomeKey
		? KeyableWindow(contentRect: .init(x: 0, y: 0, width: 300, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
		: NSWindow(contentRect: .init(x: 0, y: 0, width: 300, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
		window.isReleasedWhenClosed = false
		window.alphaValue = 0
		window.orderFrontRegardless()
		return window
	}

	private func row(isPresented: Binding<Bool>) -> NSHostingView<AnyView> {
		NSHostingView(rootView: Self.rowContent(isPresented: .constant(false)))
	}

	private static func rowContent(isPresented: Binding<Bool>) -> AnyView {
		AnyView(Color.clear
			.frame(width: 200, height: 30)
			.sidebarHoverPanel(isPresented: isPresented) { Text("Card").frame(width: 120, height: 60) })
	}

	/// Hovers the row once it's in a window: the card opens on that update, as it does in Arx.
	private func hover(_ row: NSHostingView<AnyView>, isPresented: Binding<Bool>) async {
		await settle()
		row.rootView = Self.rowContent(isPresented: isPresented)
		row.layoutSubtreeIfNeeded()
		await settle()
	}

	/// Lets AppKit and the main actor's tasks run, as a nested run loop wouldn't.
	private func settle() async {
		try? await Task.sleep(for: .milliseconds(100))
	}

	@Test
	internal func theCardClosesWhenItsRowMovesToAnotherWindow() async {
		var presented = true
		let binding = Binding(get: { presented }, set: { presented = $0 })
		let first = window()
		let second = window()
		let row = row(isPresented: binding)
		first.contentView?.addSubview(row)
		await hover(row, isPresented: binding)
		#expect(first.childWindows?.count == 1)

		second.contentView?.addSubview(row)
		await settle()
		#expect(second.childWindows?.isEmpty ?? true)
		#expect(first.childWindows?.isEmpty ?? true)
		#expect(!presented)
		first.close()
		second.close()
	}

	@Test
	internal func theCardClosesWithItsWindow() async {
		var presented = true
		let binding = Binding(get: { presented }, set: { presented = $0 })
		let window = window()
		let row = row(isPresented: binding)
		window.contentView?.addSubview(row)
		await hover(row, isPresented: binding)
		let card = window.childWindows?.first
		#expect(card?.isVisible == true)

		window.close()
		await settle()
		#expect(card?.isVisible != true)
		#expect(!presented)
	}

	@Test
	internal func noCardShowsOverAWindowThatCantTakeTheKeyboard() async {
		let window = window(canBecomeKey: false)
		let row = row(isPresented: .constant(false))
		window.contentView?.addSubview(row)
		await hover(row, isPresented: .constant(true))
		#expect(window.childWindows?.isEmpty ?? true)
		window.close()
	}
}

private final class KeyableWindow: NSWindow {
	override var canBecomeKey: Bool { true }
}

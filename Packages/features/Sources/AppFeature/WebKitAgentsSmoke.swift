#if DEBUG
import AppKit
import BrowserAutomationClient
import BrowserCore
import BrowserEngineClient
import Foundation
import WebKitBrowserEngine
import _ComposableArchitecture

/// The app smoke's overnight `webkit-agents` phase (DEV-1373), run only when the runner sets
/// `ARX_WEBKIT_AGENTS_SMOKE`: an agent reads and acts on a WebKit page through the real MCP helper,
/// as the MCP native smokes do on Chromium pages.
///
/// The phase lists `localhost` for WebKit and opens the fixture page there, so the router moves the
/// tab to WebKit. It grants a disposable client that tab, with page content, interaction,
/// screenshots and browser admin, and through the helper:
///
/// 1. The inventory names the tab's engine, `webKit`.
/// 2. `browser_inspect` reads the heading's text and the button's name, with references, and
///    leaves the password field out.
/// 3. `browser_click` on the button changes the page and puts the agent's pill on the tab; `browser_replace_text` and `browser_type`
///    fill fields; `browser_keypress` Enter submits the form; `browser_scroll` moves the page.
/// 4. `browser_wait` returns at once on the loaded page, and `browser_capture` returns the
///    view's own picture.
/// 5. `browser_tabs` `setPageEngine` `chromium` moves the tab back to Chromium, takes `localhost`
///    off the list, and the inventory then names `chromium`.
///
/// The client is revoked, the server turned off and the WebKit list restored.
@MainActor
internal enum WebKitAgentsSmoke {
	internal static let page: String = "webkit-agents.html"

	/// The listed site: the fixture's other loopback name.
	internal static let listedHost: String = "localhost"

	internal static func run(
		store: StoreOf<AppFeature>,
		engine: BrowserEngineClient,
		pageEngines: PageEngineClient,
		pages: WebKitPages,
		baseURL: URL
	) async throws {
		guard let tab = store.main.viewer.item.tab else { throw Failure.invalidFixture }

		let address = try Self.address(page, on: listedHost, baseURL: baseURL)
		let saved = store.settings.webKitPages
		var clientID: UUID?
		var session: AutomationSmokeSession?
		defer { store.settings.$webKitPages.withLock { $0 = saved } }
		store.settings.$webKitPages.withLock { preferences in
			preferences.isEnabled = true
			preferences.add(address)
		}
		guard store.settings.webKitPages.opensInWebKit(address) else { throw Failure.invalidFixture }

		do {
			try await wait("The tab's Chromium page did not finish loading") {
				pageEngines.engine(tab.id) == .chromium && engine.snapshot(tab.id).map { !$0.navigation.isLoading } == true
			}
			try await engine.command(tab.id, .navigate(address))
			try await wait("The listed fixture did not open in WebKit") {
				guard
					pageEngines.engine(tab.id) == .webKit,
					pages.page(tab.id) != nil,
					let snapshot = engine.snapshot(tab.id)
				else { return false }

				return !snapshot.navigation.isLoading
				&& snapshot.navigation.title == "WebKit agents"
				&& snapshot.documentRevision != nil
			}
			print("ARX_WEBKIT_AGENTS_SMOKE in WebKit")

			// A disposable client granted this tab alone.
			store.send(.automation(.ui(.enabled(true))))
			try await wait("The MCP server did not start") { store.automation.socketPath != nil }
			store.send(.automation(.ui(.clientName("WebKit agents smoke"))))
			store.send(.automation(.ui(.addClient)))
			try await wait("The client was not added") {
				store.automationPreferences.clients.count == 1 && store.automation.configuration != nil
			}
			guard
				var client = store.automationPreferences.clients.first,
				let json = store.automation.configuration,
				let socket = store.automation.socketPath,
				let location = AutomationAccess.location(of: tab.id, in: store.workspace)
			else { throw Failure.setup }

			clientID = client.id
			let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ArxMCP")
			let configuration = try AutomationSmokeConfiguration(
				json: json,
				helper: helper,
				socket: socket,
				client: client
			)
			store.send(.automation(.ui(.dismissConfiguration)))
			client.scopes = [.tab(tab.id, profileID: tab.profileID, location: location)]
			client.capabilities = [.read, .pageContent, .interact, .screenshots, .browserAdmin]
			client.approvalPolicy = .never
			await store.send(.automation(.ui(.updateClient(client)))).finish()
			try await wait("The grant was not published") {
				store.automationPreferences.clients.first?.allowsPageInteraction == true
			}
			let connected = try AutomationSmokeSession(helper: helper, configuration: configuration)
			session = connected
			try await connected.connect(grantedBy: store.automationPreferences)

			try await exercise(connected, tab: tab, store: store, engine: engine, pageEngines: pageEngines)

		} catch {
			await cleanUp(store: store, clientID: clientID, session: session)
			throw error
		}
		await cleanUp(store: store, clientID: clientID, session: session)
		print("ARX_WEBKIT_AGENTS_SMOKE_SUCCESS")
		fflush(stdout)
	}

	private static func exercise(
		_ session: AutomationSmokeSession,
		tab: BrowserCore.Tab,
		store: StoreOf<AppFeature>,
		engine: BrowserEngineClient,
		pageEngines: PageEngineClient
	) async throws {
		var item = try await inventoryItem(session, tab: tab)
		guard item.engine == .webKit else { throw Failure.mismatch("The inventory did not name WebKit") }
		print("ARX_WEBKIT_AGENTS_SMOKE inventory")

		var snapshot = try await inspect(session, tab: tab, revision: item.revision)
		let nodes = snapshot.content.nodes
		guard
			nodes.contains(where: { $0.role == "staticText" && $0.text == "WebKit agents" }),
			nodes.contains(where: { $0.role == "button" && $0.name == "Count" && $0.reference != nil }),
			!nodes.contains(where: { $0.name == "Password" })
		else { throw Failure.mismatch("The inspection did not read the fixture as expected") }
		print("ARX_WEBKIT_AGENTS_SMOKE inspected")

		func target(_ name: String) throws -> AutomationClickRequest {
			guard let reference = snapshot.content.nodes.first(where: { $0.name == name })?.reference
			else { throw Failure.mismatch("No reference for \(name)") }
			return .init(
				operationID: UUID(),
				targetID: tab.id.rawValue,
				expectedRevision: item.revision,
				snapshotID: snapshot.content.snapshotID,
				reference: reference
			)
		}

		let clicked = try await session.click(try target("Count"))
		guard clicked.disposition == .dispatched else { throw Failure.mismatch("The click was \(clicked.disposition)") }
		try await waitForTitle("Count 1", engine: engine, tab: tab)

		// The page shows the agent's pill and its sidebar row the badge, as on a Chromium tab.
		guard store.automation.presence[tab.id] != nil
		else { throw Failure.mismatch("The WebKit tab shows no agent presence after the click") }

		item = try await inventoryItem(session, tab: tab)
		snapshot = try await inspect(session, tab: tab, revision: item.revision)
		let replaced = try await session.form(.init(target: try target("Query"), kind: .replaceText, value: "arx"))
		guard replaced.disposition == .dispatched else { throw Failure.mismatch("Replace text was \(replaced.disposition)") }

		snapshot = try await inspect(session, tab: tab, revision: item.revision)
		let typed = try await session.form(.init(target: try target("Query"), kind: .typeText, value: " agents"))
		guard typed.disposition == .dispatched else { throw Failure.mismatch("Typing was \(typed.disposition)") }

		snapshot = try await inspect(session, tab: tab, revision: item.revision)
		let entered = try await session.form(.init(target: try target("Query"), kind: .keyPress, value: "Enter"))
		guard entered.disposition == .dispatched else { throw Failure.mismatch("Enter was \(entered.disposition)") }
		try await waitForTitle("Submitted arx agents", engine: engine, tab: tab)
		print("ARX_WEBKIT_AGENTS_SMOKE acted")

		item = try await inventoryItem(session, tab: tab)
		snapshot = try await inspect(session, tab: tab, revision: item.revision)
		let scrolled = try await session.scroll(.init(target: try target("Count"), axis: .vertical, deltaCSSPixels: 400))
		guard scrolled.disposition == .dispatched else { throw Failure.mismatch("The scroll was \(scrolled.disposition)") }

		guard case .observation = try await session.waitPage(.init(targetID: tab.id.rawValue, expectedRevision: item.revision))
		else { throw Failure.mismatch("browser_wait did not observe the loaded page") }

		guard
			case let .image(capture) = try await session.capture(.init(
				targetID: tab.id.rawValue,
				expectedRevision: item.revision,
				mode: .viewport
			)),
			capture.image.width > 0
		else { throw Failure.mismatch("browser_capture did not return the WebKit view's picture") }
		print("ARX_WEBKIT_AGENTS_SMOKE waited and captured")

		// Back to Chromium through the agent's own request.
		let moved = try await session.command(.init(
			operationID: UUID(),
			action: .setPageEngine,
			targetID: tab.id.rawValue,
			expectedRevision: item.revision,
			engine: .chromium
		))
		guard case let .command(result) = moved, result.status == .acceptedLoading
		else { throw Failure.mismatch("setPageEngine answered \(moved)") }

		try await wait("setPageEngine did not move the tab to Chromium") {
			pageEngines.engine(tab.id) == .chromium && engine.snapshot(tab.id).map { !$0.navigation.isLoading } == true
		}
		guard store.settings.webKitPages.listedSite(for: URL(string: "http://\(listedHost)/")!) == nil
		else { throw Failure.mismatch("setPageEngine left the site on the WebKit list") }

		item = try await inventoryItem(session, tab: tab)
		guard item.engine == .chromium else { throw Failure.mismatch("The inventory did not name Chromium after the move") }
		print("ARX_WEBKIT_AGENTS_SMOKE moved to Chromium")
	}

	private static func cleanUp(
		store: StoreOf<AppFeature>,
		clientID: UUID?,
		session: AutomationSmokeSession?
	) async {
		if let clientID { store.send(.automation(.ui(.revokeClient(clientID)))) }
		await AutomationSmoke.disable(store: store)
		_ = await session?.close()
	}

	private static func inventoryItem(
		_ session: AutomationSmokeSession,
		tab: BrowserCore.Tab
	) async throws -> AutomationInventoryItem {
		guard
			case let .inventory(inventory) = try await session.inventory(),
			let item = inventory.items.first(where: { $0.id == tab.id.rawValue })
		else { throw Failure.mismatch("The inventory did not list the granted tab") }

		return item
	}

	private static func inspect(
		_ session: AutomationSmokeSession,
		tab: BrowserCore.Tab,
		revision: String
	) async throws -> AutomationInspectionSmoke.Snapshot {
		let reply = try await session.inspect(.init(targetID: tab.id.rawValue, expectedRevision: revision))
		guard case let .snapshot(snapshot) = reply else {
			throw Failure.mismatch("browser_inspect answered \(reply)")
		}
		return snapshot
	}

	private static func waitForTitle(
		_ title: String,
		engine: BrowserEngineClient,
		tab: BrowserCore.Tab
	) async throws {
		try await wait("The page's title did not become \(title)") {
			engine.snapshot(tab.id)?.navigation.title == title
		}
	}

	/// The fixture's `file` on `host`, at the base URL's port.
	private static func address(
		_ file: String,
		on host: String,
		baseURL: URL
	) throws -> URL {
		let address = baseURL.deletingLastPathComponent().appending(path: file)
		guard var parts = URLComponents(url: address, resolvingAgainstBaseURL: false)
		else { throw Failure.invalidFixture }

		parts.host = host
		parts.fragment = nil
		parts.query = nil
		guard let url = parts.url else { throw Failure.invalidFixture }
		return url
	}

	private static func wait(
		_ message: String,
		_ condition: () throws -> Bool
	) async throws {
		for _ in 0 ..< 200 {
			if try condition() { return }
			try await Task.sleep(for: .milliseconds(100))
		}
		throw Failure.timedOut(message)
	}

	internal enum Failure: Error, CustomStringConvertible {
		case invalidFixture
		case setup
		case mismatch(String)
		case timedOut(String)

		internal var description: String {
			switch self {
			case .invalidFixture: "The WebKit agents fixture isn't a loopback tab with a listable page"
			case .setup: "The disposable MCP client could not be set up"
			case let .mismatch(message), let .timedOut(message): message
			}
		}
	}
}
#endif

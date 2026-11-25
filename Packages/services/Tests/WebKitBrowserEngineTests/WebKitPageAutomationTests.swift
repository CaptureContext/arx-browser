import BrowserCaptureClient
import BrowserCore
import BrowserEngineClient
import BrowserPageInspectionClient
import BrowserPageInteractionClient
import BrowserPageWaitClient
import Foundation
import Testing
import WebKit

@testable import WebKitBrowserEngine

/// DEV-1373: agents' page tools on a real windowless WebKit page over loopback, through the
/// router's clients as the app installs them, with the same references, snapshots, revisions and
/// failures as Chromium's.
@Suite(.serialized)
@MainActor
internal struct WebKitPageAutomationTests {
	private static let form = """
	<!doctype html><html><head><title>Fixture</title></head><body>
	<h1>Agents on WebKit</h1>
	<p id=intro>Hello <a href="#next">next page</a>.</p>
	<button id=go onclick="document.getElementById('status').textContent = 'Clicked'">Go <span>now</span></button>
	<p id=status>Waiting</p>
	<form id=form onsubmit="event.preventDefault(); document.title = 'Submitted ' + this.q.value">
	<input name=q aria-label="Query" value="first">
	<input name=secret type=password aria-label="Password" value="hunter2">
	<textarea name=notes aria-label="Notes"></textarea>
	<input name=agree type=checkbox aria-label="Agree">
	<select name=size aria-label="Size"><option value=s>Small</option><option value=l>Large</option></select>
	</form>
	<div id=log></div>
	<script>
	const log = document.getElementById('log');
	for (const name of ['q', 'notes']) {
		document.forms.form[name].addEventListener('input', (event) => { log.dataset.last = name + ':' + event.target.value; });
	}
	</script>
	</body></html>
	"""

	private static let long = """
	<!doctype html><html><head><title>Long</title></head><body style="margin:0">
	<button id=top>Top</button><div style="height:5000px">Tall</div></body></html>
	"""

	private let profile: Profile.ID = .init(rawValue: UUID())
	private let revision = String(repeating: "a", count: 64)

	// MARK: - Fixture

	private struct Loaded {
		var fixture: RouterFixture
		var server: LoopbackPageServer
		var tab: Tab
		var page: WebKitPage
		var clients: PageAutomationClients
	}

	private func loaded(_ path: String = "/form") async throws -> Loaded {
		let server = try LoopbackPageServer(pages: ["/form": Self.form, "/long": Self.long])
		let base = try await server.start()
		let fixture = RouterFixture()
		fixture.preferences = .init(sites: ["127.0.0.1"])
		let tab = Tab(
			id: .init(rawValue: UUID()),
			profileID: profile,
			restoration: .init(title: "", url: base.appending(path: path))
		)
		try await fixture.client.open(tab)
		let page = try #require(fixture.router.pages.page(tab.id))
		page.webView.frame = .init(x: 0, y: 0, width: 800, height: 600)
		for _ in 0 ..< 300 where page.webView.isLoading || page.webView.title?.isEmpty != false {
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(fixture.router.engine(tab.id) == .webKit)
		let clients = fixture.router.automation(
			inspection: .init(),
			interaction: .init(),
			pageWait: .init(),
			capture: .init()
		)
		return .init(fixture: fixture, server: server, tab: tab, page: page, clients: clients)
	}

	private func source(_ loaded: Loaded, scope: UUID = UUID()) throws -> PageInspectionSource {
		let snapshot = try #require(loaded.fixture.client.snapshot(loaded.tab.id))
		return .init(
			tabID: loaded.tab.id,
			profileID: profile,
			sessionRevision: snapshot.revision,
			documentRevision: try #require(snapshot.documentRevision),
			scopeID: scope
		)
	}

	private func inspect(
		_ loaded: Loaded,
		scope: UUID = UUID(),
		formValues: Bool = false,
		bounds: Bool = false,
		maximumNodes: Int = 256,
		windowStart: Int = 0
	) async throws -> AutomationInspectionResult {
		let request = AutomationInspectionRequest(
			targetID: loaded.tab.id.rawValue,
			expectedRevision: revision,
			maximumNodes: maximumNodes,
			windowStart: windowStart,
			includesFormValues: formValues,
			includesBounds: bounds
		)
		let source = try source(loaded, scope: scope)
		let snapshot = try await loaded.clients.inspection.inspectAuthorized(request, source) { true }
		let result = AutomationInspectionResult(request: request, source: source, snapshot: snapshot)
		try result.validate()
		return result
	}

	private func reference(_ result: AutomationInspectionResult, named name: String) throws -> String {
		try #require(result.snapshot.nodes.first { $0.name == name }?.reference)
	}

	private func target(_ result: AutomationInspectionResult, _ reference: String) -> AutomationClickRequest {
		.init(
			operationID: UUID(),
			targetID: result.request.targetID,
			expectedRevision: revision,
			snapshotID: result.snapshot.snapshotID,
			reference: reference
		)
	}

	private func evaluate(_ script: String, on page: WebKitPage) async throws -> String? {
		guard case let .value(json) = try await page.evaluate(
			"return \(script)",
			in: WebKitPage.scriptWorld,
			maximumBytes: 4096,
			timeout: .seconds(2)
		) else { return nil }
		return try JSONDecoder().decode(String.self, from: Data(json.utf8))
	}

	private func waitFor(_ condition: @MainActor () async throws -> Bool) async throws {
		for _ in 0 ..< 100 where try await !condition() {
			try await Task.sleep(for: .milliseconds(20))
		}
		#expect(try await condition())
	}

	// MARK: - Reading

	@Test
	internal func aWebKitPageHasADocumentRevisionAndItsEngine() async throws {
		let loaded = try await loaded()
		defer { loaded.server.stop() }

		let snapshot = try #require(loaded.fixture.client.snapshot(loaded.tab.id))
		#expect(snapshot.documentRevision == loaded.page.automationDocument)
		#expect(snapshot.navigation.engine == .webKit)
		#expect(loaded.clients.inspection.isAvailable())
	}

	@Test
	internal func inspectReadsTextRolesAndReferencesButNeverPasswords() async throws {
		let loaded = try await loaded()
		defer { loaded.server.stop() }

		let result = try await inspect(loaded, formValues: true, bounds: true)
		let nodes = result.snapshot.nodes
		#expect(nodes.first?.role == "rootWebArea")
		#expect(nodes.contains { $0.role == "heading" })
		#expect(nodes.contains { $0.role == "staticText" && $0.text == "Agents on WebKit" })
		#expect(nodes.contains { $0.role == "link" && $0.reference != nil })

		// A button's words are its name; a field's value only on request, and never a password's.
		let button = try #require(nodes.first { $0.role == "button" })
		#expect(button.name == "Go now")
		#expect(button.reference != nil)
		#expect(button.bounds.map { $0.width > 0 && $0.height > 0 } == true)
		#expect(nodes.first { $0.name == "Query" }?.value == "first")
		#expect(nodes.first { $0.name == "Agree" }?.checked == false)
		#expect(!nodes.contains { $0.name == "Password" })
		#expect(!nodes.contains { $0.value == "hunter2" || $0.text == "hunter2" })
		#expect(Set(result.snapshot.omissions) == Set(PageInspectionOmission.allCases).subtracting([.formValues]))
		#expect(await loaded.clients.inspection.documentIsCurrent(result))
	}

	@Test
	internal func windowsOfOneDOMVersionConcatenate() async throws {
		let loaded = try await loaded()
		defer { loaded.server.stop() }

		let whole = try await inspect(loaded)
		let first = try await inspect(loaded, maximumNodes: 5)
		let second = try await inspect(loaded, maximumNodes: 512, windowStart: 5)
		#expect(first.snapshot.domVersion == second.snapshot.domVersion)
		#expect(first.snapshot.totalNodes == whole.snapshot.totalNodes)
		let joined = (first.snapshot.nodes + second.snapshot.nodes).map(\.role)
		#expect(joined == whole.snapshot.nodes.map(\.role))
	}

	// MARK: - Acting

	@Test
	internal func aClickDispatchesUsesItsSnapshotUpAndAReplayReturnsItsReceipt() async throws {
		let loaded = try await loaded()
		defer { loaded.server.stop() }

		let result = try await inspect(loaded)
		let request = target(result, try reference(result, named: "Go now"))
		let clicked = await loaded.clients.interaction.clickAuthorized(request, result) { true }
		#expect(clicked.disposition == .dispatched)
		#expect(clicked.failure == nil)
		#expect(try await evaluate("document.getElementById('status').textContent", on: loaded.page) == "Clicked")

		// The same operation returns its first receipt every time and doesn't click again. A replay
		// returns before it reaches the page, so many cost nothing; JSONEncoder's key order varied
		// in a few in a thousand encodings, which once made an identical replay another operation.
		var replays: [AutomationClickResult] = []
		for _ in 0 ..< 2_000 {
			replays.append(await loaded.clients.interaction.clickAuthorized(request, result) { true })
		}
		#expect(replays.allSatisfy { $0 == clicked })
		#expect(try await evaluate("document.getElementById('status').textContent", on: loaded.page) == "Clicked")

		// Another operation on the used snapshot is refused; the DOM changed besides.
		var another = request
		another.operationID = UUID()
		let stale = await loaded.clients.interaction.clickAuthorized(another, result) { true }
		#expect(stale.disposition == .notDispatched)
		#expect(stale.failure == .staleReference)
	}

	@Test
	internal func aDeclinedApprovalDispatchesNothing() async throws {
		let loaded = try await loaded()
		defer { loaded.server.stop() }

		let result = try await inspect(loaded)
		let request = target(result, try reference(result, named: "Go now"))
		let declined = await loaded.clients.interaction.clickAuthorized(request, result) { false }
		#expect(declined.disposition == .notDispatched)
		#expect(declined.failure == .denied)
		#expect(try await evaluate("document.getElementById('status').textContent", on: loaded.page) == "Waiting")
	}

	@Test
	internal func aDOMChangeRetiresTheReferences() async throws {
		let loaded = try await loaded()
		defer { loaded.server.stop() }

		let result = try await inspect(loaded)
		_ = try await evaluate("(document.getElementById('status').textContent = 'Changed')", on: loaded.page)
		let clicked = await loaded.clients.interaction.clickAuthorized(
			target(result, try reference(result, named: "Go now")),
			result
		) { true }
		#expect(clicked.disposition == .notDispatched)
		#expect(clicked.failure == .staleReference)
	}

	@Test
	internal func replaceTextSetsTheValueAndAnEqualOneIsUnchanged() async throws {
		let loaded = try await loaded()
		defer { loaded.server.stop() }

		var result = try await inspect(loaded)
		let replaced = await loaded.clients.interaction.formAuthorized(
			.init(target: target(result, try reference(result, named: "Query")), kind: .replaceText, value: "arx"),
			result
		) { true }
		#expect(replaced.disposition == .dispatched)
		#expect(try await evaluate("document.forms.form.q.value", on: loaded.page) == "arx")
		#expect(try await evaluate("document.getElementById('log').dataset.last", on: loaded.page) == "q:arx")

		result = try await inspect(loaded)
		let unchanged = await loaded.clients.interaction.formAuthorized(
			.init(target: target(result, try reference(result, named: "Query")), kind: .replaceText, value: "arx"),
			result
		) { true }
		#expect(unchanged.disposition == .unchanged)
	}

	@Test
	internal func typingInsertsTextAndEnterSubmitsTheForm() async throws {
		let loaded = try await loaded()
		defer { loaded.server.stop() }

		var result = try await inspect(loaded)
		let typed = await loaded.clients.interaction.formAuthorized(
			.init(target: target(result, try reference(result, named: "Notes")), kind: .typeText, value: "one\ntwo"),
			result
		) { true }
		#expect(typed.disposition == .dispatched)
		#expect(try await evaluate("document.forms.form.notes.value", on: loaded.page) == "one\ntwo")

		result = try await inspect(loaded)
		let pressed = await loaded.clients.interaction.formAuthorized(
			.init(target: target(result, try reference(result, named: "Query")), kind: .keyPress, value: "Enter"),
			result
		) { true }
		#expect(pressed.disposition == .dispatched)
		try await waitFor { loaded.page.webView.title == "Submitted first" }
	}

	@Test
	internal func formStateSetsCheckboxesAndSelects() async throws {
		let loaded = try await loaded()
		defer { loaded.server.stop() }

		var result = try await inspect(loaded)
		let checked = await loaded.clients.interaction.formAuthorized(
			.init(
				target: target(result, try reference(result, named: "Agree")),
				kind: .setChecked,
				value: "",
				checked: true
			),
			result
		) { true }
		#expect(checked.disposition == .dispatched)

		result = try await inspect(loaded)
		let selected = await loaded.clients.interaction.formAuthorized(
			.init(target: target(result, try reference(result, named: "Size")), kind: .selectValue, value: "l"),
			result
		) { true }
		#expect(selected.disposition == .dispatched)

		result = try await inspect(loaded)
		let missing = await loaded.clients.interaction.formAuthorized(
			.init(target: target(result, try reference(result, named: "Size")), kind: .selectValue, value: "xl"),
			result
		) { true }
		#expect(missing.failure == .optionNotFound)

		result = try await inspect(loaded, formValues: true)
		#expect(result.snapshot.nodes.first { $0.name == "Agree" }?.checked == true)
		#expect(result.snapshot.nodes.first { $0.name == "Size" }?.value == "l")
	}

	@Test
	internal func dragAndUploadAreRefused() async throws {
		let loaded = try await loaded()
		defer { loaded.server.stop() }

		let result = try await inspect(loaded)
		let drag = await loaded.clients.interaction.formAuthorized(
			.init(
				target: target(result, try reference(result, named: "Go now")),
				kind: .drag,
				value: "",
				pointer: .init(destinationPoint: .init(x: 10, y: 10))
			),
			result
		) { true }
		#expect(drag.disposition == .notDispatched)
		#expect(drag.failure == .unsupported)
	}

	@Test
	internal func scrollMovesThePageAndStopsAtItsEnd() async throws {
		let loaded = try await loaded("/long")
		defer { loaded.server.stop() }

		var result = try await inspect(loaded)
		let request = AutomationScrollRequest(
			target: target(result, try reference(result, named: "Top")),
			axis: .vertical,
			deltaCSSPixels: 600
		)
		let scrolled = await loaded.clients.interaction.scrollAuthorized(request, result) { true }
		#expect(scrolled.disposition == .dispatched)
		#expect(try await evaluate("String(scrollY)", on: loaded.page) == "600")

		result = try await inspect(loaded)
		let back = await loaded.clients.interaction.scrollAuthorized(
			.init(target: target(result, try reference(result, named: "Top")), axis: .vertical, deltaCSSPixels: -8000),
			result
		) { true }
		#expect(back.disposition == .dispatched)

		result = try await inspect(loaded)
		let unchanged = await loaded.clients.interaction.scrollAuthorized(
			.init(target: target(result, try reference(result, named: "Top")), axis: .vertical, deltaCSSPixels: -100),
			result
		) { true }
		#expect(unchanged.disposition == .unchanged)
	}

	// MARK: - Waiting and capture

	@Test
	internal func waitReturnsOnceThePageStopsLoading() async throws {
		let loaded = try await loaded()
		defer { loaded.server.stop() }

		let snapshot = try #require(loaded.fixture.client.snapshot(loaded.tab.id))
		let observation = try await loaded.clients.pageWait.waitAuthorized(
			.init(targetID: loaded.tab.id.rawValue, expectedRevision: revision),
			.init(
				tabID: loaded.tab.id,
				profileID: profile,
				sessionRevision: snapshot.revision,
				documentRevision: try #require(snapshot.documentRevision)
			)
		) { true }
		#expect(!observation.snapshot.navigation.isLoading)
		#expect(loaded.clients.pageWait.sourceIsCurrent(observation.source))
	}

	@Test
	internal func captureTakesTheViewsOwnSnapshot() async throws {
		let loaded = try await loaded()
		defer { loaded.server.stop() }

		let snapshot = try #require(loaded.fixture.client.snapshot(loaded.tab.id))
		let request = PageCaptureRequest(
			tabID: loaded.tab.id,
			revision: snapshot.revision,
			documentRevision: snapshot.documentRevision,
			ordinaryProfileID: profile,
			offscreen: true
		)
		let frame = try await loaded.clients.capture.captureAuthorized(request) { true }
		try frame.validate()
		#expect(frame.viewportWidth == 800)
		#expect(frame.viewportHeight == 600)
		#expect(frame.image.width >= 800)
		#expect(frame.image.png.starts(with: [0x89, 0x50, 0x4E, 0x47]))

		// A page out of sight is captured only offscreen, and never as a whole document.
		var visible = request
		visible.offscreen = false
		await #expect(throws: PageCaptureFailure.staleDocument) {
			try await loaded.clients.capture.captureAuthorized(visible) { true }
		}
		var whole = request
		whole.mode = .fullDocument
		await #expect(throws: PageCaptureFailure.unsupportedRendering) {
			try await loaded.clients.capture.captureAuthorized(whole) { true }
		}
	}

	// MARK: - Kept as it is

	@Test
	internal func theDeveloperWorldStillRefusesWebKitPages() async throws {
		let loaded = try await loaded()
		defer { loaded.server.stop() }

		await #expect(throws: BrowserDeveloperFailure.unavailable) {
			_ = try await loaded.fixture.client.evaluateScript(loaded.tab.id, "return 1", 1024, 1000) { true }
		}
	}
}

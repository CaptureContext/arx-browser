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

	private static let drag = """
	<!doctype html><html><head><title>Drag</title></head><body style="margin:0">
	<div id=card draggable=true aria-label="Card" tabindex=0 style="width:80px;height:40px">Card</div>
	<div id=done aria-label="Done" tabindex=0 style="margin-top:100px;width:200px;height:100px">Done</div>
	<div id=handle aria-label="Handle" tabindex=0 style="width:40px;height:40px">Handle</div>
	<script>
	const card = document.getElementById('card');
	const done = document.getElementById('done');
	card.addEventListener('dragstart', (event) => event.dataTransfer.setData('text/plain', 'card'));
	done.addEventListener('dragover', (event) => event.preventDefault());
	done.addEventListener('drop', (event) => { event.preventDefault(); document.title = 'dropped:' + event.dataTransfer.getData('text/plain'); });
	const handle = document.getElementById('handle');
	let moves = 0;
	handle.addEventListener('mousedown', () => {
		const move = () => { moves += 1; handle.dataset.moves = String(moves); };
		const up = (event) => {
			handle.dataset.up = event.clientX + ',' + event.clientY;
			document.removeEventListener('mousemove', move);
			document.removeEventListener('mouseup', up);
		};
		document.addEventListener('mousemove', move);
		document.addEventListener('mouseup', up);
	});
	</script></body></html>
	"""

	private static let upload = """
	<!doctype html><html><head><title>Upload</title></head><body>
	<input id=attachments type=file multiple aria-label="Attachments">
	<input id=avatar type=file aria-label="Avatar">
	<button>Send</button>
	<script>
	for (const input of document.querySelectorAll('input')) {
		input.addEventListener('change', () => {
			document.title = 'files:' + Array.from(input.files, (file) => file.name + '=' + file.size).join(',');
		});
	}
	</script></body></html>
	"""

	private static let frames = """
	<!doctype html><html><head><title>Frames</title></head><body>
	<iframe id=same aria-label="Same" srcdoc="<button onclick=&quot;top.document.title = 'same clicked'&quot;>Inside</button>"></iframe>
	<iframe id=other aria-label="Other"></iframe>
	<script>
	document.getElementById('other').src = location.href.replace('127.0.0.1', 'localhost').replace('/frames', '/child');
	</script></body></html>
	"""

	private static let child = """
	<!doctype html><html><head><title>Child</title></head><body>
	<button onclick="this.textContent = 'Pressed'">Elsewhere</button>
	</body></html>
	"""

	private static let long = """
	<!doctype html><html><head><title>Long</title></head><body style="margin:0">
	<button id=top>Top</button><div style="height:5000px">Tall</div></body></html>
	"""

	/// DEV-1561: GitHub's file drop area, a <label> wrapping a visually hidden file input and its
	/// words, beside a field labelled with for= and one with aria-labelledby.
	private static let labels = """
	<!doctype html><html><head><title>Labels</title></head><body>
	<label class=drop><input id=files type=file multiple style="position:absolute;width:1px;height:1px;opacity:0;overflow:hidden">
	<span>Paste, drop, or click to add files</span><span hidden>Hidden words</span></label>
	<label for=title>Title</label><input id=title value="Draft">
	<h2 id=billing>Billing</h2><input aria-labelledby="billing missing" value="Street">
	<button>Comment</button>
	</body></html>
	"""

	/// DEV-1561: a page larger than one inspection window, every row with a link, a field and its value.
	private static let large: String = {
		let rows = (0 ..< 400).map { row in
			"<li><a href=\"#r\(row)\">Row \(row) of a long pull request page</a> "
			+ "<input aria-label=\"Row \(row)\" value=\"Value \(row) with some words\"></li>"
		}
		return "<!doctype html><html><head><title>Large</title></head><body><ul>"
		+ rows.joined() + "</ul></body></html>"
	}()

	/// Red above the fold of a phone, green below it (DEV-866).
	private static let stripes = """
	<!doctype html><html><head><title>Stripes</title></head><body style="margin:0">
	<div style="height:1000px;background:rgb(255,0,0)"></div>
	<div style="height:2000px;background:rgb(0,255,0)"></div></body></html>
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
		let server = try LoopbackPageServer(pages: [
			"/form": Self.form,
			"/long": Self.long,
			"/drag": Self.drag,
			"/upload": Self.upload,
			"/frames": Self.frames,
			"/child": Self.child,
			"/stripes": Self.stripes,
			"/labels": Self.labels,
			"/large": Self.large,
		])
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
		windowStart: Int = 0,
		frameID: String? = nil
	) async throws -> AutomationInspectionResult {
		let request = AutomationInspectionRequest(
			targetID: loaded.tab.id.rawValue,
			expectedRevision: revision,
			maximumNodes: maximumNodes,
			frameID: frameID,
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
			timeout: .seconds(30)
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

	@Test
	internal func aLabelWrappedFileInputIsNamedByTheLabelsVisibleWords() async throws {
		let loaded = try await loaded("/labels")
		defer { loaded.server.stop() }

		for (formValues, bounds) in [(false, false), (true, false), (false, true), (true, true)] {
			let nodes = try await inspect(loaded, formValues: formValues, bounds: bounds).snapshot.nodes
			let files = try #require(nodes.first { $0.name == "Paste, drop, or click to add files" })
			#expect(files.reference != nil)
			#expect(files.value == nil)
			#expect(!nodes.contains { $0.name?.contains("Hidden words") == true })
			#expect(nodes.first { $0.name == "Title" }?.reference != nil)
			#expect(nodes.first { $0.name == "Billing" }?.reference != nil)
			#expect(nodes.first { $0.name == "Comment" }?.reference != nil)
			if formValues { #expect(nodes.first { $0.name == "Title" }?.value == "Draft") }
		}
	}

	@Test
	internal func theLargestWindowOfALargePageReturnsAPageAndTheRestByWindowStart() async throws {
		let loaded = try await loaded("/large")
		defer { loaded.server.stop() }

		var start = 0
		var nodes: [PageInspectionNode] = []
		var total = 0
		repeat {
			let result = try await inspect(loaded, formValues: true, bounds: true, maximumNodes: 512, windowStart: start)
			#expect(!result.snapshot.nodes.isEmpty)
			nodes += result.snapshot.nodes
			total = result.snapshot.totalNodes
			start = result.snapshot.windowStart + result.snapshot.nodes.count
		} while start < total
		#expect(total > 512)
		#expect(nodes.map(\.index) == Array(0 ..< total))
		#expect(nodes.first { $0.name == "Row 399" }?.value == "Value 399 with some words")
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
	internal func dragDropsADraggableOntoItsDestination() async throws {
		let loaded = try await loaded("/drag")
		defer { loaded.server.stop() }

		let result = try await inspect(loaded)
		let drag = await loaded.clients.interaction.formAuthorized(
			.init(
				target: target(result, try reference(result, named: "Card")),
				kind: .drag,
				value: "",
				pointer: .init(destinationReference: try reference(result, named: "Done"), steps: 4)
			),
			result
		) { true }
		#expect(drag.disposition == .dispatched)
		#expect(drag.failure == nil)
		#expect(try await evaluate("document.title", on: loaded.page) == "dropped:card")
	}

	@Test
	internal func dragMovesAMouseDrivenHandleToAPoint() async throws {
		let loaded = try await loaded("/drag")
		defer { loaded.server.stop() }

		let result = try await inspect(loaded)
		let drag = await loaded.clients.interaction.formAuthorized(
			.init(
				target: target(result, try reference(result, named: "Handle")),
				kind: .drag,
				value: "",
				pointer: .init(destinationPoint: .init(x: 400, y: 300), steps: 3)
			),
			result
		) { true }
		#expect(drag.disposition == .dispatched)
		#expect(try await evaluate("document.getElementById('handle').dataset.moves", on: loaded.page) == "3")
		#expect(try await evaluate("document.getElementById('handle').dataset.up", on: loaded.page) == "400,300")
	}

	@Test
	internal func childFramesAreReadAndActedInByTheirFrameID() async throws {
		let loaded = try await loaded("/frames")
		defer { loaded.server.stop() }

		// Both frames have loaded once each tells Arx it exists.
		var main = try await inspect(loaded)
		for _ in 0 ..< 100 where main.snapshot.nodes.filter({ $0.frame != nil }).count < 2 {
			try await Task.sleep(for: .milliseconds(50))
			main = try await inspect(loaded)
		}
		let same = try #require(main.snapshot.nodes.first { $0.name == "Same" }?.frame)
		let other = try #require(main.snapshot.nodes.first { $0.name == "Other" }?.frame)
		#expect(same != other)
		#expect(same != main.snapshot.frameID)
		#expect(!main.snapshot.nodes.contains { $0.name == "Inside" })

		// A same-site frame.
		let inside = try await inspect(loaded, frameID: same)
		#expect(inside.snapshot.frameID == same)
		let click = await loaded.clients.interaction.clickAuthorized(
			target(inside, try reference(inside, named: "Inside")),
			inside
		) { true }
		#expect(click.disposition == .dispatched)
		try await waitFor { try await evaluate("document.title", on: loaded.page) == "same clicked" }

		// Another origin's frame.
		var elsewhere = try await inspect(loaded, frameID: other)
		let press = await loaded.clients.interaction.clickAuthorized(
			target(elsewhere, try reference(elsewhere, named: "Elsewhere")),
			elsewhere
		) { true }
		#expect(press.disposition == .dispatched)
		elsewhere = try await inspect(loaded, frameID: other)
		#expect(elsewhere.snapshot.nodes.contains { $0.name == "Pressed" })

		// The main frame's snapshot is still its own after the frames' reads, and a frame that
		// isn't there is stale.
		main = try await inspect(loaded)
		#expect(main.snapshot.nodes.contains { $0.name == "Same" })
		await #expect(throws: AutomationFailure.staleTarget) {
			_ = try await inspect(loaded, frameID: String(repeating: "0", count: 32))
		}
	}

	@Test
	internal func uploadHandsTheFilesToTheInputWithoutAPanel() async throws {
		let loaded = try await loaded("/upload")
		defer { loaded.server.stop() }
		let folder = FileManager.default.temporaryDirectory.appending(path: "arx-upload-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }
		let first = folder.appending(path: "notes.txt")
		let second = folder.appending(path: "more.txt")
		try Data("hello".utf8).write(to: first)
		try Data("world!".utf8).write(to: second)

		var result = try await inspect(loaded)
		let uploaded = await loaded.clients.interaction.formAuthorized(
			.init(
				target: target(result, try reference(result, named: "Attachments")),
				kind: .upload,
				value: "",
				values: [first.path, second.path]
			),
			result
		) { true }
		#expect(uploaded.disposition == .dispatched)
		#expect(uploaded.failure == nil)
		try await waitFor { try await evaluate("document.title", on: loaded.page) == "files:notes.txt=5,more.txt=6" }

		// One input takes one file, and a path that isn't there takes none.
		result = try await inspect(loaded)
		let tooMany = await loaded.clients.interaction.formAuthorized(
			.init(
				target: target(result, try reference(result, named: "Avatar")),
				kind: .upload,
				value: "",
				values: [first.path, second.path]
			),
			result
		) { true }
		#expect(tooMany.disposition == .notDispatched)
		#expect(tooMany.failure == .invalidValue)

		result = try await inspect(loaded)
		let missing = await loaded.clients.interaction.formAuthorized(
			.init(
				target: target(result, try reference(result, named: "Avatar")),
				kind: .upload,
				value: "",
				values: [folder.appending(path: "absent.png").path]
			),
			result
		) { true }
		#expect(missing.failure == .invalidValue)

		// Anything but a file input isn't uploaded to.
		result = try await inspect(loaded)
		let button = await loaded.clients.interaction.formAuthorized(
			.init(
				target: target(result, try reference(result, named: "Send")),
				kind: .upload,
				value: "",
				values: [first.path]
			),
			result
		) { true }
		#expect(button.failure == .unsupportedControl)
	}

	@Test
	internal func uploadAnswersTheChooserTheAgentsClickOpened() async throws {
		let loaded = try await loaded("/upload")
		defer { loaded.server.stop() }
		let file = FileManager.default.temporaryDirectory.appending(path: "arx-upload-\(UUID().uuidString).txt")
		try Data("abc".utf8).write(to: file)
		defer { try? FileManager.default.removeItem(at: file) }

		// A windowless page's chooser waits for the agent rather than a panel.
		_ = try await evaluate("(document.getElementById('avatar').click(), 'opened')", on: loaded.page)
		try await waitFor { loaded.page.fileChooser != nil }

		let result = try await inspect(loaded)
		let uploaded = await loaded.clients.interaction.formAuthorized(
			.init(
				target: target(result, try reference(result, named: "Avatar")),
				kind: .upload,
				value: "",
				values: [file.path]
			),
			result
		) { true }
		#expect(uploaded.disposition == .dispatched)
		try await waitFor { loaded.page.fileChooser == nil }
		try await waitFor { try await evaluate("document.title", on: loaded.page)?.hasPrefix("files:arx-upload-") == true }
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

	// MARK: - Pages with no window (DEV-866)

	private func captureRequest(
		_ loaded: Loaded,
		pageRegion: PageCaptureRegion? = nil
	) throws -> PageCaptureRequest {
		let snapshot = try #require(loaded.fixture.client.snapshot(loaded.tab.id))
		return .init(
			tabID: loaded.tab.id,
			revision: snapshot.revision,
			documentRevision: snapshot.documentRevision,
			ordinaryProfileID: profile,
			pageRegion: pageRegion
		)
	}

	/// The colour at the image's center.
	private func center(_ image: PageCaptureImage) throws -> NSColor {
		let bitmap = try #require(NSBitmapImageRep(data: image.png))
		return try #require(bitmap.colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.sRGB))
	}

	@Test
	internal func aViewportSizesTheWindowlessPageAndCapturesAtItsScale() async throws {
		let loaded = try await loaded("/stripes")
		defer { loaded.server.stop() }

		let viewport = PageViewport(width: 390, height: 844, scale: 3)
		let state = try await loaded.clients.capture.setViewport(loaded.tab.id, viewport)
		#expect(state == PageViewportState(viewport: viewport, input: .script))
		#expect(loaded.clients.capture.viewport(loaded.tab.id) == state)
		#expect(loaded.page.webView.frame.size == CGSize(width: 390, height: 844))
		#expect(loaded.clients.capture.viewportIsAvailable())
		#expect(loaded.clients.capture.pageRegionIsAvailable())

		// No offscreen needed: nobody sees the page.
		let frame = try await loaded.clients.capture.captureAuthorized(try captureRequest(loaded)) { true }
		try frame.validate()
		#expect(frame.viewportWidth == 390)
		#expect(frame.viewportHeight == 844)
		#expect(frame.deviceScale == 3)
		#expect(frame.image.width == 1_170)
		#expect(frame.image.height == 2_532)
		#expect(try center(frame.image).redComponent > 0.8)

		// Below the fold, without leaving the page scrolled.
		let below = PageCaptureRegion(x: 0, y: 1_200, width: 390, height: 300)
		let region = try await loaded.clients.capture.captureAuthorized(try captureRequest(loaded, pageRegion: below)) { true }
		try region.validate()
		#expect(region.image.width == 1_170)
		#expect(region.image.height == 900)
		let color = try center(region.image)
		#expect(color.greenComponent > 0.8 && color.redComponent < 0.2)
		#expect(try await evaluate("String(window.scrollY)", on: loaded.page) == "0")

		// A region larger than the viewport can't be drawn in one view.
		let tall = PageCaptureRegion(x: 0, y: 0, width: 390, height: 1_000)
		await #expect(throws: PageCaptureFailure.invalidRegion) {
			try await loaded.clients.capture.captureAuthorized(try captureRequest(loaded, pageRegion: tall)) { true }
		}

		// Ending it leaves the page as any other one out of sight.
		#expect(try await loaded.clients.capture.setViewport(loaded.tab.id, nil) == nil)
		#expect(loaded.clients.capture.viewport(loaded.tab.id) == nil)
		await #expect(throws: PageCaptureFailure.unsupportedRendering) {
			try await loaded.clients.capture.captureAuthorized(try captureRequest(loaded, pageRegion: below)) { true }
		}
	}

	@Test
	internal func webKitRefusesWhatItCantDoWithAViewport() async throws {
		let loaded = try await loaded("/stripes")
		defer { loaded.server.stop() }

		await #expect(throws: PageViewportFailure.unavailable) {
			try await loaded.clients.capture.setViewport(loaded.tab.id, .init(width: 390, height: 844, mobile: true))
		}
		await #expect(throws: PageViewportFailure.unavailable) {
			try await loaded.clients.capture.setViewport(loaded.tab.id, .init(width: 390, height: 844, visibility: .visible))
		}
		await #expect(throws: PageViewportFailure.invalidViewport) {
			try await loaded.clients.capture.setViewport(loaded.tab.id, .init(width: 20, height: 844))
		}
		// Another tab is Chromium's, and this fixture's Chromium has no viewports.
		await #expect(throws: PageViewportFailure.unavailable) {
			try await loaded.clients.capture.setViewport(.init(rawValue: UUID()), .init(width: 390, height: 844))
		}

		// A page in a window takes the window's size, and going into one ends its viewport.
		_ = try await loaded.clients.capture.setViewport(loaded.tab.id, .init(width: 390, height: 844))
		let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 400, height: 400), styleMask: [], backing: .buffered, defer: true)
		window.isReleasedWhenClosed = false
		window.contentView?.addSubview(loaded.page.webView)
		#expect(loaded.clients.capture.viewport(loaded.tab.id) == nil)
		await #expect(throws: PageViewportFailure.pageIsShown) {
			try await loaded.clients.capture.setViewport(loaded.tab.id, .init(width: 390, height: 844))
		}
		loaded.page.webView.removeFromSuperview()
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

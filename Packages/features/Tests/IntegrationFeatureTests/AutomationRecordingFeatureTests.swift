import BrowserAutomationClient
import BrowserCaptureClient
import BrowserCore
import CoreGraphics
import CustomDump
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature

/// DEV-870: `browser_record` records a granted tab to an MP4 and answers with a contact sheet.
@Suite(.dependencies, .serialized, .timeLimit(.minutes(1)))
@MainActor
internal struct AutomationRecordingFeatureTests {
	/// A tab that isn't shown records at a viewport: hidden for frame 0, visible from frame 1, and
	/// without one again after.
	@Test
	internal func aBackgroundTabRecordsFrameByFrameAtAViewportThatEndsAfter() async throws {
		let fixture = RecordingFixture()
		let viewport = PageViewport(width: 320, height: 100)
		await fixture.send(try fixture.request(viewport: viewport)).finish()

		guard case let .recording(result) = try #require(fixture.responses.first) else {
			Issue.record("The recording failed: \(fixture.responses)")
			return
		}
		expectNoDifference(result.frameCount, 30)
		expectNoDifference(result.distinctFrameCount, 30)
		expectNoDifference(result.ending, .completed)
		expectNoDifference(result.file?.name.hasSuffix(".mp4"), true)
		expectNoDifference(result.contactSheet.format, .jpeg)

		var hidden = viewport
		hidden.visibility = .hidden
		var visible = viewport
		visible.visibility = .visible
		expectNoDifference(fixture.viewports, [hidden, visible, nil])
		expectNoDifference(fixture.sources.map(\.timing), [.deterministic])
		expectNoDifference(fixture.placed.count, 1)
		#expect(fixture.store.automation.recordings.isEmpty)
		#expect(fixture.store.automation.pending.isEmpty)
		#expect(fixture.store.automation.presence[fixture.tab.id]?.isRecording == false)
		#expect(fixture.store.automation.activity.contains { $0.operation == "record.deterministic" })
	}

	@Test(arguments: ["grant", "audio", "askUnattended", "unavailable"])
	internal func refusedRecordingsNeverStart(reason: String) async throws {
		let fixture = RecordingFixture(recordingAllowed: reason != "grant")
		if reason == "askUnattended" { await fixture.store.send(.automation(.ui(.unattended))).finish() }
		if reason == "unavailable" { fixture.available = false }
		var request = try fixture.request()
		guard case var .record(record) = request.operation else { return }
		if reason == "audio" { record.audio = true }
		if reason == "askUnattended" { record.destination = .ask }
		request.operation = .record(record)
		await fixture.send(request).finish()

		let failure: AutomationFailure = switch reason {
		case "grant": .denied
		case "askUnattended": .userActionRequired
		default: .unsupported
		}
		expectNoDifference(fixture.responses, [.failure(failure)])
		expectNoDifference(fixture.sources, [])
		expectNoDifference(fixture.placed.count, 0)
	}

	/// Declining the folder keeps no file and says so.
	@Test
	internal func decliningTheFolderKeepsNoFile() async throws {
		let fixture = RecordingFixture()
		var request = try fixture.request()
		guard case var .record(record) = request.operation else { return }
		record.destination = .ask
		request.operation = .record(record)
		await fixture.send(request).finish()

		guard case let .recording(result) = try #require(fixture.responses.first) else {
			Issue.record("The recording failed: \(fixture.responses)")
			return
		}
		expectNoDifference(result.ending, .declined)
		expectNoDifference(result.file, nil)
		expectNoDifference(fixture.placed.count, 0)
	}

	@Test
	internal func theHeadlessFolderIsTakenOnlyUnattended() async throws {
		let fixture = RecordingFixture()
		let folder = URL(fileURLWithPath: "/tmp/arx-recordings")
		await fixture.store.send(.automation(.ui(.recordingsFolder(folder)))).finish()
		expectNoDifference(fixture.store.automation.recordingsFolder, nil)

		await fixture.store.send(.automation(.ui(.unattended))).finish()
		await fixture.store.send(.automation(.ui(.recordingsFolder(folder)))).finish()
		expectNoDifference(fixture.store.automation.recordingsFolder, folder)

		await fixture.send(try fixture.request()).finish()
		expectNoDifference(fixture.placed.map { $0.deletingLastPathComponent().path }, ["/tmp/arx-recordings"])
	}
}

@MainActor
private final class RecordingFixture {
	fileprivate let tab: BrowserCore.Tab
	fileprivate var store: StoreOf<BrowserAutomation>!
	fileprivate var snapshots: [BrowserCore.Tab.ID: BrowserSessionSnapshot]
	fileprivate var responses: [AutomationResult] = []
	fileprivate var available: Bool = true
	fileprivate var sources: [PageRecordingSource] = []
	fileprivate var viewports: [PageViewport?] = []
	fileprivate var placed: [URL] = []
	private var requests: [UUID: AutomationRequest] = [:]
	private var clients: [UUID: AutomationClient] = [:]

	fileprivate init(recordingAllowed: Bool = true) {
		let organization = IntegrationFeatureTests().fixture()
		let probe = AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id, id: UUID(70)))
		self.tab = organization.tabs.first { !probe.tabsOnScreen.contains($0.id) } ?? organization.tabs[1]
		self.snapshots = [
			tab.id: .init(
				navigation: .init(url: URL(string: "https://example.com/animation")),
				revision: 3,
				documentRevision: 8,
				isVisibleForCapture: false
			),
		]
		var client = AutomationClient(
			id: UUID(80),
			name: "Fixture",
			credentialDigest: String(repeating: "a", count: 64),
			scopes: [.profile(tab.profileID)],
			allowsRead: true,
			grantRevision: UUID(82)
		)
		client.allowsRecording = recordingAllowed
		var state = AppFeature.State(
			main: .init(organization: organization, spaceID: organization.spaces[0].id, id: UUID(70)),
			automation: .init(isEnabled: true, clients: [client])
		)
		state.automation.sessions[UUID(81)] = client.id
		self.store = Store(initialState: state) { BrowserAutomation() } withDependencies: { [weak self] dependencies in
			dependencies.uuid = .incrementing
			dependencies.date.now = Date(timeIntervalSince1970: 100)
			dependencies.browserEngine.snapshot = { self?.snapshots[$0] }
			dependencies.browserCapture.recordingIsAvailable = { self?.available == true }
			dependencies.browserCapture.viewportIsAvailable = { true }
			dependencies.browserCapture.setViewport = { _, viewport in
				self?.viewports.append(viewport)
				return viewport.map { .init(viewport: $0, input: .native) }
			}
			dependencies.browserCapture.startRecording = { source in
				self?.sources.append(source)
				return Self.session()
			}
			dependencies.pageCaptureExport.chooseVideoDestination = { _ in nil }
			dependencies.pageCaptureExport.placeVideo = { file, destination in
				try? FileManager.default.removeItem(at: file)
				await MainActor.run { self?.placed.append(destination) }
			}
			dependencies.automationControl.authorize = { id in
				guard let self else { return false }
				return self.store.state.automationCanExecute(id, snapshots: self.snapshots, now: Date(timeIntervalSince1970: 100))
			}
			dependencies.automationControl.respond = { id, result in
				guard let self, let request = self.requests[id] else { return }
				let current = self.store.automationPreferences.clients.first { $0.id == request.clientID }
				let failure = current == self.clients[id]
				? self.store.state.automationResponseValidation(request, result: result, snapshots: self.snapshots)
				: .denied
				self.responses.append(failure.map(AutomationResult.failure) ?? result)
			}
		}
	}

	/// An engine that sends a frame each time it's asked, a bar one step longer each time.
	private static func session() -> PageRecordingSession {
		let (events, continuation) = AsyncStream<PageRecordingEvent>.makeStream(bufferingPolicy: .unbounded)
		let index = FrameIndex()
		return .init(
			events: events,
			requestFrame: {
				continuation.yield(.frame(frame(bar: index.value * 5)))
				index.value += 1
			},
			stop: {
				continuation.yield(.ended(.stopped))
				continuation.finish()
			}
		)
	}

	/// A 160 × 50 point viewport at 2×: white, with a blue bar `bar` points wide.
	private static func frame(bar: Int) -> PageRecordingFrame {
		let context = CGContext(
			data: nil,
			width: 320,
			height: 100,
			bitsPerComponent: 8,
			bytesPerRow: 0,
			space: CGColorSpace(name: CGColorSpace.sRGB)!,
			bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		)!
		context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
		context.fill(CGRect(x: 0, y: 0, width: 320, height: 100))
		context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
		context.fill(CGRect(x: 0, y: 0, width: bar * 2, height: 100))
		let data = NSMutableData()
		let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
		CGImageDestinationAddImage(destination, context.makeImage()!, nil)
		CGImageDestinationFinalize(destination)
		return .init(
			image: data as Data,
			width: 320,
			height: 100,
			timestamp: .zero,
			viewportWidth: 160,
			viewportHeight: 50
		)
	}

	fileprivate func request(viewport: PageViewport? = nil) throws -> AutomationRequest {
		let client = store.automationPreferences.clients[0]
		let item = try #require(AutomationInventoryBuilder.items(
			client: client,
			organization: store.workspace,
			snapshots: snapshots
		).first { $0.id == tab.id.rawValue })
		return .init(
			id: UUID(84),
			clientID: client.id,
			sessionID: UUID(81),
			operation: .record(.init(
				targetID: item.id,
				expectedRevision: item.revision,
				viewport: viewport,
				framesPerSecond: 60,
				duration: 0.5,
				timing: .deterministic
			))
		)
	}

	fileprivate func send(_ request: AutomationRequest) -> StoreTask {
		requests[request.id] = request
		clients[request.id] = store.automationPreferences.clients.first { $0.id == request.clientID }
		return store.send(.automation(.event(.host(.request(request)))))
	}
}

@MainActor
private final class FrameIndex {
	var value: Int = 0
}

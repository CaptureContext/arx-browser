@testable import AppFeature
import BrowserCore
import CustomDump
import Foundation
import Testing
import _ComposableArchitecture
import _TestSupport

/// Profiles as sandboxes for permission presets (DEV-1428), as invariants over every operation
/// an agent can send: a client given everything by hand reaches Personal, with no preset of its
/// own, and Work, whose own preset is Read only. Nothing beyond reading is allowed in Work, and
/// nothing in Personal is refused because of Work.
@Suite(.dependencies, .timeLimit(.minutes(10)))
@MainActor
internal struct AutomationProfileIsolationTests {
	private static let reading: Set<AutomationCapability> = AutomationPreset.readOnly.capabilities(developerMode: false)

	private struct Place {
		var profile: Profile.ID
		var space: Space.ID
		var tab: BrowserCore.Tab.ID

		/// A Peek or Little Arx an agent hosts there.
		var presentation: UUID
	}

	private let personal: Place
	private let work: Place = .init(
		profile: .init(rawValue: UUID(90)),
		space: .init(rawValue: UUID(91)),
		tab: .init(rawValue: UUID(92)),
		presentation: UUID(93)
	)
	private let organization: BrowserOrganization

	internal init() {
		var organization = IntegrationFeatureTests().fixture()
		organization.profiles.append(.init(id: work.profile, name: "Work"))
		organization.spaces.append(.init(id: work.space, profileID: work.profile, name: "Office", unpinnedTabs: [work.tab]))
		organization.tabs.append(.init(
			id: work.tab,
			profileID: work.profile,
			restoration: .init(title: "Work page", url: URL(string: "https://capturecontext.dev/work")!)
		))
		self.organization = organization
		let space = organization.spaces[0]
		self.personal = .init(profile: space.profileID, space: space.id, tab: space.unpinnedTabs[0], presentation: UUID(94))
	}

	// MARK: - Invariants

	/// Every operation, aimed at Work, gets no more than Read only allows, and asks as Read only
	/// does; aimed at Personal, it holds everything the client was given.
	@Test
	internal func everyOperationIsJudgedByItsOwnProfilesPresetAlone() throws {
		let state = state(workPreset: .readOnly)
		let client = state.automationPreferences.clients[0]
		for (name, operation) in operations(at: work, with: work) {
			let seen = try #require(state.automationClient(for: request(operation)), "\(name)")
			#expect(seen.capabilities.isSubset(of: Self.reading), "\(name) in Work holds \(seen.capabilities)")
			let failure = validation(operation, in: state)
			if operation.requiredCapabilities.isSubset(of: Self.reading) {
				#expect(failure != .deniedByProfile, "\(name) reads in Work and was refused")
			} else {
				#expect(failure == .deniedByProfile, "\(name) changes Work and got \(String(describing: failure))")
			}
		}
		for (name, operation) in operations(at: personal, with: personal) {
			let seen = try #require(state.automationClient(for: request(operation)), "\(name)")

			// Creating a profile names none that exists: app-wide, so every reached profile decides.
			if case let .command(command) = operation, command.action == .createProfile {
				#expect(seen.capabilities.isSubset(of: Self.reading), "\(name) is app-wide")
				continue
			}
			expectNoDifference(seen.capabilities, client.capabilities, "\(name) in Personal")
			expectNoDifference(seen.approvalPolicy, client.approvalPolicy, "\(name) in Personal")
			#expect(validation(operation, in: state) != .deniedByProfile, "\(name) in Personal was refused because of Work")
		}
	}

	/// An operation that names Personal and Work at once, in any field, needs both, and so does
	/// one that names Personal and an item no profile holds.
	@Test
	internal func anOperationThatAlsoNamesAnotherProfileOrNoneNeedsTheMostCareful() throws {
		let state = state(workPreset: .readOnly)
		let unplaced = Place(profile: work.profile, space: .init(rawValue: UUID(999)), tab: .init(rawValue: UUID(998)), presentation: UUID(997))
		for other in [work, unplaced] {
			for (name, operation) in operations(at: personal, with: other) where operation.namesSecondPlace {
				let seen = try #require(state.automationClient(for: request(operation)), "\(name)")
				#expect(seen.capabilities.isSubset(of: Self.reading), "\(name) with \(other.space) holds \(seen.capabilities)")
			}
		}
	}

	/// With Work's own preset on Ask first, every change aimed at Work asks, whatever the client's
	/// own "never ask".
	@Test
	internal func everyChangeInAnAskFirstProfileAsks() throws {
		let state = state(workPreset: .askFirst)
		for (name, operation) in operations(at: work, with: work) {
			let seen = try #require(state.automationClient(for: request(operation)), "\(name)")
			expectNoDifference(seen.approvalPolicy, .alwaysAsk, "\(name) in Work")
		}
	}

	/// Every ID an operation carries that names an item is one the resolver places in a profile:
	/// a field added later that names a tab, space or presentation fails here until
	/// `AutomationOperation.namedItemIDs` covers it.
	@Test
	internal func everyItemAnOperationNamesDecidesItsProfiles() {
		for (name, operation) in operations(at: personal, with: work) {
			if case let .command(command) = operation, command.action == .createProfile { continue }

			let carried = Set(Self.uuids(in: operation)).subtracting(Self.notItems(operation))
			let named = Set(operation.namedItemIDs)
			#expect(carried.isSubset(of: named), "\(name) carries \(carried.subtracting(named)) that decide no profile")
		}
	}

	/// A request that names an item no profile holds, and arrived with no binding, is in every
	/// profile the client reaches; one that arrived bound keeps its binding instead.
	@Test
	internal func anUnplacedItemNeverNarrowsTheProfiles() {
		var state = state(workPreset: .readOnly)
		let stale = AutomationRequest(
			id: UUID(500),
			clientID: UUID(101),
			sessionID: UUID(300),
			operation: .command(.init(
				operationID: UUID(501),
				action: .moveTab,
				targetID: personal.tab.rawValue,
				expectedRevision: "",
				destinationID: UUID(999)
			))
		)
		expectNoDifference(state.automationProfiles(of: stale), [personal.profile, work.profile])
		state.bindAutomationProfiles(of: stale)
		expectNoDifference(state.automationProfiles(of: stale), [personal.profile, work.profile])
	}

	/// History is listed per profile: Work's Read only leaves its pages out, Personal's are there.
	/// A space moved to another profile after a request arrived keeps the request in both.
	@Test
	internal func listsAndMovedSpacesFollowEachProfile() {
		var state = state(workPreset: .readOnly)
		state.history.snapshots = [
			personal.profile: .init(profileID: personal.profile, entries: [
				.init(id: UUID(1010), url: URL(string: "https://capturecontext.dev/home")!, title: "Home", lastVisited: Date(timeIntervalSince1970: 100)),
			]),
			work.profile: .init(profileID: work.profile, entries: [
				.init(id: UUID(1011), url: URL(string: "https://capturecontext.dev/work")!, title: "Work", lastVisited: Date(timeIntervalSince1970: 200)),
			]),
		]
		let list = request(.data(.init(kind: .history)))
		let client = state.automationClient(for: list)
		let items = client.map { state.automationDataItems(.history, client: $0) } ?? []
		expectNoDifference(items.map(\.title), ["Home"])

		let rename = request(.command(.init(operationID: UUID(), action: .renameSpace, targetID: personal.space.rawValue, expectedRevision: "", name: "New")))
		state.bindAutomationProfiles(of: rename)
		state.workspace.spaces[id: personal.space] = .init(id: personal.space, profileID: work.profile, name: "Moved")
		expectNoDifference(state.automationProfiles(of: rename), [personal.profile, work.profile])
	}

	/// Air Traffic Control is app-wide: testing a route from a space in Personal still needs every
	/// reached profile, as reading the rules does. So does a batch with an app-wide step.
	@Test
	internal func appWideReadsAndBatchStepsNeedEveryReachedProfile() throws {
		let state = state(workPreset: .readOnly)
		let route = request(.settings(.init(.testRoute(URL(string: "https://capturecontext.dev")!, sourceSpaceID: personal.space.rawValue))))
		let routing = try #require(state.automationClient(for: route))
		#expect(!routing.capabilities.contains(.browserAdmin))

		let create = AutomationOperation.command(.init(
			operationID: UUID(),
			action: .createProfile,
			targetID: personal.profile.rawValue,
			expectedRevision: "",
			name: "New"
		))
		let rename = AutomationOperation.command(.init(
			operationID: UUID(),
			action: .renameSpace,
			targetID: personal.space.rawValue,
			expectedRevision: "",
			name: "New"
		))
		let batch = request(.batch(.init(batchID: UUID(), steps: [create, rename])))
		let batched = try #require(state.automationClient(for: batch))
		#expect(batched.capabilities.isSubset(of: Self.reading))
	}

	// MARK: - Catalogue

	/// One of every operation, its items at `place`, and every second item it can name (a
	/// destination, a source tab, split tabs, a presentation) at `other`.
	private func operations(
		at place: Place,
		with other: Place
	) -> [(String, AutomationOperation)] {
		let tab = place.tab.rawValue
		let revision = String(repeating: "a", count: 64)
		let click = AutomationClickRequest(operationID: UUID(), targetID: tab, expectedRevision: revision, snapshotID: "s", reference: "r")
		var list: [(String, AutomationOperation)] = AutomationCommand.Action.allCases.map { action in
			let target = action == .createProfile ? place.profile.rawValue : place.space.rawValue
			return ("command.\(action.rawValue)", .command(.init(
				operationID: UUID(),
				action: action,
				targetID: target,
				expectedRevision: revision,
				destinationID: other.space.rawValue,
				url: URL(string: "https://capturecontext.dev"),
				name: "Name",
				sourceTabID: other.tab.rawValue,
				presentationID: other.presentation,
				splitTabs: [.init(id: other.tab.rawValue, revision: revision)]
			)))
		}
		list += AutomationCommand.Action.allCases.map { action in
			("tab.command.\(action.rawValue)", .command(.init(
				operationID: UUID(),
				action: action,
				targetID: action == .createProfile ? place.profile.rawValue : tab,
				expectedRevision: revision
			)))
		}
		list += [
			("capture", .capture(.init(targetID: tab, expectedRevision: revision, mode: .viewport))),
			("inspect", .inspect(.init(targetID: tab, expectedRevision: revision))),
			("click", .click(click)),
			("wait", .wait(.init(targetID: tab, expectedRevision: revision))),
			("scroll", .scroll(.init(target: click, axis: .vertical, deltaCSSPixels: 10))),
			("signIn.begin", .signIn(.init(operationID: UUID(), action: .begin, targetID: tab, expectedRevision: revision, origin: "https://capturecontext.dev"))),
			("load", .load(.init(targetID: tab, expectedRevision: revision))),
			("passwordSignIn", .passwordSignIn(.init(operationID: UUID(), targetID: tab, expectedRevision: revision, origin: "https://capturecontext.dev"))),
			("settings.read", .settings(.init(.read(.preferences, profileID: place.profile.rawValue)))),
			("settings.installExtension", .settings(.init(.change(.init(
				operationID: UUID(),
				expectedRevision: revision,
				edit: .installExtension(profileID: place.profile.rawValue, extensionID: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
			))))),
		]
		list += AutomationFormRequest.Kind.allCases.map { kind in
			("form.\(kind.rawValue)", .form(.init(target: click, kind: kind, value: "x")))
		}
		list += AutomationPDFRequest.Kind.allCases.map { kind in
			("pdf.\(kind.rawValue)", .pdf(.init(targetID: tab, expectedRevision: revision, kind: kind)))
		}
		list += [("findInPage", .findInPage(.init(targetID: tab, expectedRevision: revision, text: "x")))]
		list += AutomationDialogRequest.Action.allCases.map { action in
			("dialog.\(action.rawValue)", .dialog(.init(action: action, targetID: tab, expectedRevision: revision, operationID: UUID())))
		}
		list += AutomationMediaRequest.Action.allCases.filter { $0 != .list }.map { action in
			("media.\(action.rawValue)", .media(.init(action: action, targetID: tab, expectedRevision: revision, operationID: UUID())))
		}
		list += [("script", .script(.init(operationID: UUID(), targetID: tab, expectedRevision: revision, script: "1")))]
		list += AutomationLogRequest.Action.allCases.map { action in
			("logs.\(action.rawValue)", .logs(.init(action: action, targetID: tab, expectedRevision: revision)))
		}

		// A batch is in every profile its steps are.
		let steps = list.filter { $0.1.isBatchable }.prefix(4).map(\.1)
		list.append(("batch", .batch(.init(batchID: UUID(), steps: Array(steps)))))
		return list
	}

	/// IDs an operation carries that name no item: its own operation and batch IDs.
	private static func notItems(_ operation: AutomationOperation) -> [UUID] {
		switch operation {
		case let .command(command): [command.operationID]
		case let .click(request): [request.operationID]
		case let .form(request): [request.target.operationID]
		case let .scroll(request): [request.target.operationID]
		case let .signIn(request): [request.operationID]
		case let .passwordSignIn(request): [request.operationID]
		case let .dialog(request): request.operationID.map { [$0] } ?? []
		case let .media(request): request.operationID.map { [$0] } ?? []
		case let .script(request): [request.operationID]
		case let .settings(request): request.change.map { [$0.operationID] } ?? []
		case let .batch(plan): [plan.batchID] + plan.steps.flatMap(notItems)
		default: []
		}
	}

	/// Every UUID inside a value, found by reflection.
	private static func uuids(in value: Any) -> [UUID] {
		if let uuid = value as? UUID { return [uuid] }
		return Mirror(reflecting: value).children.flatMap { uuids(in: $0.value) }
	}

	// MARK: - Fixture

	private func state(workPreset: AutomationPreset) -> AppFeature.State {
		let client = AutomationClient(
			id: UUID(101),
			name: "Agent",
			credentialDigest: String(repeating: "a", count: 64),
			scopes: [.profile(personal.profile), .profile(work.profile)],
			capabilities: Set(AutomationCapability.allCases),
			approvalPolicy: .never,
			grantRevision: UUID(201)
		)
		var state = AppFeature.State(
			main: .init(organization: organization, spaceID: organization.spaces[0].id),
			automation: .init(isEnabled: true, clients: [client], preset: .full)
		)
		state.automationPreferences.setPresetOverride(workPreset, for: work.profile)
		state.automation.sessions[UUID(300)] = client.id

		// A Little Arx the client hosts in each profile, which a command names by presentation.
		for place in [personal, work] {
			state.automation.hostHandles[place.presentation] = .init(
				id: place.presentation,
				clientID: client.id,
				sessionID: UUID(300),
				grantRevision: client.grantRevision,
				expiresAt: Date(timeIntervalSince1970: 1_000),
				kind: .littleArx,
				hostID: UUID(),
				tabID: place.tab,
				profileID: place.profile,
				targetID: place.space.rawValue,
				source: nil
			)
		}
		return state
	}

	private func request(_ operation: AutomationOperation) -> AutomationRequest {
		.init(id: UUID(), clientID: UUID(101), sessionID: UUID(300), operation: operation)
	}

	private func validation(
		_ operation: AutomationOperation,
		in state: AppFeature.State
	) -> AutomationFailure? {
		state.automationValidation(
			.init(request: request(operation), grantRevision: UUID(201)),
			snapshots: [:],
			now: Date(timeIntervalSince1970: 100)
		)
	}
}

extension AutomationOperation {
	/// Whether the catalogue gave this operation a second item to name.
	fileprivate var namesSecondPlace: Bool {
		guard case let .command(command) = self else { return false }
		return command.destinationID != nil && command.action != .createProfile
	}

	fileprivate var isBatchable: Bool {
		switch self {
		case .command, .click, .form, .scroll: true
		default: false
		}
	}
}

@testable import AppUI
import BrowserCore
import Foundation
import Testing

/// Air Traffic Control picks a window first, then a space for a main window, or a profile and one
/// of its spaces for Little Arx (5 Dec): what each list offers, and what each choice saves.
@MainActor
internal struct RoutingDestinationPickerTests {
	private static func id(_ number: Int) -> UUID {
		UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!
	}

	private let work: Profile = .init(id: .init(rawValue: Self.id(1)), name: "Work")
	private let home: Profile = .init(id: .init(rawValue: Self.id(2)), name: "Home")
	private let mail: Space.ID = .init(rawValue: Self.id(3))
	private let code: Space.ID = .init(rawValue: Self.id(4))
	private let shops: Space.ID = .init(rawValue: Self.id(5))

	private var organization: BrowserOrganization {
		.init(
			profiles: [work, home],
			spaces: [
				.init(id: mail, profileID: work.id, name: "Mail"),
				.init(id: code, profileID: work.id, name: "Code"),
				.init(id: shops, profileID: home.id, name: "Shops"),
			]
		)
	}

	private func choices(_ scope: RoutingDestination.Scope, _ mode: RoutingWindowMode) -> RoutingDestinationChoices {
		.init(organization: organization, destination: .init(scope: scope, mode: mode))
	}

	/// A main window lists Most Recent Space, Ask for a Destination and every space, and each of
	/// them can be chosen.
	@Test
	internal func aMainWindowListsEverySpace() {
		let picker = choices(.currentSpace, .mainBrowser)
		#expect(picker.spaceOptions.map(\.id) == [.recent, .ask, .space(mail), .space(code), .space(shops)])
		#expect(picker.space(.space(shops)) == .init(scope: .space(shops), mode: .mainBrowser))
		#expect(picker.space(.ask) == .init(scope: .ask, mode: .mainBrowser))
		#expect(choices(.space(code), .mainBrowser).space(.recent) == .init(scope: .currentSpace, mode: .mainBrowser))
	}

	/// Little Arx lists Ask for a Destination, Most Recent Profile and the profiles, then the chosen
	/// profile's spaces with no Ask of their own (DEV-1523).
	@Test
	internal func littleArxListsTheProfilesThenItsSpaces() {
		let picker = choices(.profile(home.id), .littleArx)
		#expect(picker.profileOptions.map(\.id) == [.ask, .recent, .profile(work.id), .profile(home.id)])
		#expect(picker.profile == .profile(home.id))
		#expect(picker.showsSpace)
		#expect(picker.space == .recent)
		#expect(picker.spaceOptions.map(\.id) == [.recent, .space(shops)])

		// With Most Recent Profile, every space, and no Ask.
		let recent = choices(.currentSpace, .littleArx)
		#expect(recent.profile == .recent)
		#expect(recent.showsSpace)
		#expect(recent.spaceOptions.map(\.id) == [.recent, .space(mail), .space(code), .space(shops)])
	}

	/// Max (DEV-1523): while Little Arx's profile asks, its space menu hides; a main window still
	/// asks in its space menu.
	@Test
	internal func askingHidesLittleArxsSpaceMenu() {
		let asking = choices(.ask, .littleArx)
		#expect(asking.profile == .ask)
		#expect(!asking.showsSpace)
		#expect(choices(.ask, .mainBrowser).showsSpace)
		#expect(choices(.ask, .mainBrowser).space == .ask)
	}

	/// A profile's Most Recent Space opens in that profile; another profile drops a space that
	/// isn't its own; Most Recent Profile opens in the most recent space; Ask for a Destination asks.
	@Test
	internal func littleArxProfileAndSpaceChoices() {
		#expect(choices(.profile(home.id), .littleArx).space(.recent) == .init(scope: .profile(home.id), mode: .littleArx))
		#expect(choices(.space(mail), .littleArx).profile(.profile(work.id)) == .init(scope: .space(mail), mode: .littleArx))
		#expect(choices(.space(mail), .littleArx).profile(.profile(home.id)) == .init(scope: .profile(home.id), mode: .littleArx))
		#expect(choices(.space(mail), .littleArx).profile(.recent) == .init(scope: .currentSpace, mode: .littleArx))
		#expect(choices(.space(mail), .littleArx).profile(.ask) == .init(scope: .ask, mode: .littleArx))
		#expect(choices(.ask, .littleArx).profile(.recent) == .init(scope: .currentSpace, mode: .littleArx))
		#expect(choices(.ask, .littleArx).profile(.profile(work.id)) == .init(scope: .profile(work.id), mode: .littleArx))
	}

	/// Changing the window keeps where the route opens, and a main window keeps a profile's Most
	/// Recent Space saved before as a choice of its own.
	@Test
	internal func theWindowKeepsTheSpace() {
		#expect(choices(.space(code), .mainBrowser).window(.littleArx) == .init(scope: .space(code), mode: .littleArx))
		let picker = choices(.profile(work.id), .mainBrowser)
		#expect(picker.space == .profileRecent(work.id))
		#expect(picker.spaceOptions.map(\.id).contains(.profileRecent(work.id)))
		#expect(choices(.profile(work.id), .littleArx).spaceOptions.map(\.id).contains(.profileRecent(work.id)) == false)
	}
}

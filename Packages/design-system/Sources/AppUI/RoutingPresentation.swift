import BrowserCore
import SwiftUI

extension RoutingWindowMode {
	public var routingTitle: String {
		switch self {
		case .mainBrowser: String.localized(.appUI.routing.mainBrowser)
		case .littleArx: String.localized(.appUI.routing.littleArx)
		}
	}
}

extension RoutingDestination {
	public func routingTitle(in organization: BrowserOrganization) -> String {
		guard scope != .ask else { return scope.routingTitle(in: organization) }
		return String.localized(.appUI.routing.destinationTitle(scope.routingTitle(in: organization), mode.routingTitle))
	}
}

public func routingErrorMessage(_ error: URLRoutingError) -> String {
	switch error {
	case .invalidDefinition: String.localized(.appUI.routing.invalidDefinition)
	case .unsupportedURL: String.localized(.appUI.routing.unsupportedURL)
	case .missingDestination: String.localized(.appUI.routing.chooseDestination)
	case .missingProfile: String.localized(.appUI.routing.missingProfile)
	case .missingSpace: String.localized(.appUI.routing.missingSpace)
	}
}

/// A destination in full, for a link waiting in Incoming Links: the most recent space, or a
/// profile's most recent space or one of its spaces, each in a main window or Little Arx.
public struct RoutingDestinationMenu: View {
	public let organization: BrowserOrganization
	public let destination: RoutingDestination?
	public let onSelect: (RoutingDestination) -> Void

	public init(
		organization: BrowserOrganization,
		destination: RoutingDestination? = nil,
		onSelect: @escaping (RoutingDestination) -> Void
	) {
		self.organization = organization
		self.destination = destination
		self.onSelect = onSelect
	}

	public var body: some View {
		let title: String = destination.flatMap { $0.scope == .ask ? nil : $0.routingTitle(in: organization) }
		?? String.localized(.appUI.routing.chooseDestination)

		Menu(title) {
			destinationModes(String.localized(.appUI.routing.currentSpace), scope: .currentSpace)
			Divider()
			ForEach(organization.profiles) { profile in
				Menu(profile.name) {
					destinationModes(String.localized(.appUI.routing.currentSpace), scope: .profile(profile.id))
					Divider()
					ForEach(organization.spaces.filter { $0.profileID == profile.id }) { space in
						destinationModes(space.name, scope: .space(space.id))
					}
				}
			}
		}
	}

	private func destinationModes(
		_ name: String,
		scope: RoutingDestination.Scope
	) -> some View {
		Menu(name) {
			ForEach(RoutingWindowMode.allCases, id: \.rawValue) { mode in
				Button(mode.routingTitle) { onSelect(.init(scope: scope, mode: mode)) }
			}
		}
	}
}

extension RoutingDestination.Scope {
	/// The space a route opens in, with its profile when it's a specific space.
	public func routingTitle(in organization: BrowserOrganization) -> String {
		switch self {
		case .currentSpace:
			return String.localized(.appUI.routing.currentSpace)

		case .ask:
			return String.localized(.appUI.routing.askEveryTime)

		case let .profile(id):
			let profile = organization.profiles[id: id]?.name ?? String.localized(.appUI.routing.missingProfile)
			return String.localized(.appUI.routing.spaceOfProfile(String.localized(.appUI.routing.currentSpace), profile))

		case let .space(id):
			guard let space = organization.spaces[id: id]
			else { return String.localized(.appUI.routing.missingSpace) }

			let profile = organization.profiles[id: space.profileID]?.name ?? ""
			return organization.profiles.count > 1
			? String.localized(.appUI.routing.spaceOfProfile(space.name, profile))
			: space.name
		}
	}
}

/// Where a route opens, window first: a main window or Little Arx. A main window then takes a
/// space, the most recent one or Ask for a Destination. Little Arx takes Ask for a Destination, the
/// most recent profile or a profile, and then, unless it asks, one of that profile's spaces or its
/// most recent space (DEV-1523, Max: Ask is the profile's choice, so the space has no Ask of its
/// own).
///
/// Each choice is Arx's dropdown, one flat list: a system menu nesting spaces under profiles
/// inside a route's row let only its first item be chosen (5 Dec).
public struct RoutingDestinationPicker: View {
	public let organization: BrowserOrganization
	public let destination: RoutingDestination
	public let onSelect: (RoutingDestination) -> Void

	public init(
		organization: BrowserOrganization,
		destination: RoutingDestination,
		onSelect: @escaping (RoutingDestination) -> Void
	) {
		self.organization = organization
		self.destination = destination
		self.onSelect = onSelect
	}

	public var body: some View {
		let choices = RoutingDestinationChoices(organization: organization, destination: destination)
		HStack(spacing: 8) {
			ArxDropdown(
				String.localized(.appUI.routing.openIn),
				selection: Binding(get: { destination.mode }, set: { onSelect(choices.window($0)) }),
				options: RoutingWindowMode.allCases.map { .init(id: $0, title: $0.routingTitle, symbol: $0.routingSymbol) }
			)
			.fixedSize()
			if destination.mode == .littleArx {
				ArxDropdown(
					String.localized(.appUI.routing.profile),
					selection: Binding(get: { choices.profile }, set: { onSelect(choices.profile($0)) }),
					options: choices.profileOptions
				)
				.fixedSize()
			}
			if choices.showsSpace {
				ArxDropdown(
					String.localized(.appUI.routing.space),
					selection: Binding(get: { choices.space }, set: { onSelect(choices.space($0)) }),
					options: choices.spaceOptions
				)
				.fixedSize()
			}
		}
	}
}

extension RoutingWindowMode {
	internal var routingSymbol: String {
		switch self {
		case .mainBrowser: "macwindow"
		case .littleArx: "rectangle.inset.topright.filled"
		}
	}
}

/// What `RoutingDestinationPicker` lists and what each choice makes of the destination.
internal struct RoutingDestinationChoices {
	internal enum Profile: Hashable {
		/// Ask for a Destination: the Runway asks which profile (DEV-1523).
		case ask
		case recent
		case profile(BrowserCore.Profile.ID)
	}

	internal enum Space: Hashable {
		case recent
		case ask

		/// A profile's most recent space, kept for a main-window route saved with one.
		case profileRecent(BrowserCore.Profile.ID)
		case space(BrowserCore.Space.ID)
	}

	internal let organization: BrowserOrganization
	internal let destination: RoutingDestination

	/// The profile chosen: Ask, a space's own, or the one whose most recent space the route opens in.
	internal var profile: Profile {
		switch destination.scope {
		case .ask: .ask
		case .currentSpace: .recent
		case let .profile(id): .profile(id)
		case let .space(id): organization.spaces[id: id].map { .profile($0.profileID) } ?? .recent
		}
	}

	internal var space: Space {
		switch destination.scope {
		case .currentSpace: .recent
		case .ask: .ask
		case let .profile(id): destination.mode == .littleArx ? .recent : .profileRecent(id)
		case let .space(id): .space(id)
		}
	}

	/// Little Arx's space menu hides while the profile asks: the Runway picks the profile, and the
	/// link opens in its most recent space (DEV-1523).
	internal var showsSpace: Bool {
		destination.mode == .mainBrowser || profile != .ask
	}

	internal var profileOptions: [ArxSuggestion<Profile>] {
		[
			.init(id: .ask, title: String.localized(.appUI.routing.askEveryTime), symbol: "questionmark.circle"),
			.init(id: .recent, title: String.localized(.appUI.routing.mostRecentProfile), symbol: "clock.arrow.circlepath"),
		]
		+ organization.profiles.enumerated().map { index, profile in
			.init(id: .profile(profile.id), title: profile.name, symbol: "person.crop.circle", startsSection: index == 0)
		}
	}

	/// Most Recent Space, a main window's Ask for a Destination, then the spaces: in Little Arx only
	/// the chosen profile's; in a main window every space, named with its profile when there's more
	/// than one. Little Arx asks in its profile menu instead (DEV-1523).
	internal var spaceOptions: [ArxSuggestion<Space>] {
		var options: [ArxSuggestion<Space>] = [
			.init(id: .recent, title: String.localized(.appUI.routing.currentSpace), symbol: "clock.arrow.circlepath"),
		]
		if destination.mode == .mainBrowser {
			options.append(.init(id: .ask, title: String.localized(.appUI.routing.askEveryTime), symbol: "questionmark.circle"))
		}
		if case let .profileRecent(id) = space {
			options.append(.init(id: space, title: RoutingDestination.Scope.profile(id).routingTitle(in: organization), symbol: "clock.arrow.circlepath"))
		}
		let spaces: [BrowserCore.Space] = switch (destination.mode, profile) {
		case let (.littleArx, .profile(id)): Array(organization.spaces.filter { $0.profileID == id })
		default: Array(organization.spaces)
		}
		let named = destination.mode == .mainBrowser || profile == .recent
		options += spaces.enumerated().map { index, space in
			.init(
				id: .space(space.id),
				title: named ? RoutingDestination.Scope.space(space.id).routingTitle(in: organization) : space.name,
				symbol: "square.stack",
				startsSection: index == 0
			)
		}
		return options
	}

	/// Another window keeps where the route opens.
	internal func window(_ mode: RoutingWindowMode) -> RoutingDestination {
		.init(scope: destination.scope, mode: mode)
	}

	/// Ask for a Destination asks for the profile; a profile keeps the space when it's that
	/// profile's, else opens in its most recent space; Most Recent Profile opens in the most recent
	/// space.
	internal func profile(_ choice: Profile) -> RoutingDestination {
		switch choice {
		case .ask:
			return .init(scope: .ask, mode: destination.mode)

		case .recent:
			return .init(scope: .currentSpace, mode: destination.mode)

		case let .profile(id):
			if case let .space(spaceID) = destination.scope, organization.spaces[id: spaceID]?.profileID == id {
				return destination
			}
			return .init(scope: .profile(id), mode: destination.mode)
		}
	}

	/// Most Recent Space is the chosen profile's in Little Arx, any profile's in a main window.
	internal func space(_ choice: Space) -> RoutingDestination {
		let scope: RoutingDestination.Scope = switch choice {
		case .recent:
			if destination.mode == .littleArx, case let .profile(id) = profile { .profile(id) } else { .currentSpace }
		case .ask: .ask
		case let .profileRecent(id): .profile(id)
		case let .space(id): .space(id)
		}
		return .init(scope: scope, mode: destination.mode)
	}
}

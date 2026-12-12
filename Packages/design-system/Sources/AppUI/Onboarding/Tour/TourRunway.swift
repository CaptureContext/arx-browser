import BrowserCore
import SwiftUI

extension TourPractice.Profile {
	internal init?(id: BrowserCore.Profile.ID) {
		guard let sample = Self.allCases.first(where: { $0.option.id == id })
		else { return nil }

		self = sample
	}

	internal var option: RunwayOption {
		let id: BrowserCore.Profile.ID = .init(rawValue: TourSample.id(80 + UInt8(rawValue)))
		switch self {
		case .personal:
			return .init(
				id: id,
				name: String.localized(.appUI.profile.createPlaceholder),
				spaceName: String.localized(.appUI.settings.example.spaceName),
				spaceIcon: SpaceIcon.house.rawValue
			)
		case .work:
			return .init(
				id: id,
				name: String.localized(.appUI.settings.example.profileName),
				spaceName: String.localized(.appUI.onboarding.tour.tabs.studio),
				spaceIcon: SpaceIcon.briefcase.rawValue
			)
		case .incognito:
			return .init(
				id: id,
				name: String.localized(.appUI.routing.incognito),
				spaceName: String.localized(.appUI.routing.incognitoNote),
				isIncognito: true
			)
		}
	}
}

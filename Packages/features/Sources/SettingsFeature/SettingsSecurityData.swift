import AppUI
import BrowserEngineClient
import Foundation
import _ComposableArchitecture

extension BrowserSecurityComponent.Kind {
	internal var title: String {
		switch self {
		case .revocationList: String.localized(.appUI.developer.securityDataRevocationList)
		case .pkiMetadata: String.localized(.appUI.developer.securityDataCertificateTransparency)
		case .certificateErrorAssistant: String.localized(.appUI.developer.securityDataErrorAssistant)
		}
	}
}

extension BrowserSecurityComponent {
	internal var versionText: String {
		guard let version
		else { return String.localized(.appUI.developer.securityDataMissing) }
		guard let installed
		else { return String.localized(.appUI.developer.securityDataVersionOnly(version)) }

		return String.localized(
			.appUI.developer.securityDataVersion(version, installed.formatted(date: .abbreviated, time: .shortened))
		)
	}
}

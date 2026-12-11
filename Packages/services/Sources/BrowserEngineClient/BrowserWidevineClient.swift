import BrowserCore
import Foundation
import _Dependencies

/// A site's Widevine setting in a profile, or the profile's default (DEV-1519).
public enum BrowserWidevineSiteSetting: Equatable, Sendable {
	/// A site: its own setting is cleared. A profile's default: no site may use Widevine.
	case `default`
	case allow
	case block
}

/// Widevine in Chromium pages (DEV-1519), as Helium 0.23 ships it: Google's CDM, downloaded only
/// after the person chooses Widevine, and each profile's sites allowed one by one or all at once.
/// A page sees Widevine once its site is allowed and it loads again. Unavailable by default.
public struct BrowserWidevineClient: Sendable {
	/// Whether the engine has Widevine.
	public var isAvailable: @MainActor @Sendable () -> Bool

	/// Consents and waits for the CDM (true), or withdraws and removes it (false). True once the
	/// CDM is ready.
	public var setEnabled: @MainActor @Sendable (Bool) async -> Bool

	/// Sets a profile's setting for a site (an https URL), or its default with no URL. False when the
	/// profile isn't loaded yet.
	public var setSite: @MainActor @Sendable (Profile.ID, URL?, BrowserWidevineSiteSetting) -> Bool

	/// Clears every site's setting in a profile, leaving its default.
	public var clearSites: @MainActor @Sendable (Profile.ID) -> Bool

	public init(
		isAvailable: @escaping @MainActor @Sendable () -> Bool = { false },
		setEnabled: @escaping @MainActor @Sendable (Bool) async -> Bool = { _ in false },
		setSite: @escaping @MainActor @Sendable (Profile.ID, URL?, BrowserWidevineSiteSetting) -> Bool = { _, _, _ in false },
		clearSites: @escaping @MainActor @Sendable (Profile.ID) -> Bool = { _ in false }
	) {
		self.isAvailable = isAvailable
		self.setEnabled = setEnabled
		self.setSite = setSite
		self.clearSites = clearSites
	}
}

extension BrowserWidevineClient {
	/// The client while Widevine's feature flag is on (`ARX_WIDEVINE`, off by default), else one
	/// without Widevine.
	public func gatedByFeatureFlag(
		environment: [String: String] = ProcessInfo.processInfo.environment,
		defaults: UserDefaults = .standard
	) -> Self {
		guard FeatureFlag.widevine.isOn(environment: environment, defaults: defaults) else { return .init() }
		return self
	}
}

extension BrowserWidevineClient: DependencyKey {
	public static var liveValue: Self { .init() }
	public static var testValue: Self { .init() }
}

extension DependencyValues {
	public var widevine: BrowserWidevineClient {
		get { self[BrowserWidevineClient.self] }
		set { self[BrowserWidevineClient.self] = newValue }
	}
}

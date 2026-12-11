import Foundation

// DEV-1519: Widevine as Helium 0.23 ships it, exported outside the ABI table
// (`protected_media_bridge.h`). Google's CDM is downloaded only after consent, and each
// profile's sites decide which pages may use it.

internal typealias ChromiumWidevineIsAvailableFunction = @convention(c) () -> Bool
internal typealias ChromiumWidevineCallback = @convention(c) (UnsafeMutableRawPointer?, Bool) -> Void
internal typealias ChromiumSetWidevineEnabledFunction = @convention(c) (
	Bool,
	ChromiumWidevineCallback?,
	UnsafeMutableRawPointer?
) -> Bool
internal typealias ChromiumSetWidevineSiteFunction = @convention(c) (
	UnsafePointer<CChar>?,
	UnsafePointer<CChar>?,
	Int32
) -> Bool
internal typealias ChromiumClearWidevineSitesFunction = @convention(c) (UnsafePointer<CChar>?) -> Bool

/// The Widevine exports, all present or none.
internal struct ChromiumWidevineFunctions {
	internal var isAvailable: ChromiumWidevineIsAvailableFunction
	internal var setEnabled: ChromiumSetWidevineEnabledFunction
	internal var setSite: ChromiumSetWidevineSiteFunction
	internal var clearSites: ChromiumClearWidevineSitesFunction

	internal init(
		isAvailable: ChromiumWidevineIsAvailableFunction,
		setEnabled: ChromiumSetWidevineEnabledFunction,
		setSite: ChromiumSetWidevineSiteFunction,
		clearSites: ChromiumClearWidevineSitesFunction
	) {
		self.isAvailable = isAvailable
		self.setEnabled = setEnabled
		self.setSite = setSite
		self.clearSites = clearSites
	}

	internal static func load(_ handle: UnsafeMutableRawPointer) -> Self? {
		guard
			let isAvailable = dlsym(handle, "ArxEngineWidevineIsAvailable"),
			let setEnabled = dlsym(handle, "ArxEngineSetWidevineEnabled"),
			let setSite = dlsym(handle, "ArxEngineSetWidevineSite"),
			let clearSites = dlsym(handle, "ArxEngineClearWidevineSites")
		else { return nil }

		return .init(
			isAvailable: unsafeBitCast(isAvailable, to: ChromiumWidevineIsAvailableFunction.self),
			setEnabled: unsafeBitCast(setEnabled, to: ChromiumSetWidevineEnabledFunction.self),
			setSite: unsafeBitCast(setSite, to: ChromiumSetWidevineSiteFunction.self),
			clearSites: unsafeBitCast(clearSites, to: ChromiumClearWidevineSitesFunction.self)
		)
	}
}

/// A site's Widevine setting in a profile, or the profile's default (DEV-1519).
public enum ChromiumWidevineSiteSetting: Int32, Sendable {
	/// A site: its own setting is cleared. A profile's default: no site may use Widevine.
	case `default` = 0
	case allow = 1
	case block = 2
}

/// A consent call in flight: resumed once by the engine's callback.
private final class WidevineReply: @unchecked Sendable {
	internal let continuation: CheckedContinuation<Bool, Never>

	internal init(_ continuation: CheckedContinuation<Bool, Never>) {
		self.continuation = continuation
	}
}

extension ChromiumRuntime {
	/// Whether this engine has Widevine: the exports, and the component built in (DEV-1519). A
	/// signed Arx may still fail to load the CDM; see `.agents/research/widevine-helium-0.23.md`.
	public var supportsWidevine: Bool {
		guard let functions = optionalExports.widevine else { return false }
		return functions.isAvailable()
	}

	/// Gives the person's consent and waits for the CDM (`enabled`), or withdraws it and removes the
	/// CDM. True once the CDM is ready; false when it isn't, it's removed, or the engine has no
	/// Widevine.
	public func setWidevineEnabled(_ enabled: Bool) async -> Bool {
		guard state == .running, let functions = optionalExports.widevine else { return false }

		var started = false
		let ready = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
			let reply = Unmanaged.passRetained(WidevineReply(continuation))
			started = functions.setEnabled(
				enabled,
				{ context, ready in
					guard let context else { return }
					Unmanaged<WidevineReply>.fromOpaque(context).takeRetainedValue().continuation.resume(returning: ready)
				},
				reply.toOpaque()
			)
			if !started {
				reply.release()
				continuation.resume(returning: false)
			}
		}
		return started && ready
	}

	/// Sets a loaded ordinary profile's Widevine setting for `origin`'s site, or its default when
	/// `origin` is nil. False when the profile isn't loaded or the engine has no Widevine.
	@discardableResult
	public func setWidevineSite(
		_ setting: ChromiumWidevineSiteSetting,
		origin: URL?,
		profile: UUID?
	) -> Bool {
		guard state == .running, let functions = optionalExports.widevine else { return false }

		let key = profile?.uuidString.lowercased() ?? ""
		return key.withCString { key in
			guard let origin else { return functions.setSite(key, nil, setting.rawValue) }
			return origin.absoluteString.withCString { functions.setSite(key, $0, setting.rawValue) }
		}
	}

	/// Clears every site's Widevine setting in a loaded ordinary profile.
	@discardableResult
	public func clearWidevineSites(profile: UUID?) -> Bool {
		guard state == .running, let functions = optionalExports.widevine else { return false }

		return (profile?.uuidString.lowercased() ?? "").withCString { functions.clearSites($0) }
	}
}

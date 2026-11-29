import Foundation

/// The `ARX_TRANSLUCENT_CHROME` feature flag (DEV-1286), on by default, and how see-through the
/// browser window's chrome is:, the tint's intensity sets it, so a pale theme lets the
/// desktop through the sidebar and the window around the page, and a strong one is close to
/// solid. The page itself is never see-through.
public enum TranslucentChrome {
	public static let featureFlag: String = FeatureFlag.translucentChrome.name

	/// The opacity at intensity 0: none, so a tint without color adds nothing to the window and
	/// what shows is the system's blur of the desktop and the grain (25 Nov 2026). It was 0.7,
	/// which laid the tint's grey over the blur at every intensity.
	public static let minimumOpacity: Double = 0

	/// A private window's floor: it keeps its near-black layer over the blur, so it stays dark
	/// over any desktop.
	public static let privateMinimumOpacity: Double = 0.7

	/// The intensity from which the chrome is solid.
	public static let solidIntensity: Double = 0.6

	/// Up to the shipped tint's intensity (`ChromeTint.shipped`), the color layer comes in from nothing; from there it's
	/// as it always was, `kneeOpacity` there and solid at `solidIntensity`.
	public static let kneeIntensity: Double = 0.2
	public static let kneeOpacity: Double = 0.8

	/// Read through `FeatureFlag`: `0`, `false`, `no` or `off` turns it off; anything else, or
	/// nothing, leaves it on.
	public static func isEnabled(
		environment: [String: String] = ProcessInfo.processInfo.environment,
		defaults: UserDefaults = .standard
	) -> Bool {
		FeatureFlag.translucentChrome.isOn(environment: environment, defaults: defaults)
	}

	/// The flag as this launch read it. A window is made see-through or not when it opens, so its
	/// chrome reads the same value, and a change in Settings waits for a relaunch.
	public static let isEnabledForThisLaunch: Bool = isEnabled()

	/// The chrome's opacity: `minimum` at intensity 0, `kneeOpacity` at `kneeIntensity`, and
	/// solid at `solidIntensity` and past it, straight between. Solid with the feature flag off,
	/// and with Reduce Transparency or Increase Contrast on.
	public static func opacity(
		intensity: Double,
		isEnabled: Bool,
		reduceTransparency: Bool,
		increaseContrast: Bool,
		minimum: Double = minimumOpacity
	) -> Double {
		guard
			isEnabled,
			!reduceTransparency,
			!increaseContrast,
			intensity.isFinite
		else { return 1 }

		let intensity = min(max(intensity, 0), solidIntensity)
		let minimum = min(max(minimum, 0), 1)
		let knee = max(kneeOpacity, minimum)
		guard intensity > kneeIntensity else {
			return minimum + (knee - minimum) * intensity / kneeIntensity
		}
		return knee + (1 - knee) * (intensity - kneeIntensity) / (solidIntensity - kneeIntensity)
	}
}

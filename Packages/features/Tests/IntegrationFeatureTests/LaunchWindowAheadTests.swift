import Testing

@testable import AppFeature

/// The main window opens ahead of the engine for a person's launch and `make benchmark`'s, and
/// as it always did for the smokes and their fixtures.
internal struct LaunchWindowAheadTests {
	@Test(arguments: [
		([:], [], true),
		(["ARX_ENGINE_PROFILE": "/tmp/p", "ARX_SKIP_ONBOARDING": "1", "ARX_BENCHMARK_DRIVER": "1"], [], true),
		(["ARX_BENCHMARK_FIXTURE_HOSTS": "1"], [], true),
		(["ARX_ENGINE_SMOKE_TITLE": "Fixture"], [], false),
		(["ARX_ENGINE_SMOKE_MOCK_KEYCHAIN": "1"], [], false),
		(["ARX_SITE_ICONS_RESTART": "1"], [], false),
		(["ARX_WEBKIT_ZOOM_SMOKE": "1"], [], false),
		(["ARX_TAB_UNLOAD_FIRST_TITLE": "First"], [], false),
		(["ARX_EXTERNAL_CONSENT_FIXTURE_ROOT": "/tmp/f"], [], false),
		([:], ["Arx", "--arx-routing-smoke-root", "/tmp/r"], false),
		([:], ["Arx", "--arx-cloudkit-probe"], true),
	] as [([String: String], [String], Bool)])
	internal func opensAheadOnlyOutsideTheSmokes(
		environment: [String: String],
		arguments: [String],
		allowed: Bool
	) {
		#expect(LaunchWindowAhead.isAllowed(environment: environment, arguments: arguments) == allowed)
	}
}

import ChromiumBridge
import Foundation
import Testing

@testable import ChromiumEngine

/// The app's window ahead of the engine: `run(beforeProfiles:)` reaches the app once, before
/// `onReady`, through an export outside the ABI table; an engine without it never calls it.
@Suite(.serialized)
@MainActor
internal struct ChromiumBeforeProfilesTests {
	@Test
	internal func comesOnceBeforeReady() throws {
		let runtime = BeforeProfilesFixture.runtime(exports: true)
		var heard: [String] = []
		let result = try runtime.run(
			executable: URL(fileURLWithPath: "/Applications/Arx.app/Contents/MacOS/Arx"),
			profileDirectory: URL(fileURLWithPath: "/tmp/arx-before-profiles-test"),
			beforeProfiles: { heard.append("beforeProfiles") }
		) { _ in
			heard.append("ready")
		}
		#expect(result == 0)
		#expect(heard == ["beforeProfiles", "ready"])
	}

	@Test
	internal func anEngineThatStopsEarlierLeavesNoHandler() throws {
		let runtime = BeforeProfilesFixture.runtime(exports: true, reachesProfiles: false)
		var heard: [String] = []
		let result = try runtime.run(
			executable: URL(fileURLWithPath: "/Applications/Arx.app/Contents/MacOS/Arx"),
			profileDirectory: URL(fileURLWithPath: "/tmp/arx-before-profiles-test"),
			beforeProfiles: { heard.append("beforeProfiles") }
		) { _ in
			heard.append("ready")
		}
		#expect(result == 1)
		#expect(heard.isEmpty)
		#expect(BeforeProfilesFixture.handler == nil)
	}

	@Test
	internal func anOlderEngineOpensAtReadyOnly() throws {
		let runtime = BeforeProfilesFixture.runtime(exports: false)
		#expect(!runtime.supportsBeforeProfiles)
		var heard: [String] = []
		_ = try runtime.run(
			executable: URL(fileURLWithPath: "/Applications/Arx.app/Contents/MacOS/Arx"),
			profileDirectory: URL(fileURLWithPath: "/tmp/arx-before-profiles-test"),
			beforeProfiles: { heard.append("beforeProfiles") }
		) { _ in
			heard.append("ready")
		}
		#expect(heard == ["ready"])
	}
}

/// An engine whose `run` does what Chromium does: the handler from `PreProfileInit`, then
/// `ready` from `PostBrowserStart`.
@MainActor
private enum BeforeProfilesFixture {
	fileprivate static var handler: (@convention(c) (UnsafeMutableRawPointer?) -> Void)?
	fileprivate static var context: UnsafeMutableRawPointer?

	fileprivate static var reachesProfiles: Bool = true

	fileprivate static func runtime(
		exports: Bool,
		reachesProfiles: Bool = true
	) -> ChromiumRuntime {
		handler = nil
		context = nil
		Self.reachesProfiles = reachesProfiles
		var api = ArxEngineAPI()
		api.run = { _, _, callbacks in
			// A start that fails before profiles, as a second copy's does.
			guard MainActor.assumeIsolated({ BeforeProfilesFixture.reachesProfiles }) else { return 1 }

			MainActor.assumeIsolated {
				if let handler = BeforeProfilesFixture.handler {
					let context = BeforeProfilesFixture.context
					BeforeProfilesFixture.handler = nil
					handler(context)
				}
			}
			guard let callbacks else { return 1 }

			callbacks.pointee.ready?(callbacks.pointee.context)
			return 0
		}
		let runtime = ChromiumRuntime(api: api)
		if exports {
			runtime.optionalExports.setBeforeProfilesHandler = { handler, context in
				MainActor.assumeIsolated {
					BeforeProfilesFixture.handler = handler
					BeforeProfilesFixture.context = context
				}
			}
		}
		return runtime
	}
}

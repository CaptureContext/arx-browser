import AppKit
import ChromiumBridge
import Testing

@testable import ChromiumEngine

/// DEV-1539: the engine's exports for the hidden pages Arx keeps ready.
@Suite(.serialized)
@MainActor
internal struct ChromiumPageKeepTests {
	@Test
	internal func keepingAPageReachesTheEngine() throws {
		let fixture = KeepFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		#expect(fixture.runtime.supportsKeepingPages)
		#expect(fixture.runtime.keep(page, running: true, drawn: false))
		#expect(KeepFixture.calls == [.init(page: page.identifier, running: true, drawn: false)])

		KeepFixture.holdsFrame = true
		KeepFixture.hasPainted = true
		#expect(fixture.runtime.holdsFrame(page))
		#expect(fixture.runtime.hasPainted(page) == true)
	}

	@Test
	internal func anOlderEngineKeepsNothingAndCannotTellWhatPainted() throws {
		let fixture = KeepFixture(exports: false)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		#expect(!fixture.runtime.supportsKeepingPages)
		#expect(!fixture.runtime.keep(page, running: true, drawn: true))
		#expect(!fixture.runtime.holdsFrame(page))
		#expect(fixture.runtime.hasPainted(page) == nil)
	}

	@Test
	internal func aClosedPageIsNeverAskedFor() throws {
		let fixture = KeepFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()
		page.close()

		#expect(!fixture.runtime.keep(page, running: true, drawn: true))
		#expect(KeepFixture.calls.isEmpty)
	}
}

@MainActor
private final class KeepFixture {
	fileprivate struct Call: Equatable {
		var page: UInt64
		var running: Bool
		var drawn: Bool
	}

	fileprivate static var view: NSView = .init()
	fileprivate static var calls: [Call] = []
	fileprivate static var holdsFrame: Bool = false
	fileprivate static var hasPainted: Bool = false
	fileprivate let runtime: ChromiumRuntime

	fileprivate init(exports: Bool) {
		Self.calls = []
		Self.holdsFrame = false
		Self.hasPainted = false
		var api = ArxEngineAPI()
		api.create_page = { _, _ in 1 }
		api.page_view = { _ in
			let view = MainActor.assumeIsolated { KeepFixture.view }
			return Unmanaged.passUnretained(view).toOpaque()
		}
		api.destroy_page = { _ in }
		self.runtime = .init(api: api)
		if exports {
			runtime.optionalExports.pageKeep = .init(
				setKept: { page, running, drawn in
					MainActor.assumeIsolated {
						KeepFixture.calls.append(.init(page: page, running: running, drawn: drawn))
						return true
					}
				},
				holdsFrame: { _ in MainActor.assumeIsolated { KeepFixture.holdsFrame } },
				hasPainted: { _ in MainActor.assumeIsolated { KeepFixture.hasPainted } }
			)
		}
		runtime.didBecomeReady()
	}
}

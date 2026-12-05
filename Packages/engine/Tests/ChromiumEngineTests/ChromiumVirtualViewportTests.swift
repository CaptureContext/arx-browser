import AppKit
import ChromiumBridge
import CustomDump
import Foundation
import Testing

@testable import ChromiumEngine

/// DEV-866: virtual viewports and region captures are optional exports outside the ABI table.
@Suite(.serialized, .timeLimit(.minutes(1)))
@MainActor
internal struct ChromiumVirtualViewportTests {
	@Test
	internal func olderEnginesDoNotOfferThem() async throws {
		let fixture = ViewportFixture(exports: false)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		#expect(!fixture.runtime.supportsVirtualViewports)
		#expect(throws: ChromiumVirtualViewportFailure.unavailable) {
			try fixture.runtime.setVirtualViewport(.init(width: 390, height: 844), for: page)
		}
		#expect(fixture.runtime.virtualViewport(of: page) == nil)
		await #expect(throws: ChromiumCaptureFailure.unavailable) {
			try await fixture.runtime.capturePageRegion(page, region: .visibleViewport)
		}
	}

	@Test
	internal func aViewportReachesTheEngineAndReadsBack() throws {
		let fixture = ViewportFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()
		#expect(fixture.runtime.supportsVirtualViewports)

		let viewport = ChromiumVirtualViewport(width: 390, height: 844, scale: 3, mobile: true, isVisible: true)
		try fixture.runtime.setVirtualViewport(viewport, for: page)
		let native = try #require(ViewportFixture.viewports[page.id])
		#expect(native.width == 390 && native.height == 844)
		#expect(native.device_scale == 3 && native.mobile && native.treat_as_visible)
		expectNoDifference(fixture.runtime.virtualViewport(of: page), viewport)

		try fixture.runtime.setVirtualViewport(nil, for: page)
		#expect(ViewportFixture.viewports[page.id] == nil)
		#expect(fixture.runtime.virtualViewport(of: page) == nil)
	}

	@Test(arguments: [
		(ARX_VIRTUAL_VIEWPORT_UNKNOWN_PAGE, ChromiumVirtualViewportFailure.notLoaded),
		(ARX_VIRTUAL_VIEWPORT_PAGE_SHOWN, .pageIsShown),
		(ARX_VIRTUAL_VIEWPORT_LIMIT, .limitReached),
		(ARX_VIRTUAL_VIEWPORT_DEVTOOLS_OPEN, .devToolsOpen),
		(ARX_VIRTUAL_VIEWPORT_INVALID, .invalidViewport),
		(ARX_VIRTUAL_VIEWPORT_FAILED, .unavailable),
	])
	internal func theEnginesRefusalsComeThrough(
		_ status: ArxVirtualViewportStatus,
		_ failure: ChromiumVirtualViewportFailure
	) throws {
		let fixture = ViewportFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()
		ViewportFixture.status = status

		#expect(throws: failure) {
			try fixture.runtime.setVirtualViewport(.init(width: 390, height: 844), for: page)
		}
	}

	@Test
	internal func aSizeThatDoesNotFitNeverReachesTheEngine() throws {
		let fixture = ViewportFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		#expect(throws: ChromiumVirtualViewportFailure.invalidViewport) {
			try fixture.runtime.setVirtualViewport(.init(width: -1, height: 844), for: page)
		}
		#expect(throws: ChromiumVirtualViewportFailure.invalidViewport) {
			try fixture.runtime.setVirtualViewport(.init(width: 390, height: 844, scale: .nan), for: page)
		}
		#expect(ViewportFixture.viewports.isEmpty)
	}

	@Test
	internal func theVisibleViewportComesBackWithoutDocumentGeometry() async throws {
		let fixture = ViewportFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		let task = Task { try await fixture.runtime.capturePageRegion(page, region: .visibleViewport) }
		let request = await fixture.nextRequest()
		let region = try #require(ViewportFixture.regions.last)
		#expect(region.visible_viewport)
		fixture.deliver(request)

		let capture = try await task.value
		expectNoDifference(capture.documentID, "document-a")
		expectNoDifference(capture.png, Data([1, 2, 3, 4]))
		#expect(capture.width == 6 && capture.height == 9)
		#expect(capture.viewportWidth == 2 && capture.viewportHeight == 3)
		#expect(capture.deviceScale == 3)
		#expect(capture.documentGeometry == nil)
		#expect(!capture.isCut)
	}

	@Test
	internal func aDocumentRegionSaysWhereItLies() async throws {
		let fixture = ViewportFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		let task = Task {
			try await fixture.runtime.capturePageRegion(page, region: .document(x: 10, y: 20, width: 2, height: 3))
		}
		let request = await fixture.nextRequest()
		let region = try #require(ViewportFixture.regions.last)
		#expect(!region.visible_viewport)
		#expect(region.x == 10 && region.y == 20 && region.width == 2 && region.height == 3)
		fixture.deliver(request)

		let capture = try await task.value
		let geometry = try #require(capture.documentGeometry)
		#expect(geometry.documentX == 30 && geometry.documentY == 60)
		#expect(geometry.documentWidth == 6 && geometry.documentHeight == 9)
		#expect(geometry.scrollX == 3 && geometry.scrollY == 6)
		#expect(geometry.visibleWidth == 12 && geometry.visibleHeight == 24)
	}

	@Test
	internal func anEngineThatRefusesTheRequestFailsAtOnce() async throws {
		let fixture = ViewportFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()
		ViewportFixture.accepts = false

		await #expect(throws: ChromiumCaptureFailure.unavailable) {
			try await fixture.runtime.capturePageRegion(page, region: .visibleViewport)
		}
		#expect(fixture.runtime.pageRegionCaptures.isEmpty)
	}

	@Test
	internal func cancelingTellsTheEngineAndIgnoresItsLateReply() async throws {
		let fixture = ViewportFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		let task = Task { try await fixture.runtime.capturePageRegion(page, region: .visibleViewport) }
		let request = await fixture.nextRequest()
		task.cancel()
		await #expect(throws: CancellationError.self) { try await task.value }
		#expect(ViewportFixture.cancelled == [request])
		fixture.deliver(request)
	}

	@Test
	internal func closingThePageEndsItsCaptureAsStale() async throws {
		let fixture = ViewportFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		let task = Task { try await fixture.runtime.capturePageRegion(page, region: .visibleViewport) }
		let request = await fixture.nextRequest()
		page.close()
		await #expect(throws: ChromiumCaptureFailure.staleDocument) { try await task.value }
		#expect(ViewportFixture.cancelled == [request])
	}

	@Test
	internal func shuttingDownEndsTheCapture() async throws {
		let fixture = ViewportFixture(exports: true)
		let page = try fixture.runtime.makePage()

		let task = Task { try await fixture.runtime.capturePageRegion(page, region: .visibleViewport) }
		_ = await fixture.nextRequest()
		fixture.runtime.finish()
		await #expect(throws: ChromiumCaptureFailure.unavailable) { try await task.value }
	}

	@Test(arguments: [ARX_CAPTURE_BUSY, ARX_CAPTURE_UNAVAILABLE, ARX_CAPTURE_LIMIT, ARX_CAPTURE_STALE])
	internal func theEnginesCaptureFailuresComeThrough(_ status: ArxCaptureStatus) async throws {
		let fixture = ViewportFixture(exports: true)
		defer { fixture.runtime.finish() }
		let page = try fixture.runtime.makePage()

		let task = Task { try await fixture.runtime.capturePageRegion(page, region: .visibleViewport) }
		let request = await fixture.nextRequest()
		fixture.runtime.completePageRegionCapture(request, status: status, snapshot: nil)
		await #expect(throws: ChromiumCaptureFailure(status: status)) { try await task.value }
	}
}

@MainActor
private final class ViewportFixture {
	private static var view: NSView = .init()
	fileprivate static var status: ArxVirtualViewportStatus = ARX_VIRTUAL_VIEWPORT_OK
	fileprivate static var viewports: [UInt64: ArxVirtualViewport] = [:]
	fileprivate static var accepts: Bool = true
	fileprivate static var pending: [UInt64] = []
	fileprivate static var regions: [ArxPageRegion] = []
	fileprivate static var cancelled: [UInt64] = []
	fileprivate let runtime: ChromiumRuntime

	fileprivate init(exports: Bool) {
		Self.status = ARX_VIRTUAL_VIEWPORT_OK
		Self.viewports = [:]
		Self.accepts = true
		Self.pending = []
		Self.regions = []
		Self.cancelled = []
		var api = ArxEngineAPI()
		api.create_page = { _, _ in 1 }
		api.page_view = { _ in
			let view = MainActor.assumeIsolated { ViewportFixture.view }
			return Unmanaged.passUnretained(view).toOpaque()
		}
		api.destroy_page = { _ in }
		self.runtime = .init(api: api)
		if exports {
			runtime.optionalExports.virtualViewports = .init(
				set: { page, viewport in
					MainActor.assumeIsolated {
						guard ViewportFixture.status == ARX_VIRTUAL_VIEWPORT_OK
						else { return ViewportFixture.status }

						ViewportFixture.viewports[page] = viewport?.pointee
						return ARX_VIRTUAL_VIEWPORT_OK
					}
				},
				get: { page, viewport in
					MainActor.assumeIsolated {
						guard let current = ViewportFixture.viewports[page]
						else { return false }

						viewport?.pointee = current
						return true
					}
				},
				captureRegion: { _, request, region, _, _, _ in
					MainActor.assumeIsolated {
						guard ViewportFixture.accepts else { return false }

						ViewportFixture.pending.append(request)
						if let region { ViewportFixture.regions.append(region.pointee) }
						return true
					}
				},
				cancelRegion: { request in
					MainActor.assumeIsolated { ViewportFixture.cancelled.append(request) }
				}
			)
		}
		runtime.didBecomeReady()
	}

	fileprivate func nextRequest() async -> UInt64 {
		while Self.pending.isEmpty { await Task.yield() }
		return Self.pending.removeFirst()
	}

	/// A 2 × 3 point region at 3×, of a 4 × 8 point viewport scrolled to (1, 2).
	fileprivate func deliver(_ request: UInt64) {
		"document-a".withCString { document in
			[UInt8(1), 2, 3, 4].withUnsafeBufferPointer { bytes in
				runtime.completePageRegionCapture(
					request,
					status: ARX_CAPTURE_SUCCESS,
					snapshot: .init(
						document_id: document,
						png: bytes.baseAddress,
						png_size: bytes.count,
						width: 6,
						height: 9,
						document_width: 4,
						document_height: 40,
						captured_width: 2,
						captured_height: 3,
						scroll_x: 1,
						scroll_y: 2,
						viewport_width: 4,
						viewport_height: 8,
						device_scale: 3,
						zoom_level: 0,
						cut: false,
						was_loading: false
					)
				)
			}
		}
	}
}

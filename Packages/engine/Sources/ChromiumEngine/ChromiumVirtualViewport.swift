import ChromiumBridge
import Darwin
import Foundation

/// `ArxEngineSetVirtualViewport`, `ArxEngineGetVirtualViewport`, `ArxEngineCapturePageRegion` and
/// `ArxEngineCancelPageRegionCapture` (DEV-866): pages that render with no window at a size and
/// pixel density the app chooses, and captures of a region of any page that renders. Outside the
/// ABI table: engines built before it lack them, and `supportsVirtualViewports` is false there.
internal struct ChromiumVirtualViewportFunctions {
	internal var set: ArxEngineSetVirtualViewportFunction
	internal var get: ArxEngineGetVirtualViewportFunction
	internal var captureRegion: ArxEngineCapturePageRegionFunction
	internal var cancelRegion: ArxEngineCancelPageRegionCaptureFunction

	internal init(
		set: ArxEngineSetVirtualViewportFunction,
		get: ArxEngineGetVirtualViewportFunction,
		captureRegion: ArxEngineCapturePageRegionFunction,
		cancelRegion: ArxEngineCancelPageRegionCaptureFunction
	) {
		self.set = set
		self.get = get
		self.captureRegion = captureRegion
		self.cancelRegion = cancelRegion
	}

	internal static func load(_ handle: UnsafeMutableRawPointer) -> Self? {
		guard
			let set = dlsym(handle, "ArxEngineSetVirtualViewport"),
			let get = dlsym(handle, "ArxEngineGetVirtualViewport"),
			let captureRegion = dlsym(handle, "ArxEngineCapturePageRegion"),
			let cancelRegion = dlsym(handle, "ArxEngineCancelPageRegionCapture")
		else { return nil }

		return .init(
			set: unsafeBitCast(set, to: ArxEngineSetVirtualViewportFunction.self),
			get: unsafeBitCast(get, to: ArxEngineGetVirtualViewportFunction.self),
			captureRegion: unsafeBitCast(captureRegion, to: ArxEngineCapturePageRegionFunction.self),
			cancelRegion: unsafeBitCast(cancelRegion, to: ArxEngineCancelPageRegionCaptureFunction.self)
		)
	}
}

/// A size and pixel density a page renders at with no window (DEV-866). Points, which are CSS
/// pixels at the default zoom.
public struct ChromiumVirtualViewport: Equatable, Sendable {
	public var width: Int
	public var height: Int

	/// Physical pixels per point.
	public var scale: Double

	/// Applies the meta viewport tag and reports touch.
	public var mobile: Bool

	/// Runs timers and animations as a foreground page does, and tells the page it has focus.
	public var isVisible: Bool

	public init(
		width: Int,
		height: Int,
		scale: Double = 1,
		mobile: Bool = false,
		isVisible: Bool = false
	) {
		self.width = width
		self.height = height
		self.scale = scale
		self.mobile = mobile
		self.isVisible = isVisible
	}

	internal init(native: ArxVirtualViewport) {
		self.init(
			width: Int(native.width),
			height: Int(native.height),
			scale: native.device_scale,
			mobile: native.mobile,
			isVisible: native.treat_as_visible
		)
	}

	/// The engine checks the ranges too; a size that doesn't fit `UInt32` never reaches it.
	internal func native() throws(ChromiumVirtualViewportFailure) -> ArxVirtualViewport {
		guard
			let width = UInt32(exactly: width),
			let height = UInt32(exactly: height),
			scale.isFinite
		else { throw .invalidViewport }

		return .init(
			width: width,
			height: height,
			device_scale: scale,
			mobile: mobile,
			treat_as_visible: isVisible
		)
	}
}

public enum ChromiumVirtualViewportFailure: Error, Equatable, Sendable {
	/// The engine isn't running, or was built before DEV-866.
	case unavailable

	/// The page isn't an Arx page any more, or its renderer crashed.
	case notLoaded

	/// The page's view is in a window, which decides its size.
	case pageIsShown

	/// The page's profile already has as many viewports as the engine allows.
	case limitReached

	/// DevTools is open on the page.
	case devToolsOpen

	/// A side, the scale or the physical size is out of range.
	case invalidViewport

	internal init(status: ArxVirtualViewportStatus) {
		self = switch status {
		case ARX_VIRTUAL_VIEWPORT_UNKNOWN_PAGE: .notLoaded
		case ARX_VIRTUAL_VIEWPORT_PAGE_SHOWN: .pageIsShown
		case ARX_VIRTUAL_VIEWPORT_LIMIT: .limitReached
		case ARX_VIRTUAL_VIEWPORT_DEVTOOLS_OPEN: .devToolsOpen
		case ARX_VIRTUAL_VIEWPORT_INVALID: .invalidViewport
		default: .unavailable
		}
	}
}

/// What a region capture draws (DEV-866).
public enum ChromiumPageRegion: Equatable, Sendable {
	/// What the page shows now: its visual viewport, at its pinch scale.
	case visibleViewport

	/// CSS pixels from the document's top-left corner, drawn beyond the viewport where it reaches
	/// past it.
	case document(x: Double, y: Double, width: Double, height: Double)

	internal var native: ArxPageRegion {
		switch self {
		case .visibleViewport:
			.init(
				x: 0,
				y: 0,
				width: 0,
				height: 0,
				visible_viewport: true
			)

		case let .document(x, y, width, height):
			.init(
				x: x,
				y: y,
				width: width,
				height: height,
				visible_viewport: false
			)
		}
	}
}

extension ChromiumCapture {
	/// The image starts at the region's top-left corner, and its points are the region's: the
	/// region is `viewportWidth` × `viewportHeight` points, each `deviceScale` pixels. A document
	/// region also says where it lies in the document, in image pixels from the document's
	/// top-left corner, like a whole page.
	internal init(
		native: ArxPageCaptureSnapshot,
		region: ChromiumPageRegion,
		limits: ChromiumWholePageLimits
	) throws {
		let metrics: [Double] = [
			native.document_width,
			native.document_height,
			native.captured_width,
			native.captured_height,
			native.scroll_x,
			native.scroll_y,
			native.viewport_width,
			native.viewport_height,
			native.device_scale,
			native.zoom_level,
		]
		guard
			let document = native.document_id,
			let bytes = native.png,
			native.png_size > 0,
			native.width > 0,
			native.height > 0,
			metrics.allSatisfy(\.isFinite),
			native.device_scale > 0,
			native.viewport_width > 0,
			native.viewport_height > 0,
			native.captured_width > 0,
			native.captured_height > 0
		else { throw ChromiumCaptureFailure.invalidImage }
		guard
			native.png_size <= limits.maximumEncodedBytes,
			native.width <= limits.maximumDimension,
			native.height <= limits.maximumDimension,
			Int(native.width) <= limits.maximumPixels / Int(native.height)
		else { throw ChromiumCaptureFailure.limitExceeded }

		let documentID = String(cString: document)
		guard !documentID.isEmpty
		else { throw ChromiumCaptureFailure.invalidImage }

		let scale = native.device_scale
		self.documentID = documentID
		self.png = Data(bytes: bytes, count: native.png_size)
		self.width = Int(native.width)
		self.height = Int(native.height)
		self.viewportWidth = native.captured_width
		self.viewportHeight = native.captured_height
		self.deviceScale = scale
		self.wasLoading = native.was_loading
		self.isCut = false

		switch region {
		case .visibleViewport:
			self.documentGeometry = nil

		case let .document(x, y, _, _):
			// CSS pixels to DIP at the page's zoom, then to image pixels.
			let zoom = pow(1.2, native.zoom_level)
			self.documentGeometry = .init(
				documentX: x * zoom * scale,
				documentY: y * zoom * scale,
				documentWidth: Double(native.width),
				documentHeight: Double(native.height),
				visibleX: native.scroll_x * scale,
				visibleY: native.scroll_y * scale,
				visibleWidth: native.viewport_width * scale,
				visibleHeight: native.viewport_height * scale,
				scrollX: native.scroll_x * scale,
				scrollY: native.scroll_y * scale,
				zoomLevel: native.zoom_level,
				pageScale: 1,
				rasterScale: 1
			)
		}
	}
}

/// A region capture in flight, resumed once.
internal struct PageRegionCaptureRequest {
	internal var page: UInt64
	internal var region: ChromiumPageRegion
	internal var limits: ChromiumWholePageLimits
	internal var continuation: CheckedContinuation<ChromiumCapture, any Error>

	internal init(
		page: UInt64,
		region: ChromiumPageRegion,
		limits: ChromiumWholePageLimits,
		continuation: CheckedContinuation<ChromiumCapture, any Error>
	) {
		self.page = page
		self.region = region
		self.limits = limits
		self.continuation = continuation
	}
}

extension ChromiumRuntime {
	/// Whether pages can render with no window at a size of their own, and whether captures take a
	/// region (DEV-866). One engine change brought both.
	public var supportsVirtualViewports: Bool {
		state == .running && optionalExports.virtualViewports != nil
	}

	/// Gives a page that isn't in a window a viewport, changes the one it has, or with `nil` ends
	/// it. The engine ends it itself when the page joins a window, DevTools opens on it or the
	/// page goes away; `virtualViewport(of:)` reads what's current.
	public func setVirtualViewport(
		_ viewport: ChromiumVirtualViewport?,
		for page: ChromiumPage
	) throws(ChromiumVirtualViewportFailure) {
		guard
			state == .running,
			let functions = optionalExports.virtualViewports
		else { throw .unavailable }
		guard pages[page.id] === page
		else { throw .notLoaded }

		let status: ArxVirtualViewportStatus
		if let viewport {
			let native = try viewport.native()
			status = withUnsafePointer(to: native) { functions.set(page.id, $0) }
		} else {
			status = functions.set(page.id, nil)
		}
		guard status == ARX_VIRTUAL_VIEWPORT_OK
		else { throw ChromiumVirtualViewportFailure(status: status) }
	}

	/// The page's viewport now, or `nil` when it has none.
	public func virtualViewport(of page: ChromiumPage) -> ChromiumVirtualViewport? {
		guard
			state == .running,
			pages[page.id] === page,
			let functions = optionalExports.virtualViewports
		else { return nil }

		var native = ArxVirtualViewport()
		guard functions.get(page.id, &native)
		else { return nil }

		return .init(native: native)
	}

	/// A region of a page that's shown or has a viewport, at the page's own scale; on a page with
	/// a viewport, at the viewport's. The image isn't cut: one over `limits` fails.
	public func capturePageRegion(
		_ page: ChromiumPage,
		region: ChromiumPageRegion,
		limits: ChromiumWholePageLimits = .init()
	) async throws -> ChromiumCapture {
		try Task.checkCancellation()
		guard
			state == .running,
			let functions = optionalExports.virtualViewports
		else { throw ChromiumCaptureFailure.unavailable }
		guard pages[page.id] === page
		else { throw ChromiumCaptureFailure.staleDocument }

		let nativeLimits = try limits.native()
		let nativeRegion = region.native
		let request = nextRequest
		nextRequest += 1
		let context = Unmanaged.passUnretained(self).toOpaque()

		let capture: ChromiumCapture = try await withTaskCancellationHandler {
			try await withCheckedThrowingContinuation { continuation in
				guard !Task.isCancelled else {
					continuation.resume(throwing: CancellationError())
					return
				}

				pageRegionCaptures[request] = .init(
					page: page.id,
					region: region,
					limits: limits,
					continuation: continuation
				)
				let started = withUnsafePointer(to: nativeLimits) { limits in
					withUnsafePointer(to: nativeRegion) { region in
						functions.captureRegion(
							page.id,
							request,
							region,
							limits,
							{ context, request, status, snapshot in
								guard let context else { return }

								MainActor.assumeIsolated {
									Unmanaged<ChromiumRuntime>.fromOpaque(context)
										.takeUnretainedValue()
										.completePageRegionCapture(
											request,
											status: status,
											snapshot: snapshot?.pointee
										)
								}
							},
							context
						)
					}
				}

				// Refused outright: the engine never calls back.
				guard
					!started,
					let pending = pageRegionCaptures.removeValue(forKey: request)
				else { return }

				pending.continuation.resume(throwing: ChromiumCaptureFailure.unavailable)
			}
		} onCancel: { [weak self] in
			Task { @MainActor [weak self] in
				self?.cancelPageRegionCapture(request)
			}
		}

		try Task.checkCancellation()
		return capture
	}

	internal func completePageRegionCapture(
		_ request: UInt64,
		status: ArxCaptureStatus,
		snapshot: ArxPageCaptureSnapshot?
	) {
		guard let pending = pageRegionCaptures.removeValue(forKey: request)
		else { return }

		do {
			guard pages[pending.page] != nil
			else { throw ChromiumCaptureFailure.staleDocument }
			if status == ARX_CAPTURE_CANCELLED { throw CancellationError() }
			guard status == ARX_CAPTURE_SUCCESS
			else { throw ChromiumCaptureFailure(status: status) }
			guard let snapshot
			else { throw ChromiumCaptureFailure.invalidImage }

			let capture = try ChromiumCapture(
				native: snapshot,
				region: pending.region,
				limits: pending.limits
			)
			pending.continuation.resume(returning: capture)
		} catch {
			pending.continuation.resume(throwing: error)
		}
	}

	internal func cancelPageRegionCapture(_ request: UInt64) {
		guard let pending = pageRegionCaptures.removeValue(forKey: request)
		else { return }

		pending.continuation.resume(throwing: CancellationError())
		guard state == .running else { return }

		optionalExports.virtualViewports?.cancelRegion(request)
	}

	/// A closed page's captures end as stale; the engine still drains its own work.
	internal func stalePageRegionCaptures(of page: UInt64) {
		for request in pageRegionCaptures.filter({ $0.value.page == page }).keys {
			guard let pending = pageRegionCaptures.removeValue(forKey: request)
			else { continue }

			pending.continuation.resume(throwing: ChromiumCaptureFailure.staleDocument)
			optionalExports.virtualViewports?.cancelRegion(request)
		}
	}
}

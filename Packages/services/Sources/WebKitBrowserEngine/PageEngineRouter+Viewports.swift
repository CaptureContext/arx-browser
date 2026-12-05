import AppKit
import BrowserCore
import Foundation
import WebKit

// MARK: - WebKit pages with no window (DEV-866)

/// A WebKit page's viewport: the size its view lays out at outside any window, and the page it
/// was set on, so a page that replaced it (a move between engines, a reopen) has none.
internal struct WebKitViewport {
	internal var viewport: PageViewport
	internal var page: ObjectIdentifier
}

extension PageEngineRouter {
	/// Gives the tab's WebKit page a viewport, or with `nil` ends it. The view takes the
	/// viewport's size in CSS pixels outside any window, where WebKit lays it out and draws its
	/// snapshots; captures draw at the viewport's scale. WebKit has no public way to report another
	/// device scale to the page, to lay it out as a phone or to run it as if on screen, so
	/// `mobile` and `visible` are refused as unavailable and the page keeps the Mac's
	/// `devicePixelRatio`. Its input is Arx's script, as on any WebKit page.
	internal func setWebKitViewport(
		_ id: Tab.ID,
		_ viewport: PageViewport?
	) throws(PageViewportFailure) -> PageViewportState? {
		guard engine(id) == .webKit, let page = pages.page(id), !page.isPrivate else { throw .notLoaded }
		guard let viewport else {
			endWebKitViewport(id)
			return nil
		}

		try viewport.validate()
		guard !viewport.mobile, viewport.visibility == .hidden else { throw .unavailable }

		// A host or the stage holds it: the window decides its size.
		let view = page.webView
		guard view.window == nil, view.fullscreenState == .notInFullscreen else { throw .pageIsShown }

		let others = webKitViewports.keys.filter { other in
			other != id && webKitViewport(other) != nil && pages.page(other)?.profileID == page.profileID
		}
		guard others.count < PageViewport.maximumPerProfile else { throw .limitReached }

		// CSS pixels are the view's points times the page's zoom (the site's zoom level).
		let zoom = view.pageZoom
		view.autoresizingMask = []
		view.frame = CGRect(x: 0, y: 0, width: Double(viewport.width) * zoom, height: Double(viewport.height) * zoom)
		webKitViewports[id] = .init(viewport: viewport, page: ObjectIdentifier(page))
		return Self.viewportState(viewport)
	}

	/// The tab's WebKit viewport while it lasts: the same page, still out of every window.
	internal func webKitViewport(_ id: Tab.ID) -> PageViewport? {
		guard let entry = webKitViewports[id] else { return nil }
		guard
			engine(id) == .webKit,
			let page = pages.page(id),
			ObjectIdentifier(page) == entry.page,
			page.webView.window == nil
		else {
			webKitViewports[id] = nil
			return nil
		}
		return entry.viewport
	}

	/// Ends the tab's WebKit viewport, as the page goes into a window that sizes it.
	internal func endWebKitViewport(_ id: Tab.ID) {
		webKitViewports[id] = nil
	}

	internal static func viewportState(_ viewport: PageViewport) -> PageViewportState {
		.init(viewport: viewport, input: .script)
	}

	/// A WebKit page with a viewport at the viewport's scale: all of it, or `pageRegion` (CSS
	/// pixels from the document's top-left corner). A region must fit the viewport: the page is
	/// scrolled to show it and scrolled back after, since a WebKit snapshot draws only what the
	/// view shows.
	internal func webKitViewportScreenshot(
		_ page: WebKitPage,
		viewport: PageViewport,
		pageRegion: PageCaptureRegion?
	) async throws -> PageCaptureImage {
		let zoom = page.webView.pageZoom
		guard let pageRegion else {
			return try await page.automationScreenshot(
				rect: page.webView.bounds,
				scale: viewport.scale / zoom
			)
		}
		guard
			pageRegion.width <= Double(viewport.width),
			pageRegion.height <= Double(viewport.height)
		else { throw PageCaptureFailure.invalidRegion }

		let origin = try await page.automationScroll(to: nil)
		let shown = try await page.automationScroll(to: CGPoint(x: pageRegion.x, y: pageRegion.y))
		do {
			let rect = CGRect(
				x: (pageRegion.x - shown.x) * zoom,
				y: (pageRegion.y - shown.y) * zoom,
				width: pageRegion.width * zoom,
				height: pageRegion.height * zoom
			)

			// The document ends before the region does.
			guard
				rect.minX >= 0,
				rect.minY >= 0,
				rect.maxX <= page.webView.bounds.width + 0.5,
				rect.maxY <= page.webView.bounds.height + 0.5
			else { throw PageCaptureFailure.invalidRegion }

			let image = try await page.automationScreenshot(rect: rect, scale: viewport.scale / zoom)
			_ = try? await page.automationScroll(to: origin)
			return image
		} catch {
			_ = try? await page.automationScroll(to: origin)
			throw error
		}
	}
}

extension WebKitPage {
	/// A snapshot of `rect` in the view's coordinates, `scale` pixels per point, whatever the
	/// scale of the screen, or of no screen, the view draws for.
	internal func automationScreenshot(
		rect: CGRect,
		scale: Double
	) async throws -> PageCaptureImage {
		let target = Int((rect.width * scale).rounded())
		var drawn = webView.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
		for _ in 0..<2 {
			let configuration = WKSnapshotConfiguration()
			configuration.afterScreenUpdates = true
			configuration.rect = rect
			configuration.snapshotWidth = NSNumber(value: Double(target) / drawn)
			let snapshot = try await webView.takeSnapshot(configuration: configuration)
			guard let image = snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil)
			else { throw PageCaptureFailure.encodingFailed }

			// WebKit draws at the scale it renders for, which outside a window is a guess; one
			// more snapshot at the scale it reported lands on the target.
			if abs(image.width - target) > 1 {
				drawn *= Double(image.width) / Double(target)
				continue
			}
			guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
			else { throw PageCaptureFailure.encodingFailed }

			return .init(png: png, width: image.width, height: image.height)
		}
		throw PageCaptureFailure.invalidImage
	}

	/// Scrolls the page's document to `point` in CSS pixels, at once, and says where it is now;
	/// with `nil` only says where it is.
	internal func automationScroll(to point: CGPoint?) async throws -> CGPoint {
		let script = """
		if (x !== null) window.scrollTo({ left: x, top: y, behavior: 'instant' });
		return [window.scrollX, window.scrollY];
		"""
		let value = try await webView.callAsyncJavaScript(
			script,
			arguments: ["x": point.map { Double($0.x) } ?? NSNull(), "y": point.map { Double($0.y) } ?? NSNull()],
			in: nil,
			contentWorld: Self.scriptWorld
		)
		guard
			let numbers = value as? [NSNumber],
			numbers.count == 2
		else { throw PageCaptureFailure.unavailable }

		return CGPoint(x: numbers[0].doubleValue, y: numbers[1].doubleValue)
	}
}

import AppKit
import BrowserCore
import BrowserSurfaceClient
import Observation
import SwiftUI
import Testing
import _ComposableArchitecture
import _TestSupport

/// DEV-1539: a hidden page's picture stands in for it until it draws again.
@MainActor
@Suite(.renderTurn, .serialized)
internal struct BrowserPageSnapshotTests {
	private static let profile: Profile.ID = .init(rawValue: UUID(1))
	private static let url: URL = .init(string: "https://capturecontext.dev/page")!

	private static func tab(_ value: Int) -> BrowserCore.Tab.ID { .init(rawValue: UUID(value)) }

	private static func image(
		width: Int = 60,
		height: Int = 40
	) -> CGImage {
		let context = CGContext(
			data: nil,
			width: width,
			height: height,
			bitsPerComponent: 8,
			bytesPerRow: 0,
			space: CGColorSpace(name: CGColorSpace.sRGB)!,
			bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		)!
		context.setFillColor(.init(red: 1, green: 0, blue: 0, alpha: 1))
		context.fill(.init(x: 0, y: 0, width: width, height: height))
		return context.makeImage()!
	}

	private static func snapshots(byteLimit: Int = BrowserPageSnapshots.byteLimit) -> BrowserPageSnapshots {
		.init(
			byteLimit: byteLimit,
			settleDelay: .milliseconds(1),
			isEnabled: { true },
			page: { _ in .init(profileID: profile, url: url) },
			capture: { _, width in image(width: width) }
		)
	}

	private static func leave(
		_ value: Int,
		_ snapshots: BrowserPageSnapshots
	) async {
		snapshots.pageLeft(tab(value), width: 30, scale: 2) { false }
		await waitWhile { snapshots.snapshot(of: tab(value)) == nil }
	}

	// MARK: - The pictures

	@Test
	internal func aPageThatLeftIsPicturedAtItsOwnSize() async throws {
		let snapshots = Self.snapshots()
		await Self.leave(1, snapshots)

		let snapshot = try #require(snapshots.snapshot(of: Self.tab(1)))
		let image = try #require(snapshot.image())
		expectNoDifference(image.width, 60)
		expectNoDifference(snapshot.scale, 2)
	}

	@Test
	internal func aPageShownAgainOrOnlyMovingBetweenHostsIsNotPictured() async throws {
		let captures = LockIsolated(0)
		let snapshots = Self.snapshots()
		snapshots.capture = { _, _ in
			captures.withValue { $0 += 1 }
			return nil
		}
		snapshots.pageLeft(Self.tab(1), width: 30, scale: 2) { true }
		try await Task.sleep(for: .milliseconds(50))
		expectNoDifference(captures.value, 0)
	}

	@Test
	internal func aPageThatWentElsewhereHasNoPictureButAnotherPlaceInItDoes() async {
		let snapshots = Self.snapshots()
		await Self.leave(1, snapshots)

		snapshots.page = { _ in .init(profileID: Self.profile, url: URL(string: "https://capturecontext.dev/page#part")) }
		#expect(snapshots.snapshot(of: Self.tab(1)) != nil)

		snapshots.page = { _ in .init(profileID: Self.profile, url: URL(string: "https://capturecontext.dev/other")) }
		#expect(snapshots.snapshot(of: Self.tab(1)) == nil)
	}

	@Test
	internal func aPrivatePageIsNeverPictured() async throws {
		let snapshots = Self.snapshots()
		snapshots.page = { _ in nil }
		snapshots.pageLeft(Self.tab(1), width: 30, scale: 2) { false }
		try await Task.sleep(for: .milliseconds(50))
		expectNoDifference(snapshots.count, 0)
	}

	@Test
	internal func theLongestUnusedPicturesGoPastTheLimit() async {
		let probe = Self.snapshots()
		await Self.leave(1, probe)
		let snapshots = Self.snapshots(byteLimit: probe.byteCount * 2)
		await Self.leave(1, snapshots)
		await Self.leave(2, snapshots)
		_ = snapshots.snapshot(of: Self.tab(1))
		await Self.leave(3, snapshots)

		#expect(snapshots.snapshot(of: Self.tab(1)) != nil)
		#expect(snapshots.snapshot(of: Self.tab(2)) == nil)
		#expect(snapshots.snapshot(of: Self.tab(3)) != nil)
	}

	@Test
	internal func clearingAProfilesHistoryAndChromiumsLevelDropThePictures() async {
		let snapshots = Self.snapshots()
		await Self.leave(1, snapshots)
		snapshots.forget(profile: .init(rawValue: UUID(2)))
		expectNoDifference(snapshots.count, 1)
		snapshots.forget(profile: Self.profile)
		expectNoDifference(snapshots.count, 0)

		await Self.leave(1, snapshots)
		snapshots.isEnabled = { false }
		#expect(snapshots.snapshot(of: Self.tab(1)) == nil)
		expectNoDifference(snapshots.count, 0)
	}

	// MARK: - In a host

	@Test
	internal func aPageComingBackShowsItsPictureUntilItHasDrawn() async throws {
		let fixture = await Fixture()
		defer { fixture.close() }

		fixture.model.shows = false
		await waitWhile { fixture.snapshots.count == 0 }

		fixture.drawn.setValue(false)
		fixture.model.shows = true
		await waitWhile { fixture.pictures.isEmpty }
		expectNoDifference(fixture.page.alphaValue, 0)
		await waitWhile { fixture.pictures.first?.contents == nil }

		fixture.drawn.setValue(true)
		await waitWhile { fixture.page.alphaValue < 1 }
		#expect(fixture.pictures.isEmpty)
	}

	/// An unloaded page draws its empty background first; its picture stays until its content.
	@Test
	internal func anUnloadedPageKeepsItsPictureWhileItLoadsAgain() async throws {
		let fixture = await Fixture()
		defer { fixture.close() }

		fixture.model.shows = false
		await waitWhile { fixture.snapshots.count == 0 }

		fixture.restoring.setValue(true)
		fixture.model.shows = true
		await waitWhile { fixture.pictures.isEmpty }
		try await Task.sleep(for: .milliseconds(80))
		expectNoDifference(fixture.page.alphaValue, 0)
		expectNoDifference(fixture.pictures.count, 1)

		fixture.restoring.setValue(false)
		await waitWhile { fixture.page.alphaValue < 1 }
		#expect(fixture.pictures.isEmpty)
	}

	/// Soft and No optimization keep the page drawn: no picture, and never out of sight.
	@Test
	internal func aPageThatHeldItsFrameShowsAtOnce() async throws {
		let fixture = await Fixture()
		defer { fixture.close() }

		fixture.model.shows = false
		await waitWhile { fixture.snapshots.count == 0 }

		fixture.drawn.setValue(false)
		fixture.held.setValue(true)
		fixture.model.shows = true
		await waitWhile { fixture.page.window == nil }
		expectNoDifference(fixture.page.alphaValue, 1)
		#expect(fixture.pictures.isEmpty)
	}

	/// The engine hasn't given the page back yet, as a Peek's card that came up empty.
	@Test
	internal func aHostWithoutItsPageShowsThePicture() async throws {
		let fixture = await Fixture()
		defer { fixture.close() }

		fixture.model.shows = false
		await waitWhile { fixture.snapshots.count == 0 }

		fixture.attaches.setValue(false)
		fixture.model.shows = true
		await waitWhile { fixture.pictures.isEmpty }
		#expect(fixture.page.window == nil)
	}

	@Test
	internal func aHostWithoutAPageDropsThePictureWithItsTab() async throws {
		let fixture = await Fixture()
		defer { fixture.close() }

		fixture.model.shows = false
		await waitWhile { fixture.snapshots.count == 0 }

		fixture.attaches.setValue(false)
		fixture.model.shows = true
		await waitWhile { fixture.pictures.isEmpty }

		fixture.model.tab = 2
		await waitWhile { !fixture.pictures.isEmpty }
		#expect(fixture.pictures.isEmpty)
	}

	@MainActor
	private final class Fixture {
		let page: NSView = .init(frame: .init(x: 0, y: 0, width: 10, height: 10))
		let model: SnapshotModel = .init()
		let snapshots: BrowserPageSnapshots = BrowserPageSnapshotTests.snapshots()
		let drawn: LockIsolated<Bool> = .init(true)
		let held: LockIsolated<Bool> = .init(false)
		let restoring: LockIsolated<Bool> = .init(false)
		let attaches: LockIsolated<Bool> = .init(true)
		private let window: NSWindow

		init() async {
			let page = page
			let client = BrowserSurfaceClient(
				attach: { [attaches] _, host in
					guard attaches.value, page.superview !== host else { return }
					page.frame = host.bounds
					host.addSubview(page)
				},
				detach: { host in
					if page.superview === host { page.removeFromSuperview() }
				},
				hasFrame: { [drawn] _ in drawn.value },
				holdsFrame: { [held] _ in held.value },
				isRestoring: { [restoring] _ in restoring.value },
				snapshots: snapshots
			)
			let root = SnapshotRoot(model: model, client: client)
			let host = NSHostingView(rootView: root)
			host.frame = .init(x: 0, y: 0, width: 400, height: 300)
			self.window = NSWindow(
				contentRect: .init(origin: .init(x: -10_000, y: -10_000), size: host.frame.size),
				styleMask: [.borderless],
				backing: .buffered,
				defer: false
			)
			window.isReleasedWhenClosed = false
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			await waitWhile { page.window == nil || page.alphaValue < 1 }
		}

		/// The pictures the window's hosts show.
		var pictures: [CALayer] {
			func pictures(in layer: CALayer?) -> [CALayer] {
				(layer?.sublayers ?? []).flatMap { $0.name == "ArxPageSnapshot" ? [$0] : pictures(in: $0) }
			}
			return pictures(in: window.contentView?.layer)
		}

		func close() {
			window.contentView = nil
			window.close()
		}
	}
}

@MainActor
@Observable
private final class SnapshotModel {
	var shows: Bool = true
	var tab: Int = 1
}

private struct SnapshotRoot: View {
	let model: SnapshotModel
	let client: BrowserSurfaceClient

	var body: some View {
		ZStack {
			if model.shows {
				BrowserSurface(tabID: .init(rawValue: UUID(model.tab)), client: client)
					.frame(width: 300, height: 200)
			}
		}
	}
}

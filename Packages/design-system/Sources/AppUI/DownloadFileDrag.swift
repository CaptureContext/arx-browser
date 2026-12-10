import AppKit
import BrowserCore
import SwiftUI
import UniformTypeIdentifiers

/// Dragging a finished download out of Arx's own lists as its file (DEV-1511): onto a page to
/// upload it, or into Finder, Mail and other apps.
///
/// The drag carries the download's own file URL, not a copy, so the file keeps its quarantine
/// attributes and whatever reads it gets the same file.
public enum DownloadFileDrag {
	/// The side of the drag image, the file's icon.
	public static let imageSide: CGFloat = 48

	/// The file a row drags out: a finished, safe download whose file is still there, else `nil`.
	/// In progress, paused, failed, blocked and missing downloads don't start a drag.
	public static func fileURL(
		for download: BrowserDownload,
		fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
	) -> URL? {
		guard download.canOpen, let target = download.target, fileExists(target) else { return nil }

		return target
	}

	/// What the drag puts on the pasteboard: the file URL, as a drag from Finder does.
	public static func itemProvider(for url: URL) -> NSItemProvider {
		let provider = NSItemProvider(object: url as NSURL)
		provider.suggestedName = url.lastPathComponent
		return provider
	}

	/// The drag image: the file's icon, as Finder and Safari show it.
	@MainActor
	public static func icon(for url: URL) -> NSImage {
		NSWorkspace.shared.icon(forFile: url.path)
	}
}

extension View {
	/// Lets a download's row be dragged out as its file (DEV-1511). Rows that can't be dragged
	/// stay as they are.
	///
	/// - Parameter dragChanged: `true` when a drag starts and `false` once it's over, dropped or
	///   not, so a panel the row lives in can stay up until the drop lands.
	public func downloadFileDrag(
		_ download: BrowserDownload,
		dragChanged: (@MainActor (Bool) -> Void)? = nil
	) -> some View {
		modifier(DownloadFileDragModifier(url: DownloadFileDrag.fileURL(for: download), dragChanged: dragChanged))
	}
}

private struct DownloadFileDragModifier: ViewModifier {
	internal let url: URL?
	internal let dragChanged: (@MainActor (Bool) -> Void)?

	@SwiftUI.State
	private var watch: DownloadFileDragWatch = .init()

	internal func body(content: Content) -> some View {
		if let url {
			content
				.onDrag {
					watch.begin(dragChanged)
					return DownloadFileDrag.itemProvider(for: url)
				} preview: {
					Image(nsImage: DownloadFileDrag.icon(for: url))
						.resizable()
						.scaledToFit()
						.frame(width: DownloadFileDrag.imageSide, height: DownloadFileDrag.imageSide)
				}
				.onDragSessionUpdated { session in
					if case .ended = session.phase { watch.end() }
				}
				.onDisappear { watch.end() }
		} else {
			content
		}
	}
}

/// Tells a row's panel when its drag is over. The session's own end comes first; the pointer
/// moving with its button up, in Arx or another app, also means it's over, in case the session's
/// end doesn't reach a row whose panel has moved on.
@MainActor
private final class DownloadFileDragWatch {
	private var dragChanged: (@MainActor (Bool) -> Void)?
	private var monitors: [Any] = []

	internal nonisolated init() {}

	internal func begin(_ dragChanged: (@MainActor (Bool) -> Void)?) {
		end()
		guard let dragChanged else { return }

		self.dragChanged = dragChanged
		dragChanged(true)

		// While the drag runs the pointer only drags, so a plain move or a new press comes after it.
		let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown]
		if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
			self?.end()
			return event
		}) {
			monitors.append(local)
		}
		if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
			MainActor.assumeIsolated { self?.end() }
		}) {
			monitors.append(global)
		}
	}

	internal func end() {
		monitors.forEach(NSEvent.removeMonitor)
		monitors = []
		guard let dragChanged else { return }

		self.dragChanged = nil
		dragChanged(false)
	}
}

import BrowserCore
import Foundation
import WebKit

// MARK: - Media (DEV-1366)

/// What a WebKit page plays now, as its media script reports it: the sidebar's player, the Media
/// list and Picture in Picture show it as a Chromium page's media session.
public struct WebKitPageMedia: Equatable, Sendable {
	/// Changes with each element and each document, so a control meant for the previous one is
	/// refused.
	public var track: UInt64

	/// The page's Media Session title, or its document title when it names none.
	public var title: String

	/// The page's Media Session artist; empty when it names none.
	public var artist: String
	public var isPlaying: Bool

	/// A video that shows a picture, rather than sound alone.
	public var hasVideo: Bool

	/// Floating in WebKit's own Picture in Picture window.
	public var isInPictureInPicture: Bool

	/// The video takes Picture in Picture: WebKit supports it and the page doesn't forbid it.
	public var allowsPictureInPicture: Bool

	/// The media has a length, so it can be sought.
	public var isSeekable: Bool

	public init(
		track: UInt64,
		title: String,
		artist: String = "",
		isPlaying: Bool,
		hasVideo: Bool,
		isInPictureInPicture: Bool = false,
		allowsPictureInPicture: Bool = true,
		isSeekable: Bool = false
	) {
		self.track = track
		self.title = title
		self.artist = artist
		self.isPlaying = isPlaying
		self.hasVideo = hasVideo
		self.isInPictureInPicture = isInPictureInPicture
		self.allowsPictureInPicture = allowsPictureInPicture
		self.isSeekable = isSeekable
	}

	/// What the sidebar's player and the Media list may ask of it.
	public var actions: Set<BrowserMediaSource.Action> {
		var actions: Set<BrowserMediaSource.Action> = [isPlaying ? .pause : .play]
		if isSeekable { actions.insert(.seek) }
		if hasVideo, allowsPictureInPicture {
			actions.insert(isInPictureInPicture ? .exitPictureInPicture : .enterPictureInPicture)
		}
		return actions
	}
}

/// Where a WebKit page's media is, from its last report.
public struct WebKitPageMediaPosition: Equatable, Sendable {
	/// Seconds.
	public var position: Double
	public var duration: Double?
	public var playbackRate: Double
	public var isMuted: Bool

	/// When the page reported it, so the position can run on from there while playing.
	public var reportedAt: ContinuousClock.Instant

	public init(
		position: Double,
		duration: Double?,
		playbackRate: Double,
		isMuted: Bool,
		reportedAt: ContinuousClock.Instant = .now
	) {
		self.position = position
		self.duration = duration
		self.playbackRate = playbackRate
		self.isMuted = isMuted
		self.reportedAt = reportedAt
	}

	/// The position now, run on from the report at the playback rate while playing.
	public func position(
		at now: ContinuousClock.Instant = .now,
		isPlaying: Bool
	) -> Double {
		guard isPlaying else { return position }

		let elapsed = Double((now - reportedAt).components.seconds)
		+ Double((now - reportedAt).components.attoseconds) / 1e18
		let value = position + max(elapsed, 0) * playbackRate
		return duration.map { min(value, $0) } ?? value
	}
}

/// A control for a WebKit page's media.
public enum WebKitPageMediaControl: Equatable, Sendable {
	case play
	case pause
	case seek(Double)
	case enterPictureInPicture
	case exitPictureInPicture

	/// Mutes or unmutes every audio and video element of the page (DEV-1375): what an agent's
	/// mute does to a WebKit tab, which has no Chromium page to mute.
	case setMuted(Bool)
}

extension WebKitPage {
	/// Starts reporting the media of every document the main frame loads.
	internal func watchMedia() {
		let controller = webView.configuration.userContentController
		controller.addUserScript(WebKitPageMediaScript.userScript)
		controller.add(
			WebKitPageMediaMessages(self),
			contentWorld: Self.scriptWorld,
			name: WebKitPageMediaScript.handlerName
		)
	}

	internal func stopWatchingMedia() {
		webView.configuration.userContentController.removeScriptMessageHandler(
			forName: WebKitPageMediaScript.handlerName,
			contentWorld: Self.scriptWorld
		)
		onMedia = nil
	}

	/// A new document plays nothing until its script says so.
	internal func mediaDocumentCommitted() {
		mediaDocument &+= 1
		guard media != nil else { return }

		media = nil
		mediaPosition = nil
		onMedia?(nil)
	}

	/// Takes one of the media script's reports.
	internal func receiveMedia(_ body: Any) {
		guard let report = body as? [String: Any] else { return }
		guard report["active"] as? Bool == true else {
			guard media != nil else { return }

			media = nil
			mediaPosition = nil
			onMedia?(nil)
			return
		}

		let element = (report["element"] as? NSNumber)?.uint64Value ?? 0
		let documentTitle = navigation.title ?? ""
		let title = (report["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? documentTitle
		let next = WebKitPageMedia(
			track: (mediaDocument << 24) | (element & 0xFF_FFFF),
			title: title,
			artist: report["artist"] as? String ?? "",
			isPlaying: report["playing"] as? Bool ?? false,
			hasVideo: report["video"] as? Bool ?? false,
			isInPictureInPicture: report["pip"] as? Bool ?? false,
			allowsPictureInPicture: report["pipAllowed"] as? Bool ?? false,
			isSeekable: report["seekable"] as? Bool ?? false
		)
		if let position = (report["position"] as? NSNumber)?.doubleValue, position.isFinite {
			let duration = (report["duration"] as? NSNumber)?.doubleValue
			mediaPosition = .init(
				position: position,
				duration: duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil },
				playbackRate: (report["rate"] as? NSNumber)?.doubleValue ?? 1,
				isMuted: report["muted"] as? Bool ?? false
			)
		}
		guard next != media else { return }

		media = next
		onMedia?(next)
	}

	/// Hands `control` to the element the page reported. False when it reports nothing.
	@discardableResult
	public func control(_ control: WebKitPageMediaControl) -> Bool {
		guard media != nil else { return false }

		let (name, argument): (String, Double) = switch control {
		case .play: ("play", 0)
		case .pause: ("pause", 0)
		case let .seek(seconds): ("seek", seconds)
		case .enterPictureInPicture: ("enterPictureInPicture", 0)
		case .exitPictureInPicture: ("exitPictureInPicture", 0)
		case let .setMuted(isMuted): ("mute", isMuted ? 1 : 0)
		}
		let webView = webView
		Task { @MainActor in
			_ = try? await webView.callAsyncJavaScript(
				WebKitPageMediaScript.control,
				arguments: ["action": name, "value": argument],
				in: nil,
				contentWorld: WebKitPage.scriptWorld
			)
		}
		return true
	}
}

/// The media script: in Arx's own world, so the page can't see or change it, on the main frame.
@MainActor
internal enum WebKitPageMediaScript {
	internal static let handlerName: String = "arxMedia"

	internal static let userScript = WKUserScript(
		source: source,
		injectionTime: .atDocumentStart,
		forMainFrameOnly: true,
		in: WebKitPage.scriptWorld
	)

	/// Watches every `video` and `audio` element through media events, which reach the document in
	/// the capture phase, and reports the one that matters: the one playing, else the last one that
	/// played, paused, until it leaves the document. An element that never played isn't reported. It reports again at most every 250 ms, and every second while playing, for the
	/// position.
	internal static let source: String = """
	(() => {
		const handler = window.webkit?.messageHandlers?.\(handlerName);
		if (!handler || window.__arxMedia) return;
		const ids = new WeakMap();
		let next = 1;
		let last = null;
		let timer = 0;
		const id = (element) => {
			if (!ids.has(element)) ids.set(element, next++);
			return ids.get(element);
		};
		const pick = () => {
			const elements = [...document.querySelectorAll('video, audio')];
			const playing = elements.find((element) => !element.paused && !element.ended);
			if (playing) last = playing;
			if (last && !last.isConnected) last = null;
			return playing || last;
		};
		const inPicture = (element) => element.webkitPresentationMode === 'picture-in-picture'
			|| document.pictureInPictureElement === element;
		const report = () => {
			timer = 0;
			const element = pick();
			if (!element) {
				handler.postMessage({ active: false });
				return;
			}
			const metadata = navigator.mediaSession?.metadata;
			const video = element instanceof HTMLVideoElement && (element.videoWidth > 0 || element.readyState < 1);
			const duration = element.duration;
			handler.postMessage({
				active: true,
				element: id(element),
				playing: !element.paused && !element.ended,
				video,
				pip: inPicture(element),
				pipAllowed: video && typeof element.webkitSetPresentationMode === 'function',
				seekable: Number.isFinite(duration) && duration > 0,
				title: metadata?.title || '',
				artist: metadata?.artist || '',
				position: element.currentTime,
				duration: Number.isFinite(duration) ? duration : null,
				rate: element.playbackRate,
				muted: element.muted
			});
		};
		const schedule = () => { if (!timer) timer = setTimeout(report, 250); };
		window.__arxMedia = { pick, report };
		const events = [
			'play', 'playing', 'pause', 'ended', 'emptied', 'loadedmetadata', 'durationchange',
			'ratechange', 'volumechange', 'seeked', 'enterpictureinpicture', 'leavepictureinpicture',
			'webkitpresentationmodechanged'
		];
		for (const type of events) document.addEventListener(type, schedule, true);
		setInterval(() => {
			const element = pick();
			if (element && !element.paused) schedule();
		}, 1000);
	})();
	"""

	/// Runs one control on the element the script reports; `action` and `value` are arguments.
	internal static let control: String = """
	const media = window.__arxMedia;
	const element = media?.pick();
	if (!element) return false;
	switch (action) {
	case 'play': element.play()?.catch(() => {}); break;
	case 'pause': element.pause(); break;
	case 'seek': element.currentTime = value; break;
	case 'enterPictureInPicture':
		element.disablePictureInPicture = false;
		element.webkitSetPresentationMode('picture-in-picture');
		break;
	case 'exitPictureInPicture': element.webkitSetPresentationMode('inline'); break;
	case 'mute':
		for (const each of document.querySelectorAll('audio, video')) each.muted = value !== 0;
		break;
	}
	media.report();
	return true;
	"""
}

/// The media script's messages, held weakly so the page's controller doesn't keep the page alive.
private final class WebKitPageMediaMessages: NSObject, WKScriptMessageHandler {
	private weak var page: WebKitPage?

	internal init(_ page: WebKitPage) {
		self.page = page
	}

	internal func userContentController(
		_ userContentController: WKUserContentController,
		didReceive message: WKScriptMessage
	) {
		MainActor.assumeIsolated { page?.receiveMedia(message.body) }
	}
}

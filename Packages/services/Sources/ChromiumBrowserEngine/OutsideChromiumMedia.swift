import BrowserCore
import Foundation

/// A track a tab's page plays outside Chromium, such as Spotify's through Arx's FairPlay helper
/// (DEV-1147) or a WebKit page's video (DEV-1366). Chromium's media session hears nothing of it, so
/// the engine's media sources take it from here: the tab's speaker, the Media page and their
/// controls see it as any other source, in place of whatever Chromium reports for that tab.
public struct OutsideChromiumMedia: Equatable, Sendable {
	/// The profile of a tab Chromium has no page for, such as one a WebKit page shows. Nil when the
	/// tab's Chromium page names it.
	public var profileID: Profile.ID?

	/// Changes with each track, so a control meant for the previous one is refused.
	public var track: UInt64
	public var title: String
	public var artist: String
	public var site: MediaSite?

	/// Playing or paused.
	public var playback: BrowserMediaSource.Playback

	/// What the page's own player takes: play, pause, and its next and previous track.
	public var actions: Set<BrowserMediaSource.Action>

	/// A video rather than sound alone.
	public var hasVideo: Bool

	/// Floating in Picture in Picture, which for a WebKit page is WebKit's own window.
	public var isInPictureInPicture: Bool

	public init(
		profileID: Profile.ID? = nil,
		track: UInt64,
		title: String,
		artist: String = "",
		site: MediaSite? = nil,
		playback: BrowserMediaSource.Playback,
		actions: Set<BrowserMediaSource.Action>,
		hasVideo: Bool = false,
		isInPictureInPicture: Bool = false
	) {
		self.profileID = profileID
		self.track = track
		self.title = title
		self.artist = artist
		self.site = site
		self.playback = playback
		self.actions = actions
		self.hasVideo = hasVideo
		self.isInPictureInPicture = isInPictureInPicture
	}
}

/// Where an outside track is now, read when a control needs it (DEV-1366).
public struct OutsideChromiumMediaPosition: Equatable, Sendable {
	/// Seconds.
	public var position: Double?

	/// Seconds; nil when unknown or live.
	public var duration: Double?
	public var playbackRate: Double?
	public var isMuted: Bool

	public init(
		position: Double? = nil,
		duration: Double? = nil,
		playbackRate: Double? = nil,
		isMuted: Bool = false
	) {
		self.position = position
		self.duration = duration
		self.playbackRate = playbackRate
		self.isMuted = isMuted
	}
}

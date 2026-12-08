import Foundation

extension AppUpdaterClient {
	/// Sparkle's go-ahead for Install and Relaunch, held while Arx's own quit runs (DEV-1491).
	///
	/// Sparkle's installer reopens the app only when this go-ahead reaches it: its "relaunch" flag
	/// is set by the message the go-ahead sends and is off otherwise. Holding it and never sending
	/// it installed the update at quit and left Arx closed. It's sent once Chromium has stopped and
	/// the helpers have exited: by then the quit Sparkle asks for in return has nothing left to do,
	/// because Arx never runs its event loop again.
	public struct PostponedRelaunch {
		private var resume: (() -> Void)?

		public init() {}

		/// Whether a relaunch is waiting for the quit.
		public var isHeld: Bool {
			resume != nil
		}

		/// Keeps Sparkle's go-ahead until Arx has quit.
		public mutating func hold(_ resume: @escaping () -> Void) {
			self.resume = resume
		}

		/// The quit didn't happen. The update still installs at the next quit, but that quit is
		/// the person's own and doesn't reopen Arx.
		public mutating func drop() {
			resume = nil
		}

		/// Sends the held go-ahead, then waits `delivery` so Sparkle's message leaves before the
		/// process exits. Returns whether there was one to send.
		@discardableResult
		public mutating func send(
			delivery: Duration = .milliseconds(250),
			sleep: (Duration) -> Void = { duration in
				let (seconds, attoseconds) = duration.components
				Thread.sleep(forTimeInterval: TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18)
			}
		) -> Bool {
			guard let resume
			else { return false }

			self.resume = nil
			resume()
			sleep(delivery)
			return true
		}
	}
}

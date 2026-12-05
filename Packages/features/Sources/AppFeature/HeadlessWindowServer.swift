import CoreGraphics
import Darwin
import Foundation
import SystemConfiguration
import _ComposableArchitecture

/// The window server's view of this process's login session (DEV-596).
internal struct LoginSessionClient: Sendable {
	/// What the window server reports for the session this process is in.
	internal struct Session: Equatable, Sendable {
		/// Someone has logged in: a user's desktop, not the login window.
		internal var isLoginDone: Bool

		/// The session has the console, rather than being switched away from.
		internal var isOnConsole: Bool

		internal init(
			isLoginDone: Bool,
			isOnConsole: Bool
		) {
			self.isLoginDone = isLoginDone
			self.isOnConsole = isOnConsole
		}
	}

	/// Nil outside a Quartz GUI session: a plain SSH login, a launchd daemon, a CI job
	/// started from one, or a disabled window server.
	internal var current: @Sendable () -> Session?

	internal init(current: @escaping @Sendable () -> Session?) {
		self.current = current
	}
}

extension LoginSessionClient: DependencyKey {
	internal static var liveValue: Self {
		.init(current: {
			guard let dictionary = CGSessionCopyCurrentDictionary() as? [String: Any]
			else { return nil }

			// `CGSession.h` defines the keys with `CFSTR`, which Swift doesn't import.
			return .init(
				isLoginDone: dictionary["kCGSessionLoginDoneKey"] as? Bool ?? false,
				isOnConsole: dictionary["kCGSSessionOnConsoleKey"] as? Bool ?? false
			)
		})
	}

	internal static var testValue: Self {
		.init(current: unimplemented("LoginSessionClient.current", placeholder: nil))
	}
}

/// What a process outside a GUI session can find out about the window server (DEV-869),
/// each question only as safe as the ones before it allow.
internal struct WindowServerClient: Sendable {
	/// Whether someone, not the login window, is logged in at the console. Asks
	/// configd, not the window server.
	internal var hasConsoleUser: @Sendable () -> Bool

	/// Whether the window server's service is in this process's bootstrap namespace.
	/// A lookup only: it opens no connection.
	internal var isReachable: @Sendable () -> Bool

	/// The displays the window server has online. Connects to it, so it's asked only
	/// once the two questions above said yes.
	internal var displayCount: @Sendable () -> Int

	internal init(
		hasConsoleUser: @escaping @Sendable () -> Bool,
		isReachable: @escaping @Sendable () -> Bool,
		displayCount: @escaping @Sendable () -> Int
	) {
		self.hasConsoleUser = hasConsoleUser
		self.isReachable = isReachable
		self.displayCount = displayCount
	}
}

extension WindowServerClient: DependencyKey {
	/// The window server's Mach service, which the probe of 5 December 2026 found
	/// in a LaunchDaemon's namespace while someone was logged in at the console.
	internal static let serviceName: String = "com.apple.windowserver.active"

	internal static var liveValue: Self {
		.init(
			hasConsoleUser: {
				guard let user = SCDynamicStoreCopyConsoleUser(nil, nil, nil) as String?
				else { return false }

				// At the login window, configd reports loginwindow as the console user.
				return !user.isEmpty && user != "loginwindow"
			},
			isReachable: { lookUp(serviceName) },
			displayCount: {
				var count: UInt32 = 0
				guard CGGetOnlineDisplayList(0, nil, &count) == .success else { return 0 }
				return Int(count)
			}
		)
	}

	internal static var testValue: Self {
		.init(
			hasConsoleUser: unimplemented("WindowServerClient.hasConsoleUser", placeholder: false),
			isReachable: unimplemented("WindowServerClient.isReachable", placeholder: false),
			displayCount: unimplemented("WindowServerClient.displayCount", placeholder: 0)
		)
	}

	/// `bootstrap_look_up`, which Swift doesn't import, through the dynamic loader.
	private static func lookUp(_ service: String) -> Bool {
		typealias LookUp = @convention(c) (
			mach_port_t,
			UnsafePointer<CChar>,
			UnsafeMutablePointer<mach_port_t>
		) -> kern_return_t

		var bootstrap: mach_port_t = 0
		guard
			task_get_special_port(mach_task_self_, TASK_BOOTSTRAP_PORT, &bootstrap) == KERN_SUCCESS,
			let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "bootstrap_look_up")
		else { return false }

		let lookUp = unsafeBitCast(symbol, to: LookUp.self)
		var port: mach_port_t = 0
		let result = service.withCString { lookUp(bootstrap, $0, &port) }
		if port != 0 { mach_port_deallocate(mach_task_self_, port) }
		mach_port_deallocate(mach_task_self_, bootstrap)
		return result == KERN_SUCCESS
	}
}

extension DependencyValues {
	internal var loginSession: LoginSessionClient {
		get { self[LoginSessionClient.self] }
		set { self[LoginSessionClient.self] = newValue }
	}

	internal var windowServer: WindowServerClient {
		get { self[WindowServerClient.self] }
		set { self[WindowServerClient.self] = newValue }
	}
}

/// A headless run hosts Chromium's compositor through the window server, so it needs
/// one it can use (DEV-596, DEV-869). Inside a logged-in GUI session that's a given,
/// with or without a display. Outside one (a LaunchDaemon, an SSH login, a CI job)
/// the window server still serves a process while someone is logged in at the
/// console, so the run goes on when its service is reachable and has a display.
/// With nobody logged in, nothing is supported. Checked before the profile lock and
/// the engine, so a refused run leaves nothing behind.
internal enum HeadlessWindowServer {
	internal static let diagnosticPrefix: String = "ARX_HEADLESS_SESSION"

	/// Where the run's window server comes from.
	internal enum Host: String, Equatable, Sendable {
		/// The process is in a logged-in GUI session.
		case session

		/// The process is outside any GUI session, while someone is logged in at the console.
		case sessionless

		/// Someone may answer a prompt the run causes.
		internal var isInteractive: Bool { self == .session }
	}

	/// What the probes found, as far as the decision asked them.
	internal struct Findings: Equatable, Sendable {
		internal var session: LoginSessionClient.Session?
		internal var hasConsoleUser: Bool?
		internal var isReachable: Bool?
		internal var displayCount: Int?
		internal var host: Host?

		internal init(
			session: LoginSessionClient.Session? = nil,
			hasConsoleUser: Bool? = nil,
			isReachable: Bool? = nil,
			displayCount: Int? = nil,
			host: Host? = nil
		) {
			self.session = session
			self.hasConsoleUser = hasConsoleUser
			self.isReachable = isReachable
			self.displayCount = displayCount
			self.host = host
		}
	}

	/// Asks each probe only once the ones before it make it safe and needed.
	internal static func evaluate(
		session: LoginSessionClient.Session?,
		windowServer: WindowServerClient
	) -> Findings {
		var findings = Findings(session: session)
		if let session {
			// The login window's session before anyone logs in serves no user.
			findings.host = session.isLoginDone ? .session : nil
			return findings
		}

		let hasConsoleUser = windowServer.hasConsoleUser()
		findings.hasConsoleUser = hasConsoleUser
		guard hasConsoleUser else { return findings }

		let isReachable = windowServer.isReachable()
		findings.isReachable = isReachable
		guard isReachable else { return findings }

		let displayCount = windowServer.displayCount()
		findings.displayCount = displayCount
		findings.host = displayCount > 0 ? .sessionless : nil
		return findings
	}

	/// Reports what the probes found on stderr, then throws `windowServerUnavailable`
	/// unless the run has a window server it can use.
	@discardableResult
	internal static func check() throws(HeadlessFailure) -> Host {
		@Dependency(\.loginSession)
		var loginSession

		@Dependency(\.windowServer)
		var windowServer

		let findings = evaluate(session: loginSession.current(), windowServer: windowServer)
		FileHandle.standardError.write(Data((diagnostic(findings) + "\n").utf8))
		guard let host = findings.host else { throw .windowServerUnavailable }
		return host
	}

	/// `ARX_HEADLESS_SESSION session=… … host=session|sessionless|none`, naming only
	/// what was asked.
	internal static func diagnostic(_ findings: Findings) -> String {
		var fields: [String] = []
		if let session = findings.session {
			fields.append("session=true loginDone=\(session.isLoginDone) console=\(session.isOnConsole)")
		} else {
			fields.append("session=false")
		}
		if let hasConsoleUser = findings.hasConsoleUser {
			fields.append("consoleUser=\(hasConsoleUser)")
		}
		if let isReachable = findings.isReachable {
			fields.append("windowServer=\(isReachable)")
		}
		if let displayCount = findings.displayCount {
			fields.append("displays=\(displayCount)")
		}
		fields.append("host=\(findings.host?.rawValue ?? "none")")
		return ([diagnosticPrefix] + fields).joined(separator: " ")
	}
}

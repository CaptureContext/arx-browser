import CustomDump
import Foundation
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature

/// DEV-596, DEV-869: a headless run goes on wherever the window server serves it, and
/// fails before the engine starts where it doesn't.
@Suite(.dependencies)
internal struct HeadlessWindowServerTests {
	private static func windowServer(
		consoleUser: Bool,
		reachable: Bool,
		displays: Int
	) -> WindowServerClient {
		.init(
			hasConsoleUser: { consoleUser },
			isReachable: { reachable },
			displayCount: { displays }
		)
	}

	/// A Terminal, a LaunchAgent in the `Aqua` session, `launchctl asuser`: the session
	/// is enough, with or without a display (DEV-865), and nothing else is asked.
	@Test(arguments: [true, false])
	internal func aLoggedInGUISessionRunsWithoutAskingTheWindowServer(isOnConsole: Bool) throws {
		let host = try withDependencies {
			$0.loginSession = .init(current: { .init(isLoginDone: true, isOnConsole: isOnConsole) })
		} operation: {
			try HeadlessWindowServer.check()
		}
		#expect(host == .session)
		#expect(host.isInteractive)
	}

	/// A LaunchDaemon, SSH login or CI job while someone is logged in at the console:
	/// no session dictionary, but the window server serves the process.
	@Test
	internal func aDaemonWhileSomeoneIsLoggedInAtTheConsoleRuns() throws {
		let host = try withDependencies {
			$0.loginSession = .init(current: { nil })
			$0.windowServer = Self.windowServer(consoleUser: true, reachable: true, displays: 1)
		} operation: {
			try HeadlessWindowServer.check()
		}
		#expect(host == .sessionless)
		#expect(!host.isInteractive)
	}

	/// Nobody logged in: the window server is never asked, and the run fails cleanly.
	@Test
	internal func withNobodyLoggedInTheRunIsRefusedWithoutTouchingTheWindowServer() {
		#expect(throws: HeadlessFailure.windowServerUnavailable) {
			try withDependencies {
				$0.loginSession = .init(current: { nil })
				$0.windowServer = .init(
					hasConsoleUser: { false },
					isReachable: unimplemented("isReachable", placeholder: true),
					displayCount: unimplemented("displayCount", placeholder: 1)
				)
			} operation: {
				try HeadlessWindowServer.check()
			}
		}
	}

	@Test
	internal func anUnreachableWindowServerIsRefusedBeforeConnecting() {
		#expect(throws: HeadlessFailure.windowServerUnavailable) {
			try withDependencies {
				$0.loginSession = .init(current: { nil })
				$0.windowServer = .init(
					hasConsoleUser: { true },
					isReachable: { false },
					displayCount: unimplemented("displayCount", placeholder: 1)
				)
			} operation: {
				try HeadlessWindowServer.check()
			}
		}
	}

	@Test
	internal func outsideASessionADisplayIsRequired() {
		#expect(throws: HeadlessFailure.windowServerUnavailable) {
			try withDependencies {
				$0.loginSession = .init(current: { nil })
				$0.windowServer = Self.windowServer(consoleUser: true, reachable: true, displays: 0)
			} operation: {
				try HeadlessWindowServer.check()
			}
		}
	}

	@Test
	internal func theLoginWindowBeforeAnyoneLogsInFails() {
		#expect(throws: HeadlessFailure.windowServerUnavailable) {
			try withDependencies {
				$0.loginSession = .init(current: { .init(isLoginDone: false, isOnConsole: true) })
			} operation: {
				try HeadlessWindowServer.check()
			}
		}
	}

	@Test
	internal func theFailureIsAStartupFailureThatNamesItsReason() {
		let failure: HeadlessFailure = .windowServerUnavailable
		#expect(failure.code == "startupFailed")
		#expect(failure.reason == "windowServerUnavailable")
		#expect(failure.exitCode == 70)
		#expect(failure.message.contains("logged in at the console"))
		#expect(failure.message.contains("DEVELOPMENT.md › Headless runs"))
		#expect(failure.fields["reason"] as? String == "windowServerUnavailable")
		#expect(failure.fields["code"] as? String == "startupFailed")
	}

	@Test
	internal func theDiagnosticNamesWhatTheProbesSaw() {
		expectNoDifference(
			HeadlessWindowServer.diagnostic(.init(session: .init(isLoginDone: true, isOnConsole: false), host: .session)),
			"ARX_HEADLESS_SESSION session=true loginDone=true console=false host=session"
		)
		expectNoDifference(
			HeadlessWindowServer.diagnostic(.init(hasConsoleUser: true, isReachable: true, displayCount: 1, host: .sessionless)),
			"ARX_HEADLESS_SESSION session=false consoleUser=true windowServer=true displays=1 host=sessionless"
		)
		expectNoDifference(
			HeadlessWindowServer.diagnostic(.init(hasConsoleUser: false)),
			"ARX_HEADLESS_SESSION session=false consoleUser=false host=none"
		)
	}
}

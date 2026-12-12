import AppKit
import Darwin
import Foundation

extension BrowserApplication {
	/// Only the regular browser may continue to relocation, the engine and the workspace.
	@MainActor
	public static func runOnboardingCheckIfRequested() {
		switch OnboardingCheckLaunch(arguments: CommandLine.arguments) {
		case .ordinary, .afterCheck:
			return

		case .invalid:
			FileHandle.standardError.write(Data("Run Arx --onboarding-check on its own.\n".utf8))
			exit(EX_USAGE)

		case .check:
			let process = ProcessInfo.processInfo
			let environment = process.environment
			let host = OnboardingCheckHost()
			host.run {
				try await OnboardingCheckLaunch.openBrowser(
					bundleIdentifier: Bundle.main.bundleIdentifier,
					bundleURL: Bundle.main.bundleURL,
					processIdentifier: process.processIdentifier,
					environment: environment,
					running: { identifier in
						NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
							.filter { !$0.isTerminated }
							.map { app in
								.init(processIdentifier: app.processIdentifier) { app.activate() }
							}
					},
					open: { url, configuration in
						_ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
					}
				)
			}
			exit(EXIT_SUCCESS)
		}
	}
}

internal enum OnboardingCheckLaunch: Equatable {
	case ordinary
	case invalid
	case check
	case afterCheck

	private static let checkArgument: String = "--onboarding-check"
	private static let handoffArgument: String = "--arx-after-onboarding-check"

	internal init(arguments: [String]) {
		var remaining = arguments.dropFirst()
		let options = remaining.prefix { $0 != "--" }
		guard options.contains(Self.checkArgument) || options.contains(Self.handoffArgument) else {
			self = .ordinary
			return
		}

		// LaunchServices and Xcode can supply process metadata and language overrides. Never
		// combine a check or its handoff with another command, a URL or positional arguments.
		// A relaunch that replays the handoff marker with other arguments
		// should continue normally. Only an explicit mixed check is invalid.
		let fallback: Self = options.contains(Self.checkArgument) ? .invalid : .ordinary
		var mode: Self = .ordinary
		while let option = remaining.popFirst() {
			switch option {
			case Self.checkArgument where mode == .ordinary:
				mode = .check

			case Self.handoffArgument where mode == .ordinary:
				mode = .afterCheck

			case _ where option.hasPrefix("-psn_"):
				continue

			case "-NSDocumentRevisionsDebugMode", "-ApplePersistenceIgnoreState":
				guard let value = remaining.popFirst(), value == "YES" || value == "NO" else {
					self = fallback
					return
				}

			case "-AppleLanguages", "-AppleLocale":
				guard
					let value = remaining.popFirst(),
					!value.isEmpty,
					!value.hasPrefix("-")
				else {
					self = fallback
					return
				}

			case "--" where remaining.isEmpty:
				break

			default:
				self = fallback
				return
			}
		}
		self = mode
	}

	internal struct RunningBrowser {
		internal let processIdentifier: pid_t
		internal let activate: @MainActor () -> Bool

		internal init(
			processIdentifier: pid_t,
			activate: @escaping @MainActor () -> Bool
		) {
			self.processIdentifier = processIdentifier
			self.activate = activate
		}
	}

	/// Reuse the regular browser whenever possible. A refused activation must never
	/// cause another process to open the same workspace.
	@MainActor
	internal static func openBrowser(
		bundleIdentifier: String?,
		bundleURL: URL,
		processIdentifier: pid_t,
		environment: [String: String],
		running: (String) -> [RunningBrowser],
		open: @MainActor (URL, NSWorkspace.OpenConfiguration) async throws -> Void
	) async throws {
		guard
			let bundleIdentifier,
			!bundleIdentifier.isEmpty,
			bundleURL.isFileURL
		else { throw CocoaError(.executableNotLoadable) }

		if let browser = running(bundleIdentifier).first(where: { $0.processIdentifier != processIdentifier }) {
			guard browser.activate() else { throw CocoaError(.executableNotLoadable) }
			return
		}

		// The check still owns an AppKit event loop. Chromium must install its own
		// NSApplication subclass in a fresh instance of this bundle.
		let configuration: NSWorkspace.OpenConfiguration = .init()
		configuration.createsNewApplicationInstance = true
		configuration.promptsUserIfNeeded = false
		configuration.arguments = [Self.handoffArgument]
		configuration.environment = environment.filter { $0.key.hasPrefix("ARX_") }
		try await open(bundleURL, configuration)
	}
}

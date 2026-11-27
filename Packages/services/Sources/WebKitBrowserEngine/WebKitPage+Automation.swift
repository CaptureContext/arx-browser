import AppKit
import BrowserCore
import BrowserEngineClient
import Foundation
import WebKit

// MARK: - Agents (DEV-1373)

/// What an agent's action on a WebKit page did, as `WebKitPageAutomationScript` reports it.
internal struct WebKitAutomationOutcome: Equatable, Sendable {
	internal enum Disposition: String, Sendable {
		case notDispatched
		case dispatched
		case possiblyDispatched
		case unchanged
	}

	internal var disposition: Disposition
	internal var failure: AutomationFailure?
}

extension WebKitAutomationOutcome {
	/// A click never leaves the page as it was: the script reports one it sent as dispatched.
	internal var clickDisposition: AutomationClickDisposition {
		switch disposition {
		case .notDispatched: .notDispatched
		case .dispatched, .unchanged: .dispatched
		case .possiblyDispatched: .possiblyDispatched
		}
	}

	internal var formDisposition: AutomationFormDisposition {
		switch disposition {
		case .notDispatched: .notDispatched
		case .dispatched: .dispatched
		case .possiblyDispatched: .possiblyDispatched
		case .unchanged: .unchanged
		}
	}

	internal var scrollDisposition: AutomationScrollDisposition {
		switch disposition {
		case .notDispatched: .notDispatched
		case .dispatched: .dispatched
		case .possiblyDispatched: .possiblyDispatched
		case .unchanged: .unchanged
		}
	}
}

/// One action an agent asks of a reference in its latest snapshot.
internal enum WebKitAutomationAction: Sendable {
	case click
	case form(AutomationFormRequest)
	case scroll(AutomationScrollRequest.Axis, delta: Double)
}

extension WebKitPage {
	/// The main frame's current document, for agents' document-bound reads and actions: 1 for the
	/// first, and one more with each document the page commits.
	public var automationDocument: UInt64 { unload.document &+ 1 }

	/// Shown in a visible window, so its snapshot is what the person sees.
	internal var isVisibleForAutomationCapture: Bool {
		guard let window = webView.window else { return false }
		return window.isVisible
		&& window.occlusionState.contains(.visible)
		&& !webView.isHiddenOrHasHiddenAncestor
		&& webView.bounds.width >= 1
		&& webView.bounds.height >= 1
	}

	/// The page as `browser_inspect` reads it, in Arx's own world; `scope` binds its references.
	internal func automationInspect(
		_ request: AutomationInspectionRequest,
		scope: UUID
	) async throws(AutomationFailure) -> PageInspectionSnapshot {
		// Child frames are read where they are, and each iframe names the frame it shows
		// (DEV-1375).
		let children = await childFrames()
		var frame: WKFrameInfo?
		if let frameID = request.frameID, let child = automationFrames[frameID] { frame = child }
		let command: [String: Any] = [
			"frames": Dictionary(children.map { ($0.path, $0.id) }, uniquingKeysWith: { first, _ in first }),
			"action": "inspect",
			"scope": scope.uuidString,
			"frameID": request.frameID ?? NSNull(),
			"windowStart": request.windowStart,
			"maximumNodes": request.maximumNodes,
			"maximumTextBytes": request.maximumTextBytes,
			"maximumOutputBytes": 114_688,
			"formValues": request.includesFormValues,
			"bounds": request.includesBounds,
			"zoom": zoom,
		]
		let text: String
		do throws(BrowserDeveloperFailure) {
			text = try await run(command, maximumBytes: 262_144, frame: frame)
		} catch {
			throw Self.inspectionFailure(error)
		}

		struct Reply: Decodable {
			var f: String?
			var snapshot: PageInspectionSnapshot?
		}
		guard let reply = try? JSONDecoder().decode(Reply.self, from: Data(text.utf8))
		else { throw .engineFailed }

		if let failure = reply.f { throw AutomationFailure(rawValue: failure) ?? .engineFailed }
		guard let snapshot = reply.snapshot else { throw .engineFailed }

		return snapshot
	}

	/// Performs `action` on `reference` of the scope's latest snapshot. A failure before the
	/// script dispatched anything is `notDispatched`; one that may have come after is
	/// `possiblyDispatched`.
	internal func automationAct(
		_ action: WebKitAutomationAction,
		scope: UUID,
		frameID: String,
		snapshotID: String,
		reference: String
	) async -> WebKitAutomationOutcome {
		let frame = automationFrames[frameID]
		var command: [String: Any] = [
			"action": "act",
			"scope": scope.uuidString,
			"snapshotID": snapshotID,
			"reference": reference,
			"zoom": zoom,
		]
		switch action {
		case .click:
			command["kind"] = "click"

		case let .form(request):
			command["kind"] = request.kind.rawValue
			command["value"] = request.value
			if let values = request.values { command["values"] = values }
			if let checked = request.checked { command["checked"] = checked }
			if let modifiers = request.keyModifiers { command["modifiers"] = modifiers.map(\.rawValue) }
			if let pointer = request.pointer {
				if let point = pointer.point { command["point"] = ["x": point.x, "y": point.y] }
				if let destination = pointer.destinationPoint {
					command["destinationPoint"] = ["x": destination.x, "y": destination.y]
				}
				if let destination = pointer.destinationReference { command["destinationReference"] = destination }
				command["clickCount"] = pointer.clickCount
				command["modifiers"] = pointer.modifiers.map(\.rawValue)
				command["steps"] = pointer.steps
			}
			if request.kind == .upload {
				return await automationUpload(request, command: command, frame: frame)
			}

		case let .scroll(axis, delta):
			command["kind"] = "scroll"
			command["axis"] = axis.rawValue
			command["delta"] = delta
		}

		return await run(act: command, frame: frame)
	}

	/// Runs an action's command and reads what the script says it did.
	private func run(
		act command: [String: Any],
		frame: WKFrameInfo?
	) async -> WebKitAutomationOutcome {
		let text: String
		do throws(BrowserDeveloperFailure) {
			text = try await run(command, maximumBytes: 1_024, frame: frame)
		} catch {
			switch error {
			case .unsupported: return .init(disposition: .notDispatched, failure: .unsupported)
			case .stale: return .init(disposition: .possiblyDispatched, failure: .staleTarget)
			case .timedOut: return .init(disposition: .possiblyDispatched, failure: .timedOut)
			default: return .init(disposition: .possiblyDispatched, failure: .engineFailed)
			}
		}

		struct Reply: Decodable {
			var d: String
			var f: String?
		}
		guard
			let reply = try? JSONDecoder().decode(Reply.self, from: Data(text.utf8)),
			let disposition = WebKitAutomationOutcome.Disposition(rawValue: reply.d)
		else { return .init(disposition: .possiblyDispatched, failure: .engineFailed) }

		return .init(
			disposition: disposition,
			failure: reply.f.map { AutomationFailure(rawValue: $0) ?? .engineFailed }
		)
	}

	/// An upload (DEV-1375): answers the file chooser the page holds with the files, or cancels it
	/// with none. Without one, the script clicks the file input the reference names, and the
	/// chooser that click opens takes the files at once, with no panel, as Yab's upload does.
	private func automationUpload(
		_ request: AutomationFormRequest,
		command: [String: Any],
		frame: WKFrameInfo?
	) async -> WebKitAutomationOutcome {
		let paths = request.values ?? []
		var files: [URL] = []
		for path in paths {
			var isDirectory: ObjCBool = false
			guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
				return .init(disposition: .notDispatched, failure: .invalidValue)
			}
			if isDirectory.boolValue, fileChooser.map({ !$0.allowsDirectories }) ?? true {
				return .init(disposition: .notDispatched, failure: .invalidValue)
			}
			files.append(URL(fileURLWithPath: path, isDirectory: isDirectory.boolValue))
		}

		if let chooser = fileChooser {
			if files.count > 1, !chooser.allowsMultipleSelection {
				return .init(disposition: .notDispatched, failure: .invalidValue)
			}

			// The reference still has to name a file input the page shows.
			var command = command
			command["opens"] = false
			let checked = await run(act: command, frame: frame)
			guard checked.disposition == .dispatched else { return checked }

			chooser.finish(files)
			return .init(disposition: .dispatched)
		}

		// No chooser to cancel.
		guard !files.isEmpty else { return .init(disposition: .unchanged) }

		var command = command
		command["opens"] = true
		armedUpload = files
		let outcome = await run(act: command, frame: frame)
		guard outcome.disposition == .dispatched else {
			armedUpload = nil
			return outcome
		}

		// WebKit asks for the files once the click's event has run.
		for _ in 0 ..< 50 where armedUpload != nil {
			try? await Task.sleep(for: .milliseconds(20))
		}
		guard armedUpload == nil else {
			armedUpload = nil
			return .init(disposition: .possiblyDispatched, failure: .notInteractable)
		}
		return .init(disposition: .dispatched)
	}

	/// The view's own snapshot of what it shows, in device pixels. Protected video is black in
	/// it, as in any screenshot.
	internal func automationScreenshot() async throws -> (image: PageCaptureImage, width: Double, height: Double) {
		let bounds = webView.bounds
		guard bounds.width >= 1, bounds.height >= 1 else { throw PageCaptureFailure.unavailable }

		let configuration = WKSnapshotConfiguration()
		configuration.afterScreenUpdates = true
		let snapshot = try await webView.takeSnapshot(configuration: configuration)
		guard
			let image = snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil),
			let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
		else { throw PageCaptureFailure.encodingFailed }

		return (.init(png: png, width: image.width, height: image.height), bounds.width, bounds.height)
	}

	private func run(
		_ command: [String: Any],
		maximumBytes: Int,
		frame: WKFrameInfo? = nil
	) async throws(BrowserDeveloperFailure) -> String {
		guard
			let data = try? JSONSerialization.data(withJSONObject: command),
			let json = String(data: data, encoding: .utf8)
		else { throw .invalid }

		let outcome = try await evaluate(
			WebKitPageAutomationScript.script(json),
			in: Self.scriptWorld,
			maximumBytes: maximumBytes,
			timeout: .seconds(2),
			frame: frame
		)
		guard case let .value(text) = outcome else { throw .failed }

		return text
	}

	private static func inspectionFailure(_ error: BrowserDeveloperFailure) -> AutomationFailure {
		switch error {
		case .unsupported, .unavailable: .unsupported
		case .stale: .staleTarget
		case .limitExceeded: .limitExceeded
		case .timedOut: .timedOut
		case .busy: .busy
		default: .engineFailed
		}
	}
}

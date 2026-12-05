import BrowserAutomationClient
import BrowserCaptureClient
import BrowserCore
import Foundation
import MainFeature
import PageRecorder
import _ComposableArchitecture

// MARK: - Recording pages to video (DEV-870)

extension BrowserAutomation {
	/// The viewport a page that isn't shown records at when neither the request nor the page has one.
	internal static let defaultRecordingViewport = PageViewport(width: 1_280, height: 800, scale: 2)

	/// `browser_record`: records a tab to an MP4 in Arx's recordings folder, or one the person
	/// picks, and answers with a contact sheet of its key frames.
	///
	/// A tab that isn't shown records at a viewport, treated as visible while it records, and gets
	/// its own viewport back after. Frame by frame, the page becomes visible only once the first
	/// frame is taken, so what it starts on becoming visible begins on the second frame and the
	/// video shows it from the start.
	internal func record(
		requestID: UUID,
		state: inout State
	) -> Effect<Action> {
		guard
			let pending = state.automation.pending[requestID],
			case let .record(request) = pending.request.operation,
			let tab = state.automationTab(.init(rawValue: request.targetID)),
			let snapshot = pending.snapshots[tab.id],
			let documentRevision = snapshot.documentRevision
		else { return finish(requestID, result: .failure(.staleTarget), state: &state) }

		// An element recording crops to the bounds the connection's latest snapshot reported for
		// that reference, in that same document, as an element capture does.
		var elementSource: (inspection: AutomationInspectionResult, bounds: PageCaptureRegion)?
		if let element = request.element {
			let released = state.automation.releasedInspections.first {
				$0.request.sessionID == pending.request.sessionID
				&& $0.result.source.tabID == tab.id
				&& $0.result.snapshot.snapshotID == element.snapshotID
				&& $0.expiresAt > now
			}
			guard
				let released,
				released.result.source.documentRevision == documentRevision,
				let node = released.result.snapshot.nodes.first(where: { $0.reference == element.reference }),
				let bounds = node.bounds
			else { return finish(requestID, result: .failure(.staleReference), state: &state) }

			elementSource = (released.result, bounds)
		}

		guard
			state.automation.recordings.count < PageRecording.maximumRecordings,
			!state.automation.recordings.values.contains(tab.id)
		else { return finish(requestID, result: .failure(.busy), state: &state) }

		// The window a shown tab is in decides its size. A background tab (DEV-867) has a viewport
		// already; it records at it and keeps it after.
		let isShown = state.tabsOnScreen.contains(tab.id)
		if isShown, request.viewport != nil {
			return finish(requestID, result: .failure(.notInteractable), state: &state)
		}
		let original = state.automation.viewports[tab.id]?.viewport
		let viewport: PageViewport? = isShown ? nil : request.viewport ?? original ?? Self.defaultRecordingViewport
		if viewport != nil, original == nil, state.automationViewportLimitReached(in: tab.profileID, besides: tab.id) {
			return finish(requestID, result: .failure(.limitExceeded), state: &state)
		}

		@Dependency(\.browserCapture)
		var captureDependency

		@Dependency(\.pageCaptureExport)
		var exportDependency

		let capture = captureDependency
		let export = exportDependency

		state.automation.pending[requestID]?.executing = true
		state.automation.recordings[requestID] = tab.id
		state.beginAgentPresence(requestID, now: now)

		let clientID = pending.request.clientID
		let recordingID = uuid()
		let title = tab.customTitle ?? (snapshot.navigation.title.isEmpty ? tab.displayTitle : snapshot.navigation.title)
		let name = PageCaptureCodec.videoFilename(title: title, date: now)
		let folder = state.automation.recordingsFolder ?? Self.downloadsRecordingsFolder
		let source = PageRecordingSource(
			tabID: tab.id,
			profileID: tab.profileID,
			timing: request.timing,
			framesPerSecond: request.framesPerSecond
		)

		return .run { [control, pageInspection, elementSource, capture, export] send in
			let staging = FileManager.default.temporaryDirectory
				.appending(path: "Arx Recordings", directoryHint: .isDirectory)
				.appending(path: recordingID.uuidString + ".mp4")
			var changedViewport = false

			do {
				try Task.checkCancellation()
				guard await control.authorize(requestID)
				else { throw AutomationFailure.denied }
				guard await capture.recordingIsAvailable()
				else { throw AutomationFailure.unsupported }

				var region = request.region
				if let elementSource {
					guard await pageInspection.documentIsCurrent(elementSource.inspection)
					else { throw AutomationFailure.staleReference }
					region = elementSource.bounds
				}

				if var viewport {
					// Real time: visible from the start, so the page draws for the screencast.
					viewport.visibility = request.timing == .deterministic ? .hidden : .visible
					changedViewport = true
					try await Self.applyViewport(viewport, to: tab.id, capture: capture, send: send)
				}

				try FileManager.default.createDirectory(
					at: staging.deletingLastPathComponent(),
					withIntermediateDirectories: true
				)
				let session: PageRecordingSession
				do {
					session = try await capture.startRecording(source)
				} catch let failure as PageRecordingFailure {
					throw Self.recordingFailure(failure)
				}

				let recorder = PageVideoRecorder(url: staging, settings: .init(
					timing: request.timing,
					framesPerSecond: request.framesPerSecond,
					duration: .milliseconds(Int64((request.duration * 1_000).rounded())),
					crop: region,
					scale: request.scale
				))
				if request.markers {
					PageRecordingMarkers.shared.register(recorder, recordingID: recordingID, tabID: tab.id, clientID: clientID)
				}
				defer { PageRecordingMarkers.shared.unregister(recordingID) }

				let becomesVisible = request.timing == .deterministic ? viewport : nil
				let (video, outcome) = try await PageRecordingDriver.record(
					session,
					into: recorder,
					isAllowed: { control.authorize(requestID) },
					afterFirstFrame: {
						guard var visible = becomesVisible else { return }
						visible.visibility = .visible
						if let applied = try? await capture.setViewport(tab.id, visible) {
							await send(.automation(.event(.viewportChanged(tab.id, applied))))
						}
					}
				)
				if changedViewport {
					changedViewport = false
					await Self.restoreViewport(original, of: tab.id, capture: capture, send: send)
				}

				let ending: AutomationRecordingResult.Ending
				switch outcome {
				case .completed, .ended(.stopped): ending = .completed
				case .sizeLimit: ending = .sizeLimit
				case .ended(.pageClosed): ending = .pageClosed
				case .ended(.navigated): ending = .navigated
				case .ended(.devToolsOpened): throw AutomationFailure.busy
				case .ended(.clockFailed), .ended(.captureFailed): throw AutomationFailure.engineFailed
				case .timedOut: throw AutomationFailure.timedOut
				case .revoked: throw AutomationFailure.denied
				}

				let file = try await Self.placeVideo(
					video,
					named: name,
					destination: request.destination,
					folder: folder,
					export: export
				) {
					await control.authorize(requestID)
				}
				let result = AutomationRecordingResult(
					request: request,
					profileID: tab.profileID,
					documentRevision: documentRevision,
					recordingID: recordingID,
					file: file,
					width: video.width,
					height: video.height,
					frameCount: video.frameCount,
					distinctFrameCount: video.distinctFrameCount,
					duration: video.duration / .seconds(1),
					viewportWidth: video.viewportWidth,
					viewportHeight: video.viewportHeight,
					deviceScale: video.deviceScale,
					elementRegion: elementSource == nil ? nil : region,
					ending: file == nil ? .declined : ending,
					keyFrameTimes: video.keyFrameTimes,
					contactSheet: .init(
						data: video.contactSheet,
						format: .jpeg,
						width: video.contactSheetWidth,
						height: video.contactSheetHeight
					),
					markerCount: video.markerCount
				)
				try result.validate()
				let reply = AutomationResult.recording(result)
				let encoded = try JSONEncoder().encode(AutomationIPC.Reply.result(reply))
				guard encoded.count <= AutomationIPC.maximumResponseBytes(for: reply)
				else { throw AutomationFailure.limitExceeded }

				try? FileManager.default.removeItem(at: staging)
				await send(.automation(.event(.finished(requestID, reply))))

			} catch is CancellationError {
				// Stop, a closed connection or a new grant: no file is kept.
				try? FileManager.default.removeItem(at: staging)
				if changedViewport { await Self.restoreViewport(original, of: tab.id, capture: capture, send: send) }
				await send(.automation(.event(.finished(requestID, .failure(.cancelled)))))

			} catch {
				try? FileManager.default.removeItem(at: staging)
				if changedViewport { await Self.restoreViewport(original, of: tab.id, capture: capture, send: send) }
				let failure = error as? AutomationFailure ?? .engineFailed
				await send(.automation(.event(.finished(requestID, .failure(failure)))))
			}
		}
		.cancellable(id: requestID)
	}

	/// The tab gets its own viewport back, or none, whatever happened.
	private static func restoreViewport(
		_ viewport: PageViewport?,
		of tabID: BrowserCore.Tab.ID,
		capture: BrowserCaptureClient,
		send: Send<Action>
	) async {
		let applied = try? await capture.setViewport(tabID, viewport)
		await send(.automation(.event(.viewportChanged(tabID, applied))))
	}

	/// `Arx Recordings` in the Downloads folder.
	internal static var downloadsRecordingsFolder: URL {
		let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
			?? URL.homeDirectory.appending(path: "Downloads", directoryHint: .isDirectory)
		return downloads.appending(path: "Arx Recordings", directoryHint: .isDirectory)
	}

	/// Moves the finished video where the request says. `ask` returns nil when the person declines;
	/// authority is checked again after the panel, which may stay open for a while.
	private static func placeVideo(
		_ video: PageVideo,
		named name: String,
		destination: AutomationRecordingRequest.Destination,
		folder: URL,
		export: PageCaptureExportClient,
		authorize: @Sendable () async -> Bool
	) async throws -> AutomationRecordingResult.File? {
		switch destination {
		case .downloads:
			let target = PageCaptureCodec.freeDestination(for: name, in: folder)
			try await export.placeVideo(video.url, target)
			return .init(name: target.lastPathComponent, path: target.path, bytes: video.bytes)

		case .ask:
			guard await authorize() else { throw AutomationFailure.denied }
			guard let target = try await export.chooseVideoDestination(name) else { return nil }

			try Task.checkCancellation()
			guard await authorize() else { throw AutomationFailure.denied }
			try await export.placeVideo(video.url, target)
			return .init(name: target.lastPathComponent, path: nil, bytes: video.bytes)
		}
	}

	private static func recordingFailure(_ failure: PageRecordingFailure) -> AutomationFailure {
		switch failure {
		case .unavailable: .unsupported
		case .notLoaded: .notLoaded
		case .busy, .devToolsOpen: .busy
		case .invalidRequest: .invalidRequest
		}
	}
}

extension AppFeature.State {
	internal func automationRecordingValidation(
		_ request: AutomationRecordingRequest,
		client: AutomationClient,
		snapshots: [BrowserCore.Tab.ID: BrowserSessionSnapshot]
	) -> AutomationFailure? {
		guard client.allowsRead, client.allowsRecording else { return .denied }

		// Choosing a folder needs a person.
		guard request.destination != .ask || !automation.isUnattended else { return .userActionRequired }

		// Not yet: recordings have no sound.
		guard !request.audio else { return .unsupported }
		do {
			try request.validate()
		} catch {
			return .invalidRequest
		}

		let tabID = Tab.ID(rawValue: request.targetID)
		guard
			AutomationAccess.permitsTab(tabID, client: client, organization: automationOrganization(for: client)),
			let tab = automationTab(tabID),
			workspace.profiles.ids.contains(tab.profileID)
		else { return .denied }

		func isBusy(_ host: MainFeature.State) -> Bool {
			host.transferInProgress
			|| host.isClosing
			|| host.pendingTabCloses.contains(tabID)
			|| host.pendingFolderDeletion != nil
			|| host.archive.isWorking
		}
		guard
			!settings.organization.isManagingOrganization,
			!isBusy(main),
			!windows.contains(where: isBusy),
			!peeks.contains(where: { $0.tab.id == tabID })
		else { return .busy }

		let item = automationInventoryItem(
			request.targetID,
			client: client,
			snapshots: snapshots
		)
		guard item?.revision == request.expectedRevision
		else { return .staleTarget }
		guard let snapshot = snapshots[tabID] else { return .notLoaded }
		guard !snapshot.navigation.isUnloaded else { return .notLoaded }
		guard let documentRevision = snapshot.documentRevision, documentRevision > 0
		else { return .unsupported }
		guard
			let url = snapshot.navigation.url,
			url.hasWebScheme,
			url.host != nil
		else { return .unsupported }
		guard !snapshot.navigation.requiresUserAction
		else { return .userActionRequired }
		guard snapshot.navigation.errorCode == nil else { return .notReady }
		return nil
	}
}

extension AppFeature.State {
	/// Draws a click or pointer move the client made on a tab it records with markers (DEV-870):
	/// at the pointer's point, or the middle of the element's bounds in the snapshot it used.
	internal func automationRecordingMark(
		for pending: AutomationState.Pending,
		result: AutomationResult
	) -> (kind: PageRecordingMarker.Kind, x: Double, y: Double, tabID: BrowserCore.Tab.ID)? {
		guard !automation.recordings.isEmpty else { return nil }

		let target: AutomationClickRequest
		let kind: PageRecordingMarker.Kind
		var point: AutomationPointer.Point?
		switch (pending.request.operation, result) {
		case let (.click(request), .click(receipt)) where receipt.failure == nil:
			target = request
			kind = .click

		case let (.form(request), .form(receipt)) where request.kind.isPointer && receipt.failure == nil:
			target = request.target
			kind = request.kind == .hover ? .pointer : .click
			point = request.pointer?.point

		default:
			return nil
		}

		let tabID = BrowserCore.Tab.ID(rawValue: target.targetID)
		guard automation.recordings.values.contains(tabID) else { return nil }
		if let point { return (kind, point.x, point.y, tabID) }

		let bounds = automation.releasedInspections
			.first {
				$0.request.sessionID == pending.request.sessionID
				&& $0.result.source.tabID == tabID
				&& $0.result.snapshot.snapshotID == target.snapshotID
			}?
			.result.snapshot.nodes.first { $0.reference == target.reference }?
			.bounds
		guard let bounds else { return nil }
		return (kind, bounds.x + bounds.width / 2, bounds.y + bounds.height / 2, tabID)
	}
}

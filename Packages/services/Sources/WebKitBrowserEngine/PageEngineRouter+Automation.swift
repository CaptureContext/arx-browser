import BrowserCaptureClient
import BrowserCore
import BrowserPageInspectionClient
import BrowserPageInteractionClient
import BrowserPageWaitClient
import Foundation

// MARK: - Agents on WebKit pages (DEV-1373)

/// The page clients agents read and act through, for tabs of both engines.
public struct PageAutomationClients: Sendable {
	public var inspection: BrowserPageInspectionClient
	public var interaction: BrowserPageInteractionClient
	public var pageWait: BrowserPageWaitClient
	public var capture: BrowserCaptureClient
}

extension PageEngineRouter {
	/// Chromium's page clients, with WebKit tabs' reads and actions done by Arx's own script in the
	/// page (`WebKitPageAutomationScript`) and their screenshots by the view's own snapshot. The
	/// same references, snapshots, revisions and failures as Chromium's; private pages are refused,
	/// as Chromium refuses them. Capture Area's scrolling and PDFs stay Chromium's alone.
	public func automation(
		inspection: BrowserPageInspectionClient,
		interaction: BrowserPageInteractionClient,
		pageWait: BrowserPageWaitClient,
		capture: BrowserCaptureClient
	) -> PageAutomationClients {
		let ledger = WebKitAutomationLedger()
		return .init(
			inspection: automationInspection(inspection, ledger: ledger),
			interaction: automationInteraction(interaction, ledger: ledger),
			pageWait: automationWait(pageWait),
			capture: automationCapture(capture, ledger: ledger)
		)
	}

	/// A WebKit tab's document revision for agents, nil for a private page.
	internal func automationDocumentRevision(of page: WebKitPage) -> UInt64? {
		page.isPrivate ? nil : page.automationDocument
	}

	// MARK: Identity

	/// The ordinary WebKit page `tabID` shows, while it's still the session and document named.
	private func automationPage(
		_ tabID: Tab.ID,
		profileID: Profile.ID,
		sessionRevision: UInt64,
		documentRevision: UInt64?
	) -> WebKitPage? {
		guard
			engine(tabID) == .webKit,
			let page = pages.page(tabID),
			!page.isPrivate,
			page.profileID == profileID,
			snapshot(tabID)?.revision == sessionRevision,
			documentRevision.map({ $0 == page.automationDocument }) ?? true
		else { return nil }

		return page
	}

	private func automationPage(_ source: PageInspectionSource) -> WebKitPage? {
		automationPage(
			source.tabID,
			profileID: source.profileID,
			sessionRevision: source.sessionRevision,
			documentRevision: source.documentRevision
		)
	}

	private static func pageID(_ page: WebKitPage) -> UInt64 {
		UInt64(UInt(bitPattern: ObjectIdentifier(page).hashValue)) | 1
	}

	private var webKitAutomationAvailable: Bool { preferences().isEnabled }

	// MARK: Inspection

	private func automationInspection(
		_ chromium: BrowserPageInspectionClient,
		ledger: WebKitAutomationLedger
	) -> BrowserPageInspectionClient {
		.init(
			isAvailable: { [weak self] in
				chromium.isAvailable() || self?.webKitAutomationAvailable == true
			},
			inspectAuthorized: { [weak self] request, source, authorize in
				guard let self, engine(source.tabID) == .webKit else {
					return try await chromium.inspectAuthorized(request, source, authorize)
				}
				try request.validate()
				try Task.checkCancellation()
				guard
					request.targetID == source.tabID.rawValue,
					source.documentRevision > 0,
					authorize(),
					let page = automationPage(source)
				else { throw AutomationFailure.staleTarget }
				guard !ledger.revokedScopes.contains(source.scopeID) else { throw AutomationFailure.denied }

				let snapshot = try await page.automationInspect(request, scope: source.scopeID)
				try Task.checkCancellation()
				guard authorize(), automationPage(source) === page
				else { throw AutomationFailure.staleTarget }

				try snapshot.validate(for: request)
				ledger.remember(
					.init(revision: source.documentRevision, id: snapshot.documentID),
					frameID: snapshot.frameID,
					isChildFrame: page.automationFrames[snapshot.frameID] != nil,
					in: source.tabID
				)
				return snapshot
			},
			documentIsCurrent: { [weak self] result in
				guard let self, engine(result.source.tabID) == .webKit else {
					return chromium.documentIsCurrent(result)
				}
				return automationPage(result.source) != nil
				&& !ledger.revokedScopes.contains(result.source.scopeID)
				&& ledger.document(of: result.snapshot, in: result.source.tabID) == .init(
					revision: result.source.documentRevision,
					id: result.snapshot.documentID
				)
			},
			revokeScope: { scope in
				ledger.revokedScopes.insert(scope)
				chromium.revokeScope(scope)
			}
		)
	}

	// MARK: Interaction

	private func automationInteraction(
		_ chromium: BrowserPageInteractionClient,
		ledger: WebKitAutomationLedger
	) -> BrowserPageInteractionClient {
		.init(
			isAvailable: { [weak self] in chromium.isAvailable() || self?.webKitAutomationAvailable == true },
			clickAuthorized: { [weak self] request, inspection, authorize in
				guard let self, engine(inspection.source.tabID) == .webKit else {
					return await chromium.clickAuthorized(request, inspection, authorize)
				}
				let outcome = await act(
					.click,
					operationID: request.operationID,
					binding: request,
					target: request,
					inspection: inspection,
					ledger: ledger,
					authorize: authorize
				)
				return .init(
					operationID: request.operationID,
					disposition: outcome.clickDisposition,
					failure: outcome.failure
				)
			},
			keypressIsAvailable: { [weak self] in
				chromium.keypressIsAvailable() || self?.webKitAutomationAvailable == true
			},
			formIsAvailable: { [weak self] in chromium.formIsAvailable() || self?.webKitAutomationAvailable == true },
			formAuthorized: { [weak self] request, inspection, authorize in
				guard let self, engine(inspection.source.tabID) == .webKit else {
					return await chromium.formAuthorized(request, inspection, authorize)
				}
				let outcome = await act(
					.form(request),
					operationID: request.operationID,
					binding: request,
					target: request.target,
					inspection: inspection,
					ledger: ledger,
					authorize: authorize,
					validate: { try request.validate() }
				)
				return .init(
					operationID: request.operationID,
					disposition: outcome.formDisposition,
					failure: outcome.failure
				)
			},
			scrollIsAvailable: { [weak self] in chromium.scrollIsAvailable() || self?.webKitAutomationAvailable == true },
			scrollAuthorized: { [weak self] request, inspection, authorize in
				guard let self, engine(inspection.source.tabID) == .webKit else {
					return await chromium.scrollAuthorized(request, inspection, authorize)
				}
				let outcome = await act(
					.scroll(request.axis, delta: request.canonicalDelta),
					operationID: request.operationID,
					binding: request,
					target: request.target,
					inspection: inspection,
					ledger: ledger,
					authorize: authorize,
					validate: { try request.validate() }
				)
				return .init(
					operationID: request.operationID,
					disposition: outcome.scrollDisposition,
					failure: outcome.failure
				)
			}
		)
	}

	/// One action on a WebKit page: checked against the released snapshot, recorded under its
	/// operation ID so a retry never acts twice, authorized immediately before the script runs,
	/// and one at a time per page.
	private func act(
		_ action: WebKitAutomationAction,
		operationID: UUID,
		binding: some Equatable & Sendable,
		target: AutomationClickRequest,
		inspection: AutomationInspectionResult,
		ledger: WebKitAutomationLedger,
		authorize: @escaping @MainActor @Sendable () -> Bool,
		validate: () throws -> Void = {}
	) async -> WebKitAutomationOutcome {
		let refused = { (failure: AutomationFailure) in
			WebKitAutomationOutcome(disposition: .notDispatched, failure: failure)
		}
		do {
			try target.validate()
			try validate()
			try inspection.validate()
		} catch {
			return refused(error as? AutomationFailure ?? .invalidRequest)
		}
		guard !Task.isCancelled else { return refused(.cancelled) }

		// The request itself, compared with ==. Its JSON isn't stable: JSONEncoder orders a struct's
		// keys differently from one encoding to the next, which once made an identical replay look
		// like another operation under load.
		if let receipt = ledger.receipts[operationID] {
			return receipt.binds(binding)
			? receipt.outcome
			: .init(disposition: .possiblyDispatched, failure: .duplicateOperation)
		}

		// A point on the viewport names the snapshot itself rather than one of its nodes.
		let names = target.reference == target.snapshotID
		|| inspection.snapshot.nodes.contains { $0.reference == target.reference }
		guard
			target.targetID == inspection.request.targetID,
			target.snapshotID == inspection.snapshot.snapshotID,
			names,
			let page = automationPage(inspection.source),
			ledger.document(of: inspection.snapshot, in: inspection.source.tabID)?.id == inspection.snapshot.documentID
		else { return refused(.staleReference) }

		guard !ledger.revokedScopes.contains(inspection.source.scopeID) else { return refused(.denied) }
		guard ledger.receipts.count < 4_096 else { return refused(.limitExceeded) }
		guard !ledger.busy.contains(inspection.source.tabID) else { return refused(.busy) }
		guard authorize() else { return refused(.denied) }

		ledger.busy.insert(inspection.source.tabID)
		defer { ledger.busy.remove(inspection.source.tabID) }
		let outcome = await page.automationAct(
			action,
			scope: inspection.source.scopeID,
			frameID: inspection.snapshot.frameID,
			snapshotID: target.snapshotID,
			reference: target.reference
		)
		ledger.receipts[operationID] = .init(binding: binding, outcome: outcome)
		return outcome
	}

	// MARK: Waiting

	private func automationWait(_ chromium: BrowserPageWaitClient) -> BrowserPageWaitClient {
		.init(
			isAvailable: { [weak self] in chromium.isAvailable() || self?.webKitAutomationAvailable == true },
			waitAuthorized: { [weak self] request, target, authorize in
				guard let self, engine(target.tabID) == .webKit else {
					return try await chromium.waitAuthorized(request, target, authorize)
				}
				try request.validate()
				try Task.checkCancellation()
				guard authorize() else { throw AutomationFailure.denied }
				guard request.targetID == target.tabID.rawValue else { throw AutomationFailure.invalidRequest }
				guard
					let page = automationPage(
						target.tabID,
						profileID: target.profileID,
						sessionRevision: target.sessionRevision,
						documentRevision: target.documentRevision
					)
				else { throw AutomationFailure.staleTarget }

				let source = PageWaitSource(target: target, pageID: Self.pageID(page))
				let deadline = ContinuousClock.now + .milliseconds(request.timeoutMilliseconds)

				// A WebKit page's navigation is read as it is, so its loading state is polled.
				while true {
					guard
						pages.page(target.tabID) === page,
						engine(target.tabID) == .webKit,
						let current = snapshot(target.tabID)
					else { throw AutomationFailure.staleTarget }
					guard authorize() else { throw AutomationFailure.denied }

					if !current.navigation.isLoading { return .init(source: source, snapshot: current) }
					guard ContinuousClock.now < deadline else { throw AutomationFailure.timedOut }

					try await Task.sleep(for: .milliseconds(50))
				}
			},
			sourceIsCurrent: { [weak self] source in
				guard let self, engine(source.target.tabID) == .webKit else { return chromium.sourceIsCurrent(source) }
				guard let page = pages.page(source.target.tabID) else { return false }
				return Self.pageID(page) == source.pageID && !page.isPrivate
			}
		)
	}

	// MARK: Capture

	private func automationCapture(
		_ chromium: BrowserCaptureClient,
		ledger: WebKitAutomationLedger
	) -> BrowserCaptureClient {
		var client = chromium
		client.isAvailable = { [weak self] in chromium.isAvailable() || self?.webKitAutomationAvailable == true }

		// DEV-866: a WebKit page's viewport is its view's frame outside any window.
		client.viewportIsAvailable = { [weak self] in
			chromium.viewportIsAvailable() || self?.webKitAutomationAvailable == true
		}
		client.setViewport = { [weak self] id, viewport in
			guard let self, engine(id) == .webKit else { return try await chromium.setViewport(id, viewport) }
			guard webKitAutomationAvailable else { throw PageViewportFailure.unavailable }
			return try setWebKitViewport(id, viewport)
		}
		client.viewport = { [weak self] id in
			guard let self, engine(id) == .webKit else { return chromium.viewport(id) }
			return webKitViewport(id).map(Self.viewportState)
		}
		client.pageRegionIsAvailable = { [weak self] in
			chromium.pageRegionIsAvailable() || self?.webKitAutomationAvailable == true
		}
		client.captureAuthorized = { [weak self] request, authorize in
			guard let self, engine(request.tabID) == .webKit else {
				return try await chromium.captureAuthorized(request, authorize)
			}
			try Task.checkCancellation()

			// A WebKit page captures what its view shows, never a whole document, and a region of
			// the document only with a viewport, which isn't anyone's view.
			guard request.mode == .viewport else { throw PageCaptureFailure.unsupportedRendering }
			let viewport = webKitViewport(request.tabID)
			guard request.pageRegion == nil || viewport != nil else { throw PageCaptureFailure.unsupportedRendering }

			@MainActor
			func current() -> WebKitPage? {
				guard
					authorize(),
					let profileID = request.ordinaryProfileID,
					let page = automationPage(
						request.tabID,
						profileID: profileID,
						sessionRevision: request.revision,
						documentRevision: request.documentRevision
					),
					isVisibleForCapture(request.tabID, page) || request.offscreen || viewport != nil,
					webKitViewport(request.tabID) == viewport
				else { return nil }

				return page
			}
			guard let page = current() else { throw PageCaptureFailure.staleDocument }

			let shot: (image: PageCaptureImage, width: Double, height: Double)
			if let viewport {
				let image = try await webKitViewportScreenshot(page, viewport: viewport, pageRegion: request.pageRegion)
				shot = (image, Double(viewport.width), Double(viewport.height))
			} else {
				shot = try await page.automationScreenshot()
			}
			try Task.checkCancellation()
			guard current() === page else { throw PageCaptureFailure.staleDocument }

			let document = page.automationDocument
			let documentID = ledger.documents[request.tabID].flatMap { $0.revision == document ? $0.id : nil }
			?? "webkit-\(request.tabID.rawValue.uuidString.lowercased())-\(document)"
			try request.limits.validate(
				width: shot.image.width,
				height: shot.image.height,
				encodedBytes: shot.image.png.count
			)
			return .init(
				request: request,
				documentID: documentID,
				image: shot.image,
				viewportWidth: shot.width,
				viewportHeight: shot.height,
				deviceScale: viewport?.scale ?? Double(shot.image.width) / shot.width,
				wasLoading: page.webView.isLoading,
				warnings: page.media?.hasVideo == true ? [.protectedMediaMayBeMissing] : []
			)
		}
		// DEV-870: only Chromium pages record.
		client.startRecording = { [weak self] source in
			guard let self, engine(source.tabID) == .webKit else { return try chromium.startRecording(source) }
			throw PageRecordingFailure.unavailable
		}
		client.pdfAuthorized = { [weak self] request, authorize in
			guard let self, engine(request.tabID) == .webKit else { return try await chromium.pdfAuthorized(request, authorize) }
			throw PageCaptureFailure.unavailable
		}
		client.scrollAuthorized = { [weak self] request, offset, authorize in
			guard let self, engine(request.tabID) == .webKit else {
				return try await chromium.scrollAuthorized(request, offset, authorize)
			}
			throw PageCaptureFailure.unavailable
		}
		return client
	}
}

/// What the WebKit side of agents' clients remembers between calls.
@MainActor
private final class WebKitAutomationLedger {
	struct Document: Equatable {
		var revision: UInt64
		var id: String
	}

	struct Receipt {
		var binding: any Equatable & Sendable
		var outcome: WebKitAutomationOutcome

		/// Whether `request` is the one this receipt is for.
		func binds<Request: Equatable>(_ request: Request) -> Bool {
			(binding as? Request) == request
		}
	}

	/// The document each tab's latest read of its main frame saw, so a result from an earlier one
	/// is stale.
	var documents: [Tab.ID: Document] = [:]

	/// The same for each child frame read (DEV-1375), by tab and frame ID.
	var frameDocuments: [Tab.ID: [String: Document]] = [:]

	/// Remembers the document a read saw, in the page's main frame or in a child frame.
	func remember(
		_ document: Document,
		frameID: String,
		isChildFrame: Bool,
		in tab: Tab.ID
	) {
		if isChildFrame {
			frameDocuments[tab, default: [:]][frameID] = document
		} else {
			documents[tab] = document
		}
	}

	/// The document the latest read of a snapshot's frame saw.
	func document(
		of snapshot: PageInspectionSnapshot,
		in tab: Tab.ID
	) -> Document? {
		frameDocuments[tab]?[snapshot.frameID] ?? documents[tab]
	}

	var revokedScopes: Set<UUID> = []

	/// Every action's outcome by operation ID, for the app's lifetime: a retry returns it, and a
	/// different action under the same ID is refused.
	var receipts: [UUID: Receipt] = [:]

	/// Tabs with an action running.
	var busy: Set<Tab.ID> = []
}

import ElementPicker
import Foundation

/// `bool ArxEngineSetPageDocumentStartScript(uint64_t page, const char* source)` (DEV-1019): main
/// thread, once the engine runs. The engine runs `source`, a plain script, in the translation
/// world of each frame of the page as its document commits, before the page's own scripts get
/// far; null or empty stops it. False for an unknown page. Outside the ABI table, like the other
/// optional exports.
internal typealias ChromiumDocumentStartScriptFunction = @convention(c) (UInt64, UnsafePointer<CChar>?) -> Bool

internal let ChromiumDocumentStartScriptSymbol: String = "ArxEngineSetPageDocumentStartScript"

extension ChromiumRuntime {
	/// Whether the engine puts the app's script into each document as it starts (DEV-1019). An
	/// engine built before it has the hidden-elements sheet put into a document once it has
	/// committed instead (``applyHiddenElements(_:on:)``), a moment later.
	public var supportsDocumentStartScripts: Bool {
		optionalExports.documentStartScript != nil
	}

	/// Sets the hidden elements `page` hides as each of its documents starts: the profile's
	/// lines by site (``HiddenElementStyles/sites(from:)``). False when the engine can't.
	@discardableResult
	public func setHiddenElements(
		_ sites: [String: [String]],
		on page: ChromiumPage
	) -> Bool {
		guard
			let set = optionalExports.documentStartScript,
			let id = livePageID(page)
		else { return false }

		guard !sites.isEmpty else { return set(id, nil) }
		return HiddenElementStyles.documentStartScript(sites: sites).withCString { set(id, $0) }
	}

	/// Sets the scripts `page` runs as each of its documents starts, one after another, each on
	/// its own: the engine keeps one document-start script per page, so the app's scripts share it,
	/// as hidden elements (DEV-1019) and transparent pages (DEV-1505) do. None stops it. False when
	/// the engine can't.
	@discardableResult
	public func setDocumentStartScripts(
		_ scripts: [String],
		on page: ChromiumPage
	) -> Bool {
		guard
			let set = optionalExports.documentStartScript,
			let id = livePageID(page)
		else { return false }

		guard !scripts.isEmpty else { return set(id, nil) }
		// Each in its own block, so one that throws as it starts leaves the others running.
		let source = scripts
			.map { "try {\n\($0)\n} catch (error) {}" }
			.joined(separator: "\n")
		return source.withCString { set(id, $0) }
	}

	/// Applies `sites` to `page`'s current document and its same-origin frames now: a change to
	/// the profile's lines, or a document an engine without document-start scripts committed.
	/// Asked again while another of the app's scripts holds the page. False when it couldn't.
	@discardableResult
	public func applyHiddenElements(
		_ sites: [String: [String]],
		on page: ChromiumPage
	) async -> Bool {
		guard supportsTranslationScripts, page.navigation.url.flatMap(ElementPicker.site(of:)) != nil
		else { return false }

		let source = HiddenElementStyles.updateScript(sites: sites)
		for _ in 0 ..< 20 {
			do {
				_ = try await evaluateTranslationScript(page, source: source, maximumBytes: 64, timeoutMilliseconds: 2_000)
				return true
			} catch ChromiumDeveloperFailure.busy {
				try? await Task.sleep(for: .milliseconds(50))
			} catch {
				return false
			}
		}
		return false
	}

	private func livePageID(_ page: ChromiumPage) -> UInt64? {
		guard state == .running, pages[page.id] === page, !page.isClosed else { return nil }
		return page.id
	}
}

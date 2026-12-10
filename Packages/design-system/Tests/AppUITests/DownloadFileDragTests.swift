@testable import AppUI
import AppKit
import BrowserCore
import Foundation
import Testing
import UniformTypeIdentifiers

/// DEV-1511: which download rows drag out as their file, and the file they give.
internal struct DownloadFileDragTests {
	internal static let profile: Profile.ID = .init(rawValue: UUID())
	internal static let file: URL = URL(filePath: "/Users/someone/Downloads/report.pdf")

	internal static func download(
		status: BrowserDownload.Status = .complete,
		target: URL? = file,
		isDangerous: Bool = false,
		isMissing: Bool = false,
		isPrivate: Bool = false,
		isPaused: Bool = false
	) -> BrowserDownload {
		.init(
			id: .init(profileID: profile, guid: "report"),
			profileName: "Work",
			target: target,
			filename: "report.pdf",
			status: status,
			startedAt: Date(timeIntervalSince1970: 10_000),
			isDangerous: isDangerous,
			isMissing: isMissing,
			isPrivate: isPrivate,
			isPaused: isPaused
		)
	}

	@Test
	internal func aFinishedFileThatExistsGivesItsOwnURL() {
		let url = DownloadFileDrag.fileURL(for: Self.download(), fileExists: { $0 == Self.file })
		#expect(url == Self.file)
	}

	@Test
	internal func aPrivateTransfersFinishedFileDragsToo() {
		let url = DownloadFileDrag.fileURL(for: Self.download(isPrivate: true), fileExists: { _ in true })
		#expect(url == Self.file)
	}

	@Test(arguments: [
		DownloadFileDragTests.download(status: .inProgress),
		DownloadFileDragTests.download(status: .inProgress, isPaused: true),
		DownloadFileDragTests.download(status: .cancelled),
		DownloadFileDragTests.download(status: .interrupted),
		DownloadFileDragTests.download(isDangerous: true),
		DownloadFileDragTests.download(isMissing: true),
		DownloadFileDragTests.download(target: nil),
		DownloadFileDragTests.download(target: URL(string: "https://example.com/report.pdf")),
	])
	internal func unfinishedBlockedOrMissingDownloadsDontDrag(_ download: BrowserDownload) {
		#expect(DownloadFileDrag.fileURL(for: download, fileExists: { _ in true }) == nil)
	}

	@Test
	internal func aFileDeletedSinceTheEngineLookedDoesntDrag() {
		#expect(DownloadFileDrag.fileURL(for: Self.download(), fileExists: { _ in false }) == nil)
	}

	@Test
	internal func theDragCarriesTheFileURLItself() async throws {
		let provider = DownloadFileDrag.itemProvider(for: Self.file)
		#expect(provider.suggestedName == "report.pdf")
		#expect(provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier))

		let url = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL?, any Error>) in
			_ = provider.loadObject(ofClass: NSURL.self) { object, error in
				if let error {
					continuation.resume(throwing: error)
				} else {
					continuation.resume(returning: object as? URL)
				}
			}
		}
		#expect(url == Self.file)
	}
}

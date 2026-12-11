import AppKit
import BrowserCore
import CustomDump
import Foundation
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature

/// DEV-1514: the dictionary additions the Raycast extension reads, history items, downloads and
/// `new window`.
@Suite(.dependencies)
@MainActor
internal struct AppleScriptingRaycastTests {
	@Test
	internal func historyListsEveryWorkspaceProfileNewestFirst() async throws {
		var state = fixture()
		let work = Profile.ID(rawValue: UUID(40))
		state.workspace.profiles.append(.init(id: work, name: "Work"))
		let profile = state.workspace.profiles[0].id
		state.history.snapshots[profile] = .init(profileID: profile, entries: [
			.init(id: UUID(10), url: URL(string: "https://old.example")!, title: "Old", lastVisited: Date(timeIntervalSince1970: 100)),
			.init(id: UUID(11), url: URL(string: "https://new.example")!, title: "New", lastVisited: Date(timeIntervalSince1970: 300), visitCount: 4),
		])
		state.history.snapshots[work] = .init(profileID: work, entries: [
			.init(id: UUID(12), url: URL(string: "https://work.example")!, title: "Work", lastVisited: Date(timeIntervalSince1970: 200)),
		])

		// A profile the workspace doesn't have (a private window's, or one removed) never shows.
		let stray = Profile.ID(rawValue: UUID(41))
		state.history.snapshots[stray] = .init(profileID: stray, entries: [
			.init(id: UUID(13), url: URL(string: "https://stray.example")!, title: "Stray", lastVisited: Date(timeIntervalSince1970: 400)),
		])

		let items = AppleScriptBridge.historyItems(of: state)
		expectNoDifference(items.map(\.title), ["New", "Work", "Old"])
		expectNoDifference(items.map(\.profileName), ["Default", "Work", "Default"])
		expectNoDifference(items[1].profileID, work.rawValue.uuidString)
		expectNoDifference(items[0].visitCount, 4)
		expectNoDifference(items[0].address, "https://new.example")
	}

	@Test
	internal func downloadsLeaveOutPrivateOnesNewestFirst() async throws {
		let organization = IntegrationFeatureTests().fixture()
		let profile = organization.profiles[0].id
		let queue = DownloadQueue(
			downloads: [
				download(profile, "a", "report.pdf", .complete, at: 100),
				download(profile, "b", "movie.mov", .inProgress, at: 300, isPaused: true),
				download(.init(rawValue: UUID(41)), "c", "stray.zip", .complete, at: 400),
			],
			privateDownloads: [download(profile, "d", "secret.zip", .complete, at: 500, isPrivate: true)]
		)

		let downloads = AppleScriptBridge.downloads(in: queue, of: organization)
		expectNoDifference(downloads.map(\.name), ["movie.mov", "report.pdf"])
		expectNoDifference(downloads.map(\.status), ["paused", "complete"])
		expectNoDifference(downloads[1].file, "/Users/me/Downloads/report.pdf")
		expectNoDifference(downloads[1].id, "\(profile.rawValue.uuidString):a")
		expectNoDifference(downloads[1].profileName, "Default")
	}

	@Test
	internal func newWindowUsesTheMenusActions() {
		#expect(AppleScriptBridge.newWindowAction(isPrivate: false).is(\.ui.newWindow))
		#expect(AppleScriptBridge.newWindowAction(isPrivate: true).is(\.privateWindows.ui.newPrivateWindow))
	}

	/// Every Cocoa class, element key and command handler `Arx.sdef` names exists, so a script
	/// never reaches a class or key Cocoa Scripting can't find.
	@Test
	internal func theDictionaryNamesOnlyClassesAndKeysThatExist() throws {
		let url = URL(filePath: #filePath)
			.deletingLastPathComponent()
			.appending(path: "../../../../Containers/macOS/Arx.sdef")
			.standardizedFileURL
		let document = try XMLDocument(contentsOf: url, options: [])

		let classes = try document.nodes(forXPath: "//cocoa/@class").compactMap(\.stringValue)
		#expect(classes.contains("ArxScriptHistoryItem"))
		#expect(classes.contains("ArxScriptDownload"))
		#expect(classes.contains("ArxNewWindowScriptCommand"))
		for name in classes {
			#expect(NSClassFromString(name) != nil, "\(name) isn't an Objective-C class")
		}

		let elementKeys = try document.nodes(forXPath: "//class[@name='application']/element/cocoa/@key").compactMap(\.stringValue)
		#expect(elementKeys.contains("arxScriptHistoryItems"))
		#expect(elementKeys.contains("arxScriptDownloads"))
		for key in elementKeys {
			#expect(NSApplication.instancesRespond(to: NSSelectorFromString(key)), "NSApplication has no \(key)")
		}

		// Each Arx class's properties read keys its Cocoa class has.
		for node in try document.nodes(forXPath: "//suite[@name='Arx Suite']/class") {
			guard
				let element = node as? XMLElement,
				let className = try element.nodes(forXPath: "cocoa/@class").first?.stringValue,
				let type = NSClassFromString(className) as? NSObject.Type
			else { continue }

			for property in element.elements(forName: "property") {
				let name = property.attribute(forName: "name")?.stringValue ?? ""
				let key = try property.nodes(forXPath: "cocoa/@key").first?.stringValue ?? name
				#expect(type.instancesRespond(to: NSSelectorFromString(key)), "\(className) has no \(key)")
			}
			for method in try element.nodes(forXPath: "responds-to/cocoa/@method").compactMap(\.stringValue) {
				#expect(type.instancesRespond(to: NSSelectorFromString(method)), "\(className) has no \(method)")
			}
		}
	}

	private func download(
		_ profile: Profile.ID,
		_ guid: String,
		_ filename: String,
		_ status: BrowserDownload.Status,
		at seconds: TimeInterval,
		isPaused: Bool = false,
		isPrivate: Bool = false
	) -> BrowserDownload {
		.init(
			id: .init(profileID: profile, guid: guid),
			profileName: "Stale name",
			url: URL(string: "https://files.example/\(filename)"),
			target: URL(filePath: "/Users/me/Downloads/\(filename)"),
			filename: filename,
			status: status,
			startedAt: Date(timeIntervalSince1970: seconds),
			isPrivate: isPrivate,
			isPaused: isPaused
		)
	}

	private func fixture() -> AppFeature.State {
		let organization = IntegrationFeatureTests().fixture()
		return AppFeature.State(main: .init(organization: organization, spaceID: organization.spaces[0].id))
	}
}

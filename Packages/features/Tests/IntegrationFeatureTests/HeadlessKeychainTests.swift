import BrowserCore
import Foundation
import Security
import Testing
import _ComposableArchitecture
import _TestSupport

@testable import AppFeature

/// DEV-869: a persistent profile's Safe Storage key is read before the engine starts,
/// so a locked keychain fails as a protocol `error` rather than an engine exit.
@Suite(.dependencies)
internal struct HeadlessKeychainTests {
	private static let item: ArxEdition.StorageKey = .init(service: "Arx Dev Storage Key", account: "Arx Dev")

	private static func check(
		status: OSStatus,
		isPersistent: Bool = true,
		host: HeadlessWindowServer.Host = .sessionless,
		userData: URL = URL(fileURLWithPath: "/nonexistent/arx-headless-keychain-tests"),
		asked: LockIsolated<[Bool]> = .init([])
	) throws -> HeadlessKeychain.Outcome {
		try withDependencies {
			$0.safeStorageKeychain = .init(status: { item, includingKey in
				#expect(item == Self.item)
				asked.withValue { $0.append(includingKey) }
				return status
			})
		} operation: {
			try HeadlessKeychain.check(
				isPersistent: isPersistent,
				host: host,
				item: Self.item,
				userDataDirectory: userData
			)
		}
	}

	private static func temporaryUserData() throws -> URL {
		let root = FileManager.default.temporaryDirectory
			.appendingPathComponent("arx-headless-keychain-" + UUID().uuidString, isDirectory: true)
		try FileManager.default.createDirectory(at: root.appendingPathComponent("Default"), withIntermediateDirectories: true)
		return root
	}

	@Test
	internal func aThrowawayProfileNeverReadsTheKeychain() throws {
		let outcome = try withDependencies {
			$0.safeStorageKeychain = .init(status: unimplemented("status", placeholder: errSecInteractionNotAllowed))
		} operation: {
			try HeadlessKeychain.check(
				isPersistent: false,
				host: .sessionless,
				item: Self.item,
				userDataDirectory: URL(fileURLWithPath: "/")
			)
		}
		#expect(outcome == .skipped)
	}

	@Test
	internal func aReadableItemGoesOn() throws {
		#expect(try Self.check(status: errSecSuccess) == .found)
	}

	/// Outside a session nobody can answer an access prompt, so the key itself is read;
	/// inside one, only the item's attributes, leaving the prompt to the engine as before.
	@Test
	internal func onlyASessionlessRunReadsTheKeyItself() throws {
		let asked = LockIsolated<[Bool]>([])
		_ = try Self.check(status: errSecSuccess, host: .sessionless, asked: asked)
		_ = try Self.check(status: errSecSuccess, host: .session, asked: asked)
		#expect(asked.value == [true, false])
	}

	@Test(arguments: [errSecInteractionNotAllowed, errSecNoSuchKeychain, errSecAuthFailed, errSecNotAvailable])
	internal func aLockedOrMissingKeychainFailsWithItsStatus(status: OSStatus) {
		#expect(throws: HeadlessFailure.keychainUnavailable(status)) {
			try Self.check(status: status)
		}
	}

	@Test
	internal func aMissingItemIsCreatableWhileNoProfileHasData() throws {
		let root = try Self.temporaryUserData()
		defer { try? FileManager.default.removeItem(at: root) }
		FileManager.default.createFile(atPath: root.appendingPathComponent("Default/Cookies").path, contents: Data())

		#expect(try Self.check(status: errSecItemNotFound, userData: root) == .creatable)
		#expect(try Self.check(status: errSecItemNotFound) == .creatable)
	}

	/// The engine would refuse to make a new key; nothing falls back to the mock keychain.
	@Test
	internal func aMissingItemFailsOnceAProfileHasEncryptedData() throws {
		let root = try Self.temporaryUserData()
		defer { try? FileManager.default.removeItem(at: root) }
		try FileManager.default.createDirectory(at: root.appendingPathComponent("Default/Network"), withIntermediateDirectories: true)
		FileManager.default.createFile(atPath: root.appendingPathComponent("Default/Network/Cookies").path, contents: Data([1]))

		#expect(throws: HeadlessFailure.keychainUnavailable(errSecItemNotFound)) {
			try Self.check(status: errSecItemNotFound, userData: root)
		}
	}

	@Test
	internal func theFailureCarriesItsStatusAndTheUnlockHint() {
		let failure: HeadlessFailure = .keychainUnavailable(errSecInteractionNotAllowed)
		#expect(failure.code == "keychainUnavailable")
		#expect(failure.exitCode == 70)
		#expect(failure.reason == nil)
		#expect(failure.fields["osStatus"] as? Int == -25308)
		#expect(failure.message.contains("OSStatus -25308"))
		#expect(failure.message.contains("security unlock-keychain"))
	}
}

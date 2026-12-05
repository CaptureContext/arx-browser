import BrowserCore
import Foundation
import LocalAuthentication
import Security
import _ComposableArchitecture

/// Reads the Safe Storage key's Keychain item the way the engine does: a generic
/// password in the login keychain, but never asking anyone (DEV-869).
internal struct SafeStorageKeychainClient: Sendable {
	/// The OSStatus of looking the item up. With `includingKey`, the key itself is
	/// read, as the engine does, so an access prompt fails too; without it, only
	/// the item's attributes, so a locked or missing keychain fails but an app
	/// that macOS would ask about doesn't.
	internal var status: @Sendable (_ item: ArxEdition.StorageKey, _ includingKey: Bool) -> OSStatus

	internal init(status: @escaping @Sendable (_ item: ArxEdition.StorageKey, _ includingKey: Bool) -> OSStatus) {
		self.status = status
	}
}

extension SafeStorageKeychainClient: DependencyKey {
	internal static var liveValue: Self {
		.init(status: { item, includingKey in
			let context = LAContext()
			context.interactionNotAllowed = true
			var query: [String: Any] = [
				kSecClass as String: kSecClassGenericPassword,
				kSecAttrService as String: item.service,
				kSecAttrAccount as String: item.account,
				kSecMatchLimit as String: kSecMatchLimitOne,
				kSecUseAuthenticationContext as String: context,
			]
			if includingKey {
				query[kSecReturnData as String] = true
			} else {
				query[kSecReturnAttributes as String] = true
			}

			var result: CFTypeRef?
			return SecItemCopyMatching(query as CFDictionary, &result)
		})
	}

	internal static var testValue: Self {
		.init(status: unimplemented("SafeStorageKeychainClient.status", placeholder: errSecNotAvailable))
	}
}

extension DependencyValues {
	internal var safeStorageKeychain: SafeStorageKeychainClient {
		get { self[SafeStorageKeychainClient.self] }
		set { self[SafeStorageKeychainClient.self] = newValue }
	}
}

/// A persistent profile's data is encrypted with the Safe Storage key in the login
/// keychain. When the engine can't read it in an unattended run, it exits with only
/// a line on stderr, after three seconds of retries. This preflight reads it first,
/// before the engine starts, and fails with `keychainUnavailable` and the OSStatus
/// instead (DEV-869). A throwaway profile uses the mock keychain and isn't checked;
/// an existing profile never falls back to it, because its data was encrypted with
/// the real key.
internal enum HeadlessKeychain {
	internal enum Outcome: Equatable, Sendable {
		/// A throwaway profile: the engine uses the mock keychain.
		case skipped

		/// The item is there and readable.
		case found

		/// No item, and no data that needs one: the engine creates the key.
		case creatable
	}

	/// Decides from the item's status, scanning for data only when the item is missing.
	internal static func check(
		isPersistent: Bool,
		host: HeadlessWindowServer.Host,
		item: ArxEdition.StorageKey,
		userDataDirectory: URL
	) throws(HeadlessFailure) -> Outcome {
		guard isPersistent else { return .skipped }

		@Dependency(\.safeStorageKeychain)
		var keychain

		// Inside a session someone may still answer an access prompt; outside one, nobody can.
		let status = keychain.status(item, !host.isInteractive)
		switch status {
		case errSecSuccess:
			return .found

		case errSecItemNotFound:
			// The engine makes a new key only while nothing needs the old one.
			guard !hasEncryptedData(in: userDataDirectory) else { throw .keychainUnavailable(status) }
			return .creatable

		default:
			throw .keychainUnavailable(status)
		}
	}

	/// The stores the engine encrypts with the key, in each profile folder.
	internal static let encryptedStores: [String] = [
		"Login Data", "Login Data For Account", "Cookies", "Network/Cookies", "Web Data",
	]

	/// Whether any profile under `root` may hold data encrypted with the key, as the
	/// engine's `MayCreateKey` decides it (`safe_storage_bridge.mm`): a non-empty store,
	/// or anything that can't be listed or examined for a reason other than not existing.
	internal static func hasEncryptedData(in root: URL) -> Bool {
		guard let directory = opendir(root.path) else { return !isAbsent(errno) }
		defer { closedir(directory) }

		while true {
			errno = 0
			guard let entry = readdir(directory) else {
				// A listing that stopped early may have missed a profile.
				return errno != 0
			}

			let name = withUnsafeBytes(of: entry.pointee.d_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
			guard name != ".", name != ".." else { continue }

			let profile = root.path + "/" + name
			var status = stat()
			guard stat(profile, &status) == 0 else {
				if !isAbsent(errno) { return true }
				continue
			}
			guard status.st_mode & S_IFMT == S_IFDIR else { continue }

			for store in encryptedStores where mayHoldData(profile + "/" + store) {
				return true
			}
		}
	}

	private static func mayHoldData(_ path: String) -> Bool {
		var status = stat()
		guard stat(path, &status) == 0 else { return !isAbsent(errno) }
		return status.st_mode & S_IFMT == S_IFREG && status.st_size > 0
	}

	private static func isAbsent(_ error: Int32) -> Bool {
		error == ENOENT || error == ENOTDIR
	}
}

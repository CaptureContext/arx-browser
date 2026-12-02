import SwiftUI

/// Arx's HTTP sign-in prompt (#8), in the page prompt family (`PagePromptCard`): the site's
/// icon badged with a key, "Sign in to example.com" (or the proxy), the server's own realm
/// text when it gave one, a warning when the connection isn't encrypted, the username and
/// password fields, then Cancel and Sign In with the main button last.
///
/// Return signs in and Esc cancels, which shows the server's own page.
public struct PageSignInCard<Icon: View>: View {
	public enum Field: Hashable, Sendable {
		case username
		case password
	}

	private let host: String
	private let realm: String
	private let isProxy: Bool
	private let isSecure: Bool
	private let username: Binding<String>
	private let password: Binding<String>
	private let icon: Icon
	private let onCancel: () -> Void
	private let onSignIn: () -> Void

	@FocusState
	private var focus: Field?

	/// `host` is the server or proxy as a person reads it; `realm` is the server's own text,
	/// shown quoted, and nothing when empty.
	public init(
		host: String,
		realm: String,
		isProxy: Bool,
		isSecure: Bool,
		username: Binding<String>,
		password: Binding<String>,
		@ViewBuilder icon: () -> Icon,
		onCancel: @escaping () -> Void,
		onSignIn: @escaping () -> Void
	) {
		self.host = host
		self.realm = realm
		self.isProxy = isProxy
		self.isSecure = isSecure
		self.username = username
		self.password = password
		self.icon = icon()
		self.onCancel = onCancel
		self.onSignIn = onSignIn
	}

	public var body: some View {
		PagePromptCard(
			symbols: ["key.fill"],
			title: title,
			embedder: nil,
			icon: { icon },
			details: { details },
			actions: { actions }
		)
		.onAppear { focus = .username }
	}

	private var title: String {
		isProxy
		? String.localized(.appUI.pageSignIn.proxyTitle(host))
		: String.localized(.appUI.pageSignIn.title(host))
	}

	@ViewBuilder
	private var details: some View {
		if !realm.isEmpty {
			Text(String.localized(.appUI.pageSignIn.realm(realm)))
				.foregroundStyle(.secondary)
				.lineLimit(3)
				.fixedSize(horizontal: false, vertical: true)
		}
		if !isSecure {
			Label(String.localized(.appUI.pageSignIn.notSecure), systemImage: "exclamationmark.triangle.fill")
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
		}
		VStack(spacing: 8) {
			TextField(
				String.localized(.appUI.pageSignIn.username),
				text: username,
				prompt: Text(localized: .appUI.pageSignIn.username)
			)
			.textContentType(.username)
			.focused($focus, equals: .username)
			.onSubmit { focus = .password }
			SecureField(
				String.localized(.appUI.pageSignIn.password),
				text: password,
				prompt: Text(localized: .appUI.pageSignIn.password)
			)
			.textContentType(.password)
			.focused($focus, equals: .password)
			.onSubmit(onSignIn)
		}
		.textFieldStyle(.arx(size: .large))
		.labelsHidden()
		.autocorrectionDisabled()
		.padding(.top, 4)
	}

	@ViewBuilder
	private var actions: some View {
		AppLinkPromptButton(String.localized(.appUI.pagePrompts.cancel), keyHint: .escape, action: onCancel)
			.keyboardShortcut(.cancelAction)
		AppLinkPromptButton(
			String.localized(.appUI.pageSignIn.signIn),
			prominence: .primary,
			keyHint: .return,
			action: onSignIn
		)
		.keyboardShortcut(.defaultAction)
	}
}

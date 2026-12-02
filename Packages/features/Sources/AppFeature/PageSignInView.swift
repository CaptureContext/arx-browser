import AppKit
import AppUI
import SwiftUI
import _ComposableArchitecture

/// Puts a page's HTTP sign-in (#8) on its window as a sheet, where Chromium's dialog went.
internal struct PageSignInPresentation: ViewModifier {
	@Bindable
	private var store: StoreOf<AppFeature>

	private let windowID: UUID

	internal init(
		store: StoreOf<AppFeature>,
		windowID: UUID
	) {
		self.store = store
		self.windowID = windowID
	}

	internal func body(content: Content) -> some View {
		let isPresented = store.pageSignIn?.windowID == windowID
		content.sheet(
			isPresented: Binding(
				get: { isPresented },
				set: { presented in

					// The sheet closing on its own (Escape) is Cancel.
					if !presented, store.pageSignIn?.windowID == windowID {
						store.send(.pageSignIn(.ui(.cancelButtonTapped)))
					}
				}
			)
		) {
			if let child = store.scope(state: \.pageSignIn, action: \.pageSignIn) {
				PageSignInView(store: child)
			}
		}
	}
}

internal struct PageSignInView: View {
	@Bindable
	private var store: StoreOf<PageSignInPrompt>

	internal init(store: StoreOf<PageSignInPrompt>) {
		self.store = store
	}

	internal var body: some View {
		PageSignInCard(
			host: store.prompt.host,
			realm: store.prompt.realm,
			isProxy: store.prompt.isProxy,
			isSecure: store.prompt.isSecure,
			username: Binding(
				get: { store.username },
				set: { store.send(.ui(.usernameChanged($0))) }
			),
			password: Binding(
				get: { store.password },
				set: { store.send(.ui(.passwordChanged($0))) }
			),
			icon: { BrowserSiteIcon(key: nil, size: 56) },
			onCancel: { store.send(.ui(.cancelButtonTapped)) },
			onSignIn: { store.send(.ui(.signInButtonTapped)) }
		)
		.background(ArxModalMetrics.background)
		.id(store.id)
	}
}

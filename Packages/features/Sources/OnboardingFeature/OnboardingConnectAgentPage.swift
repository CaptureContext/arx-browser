import AgentClient
import AppUI
import ChatFeature
import SwiftUI
import _ComposableArchitecture

/// One row per provider with its status and, when it's ready, Connect.
///
/// Every control is a standard button, so the page works with the keyboard and VoiceOver.
/// Each row reads as one element: the provider, its status and what to do next.
internal struct OnboardingConnectAgentPage: View {
	internal let store: StoreOf<OnboardingConnectAgent>

	internal var body: some View {
		ViewThatFits(in: .vertical) {
			providers.fixedSize(horizontal: false, vertical: true)
			ScrollView {
				providers
			}
			.scrollBounceBehavior(.basedOnSize)
		}
		.frame(maxWidth: 600)
		.task { store.send(.ui(.task)) }
	}

	private var providers: some View {
		VStack(alignment: .leading, spacing: 16) {
			VStack(spacing: 10) {
				ForEach(store.providers, id: \.self) { provider in
					row(provider)
				}
			}
			.accessibilityElement(children: .contain)
			.accessibilityLabel(Text(localized: .appUI.onboarding.connectAgent.list))

			HStack(spacing: 16) {
				Text(localized: .appUI.onboarding.connectAgent.note)
					.font(.system(size: 13))
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
				Spacer(minLength: 0)
				Button {
					store.send(.ui(.checkAgain))
				} label: {
					HStack(spacing: 6) {
						if store.isChecking {
							ProgressView().controlSize(.small)
						} else {
							Image(systemName: "arrow.clockwise")
						}
						Text(localized: .appUI.onboarding.connectAgent.checkAgain)
					}
				}
				.buttonStyle(.arx(.plain, size: .regular))
				.disabled(store.isChecking)
			}
			.padding(.horizontal, 6)
		}
		.padding(.horizontal, 10)
	}

	private func row(_ provider: AgentProvider) -> some View {
		let status: OnboardingConnectAgent.Status? = store.state.status(of: provider)
		let isConnected: Bool = store.connected == provider
		let shape: RoundedRectangle = .init(cornerRadius: 19, style: .continuous)

		return HStack(spacing: 16) {
			Image(systemName: provider.symbol)
				.font(.system(size: 20, weight: .medium))
				.frame(width: 44, height: 44)
				.background(.primary.opacity(0.06), in: .rect(cornerRadius: 13))
				.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: 5) {
				HStack(spacing: 8) {
					Text(provider.title)
						.font(.system(size: 16, weight: .semibold))
					if isConnected {
						Image(systemName: "checkmark.circle.fill")
							.foregroundStyle(.green)
							.accessibilityHidden(true)
					}
					Text(statusTitle(status, isConnected: isConnected))
						.font(.system(size: 12, weight: .medium))
						.foregroundStyle(.secondary)
				}
				if let detail = detail(status, provider: provider) {
					Text(detail)
						.font(.system(size: 13))
						.foregroundStyle(.secondary)
						.textSelection(.enabled)
						.fixedSize(horizontal: false, vertical: true)
				}
			}
			.accessibilityElement(children: .combine)

			Spacer(minLength: 0)

			if status?.isReady == true, !isConnected {
				Button(String.localized(.appUI.onboarding.connectAgent.connect)) {
					store.send(.ui(.connect(provider)))
				}
				.buttonStyle(.arx(.secondary, size: .large))
				.accessibilityLabel(Text(localized: .appUI.onboarding.connectAgent.connectProvider(provider.title)))
			}
		}
		.padding(18)
		.background(.primary.opacity(0.045), in: shape)
		.overlay { shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.7).allowsHitTesting(false) }
	}

	private func statusTitle(
		_ status: OnboardingConnectAgent.Status?,
		isConnected: Bool
	) -> String {
		if isConnected { return String.localized(.appUI.onboarding.connectAgent.connected) }

		switch status {
		case nil: return String.localized(.appUI.onboarding.connectAgent.checking)
		case .signedIn: return String.localized(.appUI.onboarding.connectAgent.signedIn)
		case .needsPaidPlan: return String.localized(.appUI.onboarding.connectAgent.needsPaidPlan)
		case .notSetUp: return String.localized(.appUI.onboarding.connectAgent.notSetUp)
		case .unavailable: return String.localized(.appUI.onboarding.connectAgent.unavailable)
		}
	}

	private func detail(
		_ status: OnboardingConnectAgent.Status?,
		provider: AgentProvider
	) -> String? {
		switch status {
		case let .signedIn(label):
			label.map { String.localized(.appUI.onboarding.connectAgent.signedInAs($0)) }
				?? String.localized(.appUI.onboarding.connectAgent.ready)

		case .needsPaidPlan:
			String.localized(.appUI.onboarding.connectAgent.paidPlanDetail)

		case .notSetUp(.missing):
			String.localized(.appUI.onboarding.connectAgent.install(provider.toolName))

		case let .notSetUp(.signedOut(instructions)):
			instructions

		case let .notSetUp(.unsupportedSignIn(method)):
			String.localized(.appUI.onboarding.connectAgent.unsupported(provider.toolName, method))

		case .unavailable, nil:
			nil
		}
	}
}

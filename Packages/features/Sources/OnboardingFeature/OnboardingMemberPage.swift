import AppUI
import BrowserCore
import SettingsFeature
import SwiftUI

internal struct OnboardingMemberPage: View {
	internal let preferences: any OnboardingSettings
	internal let workspace: BrowserOrganization
	internal let select: (IdentityCardStyle) -> Void

	@Environment(\.isOnboardingCheck)
	private var isCheck

	@Environment(\.openURL)
	private var openURL

	@Environment(\.colorScheme)
	private var scheme

	@SwiftUI.State
	private var sharing: Bool = false

	@SwiftUI.State
	private var privacy: Bool = false

	@SwiftUI.State
	private var confirming: Bool = false

	internal init(
		preferences: any OnboardingSettings,
		workspace: BrowserOrganization,
		select: @escaping (IdentityCardStyle) -> Void
	) {
		self.preferences = preferences
		self.workspace = workspace
		self.select = select
	}

	private var status: MemberNumberSection.Status { preferences.memberNumber.status }
	private var member: MemberNumber? { preferences.memberNumber.number }
	private var style: IdentityCardStyle { preferences.identityCardStyle }
	private var stats: ArxIdentityCard.Stats {
		.init(
			profiles: workspace.profiles.count,
			spaces: workspace.spaces.count,
			tabs: workspace.tabs.count
		)
	}

	internal var body: some View {
		GeometryReader { geometry in
			ScrollView {
				HStack(spacing: min(82, max(24, geometry.size.width - 740))) {
					card
					invitation
				}
				.frame(maxWidth: .infinity)
				.padding(.horizontal, 22)
				.padding(.vertical, 12)
			}
			.defaultScrollAnchor(.center, for: .alignment)
			.scrollBounceBehavior(.basedOnSize)
			.onboardingFooterEdge()
		}
		.padding(.top, 58)
		.task { preferences.memberAppeared() }
		.onChange(of: member) { old, new in
			if old == nil && new != nil { OnboardingSounds.shared.play(.issue) }
		}
		.sheet(isPresented: $confirming) { previewConsent }
	}

	private var card: some View {
		VStack(spacing: 18) {
			ArxIdentityCard(
				style: style, stats: stats, member: member,
				memberSince: preferences.cardMemberSince, showsControls: false, cycle: preferences.cycleCard
			)
			.scaleEffect(256 / ArxIdentityCard.size.width)
			.frame(width: 256, height: 334)

			HStack {
				Text(style.displayName)
					.font(.system(size: 13, weight: .medium))
					.foregroundStyle(.secondary)
					.contentTransition(.opacity)
				Spacer()
				if !isCheck {
					Button {
						sharing = true
						OnboardingSounds.shared.play(.pop)
					} label: {
						Label(String.localized(.appUI.settings.identity.save), systemImage: "square.and.arrow.up")
					}
					.buttonStyle(.arx(.secondary))
					.identityCardSharing(
						isPresented: sharing,
						style: style,
						stats: stats,
						member: member,
						memberSince: preferences.cardMemberSince
					) {
						sharing = false
					}
				}
			}
			.frame(width: 256, height: 24)
		}
	}

	private var invitation: some View {
		VStack(alignment: .leading, spacing: 18) {
			VStack(alignment: .leading, spacing: 10) {
				Text(localized: .appUI.onboarding.member.title)
					.font(.system(size: 31, weight: .semibold))
					.tracking(-0.8)
					.accessibilityAddTraits(.isHeader)
				Text(localized: .appUI.onboarding.member.detail)
					.font(.system(size: 15))
					.lineSpacing(3)
					.foregroundStyle(.primary.opacity(0.68))
					.fixedSize(horizontal: false, vertical: true)
				ArxCardFinishes(selection: style, select: select)
			}
			Divider()
			if let member {
				Label(member.claimedText, systemImage: "checkmark.circle.fill")
					.font(.system(size: 18, weight: .semibold))
				Text(localized: .appUI.settings.identity.member.confirmedWith.apple)
					.font(.system(size: 14))
					.foregroundStyle(.secondary)
			} else {
				claim
			}
			Button {
				privacy.toggle()
				OnboardingSounds.shared.play(.pop)
			} label: {
				Label(String.localized(.appUI.onboarding.member.privacy), systemImage: "lock")
					.foregroundStyle(.secondary)
			}
			.buttonStyle(.plain)
			.popover(isPresented: $privacy) {
				VStack(alignment: .leading, spacing: 12) {
					Text(localized: .appUI.settings.identity.member.explanation)
						.fixedSize(horizontal: false, vertical: true)
					if !isCheck {
						Button(String.localized(.appUI.settings.identity.member.privacyPolicy)) {
							openURL(ArxService.privacyPolicy)
						}
						.buttonStyle(.link)
					}
				}
				.frame(width: 310)
				.padding(20)
			}
		}
		.frame(maxWidth: 430, alignment: .leading)
	}

	private var claim: some View {
		VStack(alignment: .leading, spacing: 9) {
			HStack(spacing: 10) {
				Text(localized: .appUI.onboarding.member.claim)
					.font(.system(size: 18, weight: .semibold))
				Text(localized: .appUI.appLinks.optional)
					.font(.system(size: 12))
					.foregroundStyle(.secondary)
			}
			Text(localized: .appUI.onboarding.member.benefit)
				.font(.system(size: 14))
				.foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
			if case .signingIn = status {
				HStack {
					ProgressView().controlSize(.small)
					Text(localized: .appUI.settings.identity.member.signingIn)
				}
				.frame(height: 50)
			} else if preferences.memberNumber.providers.contains(.apple) {
				Button {
					OnboardingSounds.shared.play(.pop)
					if isCheck { confirming = true } else { preferences.claimMember(.apple) }
				} label: {
					HStack(spacing: 8) {
						Image(systemName: "apple.logo").font(.system(size: 19))
						Text(localized: .appUI.onboarding.member.signIn)
							.font(.system(size: 16, weight: .medium))
					}
					.frame(width: 272, height: 44)
					.foregroundStyle(scheme == .dark ? Color.black : Color.white)
					.background(scheme == .dark ? Color.white : Color.black, in: .rect(cornerRadius: 10))
					.contentShape(.rect(cornerRadius: 10))
				}
				.buttonStyle(.plain)
				.padding(.top, 6)
			} else {
				Text(localized: .appUI.settings.identity.member.unavailable)
			}
			if case let .failed(failure) = status {
				Text(MemberNumberSection.message(for: failure)).foregroundStyle(.secondary)
			} else if isCheck {
				Text(localized: .appUI.onboarding.member.preview)
					.font(.system(size: 12))
					.foregroundStyle(.secondary)
			}
		}
	}

	private var previewConsent: some View {
		VStack(spacing: 24) {
			OnboardingIcon("Arx", 84)
			OnboardingPageHeader(
				title: String.localized(.appUI.onboarding.member.signIn),
				message: String.localized(.appUI.onboarding.member.preview)
			)
			HStack {
				Button(String.localized(.appUI.common.cancel)) {
					confirming = false
					OnboardingSounds.shared.play(.skip)
				}
				.buttonStyle(.arx(.plain, size: .large))
				Button(String.localized(.appUI.onboarding.continue)) {
					confirming = false
					preferences.claimMember(.apple)
					OnboardingSounds.shared.play(.pop)
				}
				.buttonStyle(.arx(.primary, size: .large))
			}
		}
		.frame(width: 440)
		.padding(40)
	}
}

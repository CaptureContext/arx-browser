import SwiftUI

public struct OnboardingSoundButton: View {
	@SwiftUI.State
	private var hovered: Bool

	public init() {
		self._hovered = .init(initialValue: false)
	}

	public var body: some View {
		Button(action: OnboardingSounds.shared.toggle) {
			Image(systemName: enabled ? "speaker.wave.2" : "speaker.slash")
				.font(.system(size: 12.5, weight: .medium))
				.foregroundStyle(.primary.opacity(hovered ? 0.9 : 0.62))
				.frame(width: 36, height: 36)
				.background(.primary.opacity(hovered ? 0.105 : 0.001), in: .rect(cornerRadius: 12))
				.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.onHover { hovered = $0 }
		.accessibilityLabel(Text(verbatim: title))
		.help(title)
	}

	private var enabled: Bool { OnboardingSounds.shared.enabled }

	private var title: String {
		enabled
		? String.localized(.appUI.onboarding.sound.mute)
		: String.localized(.appUI.onboarding.sound.unmute)
	}
}

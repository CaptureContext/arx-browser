import SwiftUI

public struct OnboardingSoundButton: View {
	@SwiftUI.State
	private var hovered: Bool

	public init() {
		self._hovered = .init(initialValue: false)
	}

	public var body: some View {
		Button { OnboardingSounds.shared.toggle() } label: {
			Image(systemName: enabled ? "speaker.wave.2" : "speaker.slash")
				.font(.system(size: 13, weight: .medium))
				.foregroundStyle(.primary.opacity(hovered ? 0.94 : 0.68))
				.frame(width: 36, height: 36)
				.background(.primary.opacity(hovered ? 0.085 : 0), in: .rect(cornerRadius: 12))
				.contentShape(.rect)
		}
		.buttonStyle(.plain)
		.accessibilityLabel(Text(verbatim: title))
		.help(title)
		.onHover { hovered = $0 }
	}

	private var enabled: Bool { OnboardingSounds.shared.enabled }

	private var title: String {
		enabled
		? String.localized(.appUI.onboarding.sound.mute)
		: String.localized(.appUI.onboarding.sound.unmute)
	}
}

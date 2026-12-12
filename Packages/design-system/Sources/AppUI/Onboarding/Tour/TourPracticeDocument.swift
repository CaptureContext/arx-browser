import BrowserCore
import SwiftUI

/// Every sample page is a local illustration with a fictional address.
internal struct CommandDestination: View {
	private let page: TourPractice.CommandPage
	private let tint: ChromeTint
	private let motion: Bool
	private let search: () -> Void
	private let select: (TourPractice.CommandPage) -> Void

	@Environment(\.colorScheme)
	private var scheme

	internal init(
		page: TourPractice.CommandPage,
		tint: ChromeTint,
		motion: Bool,
		search: @escaping () -> Void,
		select: @escaping (TourPractice.CommandPage) -> Void
	) {
		self.page = page
		self.tint = tint
		self.motion = motion
		self.search = search
		self.select = select
	}

	private var title: String { page.title }
	private var pages: [TourPractice.CommandPage] { TourPractice.CommandPage.allCases }

	internal var body: some View {
		let story = SampleStory.forPage(page)
		VStack(spacing: 0) {
			HStack(spacing: 5) {
				SampleWindowButtons()
					.frame(width: BrowserMetrics.Toolbar.windowControlsWidth, height: 16)
					.allowsHitTesting(false)
					.accessibilityHidden(true)
				Spacer()
				Button(action: search) {
					HStack(spacing: 7) {
						Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium))
						Text(verbatim: story.art.domain)
					}
					.font(.system(size: 13, weight: .medium))
					.foregroundStyle(BrowserTheme.secondary)
					.frame(width: 310, height: 29)
					.background(.primary.opacity(0.055), in: .rect(cornerRadius: 10))
					.contentShape(.rect)
				}
				.buttonStyle(.plain)
				.help(String.localized(.appUI.onboarding.tour.command.help))
				Spacer()
				arrow(-1)
				arrow(1)
			}
			.padding(.leading, 17)
			.padding(.trailing, 12)
			.frame(height: 47)

			HStack(spacing: 28) {
				VStack(alignment: .leading, spacing: 15) {
					Text(story.section.uppercased())
						.font(.system(size: 11, weight: .semibold)).tracking(1.35)
						.foregroundStyle(.secondary)
					Text(verbatim: title)
						.font(.system(
							size: 35,
							weight: .semibold,
							design: story.art == .landscape ? .serif : .default
						))
						.tracking(-0.9)
						.lineLimit(2)
						.minimumScaleFactor(0.80)
					Text(story.copy)
						.font(.system(size: 16))
						.foregroundStyle(.primary.opacity(0.75))
						.lineSpacing(5)
						.fixedSize(horizontal: false, vertical: true)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.accessibilityElement(children: .combine)
				StoryArt(
					art: story.art,
					title: title,
					motion: motion
				)
					.frame(width: 316, height: 238)
					.accessibilityHidden(true)
			}
			.padding(.horizontal, 35)
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.id(title)
			.transition(.opacity)
			.background(
				scheme == .dark ? Color(
					red: 0.083,
					green: 0.098,
					blue: 0.13
				) : Color(
					red: 0.985,
					green: 0.986,
					blue: 0.98
				)
			)
			.browserPageCard(cornerRadius: SampleWindowChrome.pageRadius)
			.padding([.horizontal, .bottom], SampleWindowChrome.inset)
		}
		.frame(width: 788, height: 366)
		.modifier(SampleWindowChrome(tint: tint))
		.focusEffectDisabled()
	}

	private func arrow(_ delta: Int) -> some View {
		let count = pages.count
		let current = pages.firstIndex(of: page) ?? 0
		let index = (current + delta + count) % max(1, count)
		return Button {
			guard pages.indices.contains(index) else { return }
			select(pages[index])
		} label: {
			Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
				.font(.system(size: 13, weight: .semibold))
				.foregroundStyle(BrowserTheme.text)
		}
		.buttonStyle(BrowserToolbarButtonStyle())
		.disabled(count < 2)
		.accessibilityLabel(
			delta < 0 ? String.localized(.appUI.onboarding.tour.command.previous) : String.localized(.appUI.onboarding.tour.command.next)
		)
		.help(pages.indices.contains(index) ? pages[index].title : "")
	}
}

private struct SampleStory {
	internal enum Art {
		case palette, landscape, books

		internal var domain: String {
			switch self {
			case .palette: "pigment.example"
			case .landscape: "trail.example"
			case .books: "margin.example"
			}
		}
	}

	internal let art: Art
	internal let section: String
	internal let copy: String

	internal init(
		_ art: Art,
		_ section: String,
		_ copy: String
	) {
		self.art = art
		self.section = section
		self.copy = copy
	}

	internal static func forPage(_ page: TourPractice.CommandPage) -> SampleStory {
		switch page {
		case .release:
			return .init(
				.palette,
				String.localized(.appUI.onboarding.tour.story.paletteTitle),
				String.localized(.appUI.onboarding.tour.story.paletteBody)
			)
		case .color, .design:
			return .init(
				.palette,
				String.localized(.appUI.onboarding.tour.story.studyTitle),
				String.localized(.appUI.onboarding.tour.story.studyBody)
			)
		case .bookmarks:
			return .init(
				.books,
				String.localized(.appUI.onboarding.tour.story.guidesTitle),
				String.localized(.appUI.onboarding.tour.story.guidesBody)
			)
		case .reading, .essays:
			return .init(
				.books,
				String.localized(.appUI.onboarding.tour.story.weekendTitle),
				String.localized(.appUI.onboarding.tour.story.weekendBody)
			)
		case .field:
			return .init(
				.landscape,
				String.localized(.appUI.onboarding.tour.story.fieldTitle),
				String.localized(.appUI.onboarding.tour.story.fieldBody)
			)
		case .weekend:
			return .init(
				.landscape,
				String.localized(.appUI.onboarding.tour.story.walkTitle),
				String.localized(.appUI.onboarding.tour.story.walkBody)
			)
		}
	}
}

private struct StoryArt: View {
	internal let art: SampleStory.Art
	internal let title: String
	internal let motion: Bool

	@SwiftUI.State
	private var entered: Bool = false

	private var open: Bool { entered || !motion }
	private var seed: Double { Double(title.utf8.reduce(0) { ($0 + Int($1)) % 97 }) / 97 }

	internal var body: some View {
		Group {
			switch art {
			case .palette: swatches
			case .landscape: landscape
			case .books: books
			}
		}
		.onAppear {
			guard motion else { return }
			withAnimation(.spring(duration: 0.63, bounce: 0.09)) { entered = true }
		}
	}

	private var swatches: some View {
		ZStack {
			ForEach(0..<5, id: \.self) { i in
				let hue = ([0.65, 0.55, 0.42, 0.10, 0.01][i] + seed * 0.06).truncatingRemainder(dividingBy: 1)
				VStack(spacing: 0) {
					ForEach(0..<4, id: \.self) { shade in
						Color(
							hue: hue,
							saturation: 0.83 - Double(shade) * 0.18,
							brightness: 0.77 + Double(shade) * 0.07
						)
							.frame(height: 32)
					}
					Text(verbatim: "P–0\(i + 1)").font(.system(
						size: 9,
						weight: .semibold,
						design: .monospaced
					))
						.foregroundStyle(.black.opacity(0.65))
						.padding(.top, 6)
					Spacer(minLength: 0)
				}
				.padding(6)
				.frame(width: 76, height: 194)
				.background(Color(white: 0.98).gradient, in: .rect(cornerRadius: 9))
				.shadow(
					color: .black.opacity(0.20),
					radius: 5,
					x: -3,
					y: 5
				)
				.rotationEffect(.degrees(Double(i - 2) * (open ? 24 : 5)), anchor: .init(x: 0.5, y: 0.88))
			}
			Circle().fill(LinearGradient(
				colors: [.white, .gray],
				startPoint: .top,
				endPoint: .bottom
			))
				.overlay { Circle().strokeBorder(.black.opacity(0.24)) }
				.frame(width: 13, height: 13)
				.shadow(
					color: .black.opacity(0.2),
					radius: 1,
					y: 1
				)
				.offset(y: 73.7)
		}
	}

	private var landscape: some View {
		ZStack {
			LinearGradient(
				colors: [Color(
					red: 0.27,
					green: 0.57,
					blue: 0.76
				), Color(
					red: 1,
					green: 0.78,
					blue: 0.54
				)],
				startPoint: .top,
				endPoint: .init(x: 0.5, y: 0.7)
			)
			Circle().fill(Color(
				red: 1,
				green: 0.94,
				blue: 0.76
			))
				.frame(width: 68, height: 68)
				.offset(x: (seed - 0.5) * 175, y: open ? -44 : 15)
			Canvas { context, size in
				for layer in 0..<5 {
					let level = Double(layer)
					var ridge = Path()
					ridge.move(to: CGPoint(x: 0, y: size.height))
					for x in stride(
						from: 0.0,
						through: Double(size.width) + 1,
						by: 1.0
					) {
						let phase = level * 2.4 + seed * 6
						let wave = 22 * sin(x / 65 + phase) + 7 * cos(x / 26 + phase)
						let y = 110 + level * 23 + wave + 1.5 * sin(x * 0.52 + phase)
						ridge.addLine(to: CGPoint(x: x, y: y))
					}
					ridge.addLine(to: CGPoint(x: size.width, y: size.height))
					ridge.closeSubpath()
					context.fill(ridge, with: .color(Color(
						hue: 0.55 - level * 0.008,
						saturation: 0.33 + level * 0.11,
						brightness: 0.71 - level * 0.11
					)))
				}
			}
		}
		.clipShape(.rect(cornerRadius: 12, style: .continuous))
	}

	private var books: some View {
		ZStack {
			ForEach(0..<3, id: \.self) { i in
				let color = [Color.indigo, Color.orange, Color(
					red: 0.08,
					green: 0.43,
					blue: 0.37
				)][i]
				VStack(alignment: .leading) {
					Text(
						[String.localized(.appUI.onboarding.tour.story.type), String.localized(.appUI.onboarding.tour.story.folio), String.localized(.appUI.onboarding.tour.story.margin)][i]
					)
						.font(.system(
							size: 30,
							weight: .semibold,
							design: .serif
						))
					Spacer()
					ForEach(0..<9, id: \.self) { n in
						Capsule().frame(width: CGFloat(92 - 7 * n), height: 1)
					}
				}
				.foregroundStyle(.white.opacity(0.9))
				.padding(17)
				.frame(
					width: 130,
					height: 179,
					alignment: .leading
				)
				.background(color.gradient, in: .rect(cornerRadius: 5))
				.overlay(alignment: .leading) {
					Rectangle().fill(.black.opacity(0.13)).frame(width: 2).padding(.leading, 7)
				}
				.shadow(
					color: .black.opacity(0.22),
					radius: 6,
					x: -3,
					y: 4
				)
				.rotationEffect(.degrees(Double(i - 1) * (open ? 13 : 2)))
				.offset(x: CGFloat(i - 1) * (open ? 65 : 9), y: CGFloat(i - 1) * 8)
			}
		}
	}

}

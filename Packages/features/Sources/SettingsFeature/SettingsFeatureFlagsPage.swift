import AppKit
import AppUI
import BrowserCore
import Foundation
import SwiftUI
import _ComposableArchitecture

/// Settings › Advanced › Feature Flags (DEV-1115): reads every flag when the page opens, saves a
/// toggle to user defaults, and offers Relaunch while a change waits for one. A flag the
/// environment sets can't change here.
@Reducer
internal struct SettingsFeatureFlagsPage {
	internal typealias State = SettingsAdvanced.State
	internal typealias Action = SettingsAdvanced.Action

	@Dependency(\.featureFlags)
	private var featureFlags

	internal var body: some ReducerOf<Self> {
		Pullback(\.ui.featureFlagsAppeared) { state in
			state.featureFlagStates = Self.states(featureFlags)
			return .none
		}

		Pullback(\.ui.featureFlagChanged) { state, value in
			let (flag, isOn) = value
			guard featureFlags.state(flag).source != .environment else {
				state.featureFlagStates[flag] = featureFlags.state(flag)
				return .none
			}

			featureFlags.set(flag, isOn)
			state.featureFlagStates[flag] = featureFlags.state(flag)
			return .none
		}

		// Through AppFeature's usual quit, so unsaved changes, downloads and pages that ask to
		// stay keep Arx open as they would for Quit.
		Pullback(\.ui.relaunchForFeatureFlags) { _ in
			.send(.delegate(.quitToRelaunch))
		}
	}

	private static func states(_ client: FeatureFlagsClient) -> [FeatureFlag: FeatureFlagState] {
		Dictionary(uniqueKeysWithValues: FeatureFlag.allCases.map { ($0, client.state($0)) })
	}
}

extension SettingsAdvanced.State {
	/// The flags whose change waits for a relaunch: each reads only at launch, and its value now
	/// isn't the one Arx launched with.
	public var featureFlagsAwaitingRelaunch: [FeatureFlag] {
		FeatureFlag.allCases.filter { flag in
			guard
				flag.needsRelaunch,
				let launched = launchFeatureFlags[flag],
				let now = featureFlagStates[flag]
			else { return false }

			return launched != now.isOn
		}
	}
}

extension FeatureFlag {
	/// The sidebar's entry for it (DEV-1557): found by its name in Settings and its `ARX_*`
	/// variable, it opens Feature Flags scrolled to it. Its description stays out, so a search
	/// for a common word lists the settings it names before the flags.
	internal var searchEntry: SettingsSearchEntry {
		.init(
			title,
			keywords: [name],
			in: SettingsPage.featureFlags.category,
			trail: [SettingsPage.featureFlags.title],
			destination: .featureFlag(self)
		)
	}

	/// Whether the Feature Flags page's search finds it (DEV-1557): every word of `query` is in
	/// its name, its description or its `ARX_*` variable, ignoring case and accents. An empty
	/// query finds every flag.
	internal func matches(_ query: String) -> Bool {
		let words = SettingsSearchEntry.fold(query).split(whereSeparator: \.isWhitespace)
		guard !words.isEmpty else { return true }

		let text = [title, detail, name].map(SettingsSearchEntry.fold)
		return words.allSatisfy { word in text.contains { $0.contains(word) } }
	}

	/// The flags the Feature Flags page lists for `query`, in the registry's order.
	internal static func matching(_ query: String) -> [Self] {
		allCases.filter { $0.matches(query) }
	}
}

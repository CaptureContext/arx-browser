# Qualify SwiftUI state

Write `@SwiftUI.State`, never `@State`.

Checked by swift-format: `swiftui-state-qualified` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/swiftui-state-qualified

The qualified name always means SwiftUI's wrapper. That holds in code that imports the Composable Architecture or defines its own `State` types, so the reader never has to check which `State` a view uses.

## Avoid
```swift [A flag in a view]
internal struct PlayerView: View {
	@State
	private var isFullScreen: Bool = false

	internal var body: some View { ... }
}
```

```swift [A model object owned by a view]
internal struct SettingsView: View {
	@State
	private var model: SettingsModel = .init()

	internal var body: some View { ... }
}
```

```swift [State next to a feature's State type]
@Feature
internal struct SomeFeature {
	@ValueObservable
	internal struct State { ... }
}

internal struct SomeFeatureView: View {
	@State
	private var isExpanded: Bool = false

	internal var body: some View { ... }
}
```

## Prefer
```swift [A flag in a view]
internal struct PlayerView: View {
	@SwiftUI.State
	private var isFullScreen: Bool = false

	internal var body: some View { ... }
}
```

```swift [A model object owned by a view]
internal struct SettingsView: View {
	@SwiftUI.State
	private var model: SettingsModel = .init()

	internal var body: some View { ... }
}
```

```swift [State next to a feature's State type]
@Feature
internal struct SomeFeature {
	@ValueObservable
	internal struct State { ... }
}

internal struct SomeFeatureView: View {
	@SwiftUI.State
	private var isExpanded: Bool = false

	internal var body: some View { ... }
}
```

Bindings keep their usual spelling: `$isFullScreen` works the same with the qualified wrapper.

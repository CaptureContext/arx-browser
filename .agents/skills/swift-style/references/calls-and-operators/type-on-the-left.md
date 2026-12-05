# Type on the left, `.init` on the right

When the type is explicit on the left, omit it on the right.

Checked by swift-format: `type-on-the-left` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/type-on-the-left

The type is written once, where the reader looks for it. The value then reads as what it is: `.init(…)` builds one, `.custom(0)` picks a case.

## Avoid
```swift [The type on both sides]
let cardView: CardView = CardView(model: cardModel, style: cardStyle)
```

```swift [The type only on the right, through a static member]
let value = Value.custom(0)
```

```swift [An empty initializer repeating the type]
let view: SomeView = SomeView()
```

```swift [An explicit init call]
let manager = SomeManager.init(
	param1: 0,
	param2: "test"
)
```

## Prefer
```swift [A multiline initializer]
let cardView: CardView = .init(
	model: cardModel,
	style: cardStyle
)
```

```swift [A static member]
let value: Value = .custom(0)
```

```swift [An empty initializer]
let view: SomeView = .init()
```

```swift [An initializer with arguments]
let manager: SomeManager = .init(
	param1: 0,
	param2: "test"
)
```

With `swift-declarative-configuration`, the type goes on the right instead, to avoid a Swift bug with `callAsFunction`:

```swift
let redRoundedView = CocoaView() { $0
	.backgroundColor(.red)
	.layer.scope { $0
		.cornerCurve(.continuous)
		.cornerRadius(12)
	}
}
```

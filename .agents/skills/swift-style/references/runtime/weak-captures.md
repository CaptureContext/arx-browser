# Capturing `self`

Capture `self` weakly in escaping closures that shouldn't keep their owner.

Checked by swift-format: `weak-captures` (warning only)

Web: https://utils.capturecontext.dev/styleguide/weak-captures

A weak capture lets the owner go away when nothing else needs it, even while a request or an observer is still pending. Unwrapping it once with `guard let self` at the top keeps the rest of the closure as plain as a method body.

## Avoid
~~~swift [A strong `self` in a completion handler]
resource.request().onComplete { response in
	self.updateModel(response)
}
~~~

```swift [A stored closure that captures its owner]
viewModel.onChange = {
	self.reload()
}
```

```swift [An observer that keeps its owner alive]
observation = NotificationCenter.default.addObserver(
	forName: .profileDidChange,
	object: nil,
	queue: .main
) { _ in
	self.reload()
}
```

```swift [Optional chaining on every line]
resource.request().onComplete { [weak self] response in
	self?.updateModel(response)
	self?.render()
}
```

## Prefer
```swift [A weak capture unwrapped once]
resource.request().onComplete { [weak self] response in
	guard let self else { return }
	self.updateModel(response)
	self.render()
}
```

```swift [With swift-capture]
resource.request().onComplete(perform: capture { _self, response in
	_self.updateModel(response)
})
```

```swift [A stored closure]
viewModel.onChange = { [weak self] in
	guard let self else { return }
	self.reload()
}
```

```swift [An observer]
observation = NotificationCenter.default.addObserver(
	forName: .profileDidChange,
	object: nil,
	queue: .main
) { [weak self] _ in
	guard let self else { return }
	self.reload()
}
```

A closure that runs right away and isn't stored, like `map` or `withAnimation`, doesn't outlive its owner and can capture `self` strongly.

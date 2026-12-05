# Trailing closures

A closure that is the call's last argument goes after the parentheses. Several closures at the end all trail: the first without a label, the rest with theirs.

Checked by swift-format: `trailing-closures` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/trailing-closures

After the parentheses, a closure reads as the body of the call: the arguments say how, the braces say what. Kept inside, it adds a label, a `{` after a colon and a `})` at the end, and the block looks like one more value in the list.

## Avoid
```swift [The last closure passed as a labeled argument]
run(after: 2, perform: {
	work(arg)
})
```

```swift [Two closures inside the parentheses]
withAnimation(duration: .seconds(1), body: {
	text = "\(count + 1)"
}, completion: {
	print("animation finished")
})
```

```swift [Only the last of two closures trailing]
withAnimation(duration: .seconds(1), body: {
	text = "\(count + 1)"
}) {
	print("animation finished")
}
```

```swift [A trailing closure in a condition]
if items.contains { $0.isPinned } {
	showPinnedSection()
}
```

## Prefer
```swift [A function without arguments passed by name]
run(after: 2, perform: work)

run(
	after: 2,
	perform: work
)
```

```swift [A short closure on one line]
run(after: 2) { work(arg) }
```

```swift [A closure body on its own lines]
run(after: 2) {
	work(arg)
}

run(after: 2) {
	work(
		someArg1: 1,
		someArg2: 10
	)
}
```

```swift [A closure as the only argument]
let titles: [String] = tabs.map { $0.title }
```

```swift [Several trailing closures]
withAnimation(duration: .seconds(1)) {
	text = "\(count + 1)"
} completion: {
	print("animation finished")
}
```

```swift [A closure in a condition stays in the parentheses]
if items.contains(where: { $0.isPinned }) {
	showPinnedSection()
}
```

```swift [A closure followed by more arguments]
let offSites: [Profile.ID: [String]] = .init(
	profiles.compactMap { profile in
		profile.darkPagesOffSites.map { (profile.id, $0) }
	},
	uniquingKeysWith: { first, _ in first }
)
```

With several closures at the end, the first one drops its label and each later one keeps its own, starting on the line that closes the one before: `} completion: {`.

A closure stays inside the parentheses in a few cases. In the condition of an `if`, `guard` or `while`, a trailing closure's braces read as the statement's body. When other arguments follow it, it isn't last. And in a call already wrapped one argument per line, a short closure may keep its label when the label is what explains it, like `uniquingKeysWith:` above. Several closure arguments in a row stay there too, whatever their length, when each label names the closure's role:

```swift
.inline(
	extract: { $0?.id == id },
	embed: { item, isPresented in
		if !isPresented { item = nil }
	}
)
```

Unlike `withAnimation(duration:body:completion:)` above, this call is written one argument per line, and its closures are named arguments, not a body. A call's only closure also keeps its label when the label names the event it answers, `on` and what happened: `ChildFeature(onFinished: { … })` says when the closure runs, where a trailing closure would read as the call's body.

A closure that only forwards its parameters shouldn't be a closure at all: see [Pass a function instead of a closure that calls it](function-references.md).

Related: [Argument layout](argument-alignment.md), [Hug a lone nested call](nested-call-hugging.md).

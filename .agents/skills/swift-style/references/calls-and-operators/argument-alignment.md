# Argument layout

Every argument on its own line after `(`, or all of them on the `(` line.

Checked by swift-format: `argument-alignment` (fixed by `format`), `argument-layout` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/argument-alignment

With every argument one tab in on its own line, indentation alone shows where the call starts and ends. The layout looks the same at any tab width, and adding an argument changes one line.

## Avoid
```swift [Arguments aligned under the first one]
someFunction(arg1: 0,
             arg2: 1)
```

```swift [First argument on the call line, the rest one tab in]
someFunction(arg1: 0,
	arg2: 1)
```

```swift [A closure argument followed by more arguments]
let offSites: [Profile.ID: [String]] = .init(profiles.compactMap { profile in
	profile.darkPagesOffSites.map { (profile.id, $0) }
}, uniquingKeysWith: { first, _ in first })
```

```swift [Initializer arguments aligned under the first one]
let manager: SessionManager = .init(configuration: configuration,
                                    delegate: delegate,
                                    queue: queue)
```

```swift [Parameters aligned under the first one]
internal func sendRequest(_ request: URLRequest,
                          using session: URLSession) {}
```

## Prefer
```swift [Each argument on its own line]
someFunction(
	arg1: 0,
	arg2: 1
)
```

```swift [A short call on one line]
print(sum(2, 2))
super.viewDidAppear(animated)
```

```swift [A closure among the arguments]
let offSites: [Profile.ID: [String]] = .init(
	profiles.compactMap { profile in
		profile.darkPagesOffSites.map { (profile.id, $0) }
	},
	uniquingKeysWith: { first, _ in first }
)
```

```swift [Initializer arguments on their own lines]
let manager: SessionManager = .init(
	configuration: configuration,
	delegate: delegate,
	queue: queue
)
```

```swift [Arguments on the call line, then a trailing closure]
run(after: 2) {
	work()
}
```

Short calls stay inline when they're easy to scan, especially with an unlabeled first argument. Once labels or argument expressions carry weight, give each argument its line.

Two labeled arguments are a judgment call. Plain values read fine on one line:

```swift
.font(.system(size: 12, weight: .bold))
let shadow: NSColor = .init(white: 0, alpha: 0.5)
```

Sheets, popovers, store scoping and other calls whose arguments are bindings, key paths or closure literals get a line per argument, however short they are. A function passed by name is lighter: in a call short enough to take in at a glance, it can stay on the line:

```swift
run(after: 2, perform: work)
```

Tools can't tell the two apart, so they warn on a one-line call with two labeled arguments and leave it as written. Where the line is intended, silence the warning.

`@available` is the one built-in exception: its first arguments stay together on one line. See [Attributes on their own line](../declarations/attribute-own-line.md). Parameter lists follow the same rule: see [Function declarations](../declarations/function-declarations.md). When a call's only argument is another call, the two can open on one line: see [Hug a lone nested call](nested-call-hugging.md). A closure that comes last leaves the parentheses: see [Trailing closures](trailing-closures.md).

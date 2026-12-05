# Taste

How CaptureContext code should feel to read: the judgment behind the rules, where no tool can decide for you.

Web: https://utils.capturecontext.dev/styleguide/taste

The rules in this guide are the parts a tool or a reviewer can point at. Underneath them is a sense of how code should feel to read. These principles describe that feel. Apply them with judgment: when two of them pull in different directions, choose what makes the code easier for the next person to read.

## Clarity first

Clarity comes before brevity, and brevity before consistency. Short code is good when it stays obvious. When saving a line costs the reader a moment of decoding, spend the line.

### Avoid
```swift [Several steps folded into one expression]
let ids = Set(tabs.filter { !$0.isPinned && $0.lastVisit < cutoff }.map(\.id)).subtracting(selection)
```

```swift [Abbreviations that save a few letters]
let cfg: Cfg = .init(mgr: mgr, ctx: ctx)
```

### Prefer
```swift [Each step named]
let staleTabs: [Tab] = tabs.filter { tab in
	!tab.isPinned && tab.lastVisit < cutoff
}

let staleIDs: Set<Tab.ID> = Set(staleTabs.map(\.id))
let closable: Set<Tab.ID> = staleIDs.subtracting(selection)
```

```swift [Words spelled out]
let configuration: Configuration = .init(
	manager: manager,
	context: context
)
```

Related: [Names read clearly at the call site](fundamentals/naming.md).

## Give code room to breathe

A block of code is a short piece of writing, and it reads better in paragraphs. Put the lines that do one thing together, and a blank line between one thing and the next: validation, then preparing values, then the work, then reporting. A wall of text is hard to parse even when every line is fine on its own.

Blank lines should mean something. Add them where the subject changes, not after every statement or every few lines.

### Avoid
```swift [One block for every stage]
internal func save(_ draft: Draft) async throws {
	guard let profile = profiles[draft.profileID] else { return }
	guard draft.isValid else { throw DraftError.invalid }
	let record: Record = .init(draft, owner: profile.id)
	let encoded: Data = try encoder.encode(record)
	try await store.write(encoded, at: record.path)
	events.send(.saved(record.id))
	analytics.track(.draftSaved)
}
```

```swift [A blank line after every statement]
internal func save(_ draft: Draft) async throws {
	guard let profile = profiles[draft.profileID] else { return }

	guard draft.isValid else { throw DraftError.invalid }

	let record: Record = .init(draft, owner: profile.id)

	let encoded: Data = try encoder.encode(record)

	try await store.write(encoded, at: record.path)
}
```

### Prefer
```swift [Paragraphs: check, prepare, write, report]
internal func save(_ draft: Draft) async throws {
	guard let profile = profiles[draft.profileID] else { return }
	guard draft.isValid else { throw DraftError.invalid }

	let record: Record = .init(draft, owner: profile.id)
	let encoded: Data = try encoder.encode(record)

	try await store.write(encoded, at: record.path)

	events.send(.saved(record.id))
	analytics.track(.draftSaved)
}
```

Related: [Paragraphs](control-flow/dense-span.md), [Group guards by meaning](control-flow/guard-groups.md).

## Let indentation show the structure

Indentation is how the eye finds the parts of a statement. A call is a name and a list of arguments; when the arguments move to their own lines, one tab in, the name stands on its own and the list reads as one group under it. The same goes for conditions under `guard` and `if`, and for generic parameters and `where` clauses: each level of indentation is one level of context.

When a statement fits on one line and reads at a glance, keep it there. Break it up when the parts deserve to be seen separately.

### Avoid
```swift [Every argument on one long line]
let request: URLRequest = .init(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
```

```swift [Arguments started on the call's line]
let request: URLRequest = .init(url: endpoint,
	cachePolicy: .reloadIgnoringLocalCacheData,
	timeoutInterval: 30)
```

```swift [Conditions that blend into the body]
guard let profile = profiles[id], profile.isActive, !profile.isPrivate, permissions.canSync(profile) else { return }
```

### Prefer
```swift [The name, then its arguments as one group]
let request: URLRequest = .init(
	url: endpoint,
	cachePolicy: .reloadIgnoringLocalCacheData,
	timeoutInterval: 30
)
```

```swift [Conditions as a group under guard]
guard
	let profile = profiles[id],
	profile.isActive,
	!profile.isPrivate,
	permissions.canSync(profile)
else { return }
```

```swift [A short call stays on one line]
super.viewDidAppear(animated)
```

Related: [Argument layout](calls-and-operators/argument-alignment.md), [Multiline guard conditions](control-flow/guard-condition-on-keyword-line.md), [Indent with tabs](fundamentals/tab-indentation.md).

## One top-level declaration per file

A file named after its type is easy to find, easy to review, and small enough to hold in your head. Aim for one top-level declaration per file, with its extensions next to it. Files that collect every model or every helper grow into places nobody wants to open.

This is a matter of taste, not a hard rule. A tiny type that only exists to serve its neighbour, such as a small enum, a private helper or a typealias, can share the file. Split when the second declaration starts to have a life of its own.

### Avoid
```text [A file of everything]
Models.swift
├── struct User
├── struct Team
├── struct Invite
├── enum Role
├── enum InviteState
└── extension Date
```

```text [A helpers file that keeps growing]
Helpers.swift
├── func formatDuration(_:)
├── func makeRequest(_:)
├── extension String
└── extension Array
```

### Prefer
```text [A file per type]
User.swift
Team.swift
Invite.swift
Role.swift
```

```text [Extensions named after what they add]
Date+Formatting.swift
URLRequest+API.swift
```

```swift [A small type that serves its neighbour can stay]
public struct Invite: Sendable {
	public var state: InviteState

	public init(state: InviteState) {
		self.state = state
	}
}

public enum InviteState: Sendable {
	case pending
	case accepted
	case declined
}
```

## Name it, then use it

When a condition or an expression needs a moment of thought, give it a name. The name tells the reader what you meant, and the `if` or `guard` that uses it reads like a sentence.

### Avoid
```swift [A condition the reader has to evaluate]
if after.profileID != before.profileID && space.profileID == after.profileID && result.profiles[id: before.profileID] != nil {
	result.spaces[index] = updated
}
```

### Prefer
```swift [A named condition]
let movesToTheSpacesProfile = after.profileID != before.profileID
&& space.profileID == after.profileID
&& result.profiles[id: before.profileID] != nil

if movesToTheSpacesProfile {
	result.spaces[index] = updated
}
```

Related: [Short `if` conditions](control-flow/if-multiline-conditions.md).

## Keep the main path on the left

The case the function is written for should read straight down the left margin. Exit early for everything else, so the reader never has to track which branch they're in.

### Avoid
```swift [The main path buried in branches]
internal func open(_ url: URL?) {
	if let url {
		if url.scheme == "https" {
			browser.open(url)
		}
	}
}
```

### Prefer
```swift [Exits first, then the work]
internal func open(_ url: URL?) {
	guard let url, url.scheme == "https" else { return }
	browser.open(url)
}
```

Related: [Keep the golden path left](control-flow/golden-path.md).

## Siblings share a rhythm

Cases of one `switch` and branches of one `if` chain are read together, so they should look alike. When one of them needs room, give all of them the same room; when all of them are short, keep the whole construct compact.

### Avoid
```swift [One case spread out, the rest compact]
switch action {
case .start:
	isRunning = true

	timer.start()
case .stop: isRunning = false
case .reset: elapsed = 0
}
```

### Prefer
```swift [Every case with the same spacing]
switch action {
case .start:
	isRunning = true
	timer.start()

case .stop:
	isRunning = false

case .reset:
	elapsed = 0
}
```

Related: [Consistent switch cases](control-flow/switch-case-separation.md), [Consistent `if` chains](control-flow/if-chain-separation.md).

## Write for the reader, not the formatter

Formatters and linters keep the basics consistent, and the guide keeps its code free of warnings. Beyond that, a layout someone chose on purpose (a table of cases lined up as rows, a chain split at the steps that matter) is part of how the code explains itself. Don't flatten it just because a tool would format it differently.

### Prefer
```swift [A mapping laid out as a table]
public var symbol: String {
	switch self {
	case .add: "+"
	case .subtract: "−"
	case .multiply: "×"
	case .divide: "÷"
	}
}
```

## Comments say why

The code already says what it does. A comment earns its place by saying why: the constraint, the bug it works around, the reason the obvious version doesn't work. Keep comments true, or delete them.

### Avoid
```swift [A comment that repeats the code]
// Increment the retry count
retryCount += 1
```

### Prefer
```swift [A comment with the reason]
// The first retry often races the server's own restart.
retryCount += 1
```

Related: [Comments explain why](runtime/comments.md).

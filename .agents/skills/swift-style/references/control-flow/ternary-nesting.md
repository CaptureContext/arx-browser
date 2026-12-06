# Nested ternaries

Aim for one level. Two levels, with the inner ternary parenthesized, only when it reads well. Three levels never: use a `switch`.

Checked by swift-format: `ternary-nesting` (warning only)

Web: https://utils.capturecontext.dev/styleguide/ternary-nesting

A ternary reads well as one choice between two values. Each level of nesting doubles the outcomes a reader has to hold, and past two levels the `?` and `:` stop lining up with anything.

- **One level** is the goal.
- **Two levels** are acceptable with caution: the inner ternary is parenthesized, both branches are short, and the whole reads as one decision.
- **Three levels** don't read well in practice. Use a `switch`.

## Avoid
```swift [A ternary nested in the second branch]
let ending: String = part.hasSuffix("\r\n") ? "\r\n" : part.hasSuffix("\n") ? "\n" : ""
```

```swift [A ternary nested in the first branch]
let icon: String = isFolder ? isOpen ? "folder.open" : "folder" : "doc"
```

```swift [Ternaries nested in both branches]
return isPrimeRequired
? isRandom ? primeCandidates.randomElement() : primeCandidates.first
: isRandom ? allCandidates.randomElement() : allCandidates.first
```

```swift [Three levels, parentheses and all]
let symbol: String = isFolder
? (isShared ? (isOpen ? "folder.badge.person.crop.fill" : "folder.badge.person.crop") : (isOpen ? "folder.fill" : "folder"))
: "doc"
```

## Prefer
```swift [One level]
let icon: String = isFolder ? "folder" : "doc"
```

```swift [Two levels, the inner one parenthesized]
let icon: String = isFolder ? (isOpen ? "folder.open" : "folder") : "doc"
```

```swift [Two levels in both branches, still one decision]
return isPrimeRequired
? (isRandom ? primeCandidates.randomElement() : primeCandidates.first)
: (isRandom ? allCandidates.randomElement() : allCandidates.first)
```

~~~swift [Three levels as a `switch true`]
let symbol: String = switch true {
case !isFolder: "doc"
case isShared && isOpen: "folder.badge.person.crop.fill"
case isShared: "folder.badge.person.crop"
case isOpen: "folder.fill"
default: "folder"
}
~~~

Two levels are acceptable, not preferred: a `switch` usually reads better. When the choices compare one value against several cases, see [Switch for complex assignments](ternary-switch.md). When they depend on separate conditions, see [`switch true` for ordered conditions](switch-true.md).

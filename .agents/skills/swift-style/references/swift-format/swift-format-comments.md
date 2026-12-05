# Comments

`// format:` comments turn rules off and on, or change a rule's parameter, for a statement, a few lines, a region or a file.

Web: https://utils.capturecontext.dev/styleguide/swift-format-comments

When a shape is written with intent and a rule disagrees, say so next to the code. A comment keeps the decision visible where it applies, and both `format` and `lint` honour it.

## One statement

```swift
// format:disable:next argument-layout
let header: Font = .system(size: 17, weight: .semibold)
```

`:next` covers the statement or declaration that starts on the next line, all of it: above a `switch` or a `guard` it covers the whole thing. `:this` covers the statement on the comment's own line, and `:previous` the one above.

A count covers that many lines, blank ones included:

```swift
// format:disable:next:2 argument-layout
let header: Font = .system(size: 17, weight: .semibold)
let footer: Font = .system(size: 11, weight: .regular)
```

## A region

```swift
// format:stash trailing-operator ternary-indentation
let value = condition ?
	first :
	second
// format:restore last
```

`stash` turns off the rules that are on and remembers them; `restore` brings them back. Use the pair over `disable` and `enable`, which don't remember: `enable` after `disable` would also turn on a rule the project had switched off.

## A file

```swift
// format:disable prefer-lower-camel-case
```

at the top of a file holds to its end. Nothing carries over to other files, so a forgotten `restore` stays where it is.

## A rule's parameter

```swift
// format:adjust argument-layout inline-labeled-arguments:2
let title: Text = Text(name).font(.system(size: 12, weight: .bold))
let shadow: NSColor = .init(white: 0, alpha: 0.5)
// format:restore last
```

`adjust` sets a parameter from that line on, and takes the same `:next`, `:this` and `:previous` scopes. `<key>:default` goes back to the configured value. The parameters are listed under [Configuration](swift-format-configuration.md).

## Every command

| Comment | Effect |
| --- | --- |
| `// format:disable <rules>` | turns the rules off from here on |
| `// format:enable <rules>` | turns them on, even ones the configuration leaves off |
| `// format:stash <rules>` | turns off the ones that are on, and remembers them as one entry |
| `// format:restore <rules>` | turns the remembered ones back on and undoes their adjustments |
| `// format:restore last` | undoes the last `stash` or `adjust` |
| `// format:adjust <rule> <key>:<value>` | sets a rule parameter |
| `:next`, `:this`, `:previous` after any command | for one statement |
| `:next:3`, `:previous:3` | for the statements on that many lines |

`<rules>` are IDs separated by spaces or commas, or one of `all`, `configured` (what the configuration turns on) and `active` (what's on at that point). With no rules, `disable` and `enable` mean `all`, `stash` means `active`, and `restore` means `last`.

swift-format's own comments work too: `// swift-format-ignore: <rule>` above a statement, and `// swift-format-ignore-file: <rule>` at the top of a file.

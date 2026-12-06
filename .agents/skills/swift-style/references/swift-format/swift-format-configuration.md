# Configuration

A `.swift-format` JSON file sets which rules run, the line limit, rule parameters and the naming lists. The defaults already match this guide.

Web: https://utils.capturecontext.dev/styleguide/swift-format-configuration

The tool reads `.swift-format`, a JSON file, from the folder of the file it's formatting or the nearest folder above it. A project that follows the guide as written needs no file at all. Add one to change a default, and list only what changes.

## Rules

`rules` turns rules on and off by the ID a finding prints.

```json
{
	"rules": {
		"dense-span": false,
		"reducer-name-suffix": true
	}
}
```

A rule the file doesn't list keeps its default. This differs from Apple's swift-format, where a `rules` object is the complete set.

The rules for this guide's Swift pages are on by default. Six rules for the Composable Architecture pages are off until a project asks for them, since they only make sense in a project that uses the library:

`reduce-switch`, `tca-feature-layout`, `reducer-name-suffix`, `reducer-action-equatable`, `legacy-view-store`, `legacy-reduce-into`.

`inlinable-public-api` is off by default as well: only general-purpose packages want it.

## Line limit

```json
{
	"preferredLineLimit": {
		"local": 80,
		"global": 120
	}
}
```

`local` counts from a line's first character, so indentation doesn't use it up. It's 80 by default. `global` counts indentation as well, at `tabWidth` columns per tab, and is off by default. A shape fits when it's within both. Guards, calls and signatures all measure against this limit.

Indentation is one tab, shown two columns wide:

```json
{
	"indentation": { "tabs": 1 },
	"tabWidth": 2
}
```

## Rule parameters

Some rules take parameters under `ruleParameters`, keyed by rule ID.

```json
{
	"ruleParameters": {
		"argument-layout": { "inline-labeled-arguments": 2 }
	}
}
```

| Rule | Parameter | Default | Meaning |
| --- | --- | --- | --- |
| `argument-layout` | `inline-labeled-arguments` | `1` | How many labeled arguments a call may keep on one line without a warning. `2` stops the warning on calls like `.system(size: 12, weight: .bold)`. |
| `trailing-closures` | `move-labeled-closures` | `false` | Whether `format` moves a labeled last closure out of the parentheses. Off, it moves unlabeled closures and only reports labeled ones, since dropping a label can change which parameter the closure binds to. |

A parameter can also be set for part of a file: see [Comments](swift-format-comments.md).

## Autofix

Every rule that `format` can fix reads an `autofix` parameter, which decides which of its fixes run. A fix that is off still reports; `format` leaves that code to the author.

```json
{
	"ruleParameters": {
		"type-layout": { "autofix": "struct,enum" },
		"struct-initializers": { "autofix": "-memberwise" },
		"function-references": { "autofix": "nullary" }
	}
}
```

- `true` or `all` turns on every fix of the rule, `false` or `none` turns them off.
- A comma-separated list turns on only the scopes it names.
- A scope with `-` in front takes it away: `-class` alone means every scope but `class`.

Like any parameter, it can change for a file or a region: `// format:adjust type-layout autofix:false`.

| Rule | Scopes | Default | What the fix does |
| --- | --- | --- | --- |
| `type-layout` | `struct`, `enum`, `class`, `actor`, `extension` | all | Moves members into order. Comments right above a member move with it; a `MARK` or a comment set off by a blank line stays in place. A type with an `#if` block among its members is only reported. |
| `tca-feature-layout` | none | on | Moves a feature's members into order, the same way. |
| `comment-spacing` | none | on | Adds the blank line before a comment, and after a `MARK`. |
| `documentation-parameters` | none | on | Turns `- Parameter` entries into a `- Parameters:` list. |
| `if-chain-separation` | none | on | Adds the missing blank lines before `} else`. |
| `explicit-property-type` | `locals`, `properties` | all | Writes the type of a literal value: `Int`, `Double`, `String`, `Bool`, and arrays and dictionaries of them. |
| `struct-initializers` | `memberwise`, `self` | all | `memberwise` writes the initializer the compiler would, with the defaults moved into it; `self` adds `self.` to assignments in an initializer. |
| `explicit-self` | `qualify`, `drop` | all | `qualify` adds `self.` next to a `super` call or in an initializer when the type declares the property in this file; `drop` removes `self.` in a struct. |
| `weak-captures` | none | on | Unwraps a weak `self` once when every statement goes through `self?.`. |
| `function-references` | `nullary` | none | Replaces `{ Feature() }` passed in parentheses with `Feature.init`. Off by default: `Feature()` also calls an initializer whose parameters all have defaults, which the reference can't stand for. |
| `trailing-closures` | none | on | Moves an unlabeled last closure out of the parentheses; labeled ones follow `move-labeled-closures`. |

The other format rules keep their fixes on and don't read `autofix` yet.

## Naming lists

The naming rules read two lists.

```json
{
	"naming": {
		"acronyms": ["HTML", "HTTP", "HTTPS", "ID", "JSON", "UI", "URL", "UUID", "CSV"],
		"brands": ["iOS", "iPadOS", "macOS", "tvOS", "watchOS", "visionOS", "iCloud"]
	}
}
```

Each list replaces the default one, so copy the defaults from `dump-configuration` and add to them. Acronyms are written in capitals and match any case: with `CSV` listed, `exportCsvFile` is reported and `exportCSVFile` is the suggestion. A brand is accepted as written, in capitals, or lowercase at the start of a name: `iCloud`, `ICloud`, `icloudAccount`.

The naming rules only warn, and only where a name is declared. Calling or overriding a name you don't control reports nothing.

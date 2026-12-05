# Group guards by meaning

A run of simple guards stays together. Blank lines separate stages.

Checked by: review only. This rule depends on what the code does.

Web: https://utils.capturecontext.dev/styleguide/guard-groups

Guards that check one thing read best as one paragraph, and blank lines between paragraphs name the stages: does the input exist, is it valid, may it be stored. A reader can skip a whole stage without reading each line.

## Avoid
```swift [A blank line after every guard]
guard let input else { return .missing }

guard input.isValid else { return .invalid }

guard cache[input.id] == nil else { return .cached }
```

```swift [Stages mixed together]
guard let input else { return .missing }
guard cache[input.id] == nil else { return .cached }
guard input.isValid else { return .invalid }
guard permissions.canStore(input) else { return .forbidden }
guard input.isSupported else { return .unsupported }
```

```swift [Checks scattered through the work]
guard let input else { return .missing }
let record: Record = .init(input)
guard input.isValid else { return .invalid }
let encoded: Data = try encoder.encode(record)
guard permissions.canStore(input) else { return .forbidden }
try store.write(encoded)
```

## Prefer
```swift [A flat sequence]
guard let input else { return .missing }
guard input.isValid else { return .invalid }
guard cache[input.id] == nil else { return .cached }
```

```swift [Stages separated by blank lines]
guard let input else { return .missing }

guard input.isValid else { return .invalid }
guard input.isSupported else { return .unsupported }

guard cache[input.id] == nil else { return .cached }
guard permissions.canStore(input) else { return .forbidden }
```

```swift [Checks first, then the work]
guard let input else { return .missing }
guard input.isValid else { return .invalid }
guard permissions.canStore(input) else { return .forbidden }

let record: Record = .init(input)
let encoded: Data = try encoder.encode(record)
try store.write(encoded)
```

A flat sequence needs no blank lines when separating it wouldn't help the reader. A run of guards may be as long as it needs to be.

The guards here stay separate because each one exits differently. Conditions that share an exit usually belong in one guard: see "Short guards on one line".

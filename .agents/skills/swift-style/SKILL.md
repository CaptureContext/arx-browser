---
name: swift-style
description: "Write, format, and review Swift using CaptureContext style conventions."
---

# Swift Style

Always consult the `cctx` skill for shared CaptureContext and Point-Free ecosystem guidance.

Write clear, readable Swift with deliberate visual structure.

**Clarity > Brevity > Consistency**

Keep code free of compiler warnings. Treat the guide's Avoid and Prefer examples as normative, including their indentation and line-break choices.

This skill is a copy of the CaptureContext Swift style guide, one file per page under `references/`, built from the guide by a script. Don't edit the references by hand.

## Load the relevant rules

1. Read [Taste](references/taste.md) for every Swift task. It is the judgment behind the rules, for the cases no rule covers.
2. Find the pages that touch the code being changed in the index below, and read each one in full. A page is short: a rule, examples to avoid, examples to prefer, and notes.
3. For a new file, a new type, public API, or a broad style review, read every page of the sections involved before drafting.

## Apply the style

1. Read the nearest `.editorconfig` and inspect surrounding Swift for project-local constraints. If a new project has none, copy `assets/.editorconfig` into its root.
2. Load the relevant pages before editing.
3. Match the guide's semantic grouping and visual separation; do not flatten intentional layouts into formatter defaults.
4. Keep changes scoped. Do not restyle unrelated code unless the user asks for a style pass.
5. Compile or type-check when practical and remove warnings introduced by the change.
6. When the project has CaptureContext's `swift-format`, run `swift-format lint` on the files you changed and fix what it reports. Run `swift-format format` only on files you were asked to change. See the swift-format pages in the index.

Let a more local `.editorconfig` control indentation in forks and subprojects. When existing code disagrees with this guide in a way that appears deliberate or externally constrained, preserve it and surface the conflict instead of silently rewriting it.

Focused examples in other skills may omit access modifiers, explicit initializers, or unrelated declarations to keep attention on the showcased API. Treat those omissions as elisions, not production conventions. Apply this guide fully when writing production code.

## The guide online

The references are a snapshot. The site has the current text:

- Everything an agent can fetch, with instructions: https://utils.capturecontext.dev/llms.txt
- The whole guide as one Markdown document: https://utils.capturecontext.dev/styleguide.md
- The whole guide as JSON, to search by keyword or finding: https://utils.capturecontext.dev/styleguide.json
- One page as Markdown, by its slug or by a finding ID a tool printed: https://utils.capturecontext.dev/styleguide/md/<ID>.md

When a reference and the site disagree, the site is right.

## Index

- [Taste](references/taste.md) ([web](https://utils.capturecontext.dev/styleguide/taste)): How CaptureContext code should feel to read: the judgment behind the rules, where no tool can decide for you.

### Fundamentals

- [Indent with tabs](references/fundamentals/tab-indentation.md) ([web](https://utils.capturecontext.dev/styleguide/tab-indentation)): Indent Swift with tabs, one per scope, as `.editorconfig` says.
- [Names read clearly at the call site](references/fundamentals/naming.md) ([web](https://utils.capturecontext.dev/styleguide/naming)): `PascalCase` types, `camelCase` everything else, whole words, and every acronym in one case. A lowercase brand like `iOS` is the one name that may follow an underscore.
- [Name the responsibility, not the role](references/fundamentals/responsibility-names.md) ([web](https://utils.capturecontext.dev/styleguide/responsibility-names)): Name a type after the one job it does. Reach for `Manager`, `Handler`, `Helper` or `Coordinator` only when the surrounding name already says what's managed.
- [Underscored and SPI names](references/fundamentals/spi-internals.md) ([web](https://utils.capturecontext.dev/styleguide/spi-internals)): Prefix an API with `_` or `__` when it mirrors a wider one or is exposed through an SPI. Use `@_spi(Internals)` by default, `@_spi(Private)` for unstable workarounds, and a purpose name such as `Testing` for one use.

### Declarations

- [Explicit access control](references/declarations/explicit-access-control.md) ([web](https://utils.capturecontext.dev/styleguide/explicit-access-control)): Every declaration in production code says its access level, `internal` included. Protocol requirements, extensions themselves, enum cases and locals take none.
- [Explicit property types](references/declarations/explicit-property-type.md) ([web](https://utils.capturecontext.dev/styleguide/explicit-property-type)): Give a property its type, unless a property wrapper or macro decides it.
- [Type sugar](references/declarations/type-sugar.md) ([web](https://utils.capturecontext.dev/styleguide/type-sugar)): `Value?`, `[Value]` and `[Key: Value]` instead of their generic spelling.
- [Extensions name the generic type](references/declarations/extension-generic-constraints.md) ([web](https://utils.capturecontext.dev/styleguide/extension-generic-constraints)): Extend `Array`, `Optional` or `Dictionary` with a `where` clause, not `extension [Int]`, `extension Int?` or `extension Array<Int>`. This is the one place where type sugar doesn't apply.
- [Attributes on their own line](references/declarations/attribute-own-line.md) ([web](https://utils.capturecontext.dev/styleguide/attribute-own-line)): Every declaration attribute takes a line of its own, so the declaration line starts with its access level.
- [Inlinable APIs in general-purpose packages](references/declarations/inlinable-public-api.md) ([web](https://utils.capturecontext.dev/styleguide/inlinable-public-api)): In a general-purpose package, mark public functions `@inlinable` and the internal members they use `@usableFromInline`.
- [Space around attributed declarations](references/declarations/attributed-declaration-spacing.md) ([web](https://utils.capturecontext.dev/styleguide/attributed-declaration-spacing)): An attribute stack and its declaration are one unit, with a blank line before and after.
- [Qualify SwiftUI state](references/declarations/swiftui-state-qualified.md) ([web](https://utils.capturecontext.dev/styleguide/swiftui-state-qualified)): Write `@SwiftUI.State`, never `@State`.
- [Modifier order](references/declarations/modifier-order.md) ([web](https://utils.capturecontext.dev/styleguide/modifier-order)): Attributes, then access, then `override`, then `static`, `class` or `final`.
- [Read-only computed properties](references/declarations/read-only-properties.md) ([web](https://utils.capturecontext.dev/styleguide/read-only-properties)): Omit `get`, and keep a simple one on one line.
- [Function declarations](references/declarations/function-declarations.md) ([web](https://utils.capturecontext.dev/styleguide/function-declarations)): One simple parameter stays inline. Two or more parameters each get their own line, one tab in, with the closing parenthesis back at the declaration's indentation.
- [Generic declarations](references/declarations/generic-declarations.md) ([web](https://utils.capturecontext.dev/styleguide/generic-declarations)): A simple constraint stays in the generic list. A short list of generic parameters can stay on one line, a longer one gets a line per parameter, and complex constraints all move to a `where` clause, one per line.
- [Closure types](references/declarations/closure-types.md) ([web](https://utils.capturecontext.dev/styleguide/closure-types)): A short closure type stays on one line. A long one opens its parameter list after the attributes, gives each parameter its own line, and closes it before the effects and the arrow. A tuple result or a long thrown type wraps the same way.
- [Closure attribute order](references/declarations/closure-attribute-order.md) ([web](https://utils.capturecontext.dev/styleguide/closure-attribute-order)): Order what precedes a closure type from the outside in: specifiers, then `@autoclosure`, `@escaping`, `@convention`, `@Sendable`, and the isolation last, right before the parameter list.
- [Type layout](references/declarations/type-layout.md) ([web](https://utils.capturecontext.dev/styleguide/type-layout)): A type's members come in a fixed order, enums start with their cases, and classes are `final` unless meant for subclassing.
- [Struct initializers](references/declarations/struct-initializers.md) ([web](https://utils.capturecontext.dev/styleguide/struct-initializers)): A struct has an explicit designated initializer taking every property, with defaults there instead of on stored properties, and it assigns through `self`.

### Control flow

- [Short guards on one line](references/control-flow/guard-trivial-else-block.md) ([web](https://utils.capturecontext.dev/styleguide/guard-trivial-else-block)): A short guard with a trivial `else` usually stays on one line; a block is fine where the surrounding code reads better that way.
- [Medium guards on two lines](references/control-flow/guard-two-line.md) ([web](https://utils.capturecontext.dev/styleguide/guard-two-line)): When a guard is too long for one line, or its two halves read better apart, the condition takes the first line and `else { … }` the second.
- [Multiline guard conditions](references/control-flow/guard-condition-on-keyword-line.md) ([web](https://utils.capturecontext.dev/styleguide/guard-condition-on-keyword-line)): When conditions take several lines, `guard` stands alone and every condition starts on its own line.
- [Guard `else` placement](references/control-flow/guard-split-else-block.md) ([web](https://utils.capturecontext.dev/styleguide/guard-split-else-block)): A condition that starts on the `guard` line ends with `else {` when the `else` body is multiline.
- [Blocks for complex `else` branches](references/control-flow/guard-complex-else-block.md) ([web](https://utils.capturecontext.dev/styleguide/guard-complex-else-block)): Custom logic, several calls or a comment in `else` get an indented block.
- [Group guards by meaning](references/control-flow/guard-groups.md) ([web](https://utils.capturecontext.dev/styleguide/guard-groups)): A run of simple guards stays together. Blank lines separate stages.
- [Short `if` conditions](references/control-flow/if-multiline-conditions.md) ([web](https://utils.capturecontext.dev/styleguide/if-multiline-conditions)): Don't spread boolean conditions over several lines. Keep short ones together or extract a named value.
- [Consistent `if` chains](references/control-flow/if-chain-separation.md) ([web](https://utils.capturecontext.dev/styleguide/if-chain-separation)): Either every `} else` in a chain has a blank line before it, or none does.
- [Consistent switch cases](references/control-flow/switch-case-separation.md) ([web](https://utils.capturecontext.dev/styleguide/switch-case-separation)): Either every case after the first has a blank line before it, or none does.
- [Switch case layout](references/control-flow/switch-case-layout.md) ([web](https://utils.capturecontext.dev/styleguide/switch-case-layout)): Simple cases on one line, medium bodies on the next line, and one complex case expands the whole switch.
- [`case let` bindings](references/control-flow/pattern-let.md) ([web](https://utils.capturecontext.dev/styleguide/pattern-let)): Write `case let .x(value)`, not `case .x(let value)`.
- [Nested ternaries](references/control-flow/ternary-nesting.md) ([web](https://utils.capturecontext.dev/styleguide/ternary-nesting)): Aim for one level. Two levels, with the inner ternary parenthesized, only when it reads well. Three levels never: use a `switch`.
- [Switch for complex assignments](references/control-flow/ternary-switch.md) ([web](https://utils.capturecontext.dev/styleguide/ternary-switch)): Prefer a `switch` expression when a value has more than two choices.
- [`switch true` for ordered conditions](references/control-flow/switch-true.md) ([web](https://utils.capturecontext.dev/styleguide/switch-true)): When several unrelated conditions pick one result in order, list them as cases of `switch true`. It reads like a table, in view builders as well as in assignments.
- [Ternaries for simple assignments](references/control-flow/if-expression-assignment.md) ([web](https://utils.capturecontext.dev/styleguide/if-expression-assignment)): A one-line `if` expression assigned to a value is a ternary.
- [Keep the golden path left](references/control-flow/golden-path.md) ([web](https://utils.capturecontext.dev/styleguide/golden-path)): Exit early, so the happy path stays on the left margin.
- [Paragraphs](references/control-flow/dense-span.md) ([web](https://utils.capturecontext.dev/styleguide/dense-span)): Blank lines reveal structure. A run of 120 lines with none usually hides it.
- [Using `self`](references/control-flow/explicit-self.md) ([web](https://utils.capturecontext.dev/styleguide/explicit-self)): Follow the project. `self` is required for assignments in initializers and in methods that call `super`.

### Calls and operators

- [Argument layout](references/calls-and-operators/argument-alignment.md) ([web](https://utils.capturecontext.dev/styleguide/argument-alignment)): Every argument on its own line after `(`, or all of them on the `(` line.
- [Hug a lone nested call](references/calls-and-operators/nested-call-hugging.md) ([web](https://utils.capturecontext.dev/styleguide/nested-call-hugging)): When a call's only argument is another call, open both on one line and close them together with `))`. Two calls per line at most; each further argument list wraps as usual.
- [`try await` at the start of the statement](references/calls-and-operators/effect-markers.md) ([web](https://utils.capturecontext.dev/styleguide/effect-markers)): Mark a statement's effects once, at its start: `try await makeProfile(from: session.user())`, not `try makeProfile(from: await session.user())`. An autoclosure argument keeps its own markers.
- [Pass a function instead of a closure that calls it](references/calls-and-operators/function-references.md) ([web](https://utils.capturecontext.dev/styleguide/function-references)): When a closure argument only forwards its parameters to a function or initializer, pass that function: `.map(Item.init)`, `Scope(\.toolbar, ToolbarFeature.init)`, `content: SettingsView.init(_:)`.
- [Trailing closures](references/calls-and-operators/trailing-closures.md) ([web](https://utils.capturecontext.dev/styleguide/trailing-closures)): A closure that is the call's last argument goes after the parentheses. Several closures at the end all trail: the first without a label, the rest with theirs.
- [Type on the left, `.init` on the right](references/calls-and-operators/type-on-the-left.md) ([web](https://utils.capturecontext.dev/styleguide/type-on-the-left)): When the type is explicit on the left, omit it on the right.
- [Multiline ternaries](references/calls-and-operators/ternary-indentation.md) ([web](https://utils.capturecontext.dev/styleguide/ternary-indentation)): `?` and `:` start at the indentation of the line where the expression starts.
- [Leading operators](references/calls-and-operators/trailing-operator.md) ([web](https://utils.capturecontext.dev/styleguide/trailing-operator)): A continued expression starts its lines with the operator, never ends them with one.

### Runtime and documentation

- [Space before comments](references/runtime/comment-spacing.md) ([web](https://utils.capturecontext.dev/styleguide/comment-spacing)): A comment that follows code in its scope has a blank line before it. A section mark has one after it too.
- [Parameter lists in documentation](references/runtime/documentation-parameters.md) ([web](https://utils.capturecontext.dev/styleguide/documentation-parameters)): Use a `- Parameters:` list, even for one parameter.
- [Comments explain why](references/runtime/comments.md) ([web](https://utils.capturecontext.dev/styleguide/comments)): Say why, not what. Use `//` and `///`, never `/* */`, and keep comments current.
- [Capturing `self`](references/runtime/weak-captures.md) ([web](https://utils.capturecontext.dev/styleguide/weak-captures)): Capture `self` weakly in escaping closures that shouldn't keep their owner.
- [Report errors you don't handle](references/runtime/error-reporting.md) ([web](https://utils.capturecontext.dev/styleguide/error-reporting)): Use `withErrorReporting` instead of `try?` or printing in `catch`.

### swift-format, the tool that applies the guide

- [Overview](references/swift-format/about-swift-format.md) ([web](https://utils.capturecontext.dev/styleguide/about-swift-format)): What CaptureContext's swift-format fork does with this guide: which rules it fixes, which it only reports, and which it leaves to people.
- [Running it](references/swift-format/swift-format-running.md) ([web](https://utils.capturecontext.dev/styleguide/swift-format-running)): Download or build the fork, then `format` to rewrite files and `lint` to list findings.
- [Configuration](references/swift-format/swift-format-configuration.md) ([web](https://utils.capturecontext.dev/styleguide/swift-format-configuration)): A `.swift-format` JSON file sets which rules run, the line limit, rule parameters and the naming lists. The defaults already match this guide.
- [Comments](references/swift-format/swift-format-comments.md) ([web](https://utils.capturecontext.dev/styleguide/swift-format-comments)): `// format:` comments turn rules off and on, or change a rule's parameter, for a statement, a few lines, a region or a file.

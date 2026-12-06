# Leading operators

A continued expression starts its lines with the operator, never ends them with one.

Checked by swift-format: `trailing-operator` (fixed by `format`), `operator-layout` (fixed by `format`)

Web: https://utils.capturecontext.dev/styleguide/trailing-operator

An operator at the start of the line says how that line joins the expression. Reading down the left edge shows the whole structure: which parts are combined with `&&`, which with `||`, and where a group starts and ends.

## Avoid
```swift [Trailing logical operators]
let value = condition1 && (
	condition2 ||
	condition3 ||
	condition4
) && condition5
```

```swift [A trailing composition chain]
let f = f3 <<<
f2 <<<
f1 <<<
f0
```

```swift [Trailing arithmetic]
let total: Int = subtotal +
shipping +
tax
```

```swift [Trailing nil-coalescing]
let title: String = tab.customTitle ??
tab.pageTitle ??
"Untitled"
```

```swift [A ternary split after its operators]
let value = condition ?
true :
false
```

## Prefer
```swift [Leading logical operators]
let value = condition1
&& (
	condition2
	|| condition3
	|| condition4
)
&& !condition5
```

```swift [A chain restructured so the group comes last]
let value = condition1
&& !condition5
&& (
	condition2
	|| condition3
	|| condition4
)
```

```swift [A leading composition chain]
let f = f3
<<< f2
<<< f1
<<< f0
```

```swift [Leading arithmetic]
let total: Int = subtotal
+ shipping
+ tax
```

```swift [Leading nil-coalescing]
let title: String = tab.customTitle
?? tab.pageTitle
?? "Untitled"
```

```swift [Short expressions on one line]
let value = condition1 && (condition2 || condition3)
let f = f3 <<< f2 <<< f1 <<< f0
```

Restructure a chain only when it doesn't change how the expression performs, since `&&` and `||` stop at the first deciding operand. A multiline ternary follows the same idea: see [Multiline ternaries](ternary-indentation.md).

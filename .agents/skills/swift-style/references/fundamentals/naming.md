# Names read clearly at the call site

`PascalCase` types, `camelCase` everything else, whole words, and every acronym in one case. A lowercase brand like `iOS` is the one name that may follow an underscore.

Checked by swift-format: `acronym-case` (warning only), `prefer-lower-camel-case` (warning only), `type-names-should-be-capitalized` (warning only)

Web: https://utils.capturecontext.dev/styleguide/naming

A name is read far more often than it's written, and mostly where it's used. Whole words, steady acronyms and labels that form a phrase let the call site explain itself.

## Avoid
```swift [Shortened words]
let cfg: Cfg
let usrSvc: UsrSvc
func fetchUsr(byId id: String) -> Usr
```

```swift [Acronyms in mixed case]
var userId: String
let baseUrl: URL
func loadHtml(from url: URL) -> String
```

```swift [A brand in mixed case]
var isIos: Bool
let minimumIosVersion: String
```

```swift [Cases that don't match the kind of name]
struct userProfile {}
let Max_Count: Int = 100
func Reload() {}
```

```swift [Labels that leave the call site unclear]
func fetch(_ id: String, _ flag: Bool) -> User

let user: User = fetch(id, true)
```

## Prefer
```swift [Words spelled out]
internal let configuration: Configuration
internal let userService: UserService
internal func fetchUser(byID id: String) -> User
```

```swift [Every acronym in one case]
internal var userID: String
internal let baseURL: URL
internal let url: URL
internal func loadHTML(from url: URL) -> String
```

```swift [A lowercase brand, underscored after the first word]
internal var is_iOS: Bool
internal let iosVersion: String
internal let minimum_iOSVersion: String
```

```swift [A lowercase brand written as an acronym is fine too]
internal var isIOS: Bool
internal let iosVersion: String
internal let minimumIOSVersion: String
```

```swift [PascalCase types, camelCase everything else]
internal struct UserProfile {}
internal let maximumCount: Int = 100
internal func reload() {}
```

```swift [Labels that read as a phrase]
internal func fetchUser(
	byID id: String,
	includingArchived: Bool
) -> User

let user: User = fetchUser(byID: id, includingArchived: true)
```

```swift [Short names in a small generic function]
internal func sum(_ a: Int, _ b: Int) -> Int { a + b }

internal func pipe<A, B, C>(
	_ f0: @escaping (A) -> B,
	_ f1: @escaping (B) -> C
) -> (A) -> C {
	return { a in f1(f0(a)) }
}
```

- `URL`, `ID` and `UUID` are universal, so they stay short. `idx` and `ctx` are allowed but discouraged.
- A lowercase brand after the first word has two accepted spellings. `is_iOS` keeps the brand as it's written and is the preferred one. `isIOS` treats the brand as an acronym and is fine too: it's the form automation generalizes, so tools accept it with no setup. Tools warn on the underscored form, so either follow the automation and write `IOS`, or keep `_iOS` and silence the warning for the file.
- Short argument names fit very small or generic functions, where the types already say everything.
- An API that mirrors a wider one, or is exposed through `@_spi(Internals)`, takes a `_` or `__` prefix. See [Underscored and SPI names](spi-internals.md).

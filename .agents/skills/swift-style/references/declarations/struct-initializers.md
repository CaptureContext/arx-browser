# Struct initializers

A struct has an explicit designated initializer taking every property, with defaults there instead of on stored properties, and it assigns through `self`.

Checked by swift-format: `struct-initializers` (warning only)

Web: https://utils.capturecontext.dev/styleguide/struct-initializers

An explicit initializer is the struct's public way in. Defaults live in one place, every property is set in one place, and the initializer stays the same when the property list is reordered.

## Avoid
```swift [Defaults on stored properties]
public struct Profile {
	public var name: String = ""
	public var isPrivate: Bool = false
}
```

```swift [Relying on the memberwise initializer]
public struct Profile {
	public var name: String
	public var isPrivate: Bool
}
```

```swift [Assigning without self]
public struct Profile {
	public var name: String
	public var isPrivate: Bool

	public init(
		name newName: String,
		isPrivate newIsPrivate: Bool
	) {
		name = newName
		isPrivate = newIsPrivate
	}
}
```

```swift [A second initializer repeating the assignments]
extension Profile {
	public init(guestNamed name: String) {
		self.name = name
		self.isPrivate = true
	}
}
```

## Prefer
```swift [One designated initializer with defaults]
public struct Profile {
	public var name: String
	public var isPrivate: Bool

	public init(
		name: String = "",
		isPrivate: Bool = false
	) {
		self.name = name
		self.isPrivate = isPrivate
	}
}
```

```swift [A convenience initializer calling the designated one]
extension Profile {
	public init(guestNamed name: String) {
		self.init(
			name: name,
			isPrivate: true
		)
	}
}
```

```swift [An initializer that derives a property]
public struct Bookmark {
	public var url: URL
	public var title: String

	public init(
		url: URL,
		title: String? = nil
	) {
		self.url = url
		self.title = title ?? url.absoluteString
	}
}
```

SwiftUI state is the exception. SwiftUI owns the storage behind `@State`, and a value assigned to it in an initializer is easy to get wrong, so a state property keeps its default inline and stays out of the initializer:

```swift
internal struct CounterView: View {
	@SwiftUI.State
	private var count: Int = 0

	private let title: String

	internal init(title: String) {
		self.title = title
	}

	internal var body: some View { ... }
}
```

> [!NOTE]
> Focused examples in skills may leave the initializer out when initialization isn't what they show. Production code adds it.

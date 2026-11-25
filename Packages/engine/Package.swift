// swift-tools-version: 6.4

import PackageDescription

// MARK: - Package

let packageName = "arx-engine"
let package = Package(
	name: packageName,
	platforms: [.macOS(.v27)],
	dependencies: [
		.customDump,
		.issueReporting,
	],
	producibleTargets: [

		// MARK: - C

		.target(
			name: "ChromiumBootstrap",
			dependencies: [],
			exclude: [
				"README.md",
				"Upstream/LICENSE",
				"Upstream/source-manifest.json"
			],
			publicHeadersPath: "include",
			cxxSettings: [
				.headerSearchPath("Upstream"),
				.headerSearchPath("Config")
			]
		),

		.target(
			name: "ChromiumBridge",
			dependencies: [],
			exclude: ["README.md"],
			publicHeadersPath: "include"
		),

		.target(
			name: "ChromiumEngine",
			product: .library(),
			dependencies: .group(
				.bootstrap,
				.bridge,
				.elementPicker,
				.issueReporting,
			),
			exclude: ["README.md"]
		),

		.target(
			name: "ChromiumHost",
			product: .executable,
			dependencies: .group(
				.elementPicker,
				.engine,
			),
			exclude: ["README.md"]
		),

		// MARK: - E

		.target(
			name: "ElementPicker",
			product: .library(),
			dependencies: [],
			exclude: ["README.md"]
		),

		// MARK: - Testing

		// MARK: - C

		.testTarget(
			name: "ChromiumEngineTests",
			dependencies: .group(
				.engine,
				.customDump,
			),
			exclude: ["README.md"]
		),

		.testTarget(
			name: "ChromiumHostTests",
			dependencies: .group(
				.host,
				.customDump,
			),
			exclude: ["README.md"]
		),

		// MARK: - E

		.testTarget(
			name: "ElementPickerTests",
			dependencies: .group(
				.elementPicker,
			),
			exclude: ["README.md"]
		),
	],
	swiftLanguageModes: [.v6],
	cxxLanguageStandard: .cxx20
)

// MARK: - Helpers (Packages)

extension Package.Dependency {
	static var customDump: Package.Dependency {
		.package(
			url: "https://github.com/pointfreeco/swift-custom-dump.git",
			.upToNextMajor(from: "1.7.3")
		)
	}

	static var issueReporting: Package.Dependency {
		.package(
			url: "https://github.com/pointfreeco/swift-issue-reporting.git",
			.upToNextMajor(from: "2.1.0")
		)
	}
}

// MARK: - Helpers (Targets)

extension TargetDependenciesProvider where Self == Target.Dependency {
	static var customDump: Self {
		.product(name: "CustomDump", package: "swift-custom-dump")
	}

	static var issueReporting: Self {
		.product(name: "IssueReporting", package: "swift-issue-reporting")
	}

	static var bootstrap: Self { .target("ChromiumBootstrap") }
	static var bridge: Self { .target("ChromiumBridge") }
	static var engine: Self { .target("ChromiumEngine") }
	static var host: Self { .target("ChromiumHost") }
	static var elementPicker: Self { .target("ElementPicker") }
}

// MARK: - Helpers (SwiftPM)

// MARK: TargetDependenciesProvider

protocol TargetDependenciesProvider {
	func makeDependencies() -> [Target.Dependency]
}

extension Target.Dependency: TargetDependenciesProvider {
	func makeDependencies() -> [Target.Dependency] { [self] }
}

extension [Target.Dependency]: TargetDependenciesProvider {
	func makeDependencies() -> [Target.Dependency] { self }
}

extension TargetDependenciesProvider where Self == Target.Dependency {
	static func target(
		_ name: String,
		condition: TargetDependencyCondition? = nil
	) -> Self {
		.target(
			name: name,
			condition: condition
		)
	}

	@_disfavoredOverload
	static func product(
		name: String,
		package: String,
		condition: TargetDependencyCondition? = nil
	) -> Self {
		.product(
			name: name,
			package: package,
			condition: condition
		)
	}
}

extension TargetDependenciesProvider where Self == [Target.Dependency] {
	static func group(
		_ providers: (any TargetDependenciesProvider)...
	) -> Self {
		providers.flatMap { $0.makeDependencies() }
	}
}

// MARK: TargetResourcesProvider

protocol TargetResourcesProvider {
	func makeResources() -> [Resource]
}

extension Resource: TargetResourcesProvider {
	func makeResources() -> [Resource] { [self] }
}

extension [Resource]: TargetResourcesProvider {
	func makeResources() -> [Resource] { self }
}

extension TargetResourcesProvider where Self == [Resource] {
	static func group(
		_ providers: (any TargetResourcesProvider)...
	) -> Self {
		providers.flatMap { $0.makeResources() }
	}
}

extension TargetResourcesProvider where Self == [Resource] {
	static var `default`: Self {
		return [.process("Resources")]
	}
}

// MARK: CustomTargetPathBuilder

struct CustomTargetPathBuilder: ExpressibleByStringLiteral {
	private let build: (String) -> String

	func build(for targetName: String) -> String {
		build(targetName)
	}

	init(_ build: @escaping (String) -> String) {
		self.build = build
	}

	init(_ value: String) {
		self.init { _ in value }
	}

	init(stringLiteral value: String) {
		self.init(value)
	}

	static var targetName: Self {
		return .init { $0 }
	}

	func map(_ transform: @escaping (String) -> String) -> Self {
		return .init { transform(self.build(for: $0)) }
	}

	func nestedInSources() -> Self {
		return nested(in: "Sources")
	}

	func nesting(_ child: String?) -> Self {
		return map { path in
			child.map { "\(path)/\($0)" } ?? path
		}
	}

	func nested(in parent: String) -> Self {
		return map { "\(parent)/\($0)" }
	}

	func suffixed(by suffix: String) -> Self {
		return map { "\($0)\(suffix)" }
	}

	func prefixed(by prefix: String) -> Self {
		return map { "\(prefix)\($0)" }
	}
}

// MARK: ProductType

enum ProductType: Equatable {
	case executable
	case library(PackageDescription.Product.Library.LibraryType? = .static)
}

// MARK: ProducibleTarget

struct ProducibleTarget {
	init(
		target: Target,
		productType: ProductType? = .none
	) {
		self.target = target
		self.productType = productType
	}

	var target: Target
	var productType: ProductType?

	var product: PackageDescription.Product? {
		switch productType {
		case .executable:
			return .executable(name: target.name, targets: [target.name])
		case let .library(type):
			return .library(name: target.name, type: type, targets: [target.name])
		case .none:
			return nil
		}
	}

	static func target(
		name: String,
		product productType: ProductType? = nil,
		dependencies: [Target.Dependency] = [],
		path: CustomTargetPathBuilder? = nil,
		exclude: [String] = [],
		sources: [String]? = nil,
		resources: [Resource]? = nil,
		publicHeadersPath: String? = nil,
		packageAccess: Bool = true,
		cSettings: [CSetting]? = nil,
		cxxSettings: [CXXSetting]? = nil,
		swiftSettings: [SwiftSetting]? = nil,
		linkerSettings: [LinkerSetting]? = nil,
		plugins: [Target.PluginUsage]? = nil
	) -> Self {
		return .init(
			target: productType == .executable
			? .executableTarget(
				name: name,
				dependencies: dependencies,
				path: path?.build(for: name),
				exclude: exclude,
				sources: sources,
				resources: resources,
				publicHeadersPath: publicHeadersPath,
				packageAccess: packageAccess,
				cSettings: cSettings,
				cxxSettings: cxxSettings,
				swiftSettings: swiftSettings,
				linkerSettings: linkerSettings,
				plugins: plugins
			)
			: .target(
				name: name,
				dependencies: dependencies,
				path: path?.build(for: name),
				exclude: exclude,
				sources: sources,
				resources: resources,
				publicHeadersPath: publicHeadersPath,
				packageAccess: packageAccess,
				cSettings: cSettings,
				cxxSettings: cxxSettings,
				swiftSettings: swiftSettings,
				linkerSettings: linkerSettings,
				plugins: plugins
			),
			productType: productType
		)
	}

	static func testTarget(
		name: String,
		dependencies: [Target.Dependency] = [],
		path: CustomTargetPathBuilder? = nil,
		exclude: [String] = [],
		sources: [String]? = nil,
		resources: [Resource]? = nil,
		packageAccess: Bool = true,
		cSettings: [CSetting]? = nil,
		cxxSettings: [CXXSetting]? = nil,
		swiftSettings: [SwiftSetting]? = nil,
		linkerSettings: [LinkerSetting]? = nil,
		plugins: [Target.PluginUsage]? = nil
	) -> Self {
		return .init(
			target: .testTarget(
				name: name,
				dependencies: dependencies,
				path: path?.build(for: name),
				exclude: exclude,
				sources: sources,
				resources: resources,
				packageAccess: packageAccess,
				cSettings: cSettings,
				cxxSettings: cxxSettings,
				swiftSettings: swiftSettings,
				linkerSettings: linkerSettings,
				plugins: plugins
			),
			productType: .none
		)
	}
}

// MARK: Package

extension Package {
	convenience init(
		name: String,
		defaultLocalization: LanguageTag? = nil,
		platforms: [SupportedPlatform]? = nil,
		pkgConfig: String? = nil,
		providers: [SystemPackageProvider]? = nil,
		dependencies: [Dependency] = [],
		producibleTargets: [ProducibleTarget],
		swiftLanguageModes: [SwiftLanguageMode]? = nil,
		cLanguageStandard: CLanguageStandard? = nil,
		cxxLanguageStandard: CXXLanguageStandard? = nil
	) {
		self.init(
			name: name,
			defaultLocalization: defaultLocalization,
			platforms: platforms,
			pkgConfig: pkgConfig,
			providers: providers,
			products: producibleTargets.compactMap(\.product),
			dependencies: dependencies,
			targets: producibleTargets.map(\.target),
			swiftLanguageModes: swiftLanguageModes,
			cLanguageStandard: cLanguageStandard,
			cxxLanguageStandard: cxxLanguageStandard
		)
	}
}

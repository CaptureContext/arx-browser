import CoreLocation
import Foundation

/// A position for a WebKit page's `navigator.geolocation`, as `GeolocationCoordinates` has it.
public struct WebKitPosition: Equatable, Sendable {
	public var latitude: Double
	public var longitude: Double

	/// Meters.
	public var accuracy: Double
	public var altitude: Double?
	public var altitudeAccuracy: Double?

	/// Degrees from true north.
	public var heading: Double?

	/// Meters per second.
	public var speed: Double?
	public var timestamp: Date

	public init(
		latitude: Double,
		longitude: Double,
		accuracy: Double,
		altitude: Double? = nil,
		altitudeAccuracy: Double? = nil,
		heading: Double? = nil,
		speed: Double? = nil,
		timestamp: Date = .now
	) {
		self.latitude = latitude
		self.longitude = longitude
		self.accuracy = accuracy
		self.altitude = altitude
		self.altitudeAccuracy = altitudeAccuracy
		self.heading = heading
		self.speed = speed
		self.timestamp = timestamp
	}

	internal init(_ location: CLLocation) {
		self.init(
			latitude: location.coordinate.latitude,
			longitude: location.coordinate.longitude,
			accuracy: location.horizontalAccuracy,
			altitude: location.verticalAccuracy >= 0 ? location.altitude : nil,
			altitudeAccuracy: location.verticalAccuracy >= 0 ? location.verticalAccuracy : nil,
			heading: location.course >= 0 ? location.course : nil,
			speed: location.speed >= 0 ? location.speed : nil,
			timestamp: location.timestamp
		)
	}
}

/// Why there's no position, as `GeolocationPositionError` codes it.
public enum WebKitLocationFailure: Int, Error, Equatable, Sendable {
	/// macOS doesn't let Arx use Location Services.
	case denied = 1

	/// Location Services couldn't find the Mac.
	case unavailable = 2
}

/// Where WebKit pages' positions come from once their site may have one: Core Location, or a
/// fixed position for tests and the app smoke, which mustn't depend on Location Services.
public struct WebKitLocation: Sendable {
	/// A position, `precise` when the page asked for high accuracy, no older than `maximumAge`
	/// when one is kept.
	public var locate: @MainActor @Sendable (
		_ precise: Bool,
		_ maximumAge: Duration
	) async throws(WebKitLocationFailure) -> WebKitPosition

	public init(
		locate: @escaping @MainActor @Sendable (
			_ precise: Bool,
			_ maximumAge: Duration
		) async throws(WebKitLocationFailure) -> WebKitPosition
	) {
		self.locate = locate
	}

	/// Core Location. macOS asks the person once whether Arx may use Location Services, the
	/// same question Chromium pages lead to (`NSLocationUsageDescription`).
	public static let live: WebKitLocation = .init { precise, maximumAge throws(WebKitLocationFailure) in
		try await CoreLocationSource.shared.locate(precise: precise, maximumAge: maximumAge)
	}

	/// Always `position`, or always `failure`.
	public static func fixed(
		_ position: WebKitPosition,
		failure: WebKitLocationFailure? = nil
	) -> WebKitLocation {
		.init { _, _ throws(WebKitLocationFailure) in
			if let failure { throw failure }
			var position = position
			position.timestamp = .now
			return position
		}
	}
}

/// One location manager for every WebKit page, made on the main thread so its delegate is
/// called there.
@MainActor
private final class CoreLocationSource: NSObject, CLLocationManagerDelegate {
	internal static let shared: CoreLocationSource = .init()

	private let manager: CLLocationManager = .init()
	private var authorizing: [CheckedContinuation<Void, Never>] = []
	private var locating: [CheckedContinuation<Result<CLLocation, WebKitLocationFailure>, Never>] = []

	override private init() {
		super.init()
		manager.delegate = self
	}

	internal func locate(
		precise: Bool,
		maximumAge: Duration
	) async throws(WebKitLocationFailure) -> WebKitPosition {
		if manager.authorizationStatus == .notDetermined {
			await withCheckedContinuation { continuation in
				authorizing.append(continuation)
				if authorizing.count == 1 { manager.requestWhenInUseAuthorization() }
			}
		}
		switch manager.authorizationStatus {
		case .denied, .restricted: throw .denied
		default: break
		}

		let age = Double(maximumAge.components.seconds) + Double(maximumAge.components.attoseconds) / 1e18
		if let kept = manager.location, age > 0, -kept.timestamp.timeIntervalSinceNow <= age {
			return .init(kept)
		}

		// A precise request raises the accuracy for every request then waiting.
		if precise || locating.isEmpty {
			manager.desiredAccuracy = precise ? kCLLocationAccuracyBest : kCLLocationAccuracyHundredMeters
		}
		let result = await withCheckedContinuation { continuation in
			locating.append(continuation)
			if locating.count == 1 { manager.requestLocation() }
		}
		return try .init(result.get())
	}

	nonisolated internal func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
		MainActor.assumeIsolated {
			guard self.manager.authorizationStatus != .notDetermined else { return }

			let waiting = authorizing
			authorizing = []
			for continuation in waiting { continuation.resume() }
		}
	}

	nonisolated internal func locationManager(
		_ manager: CLLocationManager,
		didUpdateLocations locations: [CLLocation]
	) {
		MainActor.assumeIsolated {
			guard let location = locations.last else { return }
			finish(.success(location))
		}
	}

	nonisolated internal func locationManager(
		_ manager: CLLocationManager,
		didFailWithError error: any Error
	) {
		let denied = (error as? CLError)?.code == .denied
		MainActor.assumeIsolated {
			finish(.failure(denied ? .denied : .unavailable))
		}
	}

	private func finish(_ result: Result<CLLocation, WebKitLocationFailure>) {
		let waiting = locating
		locating = []
		for continuation in waiting { continuation.resume(returning: result) }
	}
}

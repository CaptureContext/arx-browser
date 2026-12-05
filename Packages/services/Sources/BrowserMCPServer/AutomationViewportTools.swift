import BrowserCore
import Foundation
import _MCP

// MARK: - Pages with no window (DEV-866)

extension AutomationTools {
	/// `browser_tabs`' `viewport`: `openTab`'s, or `setViewport`'s with null to end it.
	internal static var viewportSchema: Value {
		.object([
			"type": .array([.string("object"), .string("null")]),
			"description": .string(
				"""
				openTab and setViewport: the size in CSS pixels and pixel density the tab's page renders at \
				with no window, as on a phone (390 by 844 at scale 3). setViewport with null ends it.
				"""
			),
			"properties": .object([
				"width": .object([
					"type": .string("integer"),
					"minimum": .int(PageViewport.sides.lowerBound),
					"maximum": .int(PageViewport.sides.upperBound),
				]),
				"height": .object([
					"type": .string("integer"),
					"minimum": .int(PageViewport.sides.lowerBound),
					"maximum": .int(PageViewport.sides.upperBound),
				]),
				"scale": .object([
					"type": .string("number"),
					"minimum": .double(PageViewport.scales.lowerBound),
					"maximum": .double(PageViewport.scales.upperBound),
					"default": .int(1),
				]),
				"mobile": .object([
					"type": .string("boolean"),
					"default": .bool(false),
					"description": .string("Lays the page out as a phone: its meta viewport applies and touch is reported."),
				]),
				"visibility": .object([
					"type": .string("string"),
					"enum": .array(PageViewport.Visibility.allCases.map { .string($0.rawValue) }),
					"default": .string(PageViewport.Visibility.hidden.rawValue),
					"description": .string(
						"hidden throttles timers and animation as for a background tab; visible runs them as on screen."
					),
				]),
			]),
			"required": .array([.string("width"), .string("height")]),
			"additionalProperties": .bool(false),
		])
	}

	/// The viewport a command names. `setViewport` must name one, or null to end it; any other
	/// action that names one is refused by `AutomationCommand.validate()`.
	internal static func viewport(
		_ arguments: [String: Value],
		action: AutomationCommand.Action
	) throws -> PageViewport? {
		guard let value = arguments["viewport"] else {
			if action == .setViewport { throw AutomationFailure.invalidRequest }
			return nil
		}
		if value == .null {
			guard action == .setViewport else { throw AutomationFailure.invalidRequest }
			return nil
		}
		guard
			case let .object(fields) = value,
			Set(fields.keys).isSubset(of: ["width", "height", "scale", "mobile", "visibility"]),
			let width = fields["width"]?.intValue,
			let height = fields["height"]?.intValue
		else { throw AutomationFailure.invalidRequest }

		let scale: Double
		if let value = fields["scale"] {
			guard let number = number(value) else { throw AutomationFailure.invalidRequest }
			scale = number
		} else {
			scale = 1
		}

		let mobile: Bool
		if let value = fields["mobile"] {
			guard let flag = value.boolValue else { throw AutomationFailure.invalidRequest }
			mobile = flag
		} else {
			mobile = false
		}

		let visibility: PageViewport.Visibility
		if let value = fields["visibility"] {
			guard let parsed = value.stringValue.flatMap(PageViewport.Visibility.init(rawValue:))
			else { throw AutomationFailure.invalidRequest }
			visibility = parsed
		} else {
			visibility = .hidden
		}

		let viewport = PageViewport(
			width: width,
			height: height,
			scale: scale,
			mobile: mobile,
			visibility: visibility
		)
		do {
			try viewport.validate()
		} catch {
			throw AutomationFailure.invalidRequest
		}
		return viewport
	}

	/// `browser_capture`'s `pageRegion`: CSS pixels from the document's top-left corner.
	internal static var pageRegionSchema: Value {
		.object([
			"type": .string("object"),
			"description": .string(
				"""
				mode region only, instead of region: CSS pixels from the document's top-left corner, drawn beyond \
				the viewport where it reaches past it, without scrolling the page. Sides up to 8192.
				"""
			),
			"properties": .object(Dictionary(uniqueKeysWithValues: ["x", "y", "width", "height"].map { key in
				let isOrigin = key == "x" || key == "y"
				return (key, Value.object([
					"type": .string("number"),
					isOrigin ? "minimum" : "exclusiveMinimum": .int(0),
					"maximum": isOrigin
						? .int(Int(AutomationCaptureRequest.maximumPageRegionExtent))
						: .int(Int(AutomationCaptureRequest.maximumPageRegionSide)),
				]))
			})),
			"required": .array(["x", "y", "width", "height"].map(Value.string)),
			"additionalProperties": .bool(false),
		])
	}

	internal static func captureRegion(_ value: Value) throws -> PageCaptureRegion {
		guard
			case let .object(values) = value,
			Set(values.keys) == ["x", "y", "width", "height"],
			let x = number(values["x"]),
			let y = number(values["y"]),
			let width = number(values["width"]),
			let height = number(values["height"])
		else { throw AutomationFailure.invalidRequest }

		return .init(x: x, y: y, width: width, height: height)
	}
}

// MARK: - Targets (DEV-868)

extension AutomationTools {
	/// `browser_tabs`' `target`: where the command acts.
	internal static var targetSchema: Value {
		.object([
			"type": .string("string"),
			"enum": .array(AutomationTarget.allCases.map { .string($0.rawValue) }),
			"description": .string(
				"""
				Where the command acts: user (default), the user's spaces and windows, or background, your own \
				background space, pages with no window that the user doesn't see. openTab opens there; any other \
				action acts where its target is, and a target given must match it.
				"""
			),
		])
	}

	/// The target a command names, if any.
	internal static func target(_ arguments: [String: Value]) throws -> AutomationTarget? {
		guard let value = arguments["target"] else { return nil }
		guard let target = value.stringValue.flatMap(AutomationTarget.init(rawValue:))
		else { throw AutomationFailure.invalidRequest }
		return target
	}
}

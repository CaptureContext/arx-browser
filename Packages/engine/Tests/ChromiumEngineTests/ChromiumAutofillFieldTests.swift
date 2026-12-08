import CoreGraphics
import Foundation
import Testing

@testable import ChromiumEngine

/// DEV-1487: the focused-field reports of `ArxEngineSetAutofillFieldHandler`.
@Suite
internal struct ChromiumAutofillFieldTests {
	@Test
	internal func focusedFieldDecodesItsBounds() {
		let body = Data(#"{"state":"focused","x":12,"y":40.5,"width":200,"height":24}"#.utf8)
		#expect(ChromiumAutofillField.decode(body) == .focused(CGRect(x: 12, y: 40.5, width: 200, height: 24)))
	}

	@Test
	internal func blurDecodes() {
		#expect(ChromiumAutofillField.decode(Data(#"{"state":"blurred"}"#.utf8)) == .blurred)
	}

	@Test
	internal func malformedReportsAreDropped() {
		for body in [
			#"{"state":"focused","x":12,"y":40}"#,
			#"{"state":"focused","x":1,"y":1,"width":-4,"height":24}"#,
			#"{"state":"shown"}"#,
			#"not json"#,
		] {
			#expect(ChromiumAutofillField.decode(Data(body.utf8)) == nil)
		}
	}
}

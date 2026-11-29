import AppKit
import Testing

@testable import AppUI

/// DEV-1343: → fills the field only with the caret after the last character and nothing
/// selected; anywhere else it moves the caret or collapses the selection, as usual.
@Suite
internal struct CommandInputCompletionTests {
	@Test
	internal func onlyACaretAtTheEndFills() {
		#expect(CommandInput.Coordinator.caretIsAtEnd(NSRange(location: 3, length: 0), length: 3))
		#expect(!CommandInput.Coordinator.caretIsAtEnd(NSRange(location: 1, length: 0), length: 3))
		#expect(!CommandInput.Coordinator.caretIsAtEnd(NSRange(location: 0, length: 3), length: 3))
		#expect(!CommandInput.Coordinator.caretIsAtEnd(NSRange(location: 2, length: 1), length: 3))
	}
}

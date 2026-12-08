// DEV-1487: compiled only in Apple Passwords experiment builds (`ARX_APW_EXPERIMENT=1`).
#if APPLE_PASSWORDS_EXPERIMENT
@testable import AppFeature
import Testing

/// DEV-1487: the six slots of the pairing sheet's code field.
@Suite
internal struct PairingCodeTests {
	@Test
	internal func digitsFillTheSlotsInOrderAndSkipAnythingElse() {
		var code: PairingCode = .init()
		code.type("4a8-2")
		#expect(code.value == "482")
		#expect(code.current == 3)
		#expect(!code.isComplete)

		code.type("917")
		#expect(code.value == "482917")
		#expect(code.isComplete)
		#expect(code.current == 5)
	}

	@Test
	internal func typingOnTheLastSlotMovesToTheFirstEmptyOne() {
		var code: PairingCode = .init()
		code.type("12")
		code.select(5)
		code.type("6")
		#expect(code.digits == ["1", "2", nil, nil, nil, "6"])
		#expect(code.current == 2)
	}

	@Test
	internal func deleteClearsTheSlotThenMovesBack() {
		var code: PairingCode = .init()
		code.type("123")
		#expect(code.current == 3)

		// The current slot is empty: back one, and clear it.
		code.deleteBackward()
		#expect(code.value == "12")
		#expect(code.current == 2)

		code.select(0)
		code.deleteBackward()
		#expect(code.digits == [nil, "2", nil, nil, nil, nil])
		#expect(code.current == 0)

		// Nothing before the first slot.
		code.deleteBackward()
		#expect(code.current == 0)
	}

	@Test
	internal func aPasteFillsEverySlotCutToSix() {
		var code: PairingCode = .init()
		code.type("9")
		code.paste("Code: 123 456 789")
		#expect(code.value == "123456")
		#expect(code.isComplete)

		code.paste("42")
		#expect(code.digits == ["4", "2", nil, nil, nil, nil])
		#expect(code.current == 2)

		// No digits: unchanged.
		code.paste("none")
		#expect(code.value == "42")
	}

	@Test
	internal func slotsAreClampedAndClearStartsOver() {
		var code: PairingCode = .init()
		code.select(9)
		#expect(code.current == 5)
		code.move(by: -8)
		#expect(code.current == 0)

		code.type("123456")
		code.clear()
		#expect(code == PairingCode())
	}
}
#endif

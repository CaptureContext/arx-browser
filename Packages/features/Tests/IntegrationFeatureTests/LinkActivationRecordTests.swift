import Foundation
import Testing

@testable import AppFeature

/// A link from another app that activated Arx is answered in a panel over that app, which gets
/// activation back (DEV-1392); a link that arrives while Arx is in use keeps Arx active.
extension IntegrationFeatureTests {
	@Test
	internal func aLinkThatFindsArxInactiveHandsActivationBack() {
		var record = LinkActivationRecord()
		let start = Date()
		record.linkArrived(at: start, isActive: false)
		#expect(record.shouldHandBack(at: start.addingTimeInterval(0.2)))

		// Once: a later panel isn't the link's answer.
		record.handedBack()
		#expect(!record.shouldHandBack(at: start.addingTimeInterval(0.3)))
	}

	@Test
	internal func aLinkDeliveredJustAfterArxWasActivatedHandsActivationBack() {
		var record = LinkActivationRecord()
		let start = Date()
		record.becameActive(at: start)
		record.linkArrived(at: start.addingTimeInterval(0.1), isActive: true)
		#expect(record.shouldHandBack(at: start.addingTimeInterval(0.2)))
	}

	@Test
	internal func aLinkDeliveredJustBeforeArxWasActivatedHandsActivationBack() {
		var record = LinkActivationRecord()
		let start = Date()
		record.linkArrived(at: start, isActive: true)
		record.becameActive(at: start.addingTimeInterval(0.2))
		#expect(record.shouldHandBack(at: start.addingTimeInterval(0.3)))
	}

	@Test
	internal func aLinkWhileArxIsInUseKeepsItActive() {
		var record = LinkActivationRecord()
		let start = Date()
		record.becameActive(at: start)
		record.linkArrived(at: start.addingTimeInterval(30), isActive: true)
		#expect(!record.shouldHandBack(at: start.addingTimeInterval(30.2)))
	}

	@Test
	internal func aPanelLongAfterTheLinkDoesntHandBack() {
		var record = LinkActivationRecord()
		let start = Date()
		record.linkArrived(at: start, isActive: false)
		#expect(!record.shouldHandBack(at: start.addingTimeInterval(LinkActivationRecord.answerWindow + 1)))
	}
}

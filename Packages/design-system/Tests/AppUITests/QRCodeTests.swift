import AppKit
import AppUI
import CoreImage
import SwiftUI
import Testing

/// The passkey sheet's QR code (DEV-1487): drawn rounded, with an icon in the middle, and still read
/// back as the same payload by a QR reader.
@MainActor
internal struct QRCodeTests {
	/// Shaped as Chromium's hybrid payloads are: "FIDO:/" and a long run of digits.
	private static let payload: String = "FIDO:/" + String(repeating: "0123456789", count: 13)

	@Test
	internal func theMatrixIsTheCodeAloneSquare() throws {
		let matrix: QRCodeMatrix = try #require(QRCodeMatrix(Self.payload, correction: .high))
		// A QR code's side is 17 + 4 × its version: no quiet zone left around it.
		#expect((matrix.size - 17) % 4 == 0)
		// The finder pattern's corners are dark, and its separator light.
		#expect(matrix[0, 0] && matrix[6, 0] && matrix[0, 6] && matrix[6, 6])
		#expect(!matrix[7, 0] && !matrix[0, 7])
		#expect(matrix[matrix.size - 1, 0] && matrix[0, matrix.size - 1])
	}

	@Test(arguments: [false, true])
	internal func theRoundedCodeReadsBackAsTheSamePayload(withIcon: Bool) throws {
		let matrix: QRCodeMatrix = try #require(QRCodeMatrix(Self.payload, correction: .high))
		let view = QRCodeCard(matrix) {
			if withIcon {
				Image(systemName: "person.badge.key.fill").resizable().scaledToFit()
			}
		}
		.frame(width: 300, height: 300)
		let read: [String] = try Self.decode(view)
		#expect(read == [Self.payload])
	}

	/// Renders a view and reads every QR code in it.
	private static func decode(_ view: some View) throws -> [String] {
		let renderer: ImageRenderer = .init(content: view)
		renderer.scale = 2
		let image: CGImage = try #require(renderer.cgImage)
		let detector: CIDetector = try #require(CIDetector(
			ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
		))
		return detector.features(in: CIImage(cgImage: image))
			.compactMap { ($0 as? CIQRCodeFeature)?.messageString }
	}
}

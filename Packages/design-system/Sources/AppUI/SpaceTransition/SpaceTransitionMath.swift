// Ported from Interspace, https://github.com/cnrad/interspace
//
// MIT License
//
// Copyright (c) 2026 cnrad
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.
//
// ---
//
// Sources/CDockSwipe/dockswipe.c contains code adapted from InstantSpaceSwitcher
// (https://github.com/jurplel/InstantSpaceSwitcher), Copyright (c) 2026 jurplel,
// used under the MIT License. The full notice is at the top of that file.

import CoreGraphics

/// The math of the Lightweight and Magnetic space transitions (DEV-1433), ported from
/// Interspace's `TransitionMath` and `Config` (https://github.com/cnrad/interspace, MIT,
/// Copyright (c) 2026 cnrad), whose notice is in the app's third-party notices.
///
/// Interspace moves whole screens between OS workspaces; here the screens are a window's page
/// areas and the steps are Arx spaces. The formulas and their values are Interspace's, so the
/// transitions look as they do there; `SpaceTransitionMathTests` holds them to its numbers.
public enum SpaceTransitionMath {
	/// How much each page area shrinks in Lightweight (0.06 is 94% of its size).
	public static let scaleInset: CGFloat = 0.06

	/// The progress over which the page areas ease down to their smallest size, and back up
	/// before landing. 0.5 is the whole way to the middle, with no hold at the smallest size.
	public static let scaleDistance: CGFloat = 0.36

	/// How dark a page area one full step from the middle is, from 0 to 1.
	public static let dimAmount: CGFloat = 0.3

	/// The space between two page areas in Lightweight and Magnetic, in points.
	public static let gap: CGFloat = 28

	/// How much a page area one full step from the middle shrinks in Magnetic (0.22 is 78%).
	public static let magneticInset: CGFloat = 0.22

	/// 0 at rest, 1 when the page areas are at their smallest. `progress` is in spaces: whole
	/// numbers are at rest.
	public static func engage(progress: CGFloat) -> CGFloat {
		// The distance to the nearest resting position: zero there, so the hand-off to the live
		// page is exact.
		let travel: CGFloat = abs(progress - progress.rounded())
		let x: CGFloat = min(max(travel / scaleDistance, 0), 1)
		return x * x * (3 - 2 * x)
	}

	/// The size of the page areas in Lightweight, where 1 is full size.
	public static func scale(progress: CGFloat) -> CGFloat {
		1 - scaleInset * engage(progress: progress)
	}

	/// How dark a page area is. `offCentre` is 0 for the one in the middle and 1 for one a step
	/// away.
	public static func dim(offCentre: CGFloat) -> CGFloat {
		dimAmount * min(max(offCentre, 0), 1)
	}

	/// The size of a page area in Magnetic, where 1 is full size. `offset` is the number of steps
	/// it is from the middle: the one leaving shrinks as it goes, and the one arriving grows.
	public static func magneticScale(offset: CGFloat) -> CGFloat {
		let x: CGFloat = min(abs(offset), 1)
		return 1 - magneticInset * x * x * (3 - 2 * x)
	}

	/// Where the centre of a page area is in Magnetic, from the middle, in page-area widths.
	/// `gap` is the space between two of them, also in widths.
	///
	/// Two neighbours always have exactly `gap` between their edges, though both change size as
	/// they move: between the middle and one step away, the distance is the part `t` of half of
	/// each of the two widths plus the gap.
	public static func magneticPosition(
		offset: CGFloat,
		gap: CGFloat
	) -> CGFloat {
		let t: CGFloat = abs(offset)
		let sign: CGFloat = offset < 0 ? -1 : 1
		let far: CGFloat = magneticScale(offset: 1)
		if t <= 1 {
			let pair: CGFloat = (magneticScale(offset: t) + magneticScale(offset: 1 - t)) / 2 + gap
			return sign * t * pair
		}

		// Past one step every page area has the small size, so the row goes on in even steps.
		let oneStep: CGFloat = (1 + far) / 2 + gap
		return sign * (oneStep + (t - 1) * (far + gap))
	}
}

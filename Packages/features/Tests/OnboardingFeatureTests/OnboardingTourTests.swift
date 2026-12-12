import AppUI
import OnboardingFeature
import Testing
import _ComposableArchitecture
import _TestSupport

@Suite(.dependencies)
@MainActor
internal struct OnboardingTourTests {
	@Test
	internal func sidebarAndPeekRequireTheLinkGestureAndCanRecoverFromClosedTabs() async {
		let store = tour(.peek)
		#expect(!store.state.canAdvanceWithReturn)
		await store.send(.ui(.practice(.peek, .peek)))
		await store.send(.ui(.practice(.peek, .toggleSidebar))) {
			$0.practice.sidebar = .hidden
		}
		await store.send(.ui(.practice(.peek, .select(.sidebarWidth))))
		await store.send(.ui(.practice(.peek, .toggleSidebar))) {
			$0.practice.sidebar = .restored
		}
		await store.send(.ui(.practice(.peek, .close(.sidebarWidth)))) {
			$0.practice.tabs = [.peekSpec, .pullRequests, .plan]
			$0.practice.closed = [.sidebarWidth]
		}
		await store.send(.ui(.practice(.peek, .reopen))) {
			$0.practice.tabs.append(.sidebarWidth)
			$0.practice.closed = []
			$0.practice.selected = .sidebarWidth
			$0.practice.switched = true
		}
		#expect(store.state.practice.canPeek)
		await store.send(.ui(.practice(.peek, .incorrectClick))) {
			$0.practice.corrections = 1
		}
		await store.send(.ui(.practice(.peek, .incorrectClick))) {
			$0.practice.corrections = 2
		}
		#expect(!store.state.canAdvanceWithReturn)
		await store.send(.ui(.practice(.peek, .peek))) {
			$0.practice.corrections = 0
			$0.practice.peeking = true
			$0.practice.didPeek = true
		}
		#expect(!store.state.canAdvanceWithReturn)
		#expect(store.state.handlesEscape)
		await store.send(.ui(.practice(.peek, .dismiss))) {
			$0.practice.peeking = false
		}
		#expect(!store.state.handlesEscape)
		#expect(!store.state.canAdvanceWithReturn)
		await store.send(.ui(.practice(.peek, .peek))) {
			$0.practice.peeking = true
		}
		await store.send(.ui(.practice(.peek, .split))) {
			$0.practice.peeking = false
			$0.practice.pair = .init(left: .sidebarWidth, right: .peekSpec)
			$0.practice.selected = .peekSpec
			$0.practice.completed = true
		}
		#expect(store.state.canAdvanceWithReturn)
		await store.send(.ui(.practice(.peek, .select(.sidebarWidth)))) {
			$0.practice.selected = .sidebarWidth
		}
		await store.send(.ui(.practice(.peek, .close(.sidebarWidth)))) {
			$0.practice.tabs = [.peekSpec, .pullRequests, .plan]
			$0.practice.closed = [.sidebarWidth]
			$0.practice.pair = nil
			$0.practice.selected = .peekSpec
		}
		#expect(store.state.canAdvanceWithReturn)
	}

	@Test
	internal func draggingTabsCanMakeASplitButDoesNotSkipPeek() async {
		let store = tour(.peek)
		await store.send(.ui(.practice(.peek, .toggleSidebar))) {
			$0.practice.sidebar = .hidden
		}
		await store.send(.ui(.practice(.peek, .toggleSidebar))) {
			$0.practice.sidebar = .restored
		}
		await store.send(.ui(.practice(.peek, .drop(.plan, onto: .plan))))
		await store.send(.ui(.practice(.peek, .drop(.plan, onto: .pullRequests)))) {
			$0.practice.pair = .init(left: .pullRequests, right: .plan)
		}
		#expect(!store.state.canAdvanceWithReturn)
		await store.send(.ui(.practice(.peek, .separate))) {
			$0.practice.pair = nil
			$0.practice.selected = .pullRequests
		}
		await store.send(.ui(.practice(.peek, .select(.sidebarWidth)))) {
			$0.practice.selected = .sidebarWidth
			$0.practice.switched = true
		}
		await store.send(.ui(.practice(.peek, .peek))) {
			$0.practice.peeking = true
			$0.practice.didPeek = true
		}
		await store.send(.ui(.practice(.peek, .dismiss))) {
			$0.practice.peeking = false
		}
		await store.send(.ui(.practice(.peek, .drop(.plan, onto: .pullRequests)))) {
			$0.practice.selected = .plan
			$0.practice.pair = .init(left: .pullRequests, right: .plan)
			$0.practice.completed = true
		}
		#expect(store.state.canAdvanceWithReturn)
		await store.send(.ui(.practice(.peek, .restore))) {
			$0.practice = .init(demo: .peek)
		}
		#expect(!store.state.canAdvanceWithReturn)
	}

	@Test
	internal func aReorderPreservesIDsAndPinningMovesOnlyTheTracker() async {
		let store = tour(.peek)
		await store.send(.ui(.practice(.peek, .pinTab(true)))) {
			$0.practice.pinned = true
		}
		await store.send(
			.ui(.practice(
				.peek,
				.move(
					[.pullRequests, .plan],
					beside: .peekSpec,
					after: false
				)
			))
		) {
			$0.practice.tabs = [.sidebarWidth, .pullRequests, .plan, .peekSpec]
		}
		await store.send(
			.ui(.practice(
				.peek,
				.move(
					[.plan, .plan],
					beside: .peekSpec,
					after: false
				)
			))
		)
		await store.send(
			.ui(.practice(
				.peek,
				.move(
					[.sidebarWidth],
					beside: nil,
					after: true
				)
			))
		) {
			$0.practice.tabs = [.pullRequests, .plan, .peekSpec, .sidebarWidth]
			$0.practice.pinned = false
		}
	}

	@Test
	internal func commandReturnChoosesTheSampleAndDoesNotLeaveTheLesson() async {
		let store = tour(.commandBar)
		await store.send(.ui(.practice(.commandBar, .openCommand))) {
			$0.practice.commandVisible = true
			$0.practice.highlighted = .release
		}
		#expect(store.state.handlesReturn)
		await store.send(.ui(.practice(.commandBar, .highlight(nil, keyboard: false)))) {
			$0.practice.highlighted = nil
		}
		await store.send(.ui(.practice(.commandBar, .confirm))) {
			$0.practice.invalidSelections = 1
		}
		#expect(!store.state.canAdvanceWithReturn)
		#expect(store.state.handlesReturn)
		await store.send(.ui(.practice(.commandBar, .highlight(.field, keyboard: true)))) {
			$0.practice.highlighted = .field
		}
		await store.send(.ui(.practice(.commandBar, .confirm))) {
			$0.practice.chosen = .field
			$0.practice.commandVisible = false
			$0.practice.completed = true
		}
		#expect(store.state.page == .commandBar)
		#expect(store.state.canAdvanceWithReturn)
		#expect(!store.state.handlesReturn)
		await store.send(.ui(.practice(.commandBar, .openCommand))) {
			$0.practice.commandVisible = true
			$0.practice.highlighted = .release
		}
		#expect(!store.state.canAdvanceWithReturn)
		await store.send(.ui(.practice(.commandBar, .dismiss))) {
			$0.practice.commandVisible = false
		}
		#expect(store.state.canAdvanceWithReturn)
	}

	@Test
	internal func littleArxPinAndPictureAreLocalToTheSampleWindow() async {
		let store = tour(.littleArx)
		await store.send(.ui(.practice(.littleArx, .openRunway))) {
			$0.practice.choosingProfile = true
			$0.practice.profile = .personal
		}
		#expect(store.state.handlesReturn)
		await store.send(.ui(.practice(.littleArx, .highlightProfile(nil, keyboard: false)))) {
			$0.practice.profile = nil
		}
		await store.send(.ui(.practice(.littleArx, .confirm))) {
			$0.practice.invalidSelections = 1
		}
		#expect(store.state.handlesReturn)
		await store.send(.ui(.practice(.littleArx, .highlightProfile(.work, keyboard: true)))) {
			$0.practice.profile = .work
		}
		await store.send(.ui(.practice(.littleArx, .confirm))) {
			$0.practice.choosingProfile = false
			$0.practice.window = .work
		}
		#expect(!store.state.handlesReturn)
		#expect(!store.state.canAdvanceWithReturn)
		await store.send(.ui(.practice(.littleArx, .togglePin))) {
			$0.practice.pinned = false
		}
		await store.send(.ui(.practice(.littleArx, .focusMessage))) {
			$0.practice.messageFocused = true
		}
		#expect(store.state.practice.behind)
		await store.send(.ui(.practice(.littleArx, .togglePin))) {
			$0.practice.pinned = true
			$0.practice.completed = true
		}
		#expect(!store.state.practice.behind)
		#expect(store.state.canAdvanceWithReturn)
		await store.send(.ui(.practice(.littleArx, .togglePicture))) {
			$0.practice.messageFocused = false
			$0.practice.picture = true
		}
		await store.send(.ui(.practice(.littleArx, .dismiss))) {
			$0.practice.picture = false
		}
		#expect(store.state.handlesEscape)
		await store.send(.ui(.practice(.littleArx, .dismiss))) {
			$0.practice = .init(demo: .littleArx)
		}
		#expect(!store.state.handlesEscape)
	}

	@Test
	internal func commandRecallsTheUnpinnedWindowAndClosingResetsTheInvitation() async {
		let store = tour(.littleArx)
		await store.send(.ui(.practice(.littleArx, .openWindow(.work)))) {
			$0.practice.window = .work
			$0.practice.profile = .work
		}
		await store.send(.ui(.practice(.littleArx, .togglePin))) {
			$0.practice.pinned = false
		}
		await store.send(.ui(.practice(.littleArx, .focusMessage))) {
			$0.practice.messageFocused = true
		}
		await store.send(.ui(.practice(.littleArx, .bringForward))) {
			$0.practice.messageFocused = false
			$0.practice.recalled = true
		}
		#expect(!store.state.practice.pinned)
		await store.send(.ui(.practice(.littleArx, .closeWindow))) {
			$0.practice = .init(demo: .littleArx)
		}
		#expect(!store.state.canAdvanceWithReturn)
	}

	@Test
	internal func lateEventsCannotCompleteTheNextLesson() async {
		let store = tour(.commandBar)
		await store.send(.ui(.practice(.peek, .split)))
		await store.send(.ui(.practice(.littleArx, .openWindow(.personal))))
		#expect(!store.state.handlesEscape)
		#expect(!store.state.canAdvanceWithReturn)
	}

	@Test
	internal func essentialsMovesThroughThreeInteractiveLessons() {
		var state: OnboardingTour.State = .init()
		#expect(state.pages == [.commandBar, .peek, .littleArx])
		#expect(!state.canAdvanceWithReturn)
		state.practice.completed = true
		let advanced: Bool = state.showNext()
		#expect(advanced)
		#expect(state.practice == TourPractice(demo: .peek))
		#expect(!state.canAdvanceWithReturn)
		state.showLast()
		#expect(state.practice == TourPractice(demo: .littleArx))
		let returned: Bool = state.showPrevious()
		#expect(returned)
		#expect(state.page == .peek)
		#expect(!state.canAdvanceWithReturn)
		#expect(!OnboardingTour.State(pages: []).canAdvanceWithReturn)
	}

	private func tour(_ page: OnboardingTour.Page) -> TestStoreOf<OnboardingTour> {
		TestStore(
			initialState: OnboardingTour.State(pages: [page]),
			reducer: OnboardingTour.init
		)
	}
}

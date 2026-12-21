# BrowserSurfaceClient

MainActor native view attachment by tab identity; no Chromium dependency.

Requires macOS 27 and Swift 6.4. Features use core, services, AppUI and lower-level features; services never import features. Verify with `make test-all`.

BrowserSurface reports native mouse and keyboard focus without consuming events or replacing the renderer’s first responder. Its event monitor is removed when the host is dismantled.

Focus requests wait until the native page and its host belong to the same window. AppKit announces a new subview before assigning its window, so the attachment notification defers until that transition completes and rechecks the current pane's focus intent. AppKit regression tests cover a retained page moving between windows, delayed page mounting, and deactivation before a queued attachment notification.

`BrowserSurfaceStage`, driven by a `BrowserSurfaceStageController` outside SwiftUI, keeps a page that is about to be shown (a pressed sidebar tab, the space a swipe uncovers) drawing in the window, transparent over the page card, so showing it needs no new frame; presented, it shows that page until a host takes it. A staged page is in a window, so Chromium treats it as shown: stage only a page that's about to be shown, never one merely hovered (DEV-941). The controller's `window` lets its owner match events to the stage's window, and `makeView()` gives a container that lays out its stages in AppKit a stage view the controller drives, as the panes of a Split View coming in between spaces have, each at its pane's page (DEV-1529). The engines keep one staged page per stage view. Its `stagedTabID` and `stageView` let a space transition move the staged page in by the stage's layer, `isShownForTransition` shows the staged page for the length of the transition, presented or not, and `isHeldForTransition` keeps it out of sight until then, so a page presented as it draws mid-landing never shows at rest over the page leaving (DEV-1433). `BrowserSurfacePages.pages(under:in:)` lists the page hosts under a view that show a page and aren't hidden, with their tabs and frames, for a space transition that moves them by their layers. With `ARX_PAGE_SWAP_HOLD` on (`BrowserPageSwap`, on by default), the stage, presented, shows its page only once `hasFrame` says it has drawn since it came into the window, and waits at most a second, so a key that slides to another space never shows an empty page over the one still in the card (29 Nov 2026); off, it shows the page as soon as it's asked to. A page staged out of sight takes no drags: AppKit gives a drag to the front-most view registered for its type whatever its opacity, so the stage takes its page's drag types away until it shows the page or lets it go, and a file dropped on the page card reaches the page under it (DEV-1309). A stage that goes away lets its pages go first and leaves its opacity alone meanwhile: one freed while it showed a page set its opacity from inside AppKit's dealloc, which left the freed view in a table of AppKit's own, and the next window to lay out a titlebar or a scroll edge crashed on it (5 Dec, `PageStageTeardownTests`).

A host retries attachment when it enters a window. A host going away while it holds its page hands the page to another host up in the same window that shows the same tab, before it detaches, so the page moves across without leaving the window (DEV-1536): the engine gives a page to the host that attached it last, and the host left behind, such as a Peek's card after the same card came in with its space, otherwise stayed empty until SwiftUI next updated it. A page that comes into a host from outside every window is kept transparent until `hasFrame` says it has drawn, at most two seconds, so the card's glass ground shows instead of the solid background Chromium draws before its first frame; a page moved in from another host in its window, or one under a page kept leaving over it, shows at once.

DEV-1536: a stage's `recession` draws its page as a page behind a Peek is (opacity and blur) while a space transition brings it in behind one, and `retry()` asks again for a page the engine left in a host still in the window. `BrowserSurfaceBlurFader.owner` scales only the pages behind the pinched Peek (`browserSurfaceBlurOwner`).

`BrowserPageSnapshots` (DEV-1539) keeps a picture of each page that left its window, as a JPEG in memory, 64 MB of them at most, the longest unused going first. A host shows its tab's picture under the page while it holds the page out of sight, and while the engine hasn't given it a page. With a picture it holds the page for up to 5 seconds instead of 2, also under a page kept leaving over it, and for up to 15 while `isRestoring` says an unloaded page is loading again. Clicks go to the page above the picture, which may not answer yet. The picture is a sublayer, not a view, so the host's subviews stay its pages. A page whose `holdsFrame` is true shows at once, with no picture. One is taken 250 ms after the page left, unless a host shows the page again by then, and is only for the address it was taken at.

A host This handles SwiftUI replacement while native page creation is pending; child-view notifications only retry focus, avoiding recursive mounts. Suppressed Peek sources cannot remount, noninteractive visible pages remain mounted, and dismantling clears the coordinator's target before any later callback.

BrowserSurfaceVisibility reports a stable host token, bound tab and optional
native visibility through the host environment. It observes window occlusion,
minimization, hidden ancestors and geometry independently of focus. Nil means
that the native child is detached or still attaching. Deferred reports are
superseded on rebinding; dismantling publishes a source-bound removal and removes
notification observers. AppFeature resolves competing hosts and rehost transitions
before using these observations for automatic PiP.

Unhandled Escape arrives through the engine's renderer ACK, never through the
focus monitor. A callback belongs to the actual native host and tab. Rebinding,
suppression and dismantling revoke its deferred work; old-host teardown cannot
unbind a replacement. The accepting view must recheck the supplied predicate
before changing state. Ordinary browser surfaces have no accepting callback.

`BrowserPageOverlay` is native content a host draws above one page's surface, by tab, through `browserPageOverlay` (the capture overlay, which takes the keyboard) or `browserPageNotice` (a passing notice such as the link toast in split view, which doesn't).

A host whose tab is in `yieldingBrowserTabs` is handing its page to another host in the window, as a Peek's card hands its page to the tab it became (29 Nov 2026): it neither attaches nor detaches it, so the other host's attach moves the page straight across whichever updates first, and `browserSurfaceYielded` hears once the page has left it. `BrowserSurfaceBlurFader` (`browserSurfaceBlurFader`) scales the hosts' blur radius a frame at a time without SwiftUI and without easing, keeping the filter on at a fraction of 0 until the radius goes.

`browserTabPlaceholder` is what a host draws in place of a suppressed page that another window holds, such as a page floating in Page PiP (DEV-950); `ViewerItemView` shows it. A tab suppressed for Peek or page full screen gets none.

`BrowserPageFrames` reads what a page's view draws from its layers: the `CALayerHost` contexts and layer contents under it. A Chromium page that comes back into a window gets a new compositor while its view still holds a `CALayerHost` for the old, gone context, so it shows only its background until the new compositor's first frame swaps a new one in. A page has drawn once its layers hold something they didn't as it left its window. `BrowserLeavingPage` is where a host keeps its old page, over the new one, until then; it takes no clicks, drags or accessibility focus.

What the layers can't tell is whether that first frame has the page in it: a page whose last frame Chromium dropped while it was hidden can present its background first. The engine would need to say so itself, a "presented a frame with its content since shown" callback (Chromium's `BrowserCompositorMac::TransitionToState` passes an empty `record_tab_switch_time_request` to `DelegatedFrameHost::WasShown`, the hook Chrome's tab switch timing uses), and could also give the new page the old one's surface with `RenderWidgetHostView::TakeFallbackContentFrom` as a native host swaps them.

A host blurs its page with a Gaussian filter on its own layer, `browserSurfaceBlurRadius` points, as the page behind an open Peek does; `browserSurfaceBlurFader` scales the radius frame by frame without rendering, and `browserSurfaceBlurEaseIn` eases a sharp page up to its radius over that many seconds instead of at once, as a closing Peek's page does (DEV-1509).

# Yab's agent experience: "agent needs you", approvals, handoffs

6 December 2026, DEV-1462 (parent DEV-1007). Feeds DEV-1459 (denial UX) and DEV-1458 (auto permissions).

## Question

What makes Yab's agent experience work, especially how it tells the person an agent needs them, and how does Arx's flow compare? Yab paths are relative to the Yab checkout used for DEV-1007 (`../other-browsers/yab`, fast-forwarded to `4453fc9`, Yab 0.59.0, 5 Dec 2026). Arx paths are relative to `Packages/`.

Read: Yab's `docs/chat-asks.md`, `docs/agent-row.md`, `docs/approvals.md`, `docs/agent-asks.md`, and in `Sources/Fast/`: `AgentPermit.swift`, `AgentRules.swift`, `AgentBench.swift`, `AgentBenchPage.swift`, `AgentAskCorner.swift`, `Mcp.swift`, `McpToolsPerson.swift`, `McpToolsAssistant.swift`, `McpRun.swift`, `AgentTabCleanup.swift`, `SpaceSignIns.swift`, `AgentPage.swift`. Nothing was launched.

## Findings

### 1. Yab asks where Arx denies

Yab has three modes, Ask, Auto and Bypass (`AgentPermit.swift:19-46`). A mode only decides *whether to ask*, never whether something can be done at all. The one exception is structural rules: a subagent, or work out of sight, acts only in its own tabs.

In Ask mode, an agent that clicks in a tab it didn't open gets a card on that tab, "Use this tab?", with the task's prompt as the detail. The call answers `asking: true` and waits (`AgentBench.swift:288-316`). Nothing is refused until the person says no.

Arx refuses before asking. `automationValidation` (`features/Sources/AppFeature/AutomationState.swift:1032-1140`) turns a capability the preset lacks into `.denied` or `.deniedByProfile`, and `automationClickValidation` (`AutomationClick.swift:107-110`) denies a click unless `allowsPageContent && allowsPageInteraction`. That is Max's Tripo case: the click was never sent and nobody was asked.

### 2. Every refusal says who refused it and what to do next

Yab's words to the agent always name the cause and the next step. They never stop at "don't":

- "the person said not now to this tab: leave it, and open a tab of your own (open) instead" (`AgentBench.swift:305`)
- "the person never allows “Send” on google.com: don't press it; say so in your answer" (a site rule, `AgentBench.swift:389`)
- "“Post” needs the user's yes, and a subagent can't ask the user; don't press it, report it to the parent" (`:396`)
- "the person is using this tab right now, try again in a few seconds, or work in another tab" (`:295`)
- "the page changed before the person's yes: nothing was pressed; take a new snapshot" (`AgentBenchPage.swift:1088`)

For outside MCP clients the text is structured (`Mcp.swift:936-944`, `McpToolsAssistant.swift:25-177`):

```
status: needs_user | denied | refused_tool | refused_site | expired | approved | skipped
says: <what happened, quoting the question>
fix: <the one next step>
```

A missing capability names its own fix: "status: refused_tool / The user hasn't let you use their mail in Yab. Call request_access with what: mail if the task needs it."

Arx encodes a failure as `{"kind":"error","code":"denied"}`. `denied`, `deniedByProfile`, `approvalDeclined`, `userActionRequired`, `staleReference` and `timedOut` carry no message (`core/Sources/BrowserCore/BrowserAutomation.swift:1202-1262`). The general advice ("ask the user to allow it in Arx Settings > MCP > Clients") lives only in the server instructions and the skill's error table. The refusing profiles are computed (`automationRefusingProfiles`) but reach only Arx's activity list. Only `waitingForUser`, `paused` and `tooManySessions` have good messages today.

### 3. The call waits with the person, and says so

Both browsers keep the call open. Yab's `Mcp.patient` (`Mcp.swift:884-930`) and Arx's gateway (`services/Sources/BrowserMCPServer/AutomationGateway.swift:172-222`) send progress notifications and wait 600 s for Claude Code with a progress token, else 15 s. Yab's own chat waits 300 s. The differences are in the edges:

- After a yes, Yab repeats the call and adds `allowed: true`, so the agent doesn't think it's still waiting.
- Yab's progress line quotes the question: "Waiting for you in Yab: Send?". Arx's says "Waiting for the user to approve a click in Arx."
- On timeout, Yab tells the agent to tell its user *now*: "status: needs_user / says: Yab is asking the user on their Mac: “Send?”. Nothing happens until they answer it there. / fix: Tell the user now, in your reply, that Yab is waiting for them…". Arx's `waitingForUser` message says much the same and keeps the request open for 15 min. It is good.
- Yab has explicit endings for the person taking over or stopping: "The user took this tab for themselves before answering; it is theirs now and nothing was done there for you. Carry on without it and don't use that tab again." (`AgentAsk.swift:593`), and "The user stopped this task. Stop now."
- With nobody present (`--no-person`, unattended), Yab answers "no" at once, worded as the person's no, rather than leaving a card nobody sees. Arx does the same with `userActionRequired`, but without words.

### 4. "Needs you": shown where the person is, louder only when they aren't looking

Yab gives every question a *home* where it can be read whole and answered: the foot of the agent's tab, the chat's field, the pay sheet, or a sheet over the window for Mac access. It escalates step by step (`docs/chat-asks.md` › Finding you, `AgentAskCorner.swift`):

1. **Home in sight:** shown only there. No sound, no notification.
2. **Yab in front, home out of sight:** a card in the page's bottom-right corner, in whichever window is in front. A question that can be answered anywhere (chat-wide, a send) stands there whole. A question about another page shows a compact "needs you" with Show. Return / ⌘Return / Esc answer it from anywhere not typed into. Two soft notes play once. **It never blocks the page.**
3. **Yab behind:** a Time Sensitive macOS notification with the question, and the Dock icon bounces (`NSApp.requestUserAttention(.criticalRequest)`, `AgentAsk.swift:981`) until the person comes back. If it's still unanswered after 3 min it says so once more, "Waiting 3 min".
4. **Away** (locked, asleep or idle 2 min): it rings on the iPhone (out of scope for Arx).

On top of that, the sidebar's one agent row (`docs/agent-row.md`) shows a waiting tab with a hand icon, or "2 need you" for several, and its panel lists Needs You first. Answered in one place, the question goes away everywhere. Before a card leaves it shows what happened for 1.2 s ("Allowed on iPhone", "Claude stopped"). Several questions queue oldest first with "1 of N".

Arx has one non-modal pop-up card, `AutomationApprovalView`, at the bottom centre of the page area. It appears **in the main window only** (`AppMainView.swift:88`; `AppAdditionalMainView` doesn't host it), **one request at a time** with no count (`approvalContext` picks from an unordered dictionary), and `openMainWindow()` brings that window forward. Arx shows no sidebar or tab mark while waiting. The presence pill starts only after approval. There is no Dock attention and no notification (`requestUserAttention` isn't used anywhere), and the chat doesn't say it is waiting. A person in another window, another app or a full-screen video sees nothing until the agent tells them.

### 5. How far a yes goes

Yab's scopes (`AgentPermit.swift`, `AgentRules.swift`, `AgentBench.swift` `weighed`):

- **Once:** that press on that element ref, for 120 s. It doesn't cover whatever the ref names later.
- **This tab:** "Use this tab?" holds per tab and task.
- **This chat or session:** reads only (searching mail). An outside agent's yes is keyed on `CLAUDE_CODE_SESSION_ID`, so its several `yab mcp` connections ask once. It lapses after 12 h unused.
- **This site, this verb:** Always Here (and ⌥ Never Here) on the card's foot. Kept by registrable domain and the button's first word ("Send now" counts as Send). Settings › Agents lists the rules once any exist, each with ×. None are made ahead of time.
- **Payments never become a rule.** They have a dollar threshold instead (off / 20 / 50 / 100) with a month's cap of 10×.

The buttons use the act's own words ("Send", "Pay $42.10", "Allow for This Session"): ⌘↩ for acts that can't be undone, ↩ for ones that can. The buttons never move while the card is up. Bypass still leaves captchas, passkeys and passwords to the person.

Arx offers "Decline" and "Allow once" on the card, and "Allow scoped commands for 15 minutes" only in Settings. There is no site rule and no way to change the preset from the card.

### 6. Sign-in and captcha handoffs

Yab:

- A snapshot's head says what the page needs before the tree (`Mcp.swift:1095-1130`). Each line comes with its next step: "needs: a password, call sign_in (Yab fills a saved one after the user's yes), or handoff if it has none; never type it yourself". A one-time code line includes the code if it was already read from mail.
- `signs in with: Google, and this space is signed in to it: click Continue with Google … that is signing in, not a handoff` (`SpaceSignIns.swift:160-166`) sends the agent through an OAuth button the space is already signed in to, instead of handing over. That is exactly the Tripo "Sign in with Google" case.
- `handoff(tab, reason ≤60 chars, detail, seconds, optional)` (`McpToolsPerson.swift:8-55`) puts one line at the page's foot and waits. A sign-in handed over ends by itself once the tab is back on the site (`SpaceSignIns.back`). With `optional`, the line stays with Skip and the agent carries on at once.
- `ask(question, options ≤4)` puts a choice at the page's foot, with "Something else" in the person's own words.

Arx has `browser_sign_in` (begin / status / cancel, a protected sign-in that locks other tools, `services/Sources/BrowserMCPServer/SignInTools.swift`) and `browser_password_sign_in`. Its reads report `needs` as password, oneTimeCode or captcha, and the tool descriptions say "hand it over". There is no general handoff for a captcha, code or "take over this tab", no skippable handoff, no `ask` for choices, and no `signs in with:` hint.

### 7. Tabs, refs, `run`

- **Tidying:** at parity. Both close agent tabs 15 min after the agent's last use (default; never or 1 h). Both keep a tab the person touched, and both keep tabs with drafts. Yab also remembers the last 64 tabs it tidied, so an agent that comes back hears "Yab tidied it" rather than "no tab" (`AgentTabCleanup.swift:57-61`). Yab's guide tells agents not to close tabs at the end ("Yab tidies agent tabs itself"). Yab's one agent row keeps outside agents' tabs out of the person's list (`docs/agent-row.md`). Arx's `AgentTabTidying` covers the closing.
- **Refs:** Yab's refs keep naming their element while it is on the page (a `WeakMap`), and every action answers with what changed (`+`, `-`, `~`, new text), so agents rarely snapshot again. A click on something covered answers "e12 is covered by “Accept cookies”: deal with it first (e40 "Accept", e41 "Reject")" (`AgentPage.swift:847-858`). Arx's refs belong to one snapshot, last 30 s and expire on any DOM change (`AutomationClick.swift:74-80`). That is DEV-1011, still Todo.
- **`run`:** at parity. Both run JavaScriptCore with the tools as methods, at most 200 steps, a persistent `keep`, and the same approval checks per step (`McpRun.swift`, `services/Sources/BrowserMCPServer/AutomationRun.swift`). Yab adds `locate([...names])` (every name in one look) and a run that leaves a native change waiting throws `status: needs_user` with its id.

## Recommendations

For DEV-1459 (in progress):

- Prefer ask-and-wait to deny wherever the client's policy allows asking. A capability the preset lacks becomes a card with Allow once / Allow on this site / Change preset. A plain deny stays for hard rules and for a no the person already gave.
- Every failure carries `says` and `fix`, naming who refused it (grant, preset and profile, rule) and the next step.

New work, filed under DEV-1007 (see Follow-ups):

- An escalating "needs you" for approvals: in every window, marked on the sidebar row, the Dock and a notification when Arx is behind, with a queue.
- Site-and-verb rules from the card, listed in Settings, never for payments.
- A general `handoff` tool and an `ask` tool, and a `signs in with:` hint.

For DEV-1458 (auto mode): Yab has no model in the loop. Its "auto" is a fixed classification: page/chat/send/Mac places, consequential-press regexes in several languages (`AgentRules.paying`), site-and-verb rules the person makes from cards, and a payment threshold with a monthly cap. That is the floor an auto mode should keep as hard rules, with a model deciding only what those leave open.

## Follow-ups

Filed in Linear under DEV-1007 (yab-browser):

- DEV-1464: Agents need you: say a waiting approval where the person is, in every window, louder only when they look away
- DEV-1465: Every MCP failure says what happened and the one next step (`says` / `fix`)
- DEV-1466: Approval card: Always on this site / Never on this site, kept by site and button, listed in Settings
- DEV-1467: Agents: a `handoff` tool for captchas, codes and take-overs, optional with Skip, and an `ask` tool for choices
- DEV-1468: Snapshots say `signs in with:` when the profile is already signed in to an OAuth provider the page offers

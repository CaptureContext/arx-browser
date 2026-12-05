# Overview

What CaptureContext's swift-format fork does with this guide: which rules it fixes, which it only reports, and which it leaves to people.

Web: https://utils.capturecontext.dev/styleguide/about-swift-format

A fork of Apple's swift-format that applies this guide. `format` rewrites what the guide settles mechanically, and `lint` reports the rest. It keeps swift-format's rules, configuration file and command line, and replaces its line-width printer with rules that only touch the layout they own, so code no rule changed comes out exactly as it was written.

## How it relates to the guide

- **The guide is the reference.** The tool follows the guide's text and examples, never the other way round. Where a page mentions a number the tool uses (80 columns, 120 lines), that's how the tool is built, not the rule.
- **Format never produces what the guide calls wrong.** A rule that can't promise that only warns.
- **Intent is left alone where possible.** When two shapes are both correct, the tool keeps the one that was written. Where it can't tell, a comment switches a rule off for a statement, a region or a file.
- **Warnings don't fail anything.** They point a person or an agent at the place to look.

## What each rule gets

On the guide's overview, the **Format** tab lists rules the tool fixes and the **Style** tab lists rules it only reports. Each rule page shows the finding IDs the tool prints, like `[guard-two-line]`. Rules under neither tab depend on what the code does, such as grouping statements into paragraphs, and stay with review.

Source: [github.com/capturecontext/swift-format](https://github.com/capturecontext/swift-format).

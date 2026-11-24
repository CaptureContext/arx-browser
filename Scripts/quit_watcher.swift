// `make quit-timing`'s watcher (DEV-1359): asks one Arx process to quit, by PID, as ⌘Q's Apple
// event would, and times from outside the app what a person sees: its windows leaving the
// screen, it stopping being the active app, the process ending and its helpers ending. Every
// time is Mach continuous seconds, the clock signposts' machTimestamp counts, so the harness can
// line Arx's own Quit signposts up with these.
//
//   quit_watcher <pid> [timeout seconds]
//
// Prints one JSON object. Needs no permission: window owners and layers are readable without
// Screen Recording.

import AppKit
import CoreGraphics
import Darwin
import Foundation

let arguments = CommandLine.arguments
guard arguments.count >= 2, let pid = pid_t(arguments[1]), pid > 0 else {
	FileHandle.standardError.write(Data("usage: quit_watcher <pid> [timeout seconds]\n".utf8))
	exit(2)
}
let timeout: Double = arguments.count >= 3 ? Double(arguments[2]) ?? 60 : 60

var timebase = mach_timebase_info_data_t()
mach_timebase_info(&timebase)

func now() -> Double {
	Double(mach_continuous_time()) * Double(timebase.numer) / Double(timebase.denom) / 1e9
}

func children(of parent: pid_t) -> [pid_t] {
	let needed = proc_listchildpids(parent, nil, 0)
	guard needed > 0 else { return [] }

	var pids = [pid_t](repeating: 0, count: Int(needed) + 16)
	let filled = pids.withUnsafeMutableBytes { proc_listchildpids(parent, $0.baseAddress, Int32($0.count)) }
	return filled > 0 ? Array(pids.prefix(Int(filled)).filter { $0 > 0 }) : []
}

/// Running, not a zombie: a process that exited has no executable path any more.
func isRunning(_ pid: pid_t) -> Bool {
	var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
	return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0
}

func onScreenWindows(of pid: pid_t) -> Int {
	guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
	else { return 0 }

	return list.count { window in
		(window[kCGWindowOwnerPID as String] as? pid_t) == pid
		&& ((window[kCGWindowAlpha as String] as? Double) ?? 1) > 0
	}
}

func isFrontmost(_ pid: pid_t) -> Bool {
	NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
}

guard let application = NSRunningApplication(processIdentifier: pid) else {
	print(#"{"error": "no such application"}"#)
	exit(1)
}

let helpers = children(of: pid)
let windowsBefore = onScreenWindows(of: pid)
let wasFrontmost = isFrontmost(pid)

var exited: Double?
let exitSource = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
exitSource.setEventHandler { if exited == nil { exited = now() } }
exitSource.activate()

let requested = now()
guard application.terminate() else {
	print(#"{"error": "the quit request wasn't sent"}"#)
	exit(1)
}

var windowsGone: Double?
var deactivated: Double?
var helpersGone: Double?
let deadline = requested + timeout

while now() < deadline {
	// The run loop turn lets NSWorkspace and the exit source catch up.
	RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002))
	let time = now()
	if windowsGone == nil, onScreenWindows(of: pid) == 0 { windowsGone = time }
	if deactivated == nil, !isFrontmost(pid) { deactivated = time }
	if exited == nil, !isRunning(pid) { exited = time }
	if exited != nil, helpersGone == nil, !helpers.contains(where: isRunning) { helpersGone = time }
	if exited != nil, helpersGone != nil, windowsGone != nil { break }
}

func offset(_ time: Double?) -> Any {
	time.map { ($0 - requested) * 1000 } ?? NSNull()
}

let result: [String: Any] = [
	"requested": requested,
	"windows_before": windowsBefore,
	"was_frontmost": wasFrontmost,
	"helpers": helpers.count,
	"helpers_left": helpers.filter(isRunning).count,
	"windows_gone_ms": offset(windowsGone),
	"deactivated_ms": wasFrontmost ? offset(deactivated) : NSNull(),
	"exited_ms": offset(exited),
	"helpers_gone_ms": offset(helpersGone),
]
let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
print(String(decoding: data, as: UTF8.self))

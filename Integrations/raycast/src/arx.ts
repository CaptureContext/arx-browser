// Talking to a running Arx through its AppleScript dictionary (Containers/macOS/Arx.sdef),
// and to Little Arx and Open in Space through arx:// links sent to the chosen Arx.
// Lists read each property of every element in one Apple event (`title of every tab`), so a
// long history costs a handful of events, not one per row.

import { getPreferenceValues, open } from "@raycast/api";
import { runAppleScript } from "@raycast/utils";

/** One tab as Arx's AppleScript dictionary lists it. Private windows' tabs never are. */
export interface ArxTab {
	id: string;
	title: string;
	url: string;
	/** Empty for a Favorite. */
	space: string;
	profile: string;
	pinned: boolean;
	active: boolean;
}

export interface ArxSpace {
	id: string;
	name: string;
	profile: string;
}

/** A page in a profile's history. Private windows keep none. */
export interface ArxHistoryItem {
	id: string;
	title: string;
	url: string;
	profile: string;
	profileID: string;
	lastVisited: Date;
	visitCount: number;
}

export type ArxDownloadStatus = "in progress" | "paused" | "complete" | "cancelled" | "interrupted" | "missing";

/** A download in Arx's downloads list. Private windows' downloads never are. */
export interface ArxDownload {
	id: string;
	name: string;
	url: string;
	/** Empty until Arx knows where it's saved. */
	path: string;
	profile: string;
	status: ArxDownloadStatus;
	started: Date;
}

interface Preferences {
	edition?: string;
}

const unitSeparator = "\u001f";
const recordSeparator = "\u001e";

/** The chosen Arx's bundle identifier. */
export function bundleID(): string {
	return getPreferenceValues<Preferences>().edition || "dev.capturecontext.arx";
}

export class ArxNotRunningError extends Error {
	constructor() {
		super("Arx isn't running");
	}
}

/** An AppleScript string literal. */
export function literal(text: string): string {
	return `"${text.replace(/\\/g, "\\\\").replace(/"/g, '\\"')}"`;
}

function tellArx(body: string): string {
	return `tell application id ${literal(bundleID())}\n${body}\nend tell`;
}

/** Asks without launching Arx, as a `tell` would. */
export async function isRunning(): Promise<boolean> {
	return (await runAppleScript(`return application id ${literal(bundleID())} is running`)) === "true";
}

type Column = { property: string; kind?: "date" };

/**
 * Every element's properties, one row per element. A date becomes seconds from now in
 * AppleScript, which keeps the answer independent of the Mac's date format.
 */
async function readElements(plural: string, columns: Column[]): Promise<string[][]> {
	if (!(await isRunning())) throw new ArxNotRunningError();

	const reads = columns.map((column, index) => `set c${index} to ${column.property} of every ${plural}`).join("\n");
	const dates = columns
		.map((column, index) =>
			column.kind === "date"
				? `repeat with i from 1 to count of c${index}\nset item i of c${index} to ((item i of c${index}) - rightNow)\nend repeat`
				: "",
		)
		.join("\n");
	const joined = columns.map((_, index) => `(c${index} as text)`).join(" & (character id 31) & ");

	const output = await runAppleScript(
		`
    ${tellArx(reads)}
    set rightNow to current date
    ${dates}
    set AppleScript's text item delimiters to (character id 30)
    set output to ${joined}
    set AppleScript's text item delimiters to ""
    return output
  `,
		{ timeout: 30_000 },
	);
	return rows(output, columns.length);
}

/** Columns of fields into rows; the first column (IDs) says how many there are. */
export function rows(output: string, columnCount: number): string[][] {
	const columns = output.split(unitSeparator).map((column) => column.split(recordSeparator));
	if (columns.length !== columnCount || columns[0].length === 0 || columns[0][0] === "") return [];

	const count = columns[0].length;
	// Arx changed between two reads (a tab opened); the caller can read again.
	if (columns.some((column) => column.length !== count)) throw new Error("Arx changed while it was read; try again");
	return Array.from({ length: count }, (_, row) => columns.map((column) => column[row]));
}

function dateFromOffset(seconds: string): Date {
	return new Date(Date.now() + Number(seconds) * 1000);
}

export async function listTabs(): Promise<ArxTab[]> {
	const records = await readElements("tab", [
		{ property: "id" },
		{ property: "title" },
		{ property: "URL" },
		{ property: "space" },
		{ property: "profile" },
		{ property: "pinned" },
		{ property: "active" },
	]);
	return records.map(([id, title, url, space, profile, pinned, active]) => ({
		id,
		title,
		url,
		space,
		profile,
		pinned: pinned === "true",
		active: active === "true",
	}));
}

export async function listSpaces(): Promise<ArxSpace[]> {
	const records = await readElements("space", [{ property: "id" }, { property: "name" }, { property: "profile" }]);
	return records.map(([id, name, profile]) => ({ id, name, profile }));
}

/** Newest visit first. */
export async function listHistory(): Promise<ArxHistoryItem[]> {
	const records = await readElements("history item", [
		{ property: "id" },
		{ property: "title" },
		{ property: "URL" },
		{ property: "profile" },
		{ property: "profile id" },
		{ property: "last visited", kind: "date" },
		{ property: "visit count" },
	]);
	return records.map(([id, title, url, profile, profileID, lastVisited, visitCount]) => ({
		id,
		title,
		url,
		profile,
		profileID,
		lastVisited: dateFromOffset(lastVisited),
		visitCount: Number(visitCount) || 0,
	}));
}

/** Newest first. */
export async function listDownloads(): Promise<ArxDownload[]> {
	const records = await readElements("download", [
		{ property: "id" },
		{ property: "name" },
		{ property: "URL" },
		{ property: "file path" },
		{ property: "profile" },
		{ property: "status" },
		{ property: "started", kind: "date" },
	]);
	return records.map(([id, name, url, path, profile, status, started]) => ({
		id,
		name,
		url,
		path,
		profile,
		status: status as ArxDownloadStatus,
		started: dateFromOffset(started),
	}));
}

/** Brings Arx forward with the tab, in its space. */
export async function showTab(id: string): Promise<void> {
	await runAppleScript(tellArx(`show tab (tab id ${literal(id)})\nactivate`));
}

/** Closes a tab in a space into the Tab Archive. Pinned tabs and Favorites stay. */
export async function closeTab(id: string): Promise<void> {
	await runAppleScript(tellArx(`close tab (tab id ${literal(id)})`));
}

/** Shows a space in Arx's main window. */
export async function switchSpace(id: string): Promise<void> {
	await runAppleScript(tellArx(`switch space ${literal(id)}\nactivate`));
}

/**
 * Opens a page in a profile, its most recent space. History reopens a page in the profile it
 * was visited in, so nothing crosses between profiles.
 */
export async function openInProfile(url: string, profileID: string): Promise<void> {
	await runAppleScript(tellArx(`open page ${literal(url)} in profile ${literal(profileID)}\nactivate`));
}

export async function newWindow(options: { private: boolean }): Promise<void> {
	await runAppleScript(tellArx(`activate\nnew window${options.private ? " with private" : ""}`));
}

/** The tab in Arx's front window, if it has one. */
export async function frontTab(): Promise<ArxTab | undefined> {
	if (!(await isRunning())) throw new ArxNotRunningError();
	const output = await runAppleScript(
		tellArx(`
      if (count of browser windows) is 0 then return ""
      set t to active tab of browser window 1
      if t is missing value then return ""
      return (id of t) & (character id 31) & (title of t) & (character id 31) & (URL of t) & (character id 31) & (space of t) & (character id 31) & (profile of t) & (character id 31) & (pinned of t) & (character id 31) & (active of t)
    `),
	);
	if (!output) return undefined;
	const [id, title, url, space, profile, pinned, active] = output.split(unitSeparator);
	return { id, title, url, space, profile, pinned: pinned === "true", active: active === "true" };
}

/** Opens a page in a space through Arx's arx:// link. */
export async function openInSpace(url: string, space?: string): Promise<void> {
	const query = new URLSearchParams({ url });
	if (space) query.set("space", space);
	await open(`arx://open?${query.toString()}`, bundleID());
}

export async function openLittleArx(url?: string): Promise<void> {
	const query = url ? `?${new URLSearchParams({ url }).toString()}` : "";
	await open(`arx://little${query}`, bundleID());
}

/** A typed page as an http(s) address: "example.com" becomes "https://example.com". */
export function webAddress(text: string): string | undefined {
	const trimmed = text.trim();
	if (!trimmed || /\s/.test(trimmed)) return undefined;
	const candidate = /^[a-z][a-z0-9+.-]*:/i.test(trimmed) ? trimmed : `https://${trimmed}`;
	try {
		const url = new URL(candidate);
		return url.protocol === "http:" || url.protocol === "https:" ? url.toString() : undefined;
	} catch {
		return undefined;
	}
}

/** A short "3 h ago" for a moment. */
export function relative(date: Date): string {
	const seconds = Math.max(0, (Date.now() - date.getTime()) / 1000);
	if (seconds < 60) return "now";
	if (seconds < 3600) return `${Math.floor(seconds / 60)} min ago`;
	if (seconds < 86_400) return `${Math.floor(seconds / 3600)} h ago`;
	if (seconds < 7 * 86_400) return `${Math.floor(seconds / 86_400)} d ago`;
	return date.toLocaleDateString();
}

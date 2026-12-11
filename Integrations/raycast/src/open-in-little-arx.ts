import { Clipboard, getSelectedText, LaunchProps, showHUD } from "@raycast/api";
import { openLittleArx, webAddress } from "./arx";
import { attempt } from "./components";

/** The typed page, else the selected text, else the clipboard's address. */
export default async function OpenInLittleArx(props: LaunchProps<{ arguments: Arguments.OpenInLittleArx }>) {
	const typed = (props.arguments.url || props.fallbackText || "").trim();
	const url = typed ? webAddress(typed) : ((await selectedAddress()) ?? webAddress((await Clipboard.readText()) ?? ""));
	if (!url) {
		await showHUD(typed ? "Arx opens only web pages" : "No page to open: type one, select one or copy one");
		return;
	}
	await attempt("Couldn't open Little Arx", () => openLittleArx(url));
}

async function selectedAddress(): Promise<string | undefined> {
	try {
		return webAddress(await getSelectedText());
	} catch {
		return undefined;
	}
}

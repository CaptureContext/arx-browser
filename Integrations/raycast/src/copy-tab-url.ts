import { Clipboard, showHUD } from "@raycast/api";
import { frontTab } from "./arx";
import { attempt } from "./components";

export default async function CopyTabURL() {
	await attempt("Couldn't copy the address", async () => {
		const tab = await frontTab();
		if (!tab) {
			await showHUD("No tab in Arx's front window");
			return;
		}
		await Clipboard.copy(tab.url);
		await showHUD(`Copied ${tab.url}`);
	});
}

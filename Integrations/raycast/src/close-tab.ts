import { showHUD } from "@raycast/api";
import { closeTab, frontTab } from "./arx";
import { attempt } from "./components";

export default async function CloseTab() {
	await attempt("Couldn't close the tab", async () => {
		const tab = await frontTab();
		if (!tab) {
			await showHUD("No tab in Arx's front window");
			return;
		}
		if (tab.pinned) {
			await showHUD(tab.space ? "Pinned tabs stay open" : "Favorites stay open");
			return;
		}
		await closeTab(tab.id);
		await showHUD("Closed into the Tab Archive");
	});
}

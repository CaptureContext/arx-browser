import { Action, ActionPanel, Icon, Keyboard, List, showHUD, showToast, Toast } from "@raycast/api";
import { getFavicon } from "@raycast/utils";
import { ArxNotRunningError, ArxTab, closeTab, openLittleArx, showTab } from "./arx";

/** Runs an action, telling the person what failed instead of throwing. */
export async function attempt(failure: string, action: () => Promise<void>): Promise<void> {
	try {
		await action();
	} catch (error) {
		await showToast({ style: Toast.Style.Failure, title: failure, message: message(error) });
	}
}

export function message(error: unknown): string {
	if (error instanceof ArxNotRunningError) return "Open Arx and try again.";
	return error instanceof Error ? error.message : String(error);
}

/** The empty view for a list that couldn't read Arx. */
export function ReadFailure({ error }: { error: Error }) {
	const notRunning = error instanceof ArxNotRunningError;
	return (
		<List.EmptyView
			icon={notRunning ? Icon.AppWindow : Icon.Warning}
			title={notRunning ? "Arx isn't running" : "Couldn't read Arx"}
			description={notRunning ? "Open Arx and try again." : error.message}
		/>
	);
}

export function TabItem({ tab, onClose }: { tab: ArxTab; onClose?: () => void }) {
	return (
		<List.Item
			icon={getFavicon(tab.url, { fallback: Icon.Globe })}
			title={tab.title || tab.url}
			subtitle={tab.url}
			keywords={[tab.url, tab.space, tab.profile]}
			accessories={accessories(tab)}
			actions={
				<ActionPanel>
					<Action
						title="Show in Arx"
						icon={Icon.ArrowRight}
						onAction={() => attempt("Couldn't show the tab", () => showTab(tab.id))}
					/>
					<Action
						title="Open in Little Arx"
						icon={Icon.AppWindow}
						shortcut={{ modifiers: ["cmd"], key: "l" }}
						onAction={() => attempt("Couldn't open Little Arx", () => openLittleArx(tab.url))}
					/>
					<Action.CopyToClipboard title="Copy URL" content={tab.url} shortcut={Keyboard.Shortcut.Common.Copy} />
					<Action.CopyToClipboard
						title="Copy as Markdown Link"
						content={`[${tab.title || tab.url}](${tab.url})`}
						shortcut={Keyboard.Shortcut.Common.Copy}
					/>
					{tab.pinned ? null : (
						<Action
							title="Close Tab"
							icon={Icon.XMarkCircle}
							style={Action.Style.Destructive}
							shortcut={Keyboard.Shortcut.Common.Remove}
							onAction={() =>
								attempt("Couldn't close the tab", async () => {
									await closeTab(tab.id);
									await showHUD("Closed into the Tab Archive");
									onClose?.();
								})
							}
						/>
					)}
				</ActionPanel>
			}
		/>
	);
}

function accessories(tab: ArxTab): List.Item.Accessory[] {
	const items: List.Item.Accessory[] = [];
	if (tab.active) items.push({ icon: Icon.Eye, tooltip: "Shown" });
	if (tab.pinned) items.push({ icon: tab.space ? Icon.Pin : Icon.Star, tooltip: tab.space ? "Pinned" : "Favorite" });
	items.push({ text: tab.space || tab.profile });
	return items;
}

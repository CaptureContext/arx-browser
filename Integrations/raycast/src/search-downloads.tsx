import { Action, ActionPanel, Color, Icon, Keyboard, List } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { existsSync } from "fs";
import { ArxDownload, listDownloads, openInSpace, relative } from "./arx";
import { attempt, ReadFailure } from "./components";

export default function SearchDownloads() {
	const { data, isLoading, error } = usePromise(listDownloads);

	return (
		<List isLoading={isLoading} searchBarPlaceholder="Search downloads by name or address">
			{error ? <ReadFailure error={error} /> : <List.EmptyView icon={Icon.Download} title="Nothing downloaded yet" />}
			{(data ?? []).map((download) => (
				<DownloadItem key={download.id} download={download} />
			))}
		</List>
	);
}

function DownloadItem({ download }: { download: ArxDownload }) {
	const exists = download.path !== "" && download.status === "complete" && existsSync(download.path);
	return (
		<List.Item
			icon={exists ? { fileIcon: download.path } : Icon.Document}
			title={download.name}
			subtitle={download.url}
			keywords={[download.url, download.profile]}
			quickLook={exists ? { path: download.path, name: download.name } : undefined}
			accessories={[
				...(download.status === "complete" ? [] : [{ tag: { value: download.status, color: Color.Orange } }]),
				{ text: relative(download.started), tooltip: download.started.toLocaleString() },
			]}
			actions={
				<ActionPanel>
					{exists ? (
						<ActionPanel.Section>
							<Action.Open title="Open" target={download.path} />
							<Action.ShowInFinder path={download.path} />
							<Action.ToggleQuickLook shortcut={Keyboard.Shortcut.Common.ToggleQuickLook} />
							<Action.CopyToClipboard title="Copy File" content={{ file: download.path }} />
						</ActionPanel.Section>
					) : null}
					{download.url ? (
						<Action
							title="Open Download Page in Arx"
							icon={Icon.Globe}
							shortcut={Keyboard.Shortcut.Common.Open}
							onAction={() => attempt("Couldn't open the page", () => openInSpace(download.url))}
						/>
					) : null}
					{download.url ? (
						<Action.CopyToClipboard
							title="Copy Download URL"
							content={download.url}
							shortcut={Keyboard.Shortcut.Common.Copy}
						/>
					) : null}
					{download.path ? <Action.CopyToClipboard title="Copy Path" content={download.path} /> : null}
				</ActionPanel>
			}
		/>
	);
}

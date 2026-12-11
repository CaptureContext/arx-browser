import { Action, ActionPanel, Icon, Keyboard, List } from "@raycast/api";
import { getFavicon, usePromise } from "@raycast/utils";
import { useState } from "react";
import { listHistory, openInProfile, relative } from "./arx";
import { attempt, ReadFailure } from "./components";

const allProfiles = "";

export default function SearchHistory() {
	const { data, isLoading, error } = usePromise(listHistory);
	const [profile, setProfile] = useState(allProfiles);
	const items = data ?? [];
	const profiles = [...new Set(items.map((item) => item.profile))];
	const shown = profile === allProfiles ? items : items.filter((item) => item.profile === profile);

	return (
		<List
			isLoading={isLoading}
			searchBarPlaceholder="Search history by title or address"
			searchBarAccessory={
				profiles.length > 1 ? (
					<List.Dropdown tooltip="Profile" onChange={setProfile}>
						<List.Dropdown.Item title="All Profiles" value={allProfiles} />
						{profiles.map((name) => (
							<List.Dropdown.Item key={name} title={name} value={name} />
						))}
					</List.Dropdown>
				) : undefined
			}
		>
			{error ? <ReadFailure error={error} /> : <List.EmptyView icon={Icon.Clock} title="No history yet" />}
			{shown.map((item) => (
				<List.Item
					key={`${item.profileID}-${item.id}`}
					icon={getFavicon(item.url, { fallback: Icon.Globe })}
					title={item.title || item.url}
					subtitle={item.url}
					keywords={[item.url, item.profile]}
					accessories={[
						...(profiles.length > 1 ? [{ text: item.profile, tooltip: "Profile" }] : []),
						{ text: relative(item.lastVisited), tooltip: item.lastVisited.toLocaleString() },
					]}
					actions={
						<ActionPanel>
							<Action
								title="Open in Arx"
								icon={Icon.ArrowRight}
								onAction={() => attempt("Couldn't open the page", () => openInProfile(item.url, item.profileID))}
							/>
							<Action.CopyToClipboard title="Copy URL" content={item.url} shortcut={Keyboard.Shortcut.Common.Copy} />
							<Action.CopyToClipboard
								title="Copy as Markdown Link"
								content={`[${item.title || item.url}](${item.url})`}
								shortcut={Keyboard.Shortcut.Common.Copy}
							/>
						</ActionPanel>
					}
				/>
			))}
		</List>
	);
}

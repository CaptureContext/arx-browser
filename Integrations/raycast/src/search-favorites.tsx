import { List } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { ArxTab, listTabs } from "./arx";
import { ReadFailure, TabItem } from "./components";

/** Favorites first, then each space's pinned tabs. */
export default function SearchFavorites() {
	const { data, isLoading, error } = usePromise(async () => (await listTabs()).filter((tab) => tab.pinned));
	const tabs = data ?? [];
	const favorites = tabs.filter((tab) => !tab.space);
	const spaces = groups(tabs.filter((tab) => tab.space));

	return (
		<List isLoading={isLoading} searchBarPlaceholder="Search Favorites and pinned tabs">
			{error ? <ReadFailure error={error} /> : <List.EmptyView title="No Favorites or pinned tabs" />}
			<List.Section title="Favorites">
				{favorites.map((tab) => (
					<TabItem key={tab.id} tab={tab} />
				))}
			</List.Section>
			{spaces.map(([space, spaceTabs]) => (
				<List.Section key={space} title={space}>
					{spaceTabs.map((tab) => (
						<TabItem key={tab.id} tab={tab} />
					))}
				</List.Section>
			))}
		</List>
	);
}

function groups(tabs: ArxTab[]): [string, ArxTab[]][] {
	const bySpace = new Map<string, ArxTab[]>();
	for (const tab of tabs) bySpace.set(tab.space, [...(bySpace.get(tab.space) ?? []), tab]);
	return [...bySpace.entries()];
}

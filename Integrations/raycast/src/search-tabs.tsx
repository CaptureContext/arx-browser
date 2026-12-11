import { List } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { listTabs } from "./arx";
import { ReadFailure, TabItem } from "./components";

export default function SearchTabs() {
	const { data: tabs, isLoading, error, revalidate } = usePromise(listTabs);

	return (
		<List isLoading={isLoading} searchBarPlaceholder="Search Arx tabs by title or address">
			{error ? <ReadFailure error={error} /> : <List.EmptyView title="No tabs open" />}
			{(tabs ?? []).map((tab) => (
				<TabItem key={tab.id} tab={tab} onClose={revalidate} />
			))}
		</List>
	);
}

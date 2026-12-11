import { Action, ActionPanel, Icon, List } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { listSpaces, switchSpace } from "./arx";
import { attempt, ReadFailure } from "./components";

export default function SearchSpaces() {
	const { data: spaces, isLoading, error } = usePromise(listSpaces);

	return (
		<List isLoading={isLoading} searchBarPlaceholder="Search Arx spaces">
			{error ? <ReadFailure error={error} /> : <List.EmptyView title="No spaces" />}
			{(spaces ?? []).map((space) => (
				<List.Item
					key={space.id}
					icon={Icon.Window}
					title={space.name}
					keywords={[space.profile]}
					accessories={[{ text: space.profile, tooltip: "Profile" }]}
					actions={
						<ActionPanel>
							<Action
								title="Switch to Space"
								icon={Icon.ArrowRight}
								onAction={() => attempt("Couldn't switch space", () => switchSpace(space.id))}
							/>
							<Action.CopyToClipboard title="Copy Name" content={space.name} />
						</ActionPanel>
					}
				/>
			))}
		</List>
	);
}

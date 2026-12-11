import { LaunchProps, showHUD } from "@raycast/api";
import { openLittleArx, webAddress } from "./arx";
import { attempt } from "./components";

export default async function NewLittleArx(props: LaunchProps<{ arguments: Arguments.NewLittleArx }>) {
	const typed = props.arguments.url ?? "";
	const url = webAddress(typed);
	if (typed.trim() && !url) {
		await showHUD("Arx opens only web pages");
		return;
	}
	await attempt("Couldn't open Little Arx", () => openLittleArx(url));
}

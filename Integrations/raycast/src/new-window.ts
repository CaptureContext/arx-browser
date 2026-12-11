import { closeMainWindow } from "@raycast/api";
import { newWindow } from "./arx";
import { attempt } from "./components";

export default async function NewWindow() {
	await closeMainWindow();
	await attempt("Couldn't open a window", () => newWindow({ private: false }));
}

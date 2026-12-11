import { closeMainWindow } from "@raycast/api";
import { newWindow } from "./arx";
import { attempt } from "./components";

export default async function NewPrivateWindow() {
	await closeMainWindow();
	await attempt("Couldn't open a private window", () => newWindow({ private: true }));
}

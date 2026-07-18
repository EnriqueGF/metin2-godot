extends RefCounted

const CLIENT := "client"
const SERVER := "server"
const VALID_ROLES := [CLIENT, SERVER]


static func detect(user_args: PackedStringArray, display_server_name: String) -> String:
	var selected := ""
	for argument in user_args:
		if argument == "--server":
			selected = SERVER
		elif argument.begins_with("--role="):
			selected = argument.trim_prefix("--role=").strip_edges().to_lower()

	if not selected.is_empty():
		return selected if selected in VALID_ROLES else ""
	return SERVER if display_server_name.to_lower() == "headless" else CLIENT

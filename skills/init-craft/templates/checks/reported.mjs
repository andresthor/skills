// Exit 0 when the session sent a SendMessage (to argv[3], if given) after the last prompt it received; else 1.
// A prompt is a turn from a person or another session; tool results, task notifications, hook feedback
// and compaction summaries don't count.
import { readFileSync } from "node:fs";

const [, , transcriptPath, to = ""] = process.argv;

const isPrompt = (entry) => {
	if (entry.type !== "user") return false;
	// Newer transcripts say who spoke: a person, or another session through SendMessage (stored as meta)
	const kind = entry.origin?.kind;
	if (kind) return kind === "human" || kind === "peer";
	if (entry.isMeta || entry.isCompactSummary) return false;
	const content = entry.message?.content;
	const text =
		typeof content === "string"
			? content
			: Array.isArray(content)
				? content
						.filter((part) => part?.type === "text")
						.map((part) => part.text)
						.join("")
				: "";
	const start = text.trimStart();
	// Older transcripts: what the harness, a slash command or a shell line wrote isn't someone waiting
	const notAsked = [
		"<task-notification>",
		"Stop hook feedback:",
		"<command-name>",
		"<local-command-",
		"<bash-",
		"[Request interrupted",
	];
	return (
		text.length > 0 && !notAsked.some((prefix) => start.startsWith(prefix))
	);
};

const isReport = (entry) =>
	entry.type === "assistant" &&
	Array.isArray(entry.message?.content) &&
	entry.message.content.some(
		(part) =>
			part?.type === "tool_use" &&
			part.name === "SendMessage" &&
			(!to || part.input?.to === to),
	);

let reported = true;
for (const line of readFileSync(transcriptPath, "utf8").split("\n")) {
	let entry;
	try {
		entry = JSON.parse(line);
	} catch {
		continue;
	}
	if (isPrompt(entry)) reported = false;
	else if (isReport(entry)) reported = true;
}
process.exit(reported ? 0 : 1);

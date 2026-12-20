// Exit 0 when the session sent a SendMessage (to argv[3], if given) after the last prompt it received.
// Otherwise exit 2 while a background task it started (a shell, an agent, a Monitor) hasn't finished, else 1.
// A prompt is a turn from a person or another session; tool results, task notifications, hook feedback
// and compaction summaries don't count.
import { readFileSync } from "node:fs";

const [, , transcriptPath, to = ""] = process.argv;

const isPrompt = (entry) => {
	if (entry.type !== "user") return false;
	// Newer transcripts say who spoke: a person, or another session through SendMessage (stored as meta)
	const kind = entry.origin?.kind;
	// A subagent's hand-back is its result coming in, not someone waiting on a report
	if (kind) return kind === "human" || (kind === "peer" && !entry.origin.handback);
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

const textOf = (content) =>
	typeof content === "string"
		? content
		: Array.isArray(content)
			? content
					.map((part) =>
						part?.type === "text"
							? part.text
							: part?.type === "tool_result"
								? textOf(part.content)
								: "",
					)
					.join("\n")
			: "";

// What the harness says when a task starts in the background, and when it ends
const started = [
	/Command running in background with ID: (\w+)/g,
	/moved to the background \(ID: (\w+)\)/g,
	/Monitor started \(task (\w+)/g,
	/Async agent launched[\s\S]*?agentId: (\w+)/g,
];
// Matched on the raw line: an end arrives as a prompt, a queued command, an attachment or a hand-back
const ended = [
	/<task-id>(\w+)<\/task-id>(?:(?!<\/task-notification>)[\s\S])*?<status>\w+<\/status>/g,
	/<task-id>(\w+)<\/task-id>(?:(?!<\/task-notification>)[\s\S])*?<event>\[Monitor expired/g,
	/Successfully stopped task: (\w+)/g,
	/"senderTaskId":"(\w+)"/g,
];
// A task with no end in the transcript after this long is taken as lost, not running
const staleMs = 6 * 60 * 60 * 1000;

let reported = true;
const running = new Map();
let last = 0;
for (const line of readFileSync(transcriptPath, "utf8").split("\n")) {
	let entry;
	try {
		entry = JSON.parse(line);
	} catch {
		continue;
	}
	if (isPrompt(entry)) reported = false;
	else if (isReport(entry)) reported = true;
	if (entry.type === "assistant") continue;
	const at = Date.parse(entry.timestamp) || last;
	last = Math.max(last, at);
	if (entry.type === "user")
		for (const re of started)
			for (const m of textOf(entry.message?.content).matchAll(re))
				running.set(m[1], at);
	for (const re of ended)
		for (const m of line.matchAll(re)) running.delete(m[1]);
}
const busy = [...running.values()].some((at) => last - at < staleMs);
process.exit(reported ? 0 : busy ? 2 : 1);

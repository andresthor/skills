// Exit 0 when the session sent a SendMessage (to argv[3], if given) after the last prompt it received; else 1.
// A prompt is a user turn with text: tool results, meta lines, task notifications and hook feedback don't count.
import { readFileSync } from "node:fs";

const [, , transcriptPath, to = ""] = process.argv;

const isPrompt = (entry) => {
  if (entry.type !== "user" || entry.isMeta) return false;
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
  // A hook sending the agent back is stored as a user turn, but nobody is waiting on a reply to it.
  return (
    text.length > 0 &&
    !start.startsWith("<task-notification>") &&
    !start.startsWith("Stop hook feedback:")
  );
};

const isReport = (entry) =>
  entry.type === "assistant" &&
  Array.isArray(entry.message?.content) &&
  entry.message.content.some(
    (part) =>
      part?.type === "tool_use" && part.name === "SendMessage" && (!to || part.input?.to === to),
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

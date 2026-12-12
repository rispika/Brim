import { run } from "./brim";

export default async function command(input: { arguments: { time: string; target?: string } }) {
  await run(input.arguments.time === "cancel"
    ? ["ready-by", "cancel"]
    : ["ready-by", input.arguments.time, input.arguments.target || "100"]);
}

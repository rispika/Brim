import { run } from "./brim";

export default async function command(input: { arguments: { percent: string } }) {
  await run(["limit", input.arguments.percent]);
}

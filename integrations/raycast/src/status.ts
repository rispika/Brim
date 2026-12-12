import { run } from "./brim";

export default async function command() {
  await run(["status", "--json"]);
}

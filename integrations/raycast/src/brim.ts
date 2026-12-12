import { getPreferenceValues, showHUD } from "@raycast/api";
import { execFile } from "node:child_process";
import { promisify } from "node:util";

export async function run(args: string[]) {
  try {
    const { binary } = getPreferenceValues<{ binary: string }>();
    if (!binary.startsWith("/")) throw Error("Set an absolute Brim path");
    const { stdout } = await promisify(execFile)(binary, args, { timeout: 10000 });
    if (args[0] === "status") {
      const { battery, configuration } = JSON.parse(stdout);
      await showHUD(`Brim · ${battery.currentChargePercent}% · ${battery.state} · ${configuration.upperLimitPercent}%`);
    } else {
      await showHUD(stdout.trim() || "Brim ✓");
    }
  } catch (error) {
    await showHUD(error instanceof Error ? error.message.slice(0, 180) : "Brim unavailable");
  }
}

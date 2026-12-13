import { getPreferenceValues, showHUD } from "@raycast/api";
import { execFile } from "node:child_process";
import { promisify } from "node:util";

export async function run(args: string[]) {
  try {
    const binary = getPreferenceValues<{ binary?: string }>().binary?.trim() || "/Applications/Brim.app/Contents/Helpers/brim-daemon";
    if (!binary.startsWith("/")) throw Error("Set an absolute Brim path");
    const { stdout } = await promisify(execFile)(binary, args, { timeout: 10000 });
    if (args[0] === "status") {
      const { battery, configuration } = JSON.parse(stdout);
      await showHUD(`Brim · ${battery.currentChargePercent}% · ${battery.state} · ${configuration.upperLimitPercent}%`);
    } else {
      await showHUD(stdout.trim() || "Brim ✓");
    }
  } catch (error) {
    const failure = error as { code?: string; stderr?: string; message?: string };
    if (failure?.code === "ENOENT") {
      await showHUD("Install Brim in Applications or set the Brim binary path in Raycast preferences.");
      return;
    }
    await showHUD(failure?.stderr?.trim() || failure?.message || "Brim unavailable");
  }
}

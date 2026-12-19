import * as legacy from "./legacy-handler";
import * as upgraded from "./contract-handler";
import { runCompatibleRoute } from "@/lib/compatibility/contract";

export async function POST(...args: Parameters<typeof upgraded.POST>) {
  return runCompatibleRoute(legacy.POST, upgraded.POST, args);
}

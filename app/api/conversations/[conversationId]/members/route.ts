import * as legacy from "./legacy-handler";
import * as upgraded from "./contract-handler";
import { runCompatibleRoute } from "@/lib/compatibility/contract";

export async function GET(...args: Parameters<typeof upgraded.GET>) {
  return runCompatibleRoute(legacy.GET, upgraded.GET, args);
}

export async function POST(...args: Parameters<typeof upgraded.POST>) {
  return runCompatibleRoute(legacy.POST, upgraded.POST, args);
}

export async function PATCH(...args: Parameters<typeof upgraded.PATCH>) {
  return runCompatibleRoute(legacy.PATCH, upgraded.PATCH, args);
}

export async function DELETE(...args: Parameters<typeof upgraded.DELETE>) {
  return runCompatibleRoute(legacy.DELETE, upgraded.DELETE, args);
}

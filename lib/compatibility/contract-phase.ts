export type ContractPhase = "legacy" | "v1" | "transition";

export function parseContractPhase(value: unknown): ContractPhase {
  if (value === "legacy" || value === "v1") return value;
  // Unknown, unavailable, malformed and partially migrated contracts must
  // never be interpreted as permission to use a legacy write handler.
  return "transition";
}

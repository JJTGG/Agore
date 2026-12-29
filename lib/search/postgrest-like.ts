export type LikeMatch = "contains" | "prefix";

/**
 * Escape a value for PostgREST's quoted filter grammar and SQL LIKE pattern.
 * Quoting prevents commas/parentheses in user input from becoming filter
 * operators; escaping LIKE metacharacters keeps them literal.
 */
export function postgrestLikePattern(
  value: string,
  match: LikeMatch = "contains",
) {
  const escaped = value.replace(/[\\%_"]/g, (character) => `\\${character}`);
  const pattern =
    match === "prefix"
      ? `${escaped}%`
      : `%${escaped}%`;

  return `"${pattern}"`;
}

/** Escape LIKE wildcards for values passed directly to Supabase filter methods. */
export function escapeLikePattern(value: string) {
  return value.replace(/[\\%_]/g, (character) => `\\${character}`);
}

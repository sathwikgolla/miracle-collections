// Browsers treat backslashes as slashes and strip some control characters
// when parsing URLs. Reject these before passing a return path to the router.
export function safeNextPath(raw: unknown): string {
  if (typeof raw !== "string" || !raw.startsWith("/") || raw.startsWith("//") ||
      /[\\\u0000-\u001f\u007f]/.test(raw)) return "/";
  return raw;
}

/** A failure whose message is written for the user. */
export class MunshiError extends Error {}

export const messageOf = (e: unknown): string => (e instanceof Error ? e.message : String(e))

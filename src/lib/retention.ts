/**
 * A poll's last month before the nightly purge deletes it (six months from
 * creation; see `poll_retention_window`). `RetentionNote` turns into a
 * warning naming *Duplicate* then, so *Manage poll* offers Duplicate then
 * whatever else it offers.
 */

/** How long before deletion the poll's creator is warned. */
const WARN_WITHIN_DAYS = 30

const DAY_MS = 24 * 60 * 60 * 1000

/** Whole days until the poll is deleted, or null with no real date to go by. */
export function daysUntilDeleted(expiresAt: string | null | undefined): number | null {
  if (!expiresAt) return null
  const when = new Date(expiresAt).getTime()
  if (Number.isNaN(when)) return null
  return Math.ceil((when - Date.now()) / DAY_MS)
}

/** Whether the poll is in its last month. */
export function expiresSoon(expiresAt: string | null | undefined): boolean {
  const days = daysUntilDeleted(expiresAt)
  return days !== null && days <= WARN_WITHIN_DAYS
}

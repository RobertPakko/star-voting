import { supabase } from './supabase'
import type { PollListItem } from './types'

/** Polls to a page of the list; `list_polls` is always asked for this many. */
export const PAGE_SIZE = 10

/**
 * The poll list as it was last drawn, so that it is drawn at once rather than
 * as a skeleton.
 *
 * **A return draws it as it was left** — the page it was on, its rows, and how
 * far it was scrolled — with the heading of the poll being left flying back
 * onto its card (lib/headingFlight.ts). A return is the page's own back
 * control, or the browser's back button.
 *
 * **Any other arrival draws page one** as it was last read, from the top,
 * which is what somebody asking for the list from elsewhere expects. So page
 * one is kept here too (`first`) while the reader is on another page.
 *
 * Either way it is a first frame, not an answer: the list still subscribes and
 * reads exactly as it always has, says so while it does (the spinner in its
 * row), and that read replaces these rows within moments, any poll that has
 * arrived since sliding in (PollCards). A list is a live page anyway, so what
 * is kept here is never trusted for longer than that.
 *
 * In memory, and so for the life of the tab: nothing about another reader's
 * list may outlive the session that read it, which is also why it is filed
 * against the account.
 */
type ListRows = {
  polls: PollListItem[]
  total: number
  removedCount: number
}

type ListSnapshot = ListRows & {
  userId: string
  page: number
  scrollY: number
  /** Page one, when `page` is another. */
  first: ListRows | null
}

let snapshot: ListSnapshot | null = null

export function readListSnapshot(userId: string | undefined): ListSnapshot | null {
  return userId && snapshot?.userId === userId ? snapshot : null
}

/** Page one as it was last read, for an arrival that is not a return. */
export function readFirstPage(userId: string | undefined): ListRows | null {
  const held = readListSnapshot(userId)
  if (!held) return null
  if (held.page !== 1) return held.first
  const { polls, total, removedCount } = held
  return { polls, total, removedCount }
}

export function writeListSnapshot(next: Omit<ListSnapshot, 'scrollY' | 'first'>) {
  const same = snapshot?.userId === next.userId
  snapshot = {
    ...next,
    scrollY: same ? snapshot!.scrollY : 0,
    first: next.page === 1 ? null : same ? readFirstPage(next.userId) : null,
  }
}

/**
 * Makes sure the way back from a poll has a list to land on: when nothing is
 * kept, or what is kept is the first page and this poll is not on it (one
 * made since, or reached by its link), page one is read now, in the
 * background, while the reader is on the poll. Without it the heading has no
 * card to fly back to, and the list arrives as a skeleton. The new copy starts
 * at the top, where a poll missing from the old one will be.
 */
export async function keepListFor(userId: string, pollId: string) {
  const held = readListSnapshot(userId)
  if (held && (held.page !== 1 || held.polls.some((poll) => poll.id === pollId))) return
  const { data, error } = await supabase.rpc('list_polls', {
    p_limit: PAGE_SIZE,
    p_offset: 0,
    p_removed: false,
  })
  const rows = (data as PollListItem[] | null) ?? []
  // Somebody else's list by now, or nothing worth keeping.
  if (error || rows.length === 0 || readListSnapshot(userId) !== held) return
  snapshot = {
    userId,
    polls: rows,
    total: rows[0].total_count,
    removedCount: rows[0].removed_count,
    page: 1,
    scrollY: 0,
    first: null,
  }
}

/** How far down the list was, written as the reader leaves it. */
export function writeListScroll(userId: string, scrollY: number) {
  if (snapshot?.userId === userId) snapshot = { ...snapshot, scrollY }
}

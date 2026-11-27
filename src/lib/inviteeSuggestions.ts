import { useEffect, useState } from 'react'
import { supabase } from './supabase'
import { parseAnswer, recentInviteesSchema } from './rpcSchemas'
import type { RecentInvitee } from './types'

/**
 * Where the create form's invite list gets its suggestions: the addresses
 * this account has invited before, and the device's contacts.
 *
 * **Past invitees come from the database** (`recent_invitees`), so they follow
 * the account across devices. They are read once when the form mounts, and
 * only for an account with an address (an anonymous one cannot invite). A read
 * that fails just leaves the field without suggestions; nothing on the form
 * depends on them.
 *
 * Both sources also carry names, which `VoterNamesModal` starts from.
 */
export function useRecentInvitees(enabled: boolean): RecentInvitee[] {
  const [invitees, setInvitees] = useState<RecentInvitee[]>([])

  useEffect(() => {
    if (!enabled) return
    let live = true
    void supabase.rpc('recent_invitees').then(({ data, error }) => {
      if (!live || error) return
      const parsed = parseAnswer(recentInviteesSchema, 'recent_invitees', data)
      if (parsed.value) setInvitees(parsed.value)
    })
    return () => {
      live = false
    }
  }, [enabled])

  return invitees
}

/**
 * The Contact Picker API, where the browser has one (Chrome on Android, at
 * the time of writing). It is not in TypeScript's DOM library, hence the
 * shapes here.
 */
interface ContactInfo {
  email?: string[]
  name?: string[]
}
interface ContactsManager {
  getProperties(): Promise<string[]>
  select(properties: string[], options?: { multiple?: boolean }): Promise<ContactInfo[]>
}

function contactsManager(): ContactsManager | null {
  if (typeof navigator === 'undefined' || typeof window === 'undefined') return null
  if (!('ContactsManager' in window)) return null
  return (navigator as Navigator & { contacts?: ContactsManager }).contacts ?? null
}

/** Whether this device can offer its contacts at all. */
export const canPickContacts = contactsManager() !== null

/**
 * Asks the device for contacts, letting the reader choose several, and
 * answers each chosen contact's first address with their name. A contact with
 * no address is skipped. Cancelling, or a browser that refuses, answers
 * nothing.
 */
export async function pickContacts(): Promise<RecentInvitee[]> {
  const contacts = contactsManager()
  if (!contacts) return []
  try {
    const chosen = await contacts.select(['email', 'name'], { multiple: true })
    const picked: RecentInvitee[] = []
    for (const contact of chosen) {
      const email = contact.email
        ?.find((e) => e.trim())
        ?.trim()
        .toLowerCase()
      if (!email) continue
      picked.push({ email, name: contact.name?.find((n) => n.trim())?.trim() || null })
    }
    return picked
  } catch {
    return []
  }
}

/**
 * The names to start `VoterNamesModal` from: what is already typed stands,
 * and an empty box takes the name that address last went by.
 */
export function withKnownNames(
  names: Record<string, string>,
  emails: string[],
  known: Map<string, string>,
): Record<string, string> {
  let next = names
  for (const email of emails) {
    if (names[email]?.trim()) continue
    const name = known.get(email)
    if (!name) continue
    if (next === names) next = { ...names }
    next[email] = name
  }
  return next
}

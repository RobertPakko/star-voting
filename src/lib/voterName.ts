import { useCallback, useEffect, useRef, useState, type RefObject } from 'react'

/**
 * The name last typed into this browser's name box, offered back on the next
 * ballot.
 *
 * An open poll's ballots are identified by a `voter_key` minted per question
 * precisely so one browser's ballots cannot be joined to each other, so
 * nothing on the server knows that the person answering question 2 answered
 * question 1 — and nothing on the server should. The continuity lives here
 * instead, in the one place entitled to it. Nothing new is sent anywhere: the
 * name still reaches the server only when a ballot is submitted, and only for
 * the question it was submitted to.
 *
 * **Stored per browser, not per poll.** A name is not a per-poll secret; it is
 * what this person is called. Somebody answering under a pseudonym overwrites
 * it by typing a different one.
 *
 * **Written as it is typed, not when a ballot goes in.** A name typed and not
 * yet sent used to be lost to a refresh, while the half-filled ballot under it
 * came back (lib/ballotDraft.ts). Remembering it only on a successful submit
 * kept a refused name from being offered back, but the only name the server
 * refuses is a blank one, and a blank box is never remembered: emptying the
 * box forgets the name rather than leaving its last letter behind.
 *
 * It is only ever a suggestion — every field starts filled in and stays
 * editable — and a poll that hides its respondents shows no field at all:
 * `open_poll_submit` discards the name on such a poll whatever the client
 * sends, so a remembered name cannot leak onto an anonymous ballot. (A
 * sequential poll that hides names does send it, unasked, to find the
 * ballot's weight from earlier polls; it is discarded all the same.)
 *
 * **An invite poll that names its voters starts from the poll's own name for
 * the reader** (`seed`): the one its creator gave them, or the one they gave
 * themselves. That is not remembered, since it is the creator's word for them
 * rather than theirs; what they type over it is.
 */

const STORAGE_KEY = 'star-voting:voter-name'

/** The remembered name, or '' when there is none and for a browser with no storage. */
export function rememberedVoterName(): string {
  try {
    return localStorage.getItem(STORAGE_KEY) ?? ''
  } catch {
    // Private browsing, or storage disabled. The field simply starts empty.
    return ''
  }
}

/** Remembers what is in the box; an empty box forgets it. */
function rememberVoterName(name: string): void {
  const trimmed = name.trim()
  try {
    if (trimmed) localStorage.setItem(STORAGE_KEY, trimmed)
    else localStorage.removeItem(STORAGE_KEY)
  } catch {
    // Nothing to do and nothing lost: the next ballot starts empty, which is
    // where this browser was anyway.
  }
}

/**
 * The box an open poll asks a voter's name in, and the one copy of what is
 * typed into it.
 *
 * A share link carries no account, so a poll that shows who has responded has
 * to ask — on the ballot, and on the card the option list is confirmed from.
 * `VoterNameField` is that field, once; this is what it draws from.
 *
 * **The state lives above the card, in the page**, because crossing between
 * two questions unmounts the card: held in there, a name typed but not yet
 * sent went with the crossing and the box blinked out with it. The page stays
 * mounted, and the stand-in a crossing puts up draws this same node, so
 * nothing about the field moves.
 */
export type VoterName = {
  /** What is in the box, and what the field draws. */
  value: string
  /** What it is worth sending: the same, trimmed. */
  trimmed: string
  /** What is wrong with it, marked on the box rather than beside a button. */
  error: string | null
  /** The box itself, for the focus and blur below. */
  ref: RefObject<HTMLInputElement | null>
  /** Somebody typed; a complaint about what was there stops applying. */
  onChange: (value: string) => void
  /**
   * The one thing to be happy about before a ballot or a confirmation is
   * sent. False, with the complaint on the box and the cursor in it, when
   * there is no name to send. The wording is the caller's because only the
   * card knows what it is about to do with it.
   *
   * `among`, where the poll takes only the names it lists (weighted voters),
   * also refuses a name that is not one of them, ignoring case, with its own
   * complaint.
   */
  check: (complaint: string, among?: { names: string[]; complaint: string }) => boolean
  /**
   * Puts a name in the box without remembering it: the name an invite poll
   * already holds for this reader. Stable across renders.
   */
  seed: (value: string) => void
  /**
   * Drop focus. Dismissing the on-screen keyboard on a phone does not blur
   * the field it belongs to, so focus never leaves this box on its own and
   * every star a voter then taps pops the keyboard back up over the ballot.
   */
  blur: () => void
}

/**
 * The name, held for as long as the page is on screen.
 *
 * `question` is the address being read. It is not what the name belongs to —
 * that is the browser — but a *complaint* about the name belongs to the card
 * it was made on, so crossing to another question clears it and leaves what
 * was typed alone.
 */
export function useVoterName(question: string | undefined): VoterName {
  // Offered rather than imposed: the name this browser last voted or
  // confirmed under, editable like any other, and blank for a browser that
  // has not. See lib/voterName.ts for why the browser is the one place
  // entitled to carry it from one question to the next.
  const [value, setValue] = useState(rememberedVoterName)
  const [error, setError] = useState<string | null>(null)
  const ref = useRef<HTMLInputElement>(null)

  useEffect(() => setError(null), [question])
  const seed = useCallback((next: string) => setValue(next), [])

  return {
    value,
    trimmed: value.trim(),
    error,
    ref,
    onChange(next) {
      setValue(next)
      setError(null)
      rememberVoterName(next)
    },
    seed,
    check(complaint, among) {
      setError(null)
      const name = value.trim()
      const listed = !among || among.names.some((n) => n.toLowerCase() === name.toLowerCase())
      if (name && listed) return true
      setError(name && among ? among.complaint : complaint)
      ref.current?.focus()
      return false
    },
    blur() {
      ref.current?.blur()
    },
  }
}

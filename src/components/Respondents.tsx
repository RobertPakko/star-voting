import { useEffect, useState } from 'react'
import {
  Badge,
  Button,
  Card,
  CloseButton,
  Group,
  NumberInput,
  Stack,
  Text,
  TextInput,
  VisuallyHidden,
} from '@mantine/core'
import { UserPlusIcon } from '@phosphor-icons/react'
import { notifications } from '@mantine/notifications'
import { supabase } from '../lib/supabase'
import { badgeColor, outlineInk } from '../lib/badgeColors'
import { useArrivals } from '../lib/useArrivals'
import arrival from './badgeArrival.module.css'
import { VOTER_NAME_MAX, WEIGHT_MAX } from '../lib/limits'
import { weightError } from '../lib/pollForm'
import type { Invitee, PollStatus } from '../lib/types'
import { typedBadge } from '../lib/badgeText'

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/

/**
 * Who has responded to an invite-mode poll, in whichever shape the poll
 * allows: the invite list, or the count on its own.
 *
 * Who sees the list is decided in the database (poll_invitees): every
 * participant when the poll shows respondents, the creator alone otherwise;
 * and in that case has_voted comes back null, so the creator keeps the
 * address list they need to manage invites without the roster of who voted.
 *
 * This card answers *who*, and only that. **How many is not here**: the
 * count badge in the poll's header says it once, on every screen the poll
 * appears on, and a card restating it directly underneath is the same fact
 * arriving twice looking like two.
 *
 * **What "who" means depends on where the poll has got to.** While it is still
 * collecting its options nobody can vote, so a column of *Pending* would be
 * answering a question the poll is not asking; the badge says who is done
 * *adding* instead, which is the only thing moving at that stage and the thing
 * a creator deciding whether to open the poll actually needs. It is the same
 * disclosure either way — a roster — so it is held back on exactly the same
 * terms, by the same setting, through the same column of `poll_invitees`.
 *
 * So a poll that hides its respondents renders no card at all for anyone but
 * its creator; the header has already said how many voted, and the
 * "Respondents hidden" tag beside it has already said why there are no names
 * under it. The creator still gets the list, because for them it is the
 * invite list they manage rather than a roster of who voted.
 *
 * **The roster is handed in, not fetched here**, for the reason the open
 * poll's view is handed to `OpenPollPanel`: the page owns the poll, and this
 * renders it. `poll_page` brings the roster on the read that opens the page
 * and the live tick brings it again in the same batch as the counts above it,
 * so who has answered and how many have is one read and cannot disagree.
 *
 * Whether the roster is readable is therefore not asked here either.
 * `poll_page` carries one exactly when there is a card to draw, so the page
 * renders this only when it holds one and a reader with no roster gets no card
 * rather than a request expected to fail.
 *
 * **A poll can show its voters by name rather than by address**: the creator
 * gives everybody a name when making it, and an invitee may give themselves
 * another. Then everybody but the creator gets names and no addresses
 * (`poll_invitees` leaves them out), and the creator gets both. A poll is
 * named exactly when its invitees carry names, so somebody added later needs
 * one too.
 *
 * **Each person is a chip, drawn as `NameRoster` draws a name**, and the
 * chip's look is their standing, with no word for it on screen: answered is
 * the light green the share-link roster uses, still owed is an outline (in
 * orange, or the closed grey once nobody can answer), and a poll telling this
 * reader nothing per person draws neutral chips. **Filled against outline is
 * the part that carries it**, not the hue: green and orange are the pair a
 * red-green colour-blind reader cannot tell apart. Each chip also carries its
 * standing as hidden text, for screen readers, and as a hover title. Everyone
 * is on the roster from the start, so it stays alphabetical; a chip changing
 * look is the arrival.
 *
 * The add/remove controls are creator-only: they write, then ask the page to
 * re-read, which is what brings the list back changed.
 *
 * **On a poll that weighs its voters the creator sees each weight**, beside
 * the name, and gives anybody added later one: only listed voters vote, so
 * an invitee without a weight could never vote at all. The weights are the
 * creator's own (`get_poll_voter_weights`), read here rather than carried by
 * `poll_page`, since nobody else is sent them before the ballots are out.
 */
export function Respondents({
  pollId,
  isCreator,
  status,
  invitees,
  onChange,
}: {
  pollId: string
  isCreator: boolean
  status: PollStatus
  /**
   * Everyone in the poll, as the page read them. Never null: the page draws
   * this card only when it holds a roster, so there is no "not yet" for this
   * to be in.
   */
  invitees: Invitee[]
  onChange: () => void
}) {
  const [newEmail, setNewEmail] = useState('')
  const [newName, setNewName] = useState('')
  const [busy, setBusy] = useState(false)
  // Wrong with the address being typed, marked on the box it was typed in.
  // `error` below is for a request that failed, which is about the poll
  // rather than about the field, and stays where it was.
  const [emailError, setEmailError] = useState<string | null>(null)
  const [nameError, setNameError] = useState<string | null>(null)
  const [newWeight, setNewWeight] = useState<number | string>('')
  const [weightProblem, setWeightProblem] = useState<string | null>(null)
  // The creator's weights by address, or null on a poll that weighs nobody.
  const [weights, setWeights] = useState<Map<string, number> | null>(null)
  // Read again when somebody joins or leaves the list.
  const inviteeKey = invitees.map((i) => i.email ?? i.id).join(' ')
  useEffect(() => {
    if (!isCreator) return
    let cancelled = false
    supabase.rpc('get_poll_voter_weights', { p_poll_id: pollId }).then(({ data }) => {
      if (cancelled || !Array.isArray(data)) return
      const rows = data as { voter: string; weight: number }[]
      setWeights(rows.length ? new Map(rows.map((r) => [r.voter.toLowerCase(), r.weight])) : null)
    })
    return () => {
      cancelled = true
    }
  }, [isCreator, pollId, inviteeKey])
  const weighted = weights !== null
  // Names are all or none, so one name says the poll is the named kind.
  const named = invitees.some((i) => i.name !== null)
  // Alphabetical by what is shown, whichever the poll shows; the database
  // sends that order, and this keeps it for a roster carried by `poll_page`.
  const roster = [...invitees].sort((a, b) =>
    labelOf(a).localeCompare(labelOf(b), undefined, { sensitivity: 'base' }),
  )
  const [error, setError] = useState<string | null>(null)

  async function addInvitee() {
    const email = newEmail.trim().toLowerCase()
    const name = newName.trim()
    setError(null)
    setEmailError(null)
    setNameError(null)

    if (!email) {
      setEmailError('Type an email address to invite.')
      return
    }
    if (!EMAIL_RE.test(email)) {
      setEmailError(`"${email}" doesn't look like an email address.`)
      return
    }
    // Addresses are stored lowercased (normalize_invited_email), so this
    // catches the same duplicate the unique index would.
    if (invitees.some((i) => i.email === email)) {
      setEmailError('That person is already invited.')
      return
    }
    if (named && !name) {
      setNameError('This poll shows its voters by name, so give them one.')
      return
    }
    if (named && invitees.some((i) => i.name?.toLowerCase() === name.toLowerCase())) {
      setNameError('Somebody in this poll already has that name.')
      return
    }
    const badWeight = weighted ? weightError(newWeight) : null
    if (badWeight) {
      setWeightProblem(badWeight)
      return
    }

    setBusy(true)
    // Through a function, which adds them to every question of the poll: the
    // invite list is the poll's, whichever question this card is drawn under.
    const { error: insertError } = await supabase.rpc('invite_voter', {
      p_poll_id: pollId,
      p_email: email,
      p_name: named ? name : undefined,
      p_weight: weighted ? Number(newWeight) : undefined,
    })
    setBusy(false)

    if (insertError) {
      setError(insertError.message)
      return
    }
    setNewEmail('')
    setNewName('')
    setNewWeight('')
    notifications.show({ message: `Invited ${named ? name : email}`, color: 'green' })
    // One re-read, the page's. This used to ask for the roster itself and
    // then ask the page to read the poll as well, which was the same list
    // fetched twice for one insert.
    onChange()
  }

  async function removeInvitee(email: string, label: string) {
    setError(null)
    setBusy(true)
    // Off every question, or none: the database refuses the lot if they have
    // voted in any question, including ones this card cannot see.
    const { error: deleteError } = await supabase.rpc('uninvite_voter', {
      p_poll_id: pollId,
      p_email: email,
    })
    setBusy(false)

    if (deleteError) {
      setError(deleteError.message)
      return
    }
    notifications.show({ message: `Removed ${label}`, color: 'green' })
    onChange()
  }

  // Which question the badges are answering. `soliciting` is the poll's own
  // stage rather than this card's idea of one, so the roster and the list
  // above it can never disagree about whether voting has started.
  const collecting = status.soliciting
  // Whether the poll is telling this reader anything per person at all. Read
  // off whichever column is being drawn: a poll that hides its respondents
  // nulls both, and a database that predates has_confirmed sends it undefined,
  // which is the same "nothing to show" and gets the same line underneath.
  //
  // `some` over an empty roster is false, which is not the same fact at all:
  // a poll whose creator has removed every invitee was explaining that it
  // hides who responded, under a card with nobody in it, whatever its
  // respondents setting actually said. Nobody to report on is nothing to
  // explain.
  const showsStatus =
    invitees.length === 0 ||
    invitees.some((i) => (collecting ? i.has_confirmed !== null : i.has_voted !== null))

  // Who has answered this stage's question, so a badge turning to *Voted* or
  // *Confirmed* while the card is read can say so (`badgeArrival.module.css`).
  // Keyed by the stage as well, so opening the poll starts the count again
  // rather than carrying confirmations over as if they were votes.
  const answeredKeys = invitees
    .filter((i) => (collecting ? i.has_confirmed : i.has_voted) === true)
    .map((i) => answerKey(collecting, i))
  const answering = useArrivals(answeredKeys)

  return (
    <Card withBorder>
      <Stack gap="xs">
        {roster.length === 0 ? (
          <Text size="sm" c="dimmed">
            Nobody is invited yet.
          </Text>
        ) : (
          <Group gap="xs">
            {roster.map((invitee) => {
              // Whether this poll says anything about this person at all: the
              // stage decides which column is being drawn, and a poll that
              // hides its respondents nulls it.
              const said = (collecting ? invitee.has_confirmed : invitee.has_voted) !== null
              const mark = said ? standing(collecting, status.is_closed, invitee) : null
              const label = labelOf(invitee)
              // Someone who already voted can't be removed; their ballot is
              // counted and can't be honestly un-counted. On a poll that hides
              // respondents we don't know who that is, so the database
              // refuses and reports why.
              const removable = isCreator && !status.is_closed && invitee.has_voted !== true
              return (
                <Badge
                  key={invitee.id}
                  {...typedBadge}
                  maw="100%"
                  variant={mark === null ? 'default' : mark.answered ? 'light' : 'outline'}
                  color={mark?.color}
                  title={mark?.label}
                  style={mark !== null && !mark.answered ? outlineInk(mark.color) : undefined}
                  className={
                    answering.has(answerKey(collecting, invitee)) ? arrival.arriving : undefined
                  }
                  rightSection={
                    removable && (
                      <CloseButton
                        size="xs"
                        variant="transparent"
                        c="inherit"
                        aria-label={`Remove ${label}`}
                        disabled={busy}
                        onClick={() => invitee.email && removeInvitee(invitee.email, label)}
                      />
                    )
                  }
                >
                  {label}
                  {/* The creator alone is sent the address beside a name. */}
                  {invitee.name !== null && invitee.email !== null && ` (${invitee.email})`}
                  {/* The creator's own weights, as typed. */}
                  {weights && invitee.email && weights.has(invitee.email) && (
                    <> · weight {weights.get(invitee.email)}</>
                  )}
                  {mark && <VisuallyHidden> ({mark.label.toLowerCase()})</VisuallyHidden>}
                </Badge>
              )
            })}
          </Group>
        )}

        {!showsStatus && (
          <Text size="xs" c="dimmed">
            This poll hides who has responded, so you cannot see which of these people have{' '}
            {collecting ? 'confirmed the options' : 'voted'}.
          </Text>
        )}

        {/* Once results are out, adding a voter would let them vote knowing
            the standings, so the database blocks it; don't offer the field. */}
        {/* The row is top-aligned so an error message under the box pushes
            the message down rather than the button that dismisses it. */}
        {isCreator && !status.is_closed && !status.results_available && (
          <Group gap="xs" wrap="wrap" align="flex-start" mt={4}>
            {named && (
              <TextInput
                placeholder="Their name"
                aria-label="Name of the voter to invite"
                value={newName}
                maxLength={VOTER_NAME_MAX}
                onChange={(e) => {
                  setNewName(e.currentTarget.value)
                  setNameError(null)
                }}
                onKeyDown={(e) => e.key === 'Enter' && addInvitee()}
                error={nameError}
                style={{ flex: '1 1 8rem' }}
              />
            )}
            <TextInput
              placeholder="Invite another voter"
              aria-label={named ? 'Email of the voter to invite' : undefined}
              value={newEmail}
              onChange={(e) => {
                setNewEmail(e.currentTarget.value)
                setEmailError(null)
              }}
              onKeyDown={(e) => e.key === 'Enter' && addInvitee()}
              error={emailError}
              style={{ flex: '1 1 12rem' }}
            />
            {weighted && (
              <NumberInput
                placeholder="Weight"
                aria-label="Weight of the voter to invite"
                value={newWeight}
                onChange={(value) => {
                  setNewWeight(value)
                  setWeightProblem(null)
                }}
                onKeyDown={(e) => e.key === 'Enter' && addInvitee()}
                error={weightProblem}
                min={0}
                max={WEIGHT_MAX}
                decimalScale={2}
                allowNegative={false}
                hideControls
                style={{ flex: '0 1 7rem' }}
              />
            )}
            <Button
              variant="light"
              onClick={addInvitee}
              loading={busy}
              leftSection={<UserPlusIcon size={16} aria-hidden />}
            >
              Add
            </Button>
          </Group>
        )}

        {error && (
          <Text role="alert" c="red" size="sm">
            {error}
          </Text>
        )}
      </Stack>
    </Card>
  )
}

/**
 * What one person's badge says, which is about what they still owe — until
 * the poll stops asking, at which point it is about what they did.
 *
 * *Pending* is a reminder, and a reminder is only honest while there is
 * something to be reminded of. Once the poll is closed the missing ballot is
 * not late, it is never coming: nobody can cast it, the creator cannot chase
 * it, and the roster has turned from a list of who to wait for into a record
 * of what happened. So the badge says the thing that is true — *Did not
 * vote* — in the colour of the poll's own closed state, which is the same
 * fact said one level up.
 *
 * There is no closed reading of the collecting stage, and no need for one: a
 * poll is only soliciting while `closed_at` is null, so the two cannot both
 * be true. See poll_status.
 */
/**
 * One invitee's answer to the stage's question, as `useArrivals` tracks it.
 * By person rather than by row: each question has rows of its own, and a
 * crossing between questions is not everybody arriving. A name is unique
 * within a poll, so it stands in where there is no address.
 */
function answerKey(collecting: boolean, invitee: Invitee): string {
  return `${collecting ? 'confirmed' : 'voted'}:${invitee.email ?? invitee.name ?? invitee.id}`
}

/** What the roster calls somebody: their name where the poll gives names. */
function labelOf(invitee: Invitee): string {
  return invitee.name ?? invitee.email ?? ''
}

function standing(
  collecting: boolean,
  isClosed: boolean,
  invitee: Invitee,
): { label: string; color: string; answered: boolean } {
  if (collecting) {
    return invitee.has_confirmed
      ? { label: 'Confirmed', color: badgeColor.done, answered: true }
      : { label: 'Pending', color: badgeColor.outstanding, answered: false }
  }
  if (invitee.has_voted) return { label: 'Voted', color: badgeColor.done, answered: true }
  return isClosed
    ? { label: 'Did not vote', color: badgeColor.closed, answered: false }
    : { label: 'Pending', color: badgeColor.outstanding, answered: false }
}

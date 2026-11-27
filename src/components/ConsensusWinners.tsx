import { useEffect, useId, useState } from 'react'
import { ActionIcon, Group, Progress, Select, Stack, Text, Tooltip } from '@mantine/core'
import { XIcon } from '@phosphor-icons/react'
import { supabase } from '../lib/supabase'
import { isSampleId, openPollRpc } from '../lib/samplePoll'
import { countFor, groupFromKey, groupKeyOf } from '../lib/groupCount'
import { formatWindow } from '../lib/schedule'
import { consensusWinnersSchema, parseAnswer } from '../lib/rpcSchemas'
import { use24HourTime } from '../lib/clock'
import { count, stars } from '../lib/plural'
import { CHOICE_NUMBERS, choiceNumberLabel, consensusWinnersFor } from '../lib/choices'
import { ChoiceModal } from './ChoiceBlurb'
import type { MeetingEvent } from '../lib/calendarEvent'
import type { ConsensusWinnersResult, PollResults } from '../lib/types'
import type { RankingSource } from './FullRanking'
import { OptionNote } from './OptionNote'
import { RemoveHint, RemovedOptions, type LeftOut } from './RemovedOptions'
import { AddToCalendar } from './AddToCalendar'
import { useLeftOut, useWinnerCount } from '../lib/useLeftOut'
import { RankingSkeleton } from './Skeletons'
import { useGrown } from '../lib/useGrown'
import classes from './Results.module.css'

/**
 * Consensus winners (or times), opened from the result's *More results* menu
 * (`MoreResults`), or drawn on the results page where the question chose them
 * (`ChosenResult`): several options chosen together so that the voter they
 * serve worst is served as well as possible, each voter served by the option
 * in the set they gave the most stars. `/choices` explains it, and
 * `poll_consensus_winners` works it out.
 *
 * **A different number is a request of its own.** Unlike multiple winners,
 * the best three need not include the best two, so the answer on screen
 * cannot be cut to another number; each number is counted afresh.
 *
 * **An option can be taken out**, as in `Consensus`, and the count runs again
 * as though it had never been on the ballot. Removals and the number are the
 * reader's alone and never stored. **The sample can do neither**: it answers
 * from a recording made at one number with nothing removed.
 */
export function ConsensusWinners({
  source,
  results,
  opened,
  onClose,
}: {
  source: RankingSource
  /** Already relabelled by Results on a time poll; see relabelResults. */
  results: PollResults
  opened: boolean
  onClose: () => void
}) {
  // Held here rather than in the body, which is mounted only while open.
  const [leftOut, setLeftOut] = useLeftOut(source.pollId)
  const [winners, setWinners] = useWinnerCount(source.pollId, consensusWinnersFor(results))

  return (
    <ChoiceModal
      kind="consensus_winners"
      calendar={results.calendar}
      opened={opened}
      onClose={onClose}
    >
      <ConsensusWinnersBody
        source={source}
        results={results}
        leftOut={leftOut}
        onLeftOut={setLeftOut}
        winners={winners}
        onWinners={setWinners}
      />
    </ChoiceModal>
  )
}

/**
 * The winners themselves, in the modal or on the results page. Handed the
 * answer the tally carried (`initial`, counted at the question's own number),
 * it asks for nothing until the number changes or an option is removed.
 * `eventFor` turns a time poll's winner into a calendar event.
 */
export function ConsensusWinnersBody({
  source,
  results,
  initial = null,
  leftOut,
  onLeftOut,
  winners,
  onWinners,
  eventFor,
}: {
  source: RankingSource
  results: PollResults
  initial?: ConsensusWinnersResult | null
  leftOut: LeftOut[]
  onLeftOut: (next: LeftOut[]) => void
  /** How many to choose. */
  winners: number
  onWinners: (next: number) => void
  eventFor?: (id: string) => MeetingEvent | null
}) {
  const h24 = use24HourTime()
  const kind = source.kind
  const key = source.pollId
  const group = groupKeyOf(source)
  const sample = isSampleId(key)
  // The tally's answer stands only for the number it was counted at.
  const carried = initial && initial.winner_count === winners ? initial : null

  const [answer, setAnswer] = useState<ConsensusWinnersResult | null>(
    leftOut.length === 0 ? carried : null,
  )
  const [error, setError] = useState<string | null>(null)
  const [loading, setLoading] = useState(false)

  // Sorted, so the same set asked for twice is the same request.
  const excludedKey = leftOut
    .map((o) => o.id)
    .sort()
    .join(',')

  useEffect(() => {
    setError(null)
    // Nothing removed, at the question's own number: the tally's answer.
    if (!excludedKey && carried) {
      setAnswer(carried)
      setLoading(false)
      return
    }

    setLoading(true)
    let cancelled = false

    const excluded = excludedKey ? excludedKey.split(',') : []
    const args = { p_poll_id: key, p_excluded: excluded, p_winners: winners }
    const request = countFor(
      { kind, pollId: key, group: groupFromKey(group) },
      'consensus_winners',
      args,
      () =>
        kind === 'poll'
          ? supabase.rpc('get_poll_consensus_winners', args)
          : openPollRpc('open_poll_consensus_winners', args),
    )

    request.then(({ data, error: rpcError }) => {
      if (cancelled) return
      setLoading(false)
      if (rpcError) return setError(rpcError.message)
      const { value, error: shape } = parseAnswer(
        consensusWinnersSchema,
        'the consensus winners',
        data,
      )
      if (value) setAnswer(value)
      else setError(shape)
    })

    return () => {
      cancelled = true
    }
  }, [kind, key, excludedKey, winners, carried, group])

  const remaining = results.option_count - leftOut.length
  // Choosing two of three is still a choice; two of two is not.
  const canRemove = !sample && remaining > 3

  const remove = (option: LeftOut) => onLeftOut([...leftOut, option])
  const restore = (id: string) => onLeftOut(leftOut.filter((o) => o.id !== id))

  return (
    <Stack gap="md">
      {!sample && (
        <WinnerCount
          label={choiceNumberLabel('consensus_winners', results.calendar)}
          value={winners}
          optionCount={remaining}
          onChange={onWinners}
        />
      )}

      <RemovedOptions leftOut={leftOut} onRestore={restore} onRestoreAll={() => onLeftOut([])} />

      {error && (
        <Text role="alert" c="red" size="sm">
          {error}
        </Text>
      )}

      {!error && !answer && <RankingSkeleton places={Math.min(winners, remaining)} />}

      {answer && !error && (
        <Stack
          gap="md"
          aria-busy={loading}
          style={{
            opacity: loading ? 0.5 : 1,
            transition: 'opacity var(--motion-fast)',
          }}
        >
          <Answer
            answer={answer}
            calendar={results.calendar}
            h24={h24}
            removable={canRemove && !loading}
            onRemove={remove}
            eventFor={eventFor}
          />
        </Stack>
      )}

      {!sample && <RemoveHint />}
    </Stack>
  )
}

/**
 * How many to choose. No *All*, unlike `ChoiceCount`: every option is no
 * choice at all. Offered up to one fewer than the options.
 */
function WinnerCount({
  label,
  value,
  optionCount,
  onChange,
}: {
  label: string
  value: number
  optionCount: number
  onChange: (next: number) => void
}) {
  const id = useId()
  const numbers = CHOICE_NUMBERS.filter((n) => n < optionCount || n === value)
  if (numbers.length < 2) return null

  return (
    <Group gap="xs" wrap="nowrap">
      <Text component="label" htmlFor={id} size="sm" c="dimmed">
        {label}
      </Text>
      <Select
        id={id}
        size="xs"
        w={80}
        allowDeselect={false}
        value={String(value)}
        onChange={(next) => next !== null && onChange(Number(next))}
        data={numbers.map((n) => ({ value: String(n), label: String(n) }))}
        comboboxProps={{ withinPortal: true }}
      />
    </Group>
  )
}

/**
 * The winners, each with the voters it serves best and how well, and how well
 * the worst-served voter does.
 *
 * **Each winner's average is over the voters it serves best**, not over
 * everybody: the set is chosen so that every voter has one option in it they
 * like, so an average over all voters makes every winner look disliked. Those
 * averages are high by construction and can hide one voter served badly,
 * which is the one thing this choice is built to prevent, so the floor is said
 * in a sentence under the list.
 *
 * **Unnumbered**, unlike multiple winners: the set is chosen whole, and the
 * best three need not include the best two, so no winner holds a place.
 */
function Answer({
  answer,
  calendar,
  h24,
  removable,
  onRemove,
  eventFor,
}: {
  answer: ConsensusWinnersResult
  calendar: boolean
  h24: boolean
  removable: boolean
  onRemove: (option: LeftOut) => void
  eventFor?: (id: string) => MeetingEvent | null
}) {
  const grown = useGrown()

  return (
    <>
      <Stack component="ul" gap="sm" m={0} p={0} style={{ listStyle: 'none' }}>
        {answer.winners.map((w, index) => {
          const name = formatWindow(w.name, h24)
          const event = eventFor ? eventFor(w.id) : null
          // Missing only from a database a migration behind this bundle.
          const average =
            w.best_for > 0 && w.best_for_score !== undefined ? w.best_for_score / w.best_for : null
          return (
            <li key={w.id}>
              <Group gap="sm" wrap="nowrap" align="center">
                <Stack gap={0} style={{ flex: 1, minWidth: 0 }}>
                  <Group gap={4} wrap="nowrap">
                    <Text fw={600} style={{ overflowWrap: 'anywhere' }}>
                      {name}
                    </Text>
                    <OptionNote id={w.id} name={name} />
                  </Group>
                  <Text size="sm" c="dimmed">
                    {w.best_for === 0
                      ? 'Best for no voter'
                      : `Best (or tied for best) for ${count(w.best_for, 'voter')}`}
                    {average !== null && <> · avg {stars(average)}</>}
                  </Text>
                </Stack>
                {event && <AddToCalendar event={event} />}
                {removable && (
                  <Tooltip label="Remove and count again">
                    <ActionIcon
                      variant="subtle"
                      color="gray"
                      size="sm"
                      aria-label={`Remove ${name}`}
                      onClick={() => onRemove({ id: w.id, name })}
                    >
                      <XIcon size={14} aria-hidden />
                    </ActionIcon>
                  </Tooltip>
                )}
              </Group>
              {/* The average is already in words above. */}
              {w.best_for_score !== undefined && (
                <Progress
                  aria-hidden
                  mt={4}
                  value={grown && average !== null ? (average / 5) * 100 : 0}
                  classNames={{ root: classes.bar, section: classes.section }}
                  style={{ '--row': index } as React.CSSProperties}
                />
              )}
            </li>
          )
        })}
      </Stack>

      <Text size="sm">{floorSentence(answer.served, calendar)}</Text>
    </>
  )
}

/**
 * How well the worst-served voter does, in words: *Every voter gets an option
 * they gave at least 3 stars*, or, where a voter starred nothing chosen, how
 * many and how well everybody else does.
 */
function floorSentence(served: number[], calendar: boolean): string {
  const thing = calendar ? 'a time' : 'an option'
  const nothing = served[0] ?? 0
  const lowest = served.findIndex((voters, level) => level > 0 && voters > 0)
  if (nothing === 0) return `Every voter gets ${thing} they gave at least ${stars(lowest)}.`
  const left = `${count(nothing, 'voter')} ${nothing === 1 ? 'gets' : 'get'} nothing they starred`
  return lowest < 0 ? `${left}.` : `${left}; everyone else gets at least ${stars(lowest)}.`
}

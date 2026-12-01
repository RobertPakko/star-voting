import { useEffect, useState } from 'react'
import { Button, Group, NumberInput, SegmentedControl, Stack, Text } from '@mantine/core'
import { CalculatorIcon, PencilSimpleIcon } from '@phosphor-icons/react'
import { supabase } from '../lib/supabase'
import { openPollRpc, type RpcAnswer } from '../lib/samplePoll'
import {
  ballotSheetSchema,
  fractionalSharesSchema,
  parseAnswer,
  rankingSchema,
} from '../lib/rpcSchemas'
import { GIVEN_MAX, WEIGHT_MAX } from '../lib/limits'
import { CHOICES, choiceLabel } from '../lib/choices'
import { SCORING_ROWS_MAX } from '../lib/resultsRows'
import type { BallotSheet, FractionalShare, PollResults, RankingEntry } from '../lib/types'
import { VariantModal } from './ChoiceBlurb'
import { RankingSkeleton, SharesSkeleton } from './Skeletons'
import type { RankingSource } from './FullRanking'
import { Spot } from './MultipleWinners'
import { PIE_SIZE, Shares } from './FractionalWinners'

/** What a weighing count can answer, as `poll_sequential` and `poll_weighted` take it. */
type WeighedKind = 'option' | 'ranking' | 'multiple' | 'fractional'

type Variant = 'sequential' | 'weighted'

/**
 * What tells the two variants apart: what is typed beside each ballot, what
 * a box left empty means, which counts can read it, and the doors that
 * count it. Everything else is one modal.
 */
const SETUP: Record<
  Variant,
  {
    kinds: WeighedKind[]
    intro: string
    heading: string
    edit: string
    boxLabel: (voter: string) => string
    /** What a box left empty is sent as. */
    blank: number
    /** The number the sheet already carries for a ballot, where it was cast with one. */
    initial: (ballot: BallotSheet['ballots'][number]) => number | undefined
    problem: (n: number) => string | null
    /** Places after the point a box takes; none for no limit. */
    decimals?: number
    max: number
  }
> = {
  sequential: {
    kinds: ['option', 'ranking', 'multiple'],
    intro:
      'Type in how many stars each voter gave the winners of earlier polls. The more they gave, the less their ballot counts here. Nothing you type is saved.',
    heading: 'Stars given to earlier winners',
    edit: 'Edit stars',
    boxLabel: (voter) => `Stars ${voter} gave earlier winners`,
    blank: 0,
    initial: (ballot) => ballot.given,
    problem: (n) =>
      n >= 0 && n <= GIVEN_MAX ? null : `From 0 to ${GIVEN_MAX.toLocaleString('en-US')}.`,
    max: GIVEN_MAX,
  },
  weighted: {
    kinds: ['option', 'ranking', 'multiple', 'fractional'],
    intro:
      'Give each voter a weight: 2 counts their ballot as two voters casting it, for someone voting for a household or holding more shares. A box left empty is 1. Nothing you type is saved.',
    heading: 'Weights',
    edit: 'Edit weights',
    boxLabel: (voter) => `Weight of ${voter}`,
    blank: 1,
    initial: (ballot) => ballot.weight,
    // validate_voter_weight's rule.
    problem: (n) =>
      n > 0 && n <= WEIGHT_MAX && Math.round(n * 100) === n * 100
        ? null
        : `More than 0, at most ${WEIGHT_MAX.toLocaleString('en-US')}, to two decimal places.`,
    decimals: 2,
    max: WEIGHT_MAX,
  },
}

type Props = {
  source: RankingSource
  results: PollResults
  opened: boolean
  onClose: () => void
}

/**
 * The *Sequential variant*, opened from the result's *More results* menu: the
 * finished question counted as though it had been a sequential poll, with
 * every ballot weighed by the stars its voter gave earlier winners, which the
 * reader types beside each name. `/variants` explains it and `poll_sequential`
 * counts it.
 */
export function SequentialVariant(props: Props) {
  return <WeighingVariant variant="sequential" {...props} />
}

/**
 * The *Weighted variant*: the finished question counted as though it had
 * been a weighted poll, every ballot at the weight the reader types beside
 * its name. `poll_weighted` counts it.
 */
export function WeightedVariant(props: Props) {
  return <WeighingVariant variant="weighted" {...props} />
}

/**
 * Both variants start from the published sheet, one row per ballot in the
 * sheet's order, which is the order the numbers are sent in; the sheet names
 * every ballot already, which is why the menu offers these only where
 * ballots are published with names on them, and why weighing one discloses
 * nothing. Two voters who typed one name are two rows. Nothing typed here is
 * stored, and it is held only while the modal is mounted.
 */
function WeighingVariant({
  variant,
  source,
  results,
  opened,
  onClose,
}: Props & { variant: Variant }) {
  return (
    <VariantModal variant={variant} opened={opened} onClose={onClose}>
      <WeighingBody variant={variant} source={source} results={results} />
    </VariantModal>
  )
}

/** The door that counts a variant, with the typed numbers under its own name. */
function countRequest(
  variant: Variant,
  door: RankingSource['kind'],
  base: { p_poll_id: string; p_kind: WeighedKind },
  typed: number[],
): PromiseLike<RpcAnswer> {
  if (variant === 'sequential') {
    const args = { ...base, p_given: typed }
    return door === 'poll'
      ? supabase.rpc('get_poll_sequential', args)
      : openPollRpc('open_poll_sequential', args)
  }
  const args = { ...base, p_weights: typed }
  return door === 'poll'
    ? supabase.rpc('get_poll_weighted', args)
    : openPollRpc('open_poll_weighted', args)
}

type Counted =
  | { kind: 'option' | 'ranking' | 'multiple'; entries: RankingEntry[] }
  | { kind: 'fractional'; shares: FractionalShare[] }

function WeighingBody({
  variant,
  source,
  results,
}: {
  variant: Variant
  source: RankingSource
  results: PollResults
}) {
  const setup = SETUP[variant]
  const { kind: door, pollId } = source
  const [sheet, setSheet] = useState<BallotSheet | null>(null)
  const [numbers, setNumbers] = useState<(number | string)[]>([])
  const [kind, setKind] = useState<WeighedKind>('option')
  const [editing, setEditing] = useState(true)
  const [tried, setTried] = useState(false)
  const [counted, setCounted] = useState<Counted | null>(null)
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    let cancelled = false
    const request: PromiseLike<RpcAnswer> =
      door === 'poll'
        ? supabase.rpc('poll_ballots', { p_poll_id: pollId })
        : openPollRpc('open_poll_ballots', { p_poll_id: pollId })
    request.then(({ data, error: rpcError }) => {
      if (cancelled) return
      if (rpcError) return setError(rpcError.message)
      const { value, error: shape } = parseAnswer(ballotSheetSchema, 'the ballots', data)
      if (!value) return setError(shape)
      setSheet(value)
      // A question cast with these numbers starts from them.
      setNumbers(value.ballots.map((b) => SETUP[variant].initial(b) ?? ''))
    })
    return () => {
      cancelled = true
    }
  }, [door, pollId, variant])

  const problems = numbers.map((g) => (g === '' ? null : setup.problem(Number(g))))

  function count() {
    setTried(true)
    if (!sheet || problems.some(Boolean)) return
    const typed = numbers.map((g) => (g === '' ? setup.blank : Number(g)))
    const asked = kind
    setEditing(false)
    setLoading(true)
    setError(null)
    const request = countRequest(variant, door, { p_poll_id: pollId, p_kind: kind }, typed)
    request.then(({ data, error: rpcError }) => {
      setLoading(false)
      if (rpcError) return setError(rpcError.message)
      if (asked === 'fractional') {
        const { value, error: shape } = parseAnswer(fractionalSharesSchema, 'the shares', data)
        if (!value) return setError(shape)
        setCounted({ kind: asked, shares: value })
      } else {
        const { value, error: shape } = parseAnswer(rankingSchema, 'the count', data)
        if (!value) return setError(shape)
        setCounted({ kind: asked, entries: value })
      }
    })
  }

  if (!sheet) {
    return error ? (
      <Text role="alert" c="red" size="sm">
        {error}
      </Text>
    ) : (
      <RankingSkeleton places={Math.min(results.option_count, SCORING_ROWS_MAX)} />
    )
  }

  // The best option is the ranking's first place.
  const spots =
    counted && counted.kind !== 'fractional'
      ? counted.kind === 'option'
        ? counted.entries.slice(0, 1)
        : counted.entries
      : null
  const countedKind = counted?.kind ?? kind
  // Four counts do not fit a phone by their full names.
  const short = setup.kinds.length > 3

  return (
    <Stack gap="md">
      {editing ? (
        <Stack gap="sm">
          <Text size="sm" c="dimmed">
            {setup.intro}
          </Text>

          <SegmentedControl
            fullWidth
            aria-label="Count as"
            value={kind}
            onChange={(v) => setKind(v as WeighedKind)}
            data={setup.kinds.map((k) => ({
              value: k,
              label: short ? CHOICES[k].label.split(' ')[0] : CHOICES[k].label,
            }))}
          />

          <Stack gap={6}>
            <Text size="sm" fw={500}>
              {setup.heading}
            </Text>
            {sheet.ballots.map((ballot, i) => (
              <Group key={i} gap="sm" wrap="nowrap" align="flex-start">
                <Text size="sm" style={{ flex: 1, minWidth: 0, overflowWrap: 'anywhere' }} pt={6}>
                  {ballot.voter ?? `Ballot ${i + 1}`}
                </Text>
                <NumberInput
                  w={120}
                  size="sm"
                  aria-label={setup.boxLabel(ballot.voter ?? `ballot ${i + 1}`)}
                  placeholder={String(setup.blank)}
                  value={numbers[i] ?? ''}
                  onChange={(v) => setNumbers((prev) => prev.map((g, j) => (j === i ? v : g)))}
                  min={0}
                  max={setup.max}
                  decimalScale={setup.decimals}
                  allowNegative={false}
                  hideControls
                  error={tried ? problems[i] : null}
                />
              </Group>
            ))}
          </Stack>

          <Group justify="flex-end" gap="xs">
            {counted && (
              <Button variant="default" onClick={() => setEditing(false)}>
                Cancel
              </Button>
            )}
            <Button onClick={count} leftSection={<CalculatorIcon size={16} aria-hidden />}>
              Count
            </Button>
          </Group>
        </Stack>
      ) : (
        // Headed as the choice's own result is: the best option by its
        // winner, centred, as the *Best option* modal does; the others by the
        // choice's name.
        <Group
          justify={countedKind === 'option' ? 'flex-end' : 'space-between'}
          align="center"
          wrap="nowrap"
          gap="sm"
        >
          {countedKind !== 'option' && <Text fw={700}>{CHOICES[countedKind].label}</Text>}
          <Button
            variant="default"
            size="compact-sm"
            leftSection={<PencilSimpleIcon size={14} aria-hidden />}
            onClick={() => setEditing(true)}
            style={{ flexShrink: 0 }}
          >
            {setup.edit}
          </Button>
        </Group>
      )}

      {!editing && countedKind === 'option' && spots?.[0] && (
        <Text fw={700} size="lg" ta="center" style={{ overflowWrap: 'anywhere' }}>
          {choiceLabel('option', results.calendar)}:{' '}
          {spots[0].options.map((o) => o.name).join(' and ')}
        </Text>
      )}

      {error && (
        <Text role="alert" c="red" size="sm">
          {error}
        </Text>
      )}

      {!editing &&
        !error &&
        !counted &&
        (kind === 'fractional' ? (
          <SharesSkeleton size={PIE_SIZE} rows={Math.min(results.option_count, SCORING_ROWS_MAX)} />
        ) : (
          <RankingSkeleton places={Math.min(results.option_count, SCORING_ROWS_MAX)} />
        ))}

      {!editing && counted && (
        <Stack
          gap="md"
          aria-busy={loading}
          style={{ opacity: loading ? 0.5 : 1, transition: 'opacity var(--motion-fast)' }}
        >
          {counted.kind === 'fractional' ? (
            <Shares shares={counted.shares} removable={false} onRemove={() => {}} />
          ) : (
            spots?.map((spot) => (
              <Spot key={spot.place} spot={spot} removable={false} onRemove={() => {}} />
            ))
          )}
        </Stack>
      )}
    </Stack>
  )
}

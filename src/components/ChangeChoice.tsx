import { useEffect, useState } from 'react'
import { Anchor, Button, Group, Loader, Modal, Select, Stack, Text } from '@mantine/core'
import { CheckIcon } from '@phosphor-icons/react'
import { notifications } from '@mantine/notifications'
import { Link } from 'react-router-dom'
import { supabase } from '../lib/supabase'
import {
  budgetKindOf,
  CHOICE_NUMBER,
  CHOICE_ORDER,
  choiceLabel,
  choiceNumberLabel,
  choiceOfKind,
  DEFAULT_CHOICE_NUMBER,
  groupsKindOf,
  isBudgetKind,
  type Choice,
} from '../lib/choices'
import type { PollKind } from '../lib/types'

/**
 * Changing what one question asks for after people have answered it, until
 * its results are out (`change_poll_choice`). The ballot never shows the
 * choice, so nobody voted under it; what it changes is which result the page
 * opens on.
 *
 * The choices offered are the database's (`poll_choice_kinds`), asked when
 * the modal opens, so the rules are written once: the variant stays (a budget
 * keeps to the budgeted choices, weighted or sequential voters to the choices
 * that weigh them), and a poll whose ballots are private cannot become an
 * option assignment. A budget poll keeps its budget; changing it is changing
 * the variant's terms, not the choice.
 */
export function ChangeChoice({
  opened,
  onClose,
  pollId,
  kind,
  kindValue,
  calendar,
  inGroup,
  onChanged,
}: {
  opened: boolean
  onClose: () => void
  pollId: string
  kind: PollKind
  kindValue: number | null
  calendar: boolean
  inGroup: boolean
  onChanged: () => void
}) {
  const budget = isBudgetKind(kind)
  const [kinds, setKinds] = useState<PollKind[] | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [choice, setChoice] = useState<Choice>(choiceOfKind(kind))
  const [similar, setSimilar] = useState(kind !== 'mixed_groups')
  const [number, setNumber] = useState<number | null>(null)

  // Every opening starts from the question as it stands, and asks afresh
  // what it may become: votes may have come in since.
  useEffect(() => {
    if (!opened) return
    setChoice(choiceOfKind(kind))
    setSimilar(kind !== 'mixed_groups')
    setNumber(null)
    setError(null)
    setKinds(null)
    let live = true
    supabase.rpc('poll_choice_kinds', { p_poll_id: pollId }).then(({ data, error: rpcError }) => {
      if (!live) return
      if (rpcError) setError(rpcError.message)
      else setKinds((data ?? []) as PollKind[])
    })
    return () => {
      live = false
    }
  }, [opened, pollId, kind, kindValue])

  const choices = CHOICE_ORDER.filter((c) => kinds?.some((k) => choiceOfKind(k) === c))
  const sent: PollKind = budget
    ? budgetKindOf(choice)
    : choice === 'groups'
      ? groupsKindOf(similar)
      : choice
  const numbers = budget ? undefined : CHOICE_NUMBER[sent]
  // `number` is what the reader picked, null until they pick one. Until then
  // the question keeps its own number while it keeps its choice, and any
  // other choice starts where a fresh question does. A budget keeps its
  // budget whichever count spends it.
  const sentNumber = budget
    ? kindValue
    : !numbers
      ? null
      : (number ??
        (choiceOfKind(sent) === choiceOfKind(kind) ? kindValue : DEFAULT_CHOICE_NUMBER[sent]) ??
        null)
  // Null is *as many as it holds* on a ranking, as the create form draws it,
  // and one option a voter on an assignment.
  const shownNumber =
    sentNumber ?? (sent === 'assignment' ? numbers?.numbers[0] : numbers?.numbers.at(-1))
  const unchanged = sent === kind && sentNumber === kindValue

  function pick(next: Choice) {
    setChoice(next)
    setNumber(null)
  }

  async function save() {
    setError(null)
    setBusy(true)
    const { error: rpcError } = await supabase.rpc('change_poll_choice', {
      p_poll_id: pollId,
      p_kind: sent,
      p_kind_value: sentNumber,
    })
    setBusy(false)

    if (rpcError) {
      setError(rpcError.message)
      return
    }
    notifications.show({ message: 'Choice type changed', color: 'green' })
    onClose()
    onChanged()
  }

  return (
    <Modal
      opened={opened}
      onClose={onClose}
      title={
        <Text fw={600}>
          {inGroup ? 'Change this question’s choice type' : 'Change the choice type'}
        </Text>
      }
      centered
    >
      <Stack gap="md">
        <Text size="sm">
          Voters don&rsquo;t see the choice type, so you can change it until the results are out.
          The{' '}
          <Anchor component={Link} to="/choices" target="_blank" inherit>
            list of choices
          </Anchor>{' '}
          explains each one.
        </Text>

        {kinds === null && !error && (
          <Group justify="center">
            <Loader size="sm" aria-label="Loading choices" />
          </Group>
        )}

        {kinds !== null && choices.length === 0 && (
          <Text size="sm">The results are out, so the choice type can no longer change.</Text>
        )}

        {kinds !== null && choices.length > 0 && (
          <Stack gap="xs">
            <Select
              label="Choice type"
              allowDeselect={false}
              value={choice}
              onChange={(v) => v && pick(v as Choice)}
              data={choices.map((c) => ({ value: c, label: choiceLabel(c, calendar) }))}
              comboboxProps={{ withinPortal: true }}
            />
            {numbers && (
              <Select
                label={choiceNumberLabel(sent, calendar)}
                allowDeselect={false}
                value={String(shownNumber)}
                onChange={(v) => v && setNumber(Number(v))}
                data={numbers.numbers.map((n) => String(n))}
              />
            )}
            {choice === 'groups' && (
              <Select
                label="Objective"
                allowDeselect={false}
                value={similar ? 'alike' : 'mixed'}
                onChange={(v) => v && setSimilar(v === 'alike')}
                data={[
                  { value: 'alike', label: 'Maximize group similarity' },
                  { value: 'mixed', label: 'Minimize group similarity' },
                ]}
              />
            )}
          </Stack>
        )}

        {error && (
          <Text role="alert" c="red" size="sm">
            {error}
          </Text>
        )}

        <Group justify="flex-end">
          <Button variant="default" onClick={onClose}>
            Cancel
          </Button>
          <Button
            onClick={save}
            loading={busy}
            disabled={!kinds?.length || unchanged}
            leftSection={<CheckIcon size={16} aria-hidden />}
          >
            Save changes
          </Button>
        </Group>
      </Stack>
    </Modal>
  )
}

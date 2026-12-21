import { useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { Button, Card, Group, Modal, Stack, Text, Title, Tooltip } from '@mantine/core'
import {
  BellRingingIcon,
  CopyIcon,
  LockIcon,
  LockOpenIcon,
  PencilSimpleIcon,
  PlayIcon,
  RepeatIcon,
  TrashIcon,
} from '@phosphor-icons/react'
import { useDisclosure } from '@mantine/hooks'
import { notifications } from '@mantine/notifications'
import { supabase } from '../lib/supabase'
import { ShareLink } from './ShareLink'
import { ChangeChoice } from './ChangeChoice'
import type { GroupQuestion, Poll, PollStatus } from '../lib/types'
import { shortPollId } from '../lib/pollId'
import { expiresSoon } from '../lib/retention'

/**
 * Creator-only lifecycle controls: everything the creator does to the *poll*,
 * in one block. Open it for voting, close voting early, open it again,
 * correct the options, duplicate it, delete it.
 *
 * Two of those used to be refusals. The option list froze on the first ballot
 * and a closed poll stayed closed, and both of them sent the creator to
 * Duplicate — which is a different poll on a different link, and everyone who
 * had the old one has to be told. They are allowed now, and what stands in
 * for the refusal is a modal that says what the act will leave behind: the
 * results carry a banner saying the options moved under the votes, or that
 * votes moved after the results were out. See the flags on `polls`.
 *
 * **Reset is gone.** It cleared every vote to buy back an option list or an
 * unclosed poll, and both of those are now had without paying for them.
 * Duplicate is the honest version of what was left: a genuinely fresh poll,
 * rather than one whose voters are quietly asked to vote a second time.
 *
 * The share link lives here rather than beside the ballot: handing the poll
 * out is something the creator does to the poll, not something a voter needs
 * while scoring options. Keeping it in this block also means it is never
 * withheld; the creator has to be able to send the link out before anyone,
 * themselves included, has voted.
 *
 * **Send reminder** is the one act here aimed at people rather than at the
 * poll: it emails and pushes every invitee still owed a vote, and it can be
 * done once per poll, ever, so a creator cannot turn it into a way to pester
 * anybody. After that the button stays where it was, disabled and saying it
 * has been sent, rather than vanishing and leaving the creator to wonder
 * whether it ever existed. See `send_poll_reminder`.
 *
 * Closing exists so a single person who never votes can't freeze the
 * results permanently and for open polls it's the only way results are
 * ever revealed, since there is no roster to complete.
 *
 * **Edit poll or Duplicate.** Everything about a poll is a promise to
 * whoever answers it, so it can change only until somebody has
 * (`poll_editable`): until then *Edit poll* opens the create form on it, and
 * there is nothing a copy would buy. From the first ballot or confirmation
 * on, Duplicate is the way to a different poll. (Both show in a poll's last
 * month, when the retention note asks for a duplicate.)
 *
 * Every button that changes the poll confirms in a modal first, and the modal
 * is where what it will do is spelled out. None of them carries a paragraph
 * of explanation out here beside it: the block would be unreadable, and the
 * sentence anybody actually needs is the one in front of them at the moment
 * they are deciding.
 */
export function CreatorControls({
  poll,
  status,
  pollEditable = false,
  optionCount,
  questions = [],
  editingOptions,
  onEditOptions,
  onChange,
}: {
  poll: Pick<
    Poll,
    | 'id'
    | 'title'
    | 'mode'
    | 'closed_at'
    | 'group_id'
    | 'show_voters'
    | 'show_ballots'
    | 'kind'
    | 'kind_value'
    | 'schedule'
  >
  status: PollStatus
  /**
   * Whether the poll may still be edited, from the read that opened the
   * page. False from a database that does not say, which offers Duplicate.
   */
  pollEditable?: boolean
  optionCount: number
  /**
   * The poll's other questions, when it asks several. Opening acts on all of
   * them at once, so the floor this button has to clear is every question's
   * and not just this one's; empty on a poll that asks one question, where
   * `optionCount` is the whole story.
   */
  questions?: GroupQuestion[]
  /**
   * Whether the page is already showing the option list to be corrected, in
   * which case this block does not offer to show it again: the list has its
   * own way out, sitting under the thing it acts on.
   */
  editingOptions: boolean
  /** Show that list; the page owns it, since it replaces the ballot. */
  onEditOptions: (editing: boolean) => void
  onChange: () => void
}) {
  const pollId = poll.id
  const navigate = useNavigate()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [deleteOpened, deleteModal] = useDisclosure(false)
  const [closeOpened, closeModal] = useDisclosure(false)
  const [reopenOpened, reopenModal] = useDisclosure(false)
  const [openOpened, openModal] = useDisclosure(false)
  const [lateEditOpened, lateEditModal] = useDisclosure(false)
  const [remindOpened, remindModal] = useDisclosure(false)
  const [choiceOpened, choiceModal] = useDisclosure(false)
  // Set on a sent reminder so the button says so at once, rather than after
  // the re-read that `onChange` starts has landed.
  const [remindedHere, setRemindedHere] = useState(false)

  async function sendReminder() {
    setError(null)
    setBusy(true)
    const { error: rpcError } = await supabase.rpc('send_poll_reminder', { p_poll_id: pollId })
    setBusy(false)
    remindModal.close()

    if (rpcError) {
      setError(rpcError.message)
      return
    }
    setRemindedHere(true)
    notifications.show({ message: 'Reminder sent', color: 'green' })
    onChange()
  }

  async function reopenPoll() {
    setError(null)
    setBusy(true)
    const { error: rpcError } = await supabase.rpc('reopen_poll', { p_poll_id: pollId })
    setBusy(false)
    reopenModal.close()

    if (rpcError) {
      setError(rpcError.message)
      return
    }
    notifications.show({ message: 'Voting is open again', color: 'green' })
    onChange()
  }

  async function openPoll() {
    setError(null)
    setBusy(true)
    const { error: rpcError } = await supabase.rpc('finalize_options', { p_poll_id: pollId })
    setBusy(false)
    openModal.close()

    if (rpcError) {
      setError(rpcError.message)
      return
    }
    notifications.show({ message: 'Voting is open', color: 'green' })
    onChange()
  }

  async function closePoll() {
    setError(null)
    setBusy(true)
    const { error: rpcError } = await supabase.rpc('close_poll', { p_poll_id: pollId })
    setBusy(false)
    closeModal.close()

    if (rpcError) {
      setError(rpcError.message)
      return
    }
    notifications.show({ message: 'Voting closed', color: 'green' })
    onChange()
  }

  async function deletePoll() {
    setBusy(true)
    // The whole poll, not the question in front of the creator. Close and
    // reopen already act on the group -- they go through functions that walk
    // it -- and deleting one question of a poll would leave the rest of it
    // standing with a gap in the middle. The row-level security is the same
    // either way: it allows the creator to delete polls they created, and
    // they created every question in the group.
    const query = supabase.from('polls').delete()
    const { error: deleteError } = await (poll.group_id
      ? query.eq('group_id', poll.group_id)
      : query.eq('id', pollId))
    setBusy(false)
    deleteModal.close()

    if (deleteError) {
      setError(deleteError.message)
      return
    }
    notifications.show({ message: 'Poll deleted', color: 'green' })
    navigate('/polls')
  }

  // Closing and reopening act on every question, so on a poll that asks
  // several they are decided from every question rather than the one on
  // screen: a poll whose first question everybody had answered and whose
  // second nobody had offered Close on neither page. Each question's count
  // comes with the group; a database that does not send it yet leaves this
  // deciding from the question on screen, as it used to.
  const counts = questions.map((question) => question.voted_count)
  const wholePoll = counts.length > 0 && counts.every((count) => count !== undefined)
  const votes = wholePoll
    ? counts.reduce<number>((sum, count) => sum + (count ?? 0), 0)
    : status.voted_count
  // Full turnout on every question, which reveals an invite poll without a
  // close. The invite list is the same on every question.
  const everyoneVoted = wholePoll
    ? status.invited_count > 0 && counts.every((count) => (count ?? 0) >= status.invited_count)
    : status.is_complete
  const canClose = !status.is_closed && !everyoneVoted && votes > 0
  // The way back, and the only state it means anything in. An invite poll
  // everyone has voted in is revealed by its turnout rather than by its close
  // -- see poll_gate_open -- so reopening one would put the poll back to
  // taking votes it has nobody left to take, and leave its results on screen
  // throughout. The database would allow it and change nothing visible, which
  // is the worst of both; the button says no instead.
  const canReopen = status.is_closed && !everyoneVoted
  // Ending the collecting stage, and the floor it has to clear: the same two
  // options `create_poll` demands of a poll whose creator wrote the list.
  const canOpen = status.soliciting && !status.is_closed
  // Opening is one act over every question, and the database refuses it until
  // all of them clear the floor. The button applies the same rule rather than
  // offering itself and being turned down -- and names the question that is
  // short, since on a poll of five "add two options" leaves the creator to
  // find which one.
  const short = questions.filter((question) => question.option_count < 2)
  const enoughToOpen = questions.length > 0 ? short.length === 0 : optionCount >= 2
  // Correcting a list that is already a ballot. The database allows it on the
  // creator's own poll until its results are out -- votes in it or not, see
  // 0063 and 0089 -- so the button is offered for exactly that long and the
  // only thing that changes is what is said on the way in: with no votes cast
  // there is nothing to warn anybody about, and with votes cast there is a
  // modal spelling out what the correction will leave on the results.
  //
  // The results coming out does take it away -- by a close, or by an invite
  // poll's last vote, which closes nothing -- and that is not the same
  // problem: a poll whose results are out rewrites this whole block and the
  // page under it, so nothing there vanishes quietly.
  const lateEdit = status.voted_count > 0
  const showEditOptions =
    !status.soliciting && !status.is_closed && !status.results_available && !editingOptions
  // Open polls have no invite list, so invited_count is 0 and there is
  // nobody we can say we're cutting off.
  const pending = Math.max(0, status.invited_count - status.voted_count)
  // A reminder is for an invite poll that is taking votes: there is nobody to
  // remind on an open poll, nothing to vote on while the options are being
  // collected, and no vote left to cast once the poll is closed or its
  // results are out -- which on an invite poll is also what full turnout
  // means. The database asks the same questions and refuses the rest,
  // including a poll waiting on nobody but its own creator.
  const canRemind =
    poll.mode === 'invite' &&
    status.invited_count > 0 &&
    !status.soliciting &&
    !status.is_closed &&
    !status.results_available
  const reminded = remindedHere || Boolean(status.reminded_at)
  // A sequel's weights are read off each voter's published ballot, which a
  // poll that hides its ballots, or whose ballots carry no names, has none of.
  const canSequel = poll.show_ballots && poll.show_voters
  // The poll can change until anybody answers, anywhere in it. The
  // read that opened the page says so for the whole group; the live tick
  // only re-reads this question's counts, which catch the first answer here
  // at once (one on another question is refused by the database instead).
  const answered =
    status.is_closed ||
    status.voted_count > 0 ||
    status.confirmed_count > 0 ||
    questions.some((question) => (question.voted_count ?? 0) > 0)
  const configurable = pollEditable && !answered
  // What the question asks for is not on the ballot, so it can change after
  // the first answer, until the results are out (`change_poll_choice`).
  // Before the first answer it is part of Edit poll.
  const canChangeChoice = !configurable && !status.is_closed && !status.results_available
  // In its last month the retention note tells the creator to duplicate the
  // poll, so the button is there to press whatever else is.
  const showDuplicate = !configurable || expiresSoon(status.expires_at)

  return (
    <Stack gap={2}>
      <Title order={2} size="h4">
        Manage poll
      </Title>
      <Card withBorder>
        <Stack gap="xs">
          <ShareLink
            poll={poll}
            stage={
              status.results_available ? 'finished' : status.soliciting ? 'collecting' : 'voting'
            }
          />

          {error && (
            <Text role="alert" c="red" size="sm">
              {error}
            </Text>
          )}

          <Group gap="sm" wrap="wrap">
            {canOpen && (
              <Tooltip
                label={
                  short.length
                    ? `Add at least two options to ${short.map((q) => `"${q.question_title}"`).join(', ')} first`
                    : 'Add at least two options first'
                }
                disabled={enoughToOpen}
                withArrow
                multiline
                w={260}
              >
                {/* A disabled button fires no pointer events of its own, so the
                    reason it is disabled needs something around it that does. */}
                <span>
                  <Button
                    variant="light"
                    color="orange"
                    disabled={!enoughToOpen}
                    onClick={openModal.open}
                    leftSection={<PlayIcon size={16} aria-hidden />}
                  >
                    Open poll
                  </Button>
                </span>
              </Tooltip>
            )}
            {canClose && (
              <Button
                variant="light"
                color="orange"
                onClick={closeModal.open}
                leftSection={<LockIcon size={16} aria-hidden />}
              >
                Close poll
              </Button>
            )}
            {canReopen && (
              <Button
                variant="light"
                color="orange"
                onClick={reopenModal.open}
                leftSection={<LockOpenIcon size={16} aria-hidden />}
              >
                Reopen poll
              </Button>
            )}
            {canRemind && (
              <Tooltip label="You can send one reminder per poll" disabled={!reminded} withArrow>
                {/* As above: a disabled button needs something around it to
                    say why. */}
                <span>
                  <Button
                    variant="light"
                    disabled={reminded}
                    onClick={remindModal.open}
                    leftSection={<BellRingingIcon size={16} aria-hidden />}
                  >
                    {reminded ? 'Reminder sent' : 'Send reminder'}
                  </Button>
                </span>
              </Tooltip>
            )}
            {showEditOptions && (
              <Button
                variant="light"
                onClick={() => (lateEdit ? lateEditModal.open() : onEditOptions(true))}
                leftSection={<PencilSimpleIcon size={16} aria-hidden />}
              >
                Edit options
              </Button>
            )}
            {configurable && (
              <Button
                variant="light"
                onClick={() => navigate(`/new?edit=${shortPollId(pollId)}`)}
                leftSection={<PencilSimpleIcon size={16} aria-hidden />}
              >
                Edit poll
              </Button>
            )}
            {canChangeChoice && (
              <Button
                variant="light"
                onClick={choiceModal.open}
                leftSection={<PencilSimpleIcon size={16} aria-hidden />}
              >
                Edit choice type
              </Button>
            )}
            {/* Opens the create form prefilled from this poll, so the copy can
                be edited before it exists. */}
            {showDuplicate && (
              <Button
                variant="light"
                onClick={() => navigate(`/new?from=${shortPollId(pollId)}`)}
                leftSection={<CopyIcon size={16} aria-hidden />}
              >
                Duplicate
              </Button>
            )}
            {/* The next poll of a sequence, filled in from this one's
                published ballots: each voter's stars for the winner are added
                to what they had given before. Only once there is a winner. */}
            {status.results_available && canSequel && (
              <Button
                variant="light"
                onClick={() => navigate(`/new?sequel=${shortPollId(pollId)}`)}
                leftSection={<RepeatIcon size={16} aria-hidden />}
              >
                Create sequel poll
              </Button>
            )}
            <Button
              variant="light"
              color="red"
              onClick={deleteModal.open}
              ml="auto"
              leftSection={<TrashIcon size={16} aria-hidden />}
            >
              Delete
            </Button>
          </Group>
        </Stack>

        <ChangeChoice
          opened={choiceOpened}
          onClose={choiceModal.close}
          pollId={pollId}
          kind={poll.kind}
          kindValue={poll.kind_value}
          calendar={poll.schedule !== null}
          inGroup={poll.group_id !== null}
          onChanged={onChange}
        />

        <Modal
          opened={lateEditOpened}
          onClose={lateEditModal.close}
          title={<Text fw={600}>Edit options after voting has started?</Text>}
          centered
        >
          <Stack gap="md">
            <Text size="sm">
              Votes have already been cast. You can still update the options, but the results will
              carry a note saying the options were edited after votes had been cast.
            </Text>
            <Group justify="flex-end">
              <Button variant="default" onClick={lateEditModal.close}>
                Cancel
              </Button>
              <Button
                color="orange.4"
                autoContrast
                leftSection={<PencilSimpleIcon size={16} aria-hidden />}
                onClick={() => {
                  lateEditModal.close()
                  onEditOptions(true)
                }}
              >
                Edit options
              </Button>
            </Group>
          </Stack>
        </Modal>

        <Modal
          opened={remindOpened}
          onClose={remindModal.close}
          title={<Text fw={600}>Send a reminder?</Text>}
          centered
        >
          <Stack gap="md">
            <Text size="sm">
              Everyone invited who hasn't voted yet and hasn't disabled notifications will get a
              notification reminding them to vote.
            </Text>
            <Text size="sm" c="dimmed">
              You can only send one reminder for this poll.
            </Text>
            <Group justify="flex-end">
              <Button variant="default" onClick={remindModal.close}>
                Cancel
              </Button>
              <Button
                onClick={sendReminder}
                loading={busy}
                leftSection={<BellRingingIcon size={16} aria-hidden />}
              >
                Send reminder
              </Button>
            </Group>
          </Stack>
        </Modal>

        <Modal
          opened={openOpened}
          onClose={openModal.close}
          title={<Text fw={600}>Open this poll for voting?</Text>}
          centered
        >
          <Stack gap="md">
            <Text size="sm">
              {questions.length > 0
                ? `Every question's options become its ballot, and voting opens on all ${questions.length} of them.`
                : `The ${optionCount} current options become the ballot and voting opens.`}
            </Text>
            <Text size="sm" c="dimmed">
              Nobody can suggest an option after this. You'll still be able to correct the options
              yourself if needed.
            </Text>
            <Group justify="flex-end">
              <Button variant="default" onClick={openModal.close}>
                Cancel
              </Button>
              <Button
                color="orange.4"
                autoContrast
                onClick={openPoll}
                loading={busy}
                leftSection={<PlayIcon size={16} aria-hidden />}
              >
                Open poll
              </Button>
            </Group>
          </Stack>
        </Modal>

        <Modal
          opened={closeOpened}
          onClose={closeModal.close}
          title={<Text fw={600}>Close poll?</Text>}
          centered
        >
          <Stack gap="md">
            {questions.length > 0 ? (
              // Turnout differs from question to question, so no one number
              // describes what is being closed.
              <Text size="sm">
                All {questions.length} questions will be closed and results will be revealed using
                the votes cast so far. Anyone who has not answered every question won&rsquo;t get
                to.
              </Text>
            ) : (
              <Text size="sm">
                The poll will be closed and results will be revealed using the {status.voted_count}{' '}
                current vote
                {status.voted_count === 1 ? '' : 's'}.
                {pending > 0 &&
                  ` ${pending} invited ${pending === 1 ? 'person' : 'people'} won't get to vote.`}
              </Text>
            )}
            <Group justify="flex-end">
              <Button variant="default" onClick={closeModal.close}>
                Cancel
              </Button>
              <Button
                color="orange.4"
                autoContrast
                onClick={closePoll}
                loading={busy}
                leftSection={<LockIcon size={16} aria-hidden />}
              >
                Close poll
              </Button>
            </Group>
          </Stack>
        </Modal>

        <Modal
          opened={reopenOpened}
          onClose={reopenModal.close}
          title={<Text fw={600}>Reopen this poll?</Text>}
          centered
        >
          <Stack gap="md">
            <Text size="sm">
              New votes can be cast and existing votes can be changed. If any updates are made, the
              results will carry a note saying that votes were changed after results were revealed.
            </Text>
            <Group justify="flex-end">
              <Button variant="default" onClick={reopenModal.close}>
                Cancel
              </Button>
              <Button
                color="orange.4"
                autoContrast
                onClick={reopenPoll}
                loading={busy}
                leftSection={<LockOpenIcon size={16} aria-hidden />}
              >
                Reopen poll
              </Button>
            </Group>
          </Stack>
        </Modal>

        <Modal
          opened={deleteOpened}
          onClose={deleteModal.close}
          title={<Text fw={600}>Delete this poll?</Text>}
          centered
        >
          <Stack gap="md">
            <Text size="sm">
              {poll.group_id ? 'Every question in this poll' : 'The poll'}, its options, and every
              vote cast will be permanently deleted. This can't be undone.
            </Text>
            <Group justify="flex-end">
              <Button variant="default" onClick={deleteModal.close}>
                Cancel
              </Button>
              <Button
                color="red"
                onClick={deletePoll}
                loading={busy}
                leftSection={<TrashIcon size={16} aria-hidden />}
              >
                Delete poll
              </Button>
            </Group>
          </Stack>
        </Modal>
      </Card>
    </Stack>
  )
}

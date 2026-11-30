import { useState } from 'react'
import { Alert, Button, Group, Modal, SegmentedControl, Stack, Switch, Text } from '@mantine/core'
import { CheckIcon } from '@phosphor-icons/react'
import { notifications } from '@mantine/notifications'
import { supabase } from '../lib/supabase'
import { useAuth } from '../lib/auth'
import { WEIGHTS_SHOWN } from '../lib/settingsRules'
import { VoterNamesModal } from './VoterNamesModal'
import type { Poll, PollMode, PollSettingsInfo } from '../lib/types'

/**
 * Why the voter switch is held on here. The create form can say which of the
 * two kinds it is; this poll may hold either, so the sentence covers both.
 */
const NAMES_VOTERS = 'An option assignment or group formation says who got what.'

/**
 * The creator changes the poll's settings, until anybody has answered it.
 *
 * The same five settings the create form asks for, under the same rules
 * (which the database applies again, `update_poll_settings`): a sequence, a
 * weighting or live results tie the two disclosure switches together, and an
 * assignment or group formation holds voters shown. The settings are a
 * promise to whoever answers, so once anybody has, they are frozen and
 * *Duplicate* takes this button's place.
 *
 * What a change takes with it is said beside the control that makes it,
 * since the modal is where the consequences are spelled out: becoming open
 * drops the invite list, hiding voters drops their names, and a poll that
 * stops collecting opens for voting. An invite poll that starts showing its
 * voters is asked *Assign names to voters?* on the way out, as on *Create
 * poll*.
 */
export function EditConfiguration({
  opened,
  onClose,
  poll,
  info,
  invitees,
  named,
  onSaved,
}: {
  opened: boolean
  onClose: () => void
  poll: Pick<
    Poll,
    'id' | 'mode' | 'show_voters' | 'show_ballots' | 'solicit_options' | 'live_results'
  >
  info: PollSettingsInfo
  /** The invite list's addresses; empty on an open poll. */
  invitees: string[]
  /** The invitees carry names. */
  named: boolean
  onSaved: () => void
}) {
  const { anonymous } = useAuth()
  const [mode, setMode] = useState<PollMode>(poll.mode)
  const [liveResults, setLiveResults] = useState(Boolean(poll.live_results))
  const [showVoters, setShowVoters] = useState(poll.show_voters)
  const [showBallots, setShowBallots] = useState(poll.show_ballots)
  const [solicitOptions, setSolicitOptions] = useState(poll.solicit_options)
  const [saving, setSaving] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [namingOpen, setNamingOpen] = useState(false)
  const [names, setNames] = useState<Record<string, string>>({})

  // The create form's rules, in its words.
  const carried = info.sequential || info.weighted
  const tiedSettings = carried || liveResults
  const votersShown = showVoters || info.names_voters || info.weighted
  const publishBallots = info.weighted || (tiedSettings ? votersShown : showBallots)
  const shownBecause = info.weighted ? WEIGHTS_SHOWN : info.names_voters ? NAMES_VOTERS : undefined

  const becomingOpen = poll.mode === 'invite' && mode === 'open'
  const becomingInvite = poll.mode === 'open' && mode === 'invite'
  const stopsCollecting = poll.solicit_options && !solicitOptions
  // Names are given as at creation: to an invite poll that starts showing
  // its voters and has nobody named yet.
  const asksNames =
    poll.mode === 'invite' &&
    mode === 'invite' &&
    !poll.show_voters &&
    votersShown &&
    !named &&
    invitees.length > 0
  const dropsNames = named && poll.mode === 'invite' && (mode === 'open' || !votersShown)

  const changed =
    mode !== poll.mode ||
    liveResults !== Boolean(poll.live_results) ||
    votersShown !== poll.show_voters ||
    publishBallots !== poll.show_ballots ||
    solicitOptions !== poll.solicit_options

  function reset() {
    setMode(poll.mode)
    setLiveResults(Boolean(poll.live_results))
    setShowVoters(poll.show_voters)
    setShowBallots(poll.show_ballots)
    setSolicitOptions(poll.solicit_options)
    setError(null)
    setNames({})
  }

  function close() {
    reset()
    onClose()
  }

  async function save(inviteeNames: Record<string, string> | null) {
    setError(null)
    setSaving(true)
    const { error: rpcError } = await supabase.rpc('update_poll_settings', {
      p_poll_id: poll.id,
      p_mode: mode,
      p_show_voters: votersShown,
      p_show_ballots: publishBallots,
      p_solicit_options: solicitOptions,
      p_live_results: liveResults,
      ...(inviteeNames ? { p_invitee_names: inviteeNames } : {}),
    })
    setSaving(false)
    setNamingOpen(false)

    if (rpcError) {
      setError(rpcError.message)
      return
    }
    notifications.show({ message: 'Configuration saved', color: 'green' })
    onClose()
    onSaved()
  }

  return (
    <>
      <Modal
        opened={opened && !namingOpen}
        onClose={close}
        title={<Text fw={600}>Edit configuration</Text>}
        centered
      >
        <Stack gap="md">
          <Text size="sm">
            Nobody has answered this poll yet, so its settings can still change. They are fixed once
            the first vote or confirmation is in.
          </Text>

          <Stack gap="xs">
            <Text size="sm" fw={500}>
              Voters
            </Text>
            <SegmentedControl
              value={mode}
              onChange={(v) => setMode(v as PollMode)}
              disabled={carried}
              data={[
                {
                  value: 'invite',
                  label: 'Invited people',
                  disabled: anonymous && poll.mode !== 'invite',
                },
                { value: 'open', label: 'Anyone with the link' },
              ]}
            />
            {carried && (
              <Text size="sm" c="dimmed">
                This poll lists its voters by {poll.mode === 'invite' ? 'address' : 'name'}, so who
                can vote can&rsquo;t change.
              </Text>
            )}
            {becomingOpen && invitees.length > 0 && (
              <Text size="sm" c="dimmed">
                The invite list will be removed. The {invitees.length === 1 ? 'person' : 'people'}{' '}
                already invited can still vote with the link in their invitation.
              </Text>
            )}
            {becomingInvite && (
              <Text size="sm" c="dimmed">
                Nobody is invited yet. Add people under Voters once this is saved.
              </Text>
            )}
          </Stack>

          <Stack gap="sm">
            <Switch
              checked={liveResults}
              onChange={(e) => setLiveResults(e.currentTarget.checked)}
              label="Show in-progress results"
            />

            {tiedSettings ? (
              <Switch
                checked={votersShown && publishBallots}
                disabled={info.names_voters || info.weighted}
                onChange={(e) => {
                  setShowVoters(e.currentTarget.checked)
                  setShowBallots(e.currentTarget.checked)
                }}
                label="Show voters and publish ballots"
                description={shownBecause}
              />
            ) : (
              <>
                <Switch
                  checked={votersShown}
                  disabled={info.names_voters}
                  onChange={(e) => setShowVoters(e.currentTarget.checked)}
                  label="Show voters"
                  description={shownBecause}
                />
                <Switch
                  checked={showBallots}
                  onChange={(e) => setShowBallots(e.currentTarget.checked)}
                  label="Publish ballots"
                />
              </>
            )}

            <Switch
              checked={solicitOptions}
              onChange={(e) => setSolicitOptions(e.currentTarget.checked)}
              label="Solicit options from voters"
              description={
                stopsCollecting
                  ? 'Voting opens on the options already on the list as soon as this is saved.'
                  : undefined
              }
            />
          </Stack>

          {dropsNames && (
            <Alert color="yellow">
              <Text size="sm">The names you gave the voters will be removed.</Text>
            </Alert>
          )}

          {error && (
            <Text role="alert" c="red" size="sm">
              {error}
            </Text>
          )}

          <Group justify="flex-end">
            <Button variant="default" onClick={close}>
              Cancel
            </Button>
            <Button
              onClick={() => (asksNames ? setNamingOpen(true) : void save(null))}
              loading={saving}
              disabled={!changed}
              leftSection={<CheckIcon size={16} aria-hidden />}
            >
              Save changes
            </Button>
          </Group>
        </Stack>
      </Modal>

      <VoterNamesModal
        opened={opened && namingOpen}
        emails={invitees}
        names={names}
        onNamesChange={setNames}
        onUseEmails={() => void save(null)}
        onUseNames={() => void save(names)}
        onClose={() => setNamingOpen(false)}
        submitting={saving}
      />
    </>
  )
}

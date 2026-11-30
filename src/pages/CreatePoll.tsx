import { useEffect, useRef, useState, type KeyboardEvent, type ReactNode } from 'react'
import {
  AddressBookIcon,
  CheckIcon,
  CopyIcon,
  InfoIcon,
  PlusIcon,
  TrashIcon,
} from '@phosphor-icons/react'
import { Link, useNavigate, useSearchParams } from 'react-router-dom'
import {
  ActionIcon,
  Alert,
  Anchor,
  Button,
  Card,
  Checkbox,
  Group,
  NumberInput,
  Popover,
  SegmentedControl,
  Select,
  SimpleGrid,
  Stack,
  Switch,
  Tabs,
  TagsInput,
  Text,
  Textarea,
  TextInput,
  Title,
} from '@mantine/core'
import { notifications } from '@mantine/notifications'
import { useAuth } from '../lib/auth'
import { supabase } from '../lib/supabase'
import { DescriptionField, DescriptionToggle } from '../components/DescriptionField'
import { ScheduleFields } from '../components/ScheduleFields'
import {
  boundsOf,
  carryForward,
  countWindows,
  daysOf,
  gridFor,
  granularityFor,
  isDaily,
  meetingMinutes,
  overlaps,
  regrid,
  snapHours,
  toMinutes,
  enumerateWindows,
  fromDay,
  granuleKey,
  startingOn,
  todayIn,
  type GranuleKey,
  type ScheduleDay,
} from '../lib/schedule'
import { DuplicateDates } from '../components/DuplicateDates'
import { viewerOffsetOn } from '../lib/timezones'
import {
  ballotSheetSchema,
  parseAnswer,
  pollResultsSchema,
  pollScheduleSchema,
} from '../lib/rpcSchemas'
import { carriedFrom } from '../lib/sequel'
import { CarriedVoters } from '../components/CarriedVoters'
import { VoterNamesModal } from '../components/VoterNamesModal'
import {
  canPickContacts,
  pickContacts,
  useRecentInvitees,
  withKnownNames,
} from '../lib/inviteeSuggestions'
import {
  blankCarried,
  blankOption,
  blankQuestion,
  startingQuestion,
  carriedForInvitees,
  copiedWeights,
  listedOf,
  gridOf,
  isBudgetQuestion,
  isTimeQuestion,
  sentKind,
  variantOf,
  overlapOf,
  reconcileGrid,
  numberOf,
  kindValueOf,
  hasErrors,
  noErrors,
  optionKey,
  questionHasError,
  settle,
  validate,
  type FormErrors,
  type OptionDraft,
  type QuestionDraft,
} from '../lib/pollForm'
import { FormSkeleton } from '../components/Skeletons'
import type { PollHeadingProps } from '../components/PollHeading'
import { launchTitleFlight } from '../lib/headingFlight'
import { readPollDefaults, savePollDefaults } from '../lib/pollDefaults'
import styles from './CreatePoll.module.css'
import listRow from '../components/listRow.module.css'
import { AMOUNT_MAX, MAX_OPTIONS, MAX_QUESTIONS } from '../lib/limits'
import { pollIdFromParam, pollPath } from '../lib/pollId'
import type { Invitee, Poll, PollMode, PollOption } from '../lib/types'
import {
  CHOICE_NUMBER,
  CHOICE_ORDER,
  choiceLabel,
  choiceNumberLabel,
  choiceOfKind,
  isBudgetKind,
  optionNumberOf,
  picksSeveral,
  SEQUENTIAL_KINDS,
  VARIANT_ORDER,
  VARIANTS,
  variantAllowed,
  type Choice,
  type Variant,
} from '../lib/choices'
import { usePageTitle } from '../lib/pageTitle'
import { announce } from '../lib/announce'

/**
 * Why the voter switch is on and fixed while a question is an option
 * assignment or group formation, each of which names voters.
 */
const ASSIGNMENT_SHOWS_VOTERS = 'An option assignment says who gets which option.'
const GROUPS_SHOW_VOTERS = 'Group formation says who is in which group.'
/**
 * Why both switches are on and fixed while a question weighs its voters: a
 * weight the creator chose could read a private ballot off the totals, and
 * everybody can check the weights only on a published sheet.
 */
const WEIGHTS_SHOWN = 'A weighted poll shows who voted and each ballot with its weight.'

/** The *Variant* select's value for none, which a Select needs as a string. */
const NO_VARIANT = 'none'

/** The `+` tab's value. Question keys are `question-N`, so it cannot collide. */
const ADD_QUESTION = 'add-question'

/** An option's name field, for moving the cursor to it. */
const optionNameId = (key: string) => `option-name-${key}`

export function CreatePoll() {
  const { session, anonymous } = useAuth()
  const navigate = useNavigate()
  const [searchParams] = useSearchParams()
  // A duplicate, or a sequel: the same copy, with a sequel's STAR questions
  // made sequential and their earlier voters filled in (lib/sequel.ts).
  const sequelParam = searchParams.get('sequel')
  const fromParam = searchParams.get('from') ?? sequelParam
  const duplicateOf = fromParam && pollIdFromParam(fromParam)
  const sequel = Boolean(sequelParam)
  // Editing a poll nobody has answered yet: the form is filled from it as a
  // duplicate is, and saving rewrites it in place (`update_poll`).
  const editParam = searchParams.get('edit')
  const editing = editParam ? pollIdFromParam(editParam) : null
  const sourceId = editing || duplicateOf
  usePageTitle(editing ? 'Edit poll' : 'New poll')

  // The last poll's settings; a duplicate is filled from its source instead.
  const [defaults] = useState(readPollDefaults)
  const [title, setTitle] = useState('')
  // Where a new poll's title flies from.
  const titleField = useRef<HTMLInputElement>(null)
  const [description, setDescription] = useState('')
  // A *Try it out* button names the first question's choice or variant
  // (`tryPath`); a duplicate replaces the questions once its source is read.
  const [questions, setQuestions] = useState<QuestionDraft[]>(() => {
    const first = startingQuestion(searchParams.get('choice'), searchParams.get('variant'))
    return defaults.multiQuestion ? [first, blankQuestion()] : [first]
  })
  // The option row just added (for its entrance and the cursor), and rows
  // animating out.
  const [arriving, setArriving] = useState<string | null>(null)
  const [leaving, setLeaving] = useState<ReadonlySet<string>>(new Set())
  const [multiQuestion, setMultiQuestion] = useState(defaults.multiQuestion)
  // The wished-for tab; see `openQuestion` for what is actually shown.
  const [openKey, setOpenKey] = useState<string | null>(null)
  // Without an account a poll can only be open (an invite poll sends email).
  const [mode, setMode] = useState<PollMode>(anonymous ? 'open' : defaults.mode)
  const [liveResults, setLiveResults] = useState(defaults.liveResults)
  const [showVoters, setShowVoters] = useState(defaults.showVoters)
  const [showBallots, setShowBallots] = useState(defaults.showBallots)
  const [solicitOptions, setSolicitOptions] = useState(defaults.solicitOptions)
  const [emails, setEmails] = useState<string[]>([])
  const [includeSelf, setIncludeSelf] = useState(true)
  // Address to name, for an invite poll that shows its voters by name. Asked
  // on Create, in VoterNamesModal; kept here so going back keeps them.
  const [inviteeNames, setInviteeNames] = useState<Record<string, string>>({})
  const [namingOpen, setNamingOpen] = useState(false)
  const [submitting, setSubmitting] = useState(false)
  const [error, setError] = useState<string | null>(null)
  // Errors are shown from the first submit on.
  const [showErrors, setShowErrors] = useState(false)
  const [prefilling, setPrefilling] = useState(Boolean(sourceId))
  // Why a poll asked to be edited cannot be, in place of the form.
  const [editRefused, setEditRefused] = useState<string | null>(null)
  // A duplicated time poll asks for its new first day before the form; see DuplicateDates.
  const [datePick, setDatePick] = useState<{
    /** The copied poll's first day, across its time questions. */
    from: ScheduleDay
    /** Where the picker starts: that day carried forward by whole weeks. */
    suggested: ScheduleDay
    today: ScheduleDay
    /** Each time question's painting as copied, by question key. */
    copied: Map<string, Set<GranuleKey>>
  } | null>(null)

  const myEmail = session?.user.email?.toLowerCase() ?? ''
  const isOpen = mode === 'open'

  // Suggestions for the invite list (see inviteeSuggestions.ts), and the names
  // they carry, which VoterNamesModal starts from. A contact picked from the
  // device names its address over what a past poll called it.
  const recentInvitees = useRecentInvitees(Boolean(session) && !anonymous)
  const [contactNames, setContactNames] = useState<Map<string, string>>(() => new Map())
  const knownNames = new Map<string, string>()
  for (const { email, name } of recentInvitees) if (name) knownNames.set(email, name)
  for (const [email, name] of contactNames) knownNames.set(email, name)
  const inviteeOptions = recentInvitees.map(({ email, name }) => ({
    value: email,
    label: name ? `${name} ${email}` : email,
  }))

  async function addFromContacts() {
    const picked = (await pickContacts()).filter(({ email }) => email !== myEmail)
    if (picked.length === 0) return
    setEmails((current) => {
      const have = new Set(current.map((e) => e.trim().toLowerCase()))
      return [...current, ...picked.map(({ email }) => email).filter((e) => !have.has(e))]
    })
    setContactNames((current) => {
      const next = new Map(current)
      for (const { email, name } of picked) if (name) next.set(email, name)
      return next
    })
  }
  // A sequential question shows who voted and the ballots, or neither: a
  // ballot's weight on an anonymous sheet would say whose it is. So while any
  // question is sequential the two settings are one switch.
  const anySequential = questions.some((question) => variantOf(question) === 'sequential')
  // An option assignment says who gets which option, and group formation who
  // is in which group, so while any question is one, voters are shown
  // whatever the switch was left at.
  const namingVoters = questions.some((q) => q.kind === 'assignment' || q.kind === 'groups')
  const namesVoters = questions.some((q) => q.kind === 'assignment')
    ? ASSIGNMENT_SHOWS_VOTERS
    : GROUPS_SHOW_VOTERS
  // A weighted poll shows both: see WEIGHTS_SHOWN.
  const anyWeighted = questions.some((question) => variantOf(question) === 'weighted')
  // Live results, watched beside the roster, say how each new voter scored,
  // so a live poll is held to both or neither too.
  const tiedSettings = anySequential || anyWeighted || liveResults
  const votersShown = showVoters || namingVoters || anyWeighted
  const publishBallots = anyWeighted || (tiedSettings ? votersShown : showBallots)
  const shownBecause = anyWeighted ? WEIGHTS_SHOWN : namingVoters ? namesVoters : undefined

  // An invite poll's listed voters are its invitees: each sequential or
  // weighted question's rows follow the invite list, so no address is typed
  // twice.
  const invitedList = isOpen
    ? null
    : Array.from(
        new Set(
          [...emails, ...(includeSelf && myEmail ? [myEmail] : [])]
            .map((e) => e.trim().toLowerCase())
            .filter(Boolean),
        ),
      )
  const invitedKey = invitedList?.join('\n') ?? null
  useEffect(() => {
    if (invitedKey === null) return
    const invited = invitedKey ? invitedKey.split('\n') : []
    setQuestions((prev) => {
      let changed = false
      const next = prev.map((question) => {
        const carried = carriedForInvitees(question.carried, invited)
        const weights = carriedForInvitees(question.weights, invited)
        if (carried === question.carried && weights === question.weights) return question
        changed = true
        return { ...question, carried, weights }
      })
      return changed ? next : prev
    })
  }, [invitedKey, questions])

  const errors = validate({
    title,
    description,
    questions,
    multiQuestion,
    emails,
    includeSelf,
    myEmail,
    isOpen,
    solicitOptions,
  })
  const shown: FormErrors = showErrors ? errors : noErrors()

  // Falls back to the first question when `openKey` names one that is gone.
  const openQuestion = questions.some((question) => question.key === openKey)
    ? openKey
    : (questions[0]?.key ?? null)

  const sectionTitle = multiQuestion ? 'Questions' : 'Decision'

  /**
   * A sequel's earlier voters for one question of the poll it follows: null
   * for a question that cannot be sequential (it copies as an ordinary one),
   * a sentence where its ballots could not be read. Read through the same
   * gates the results page reads through, so only a poll whose ballots are
   * published with names on them gives anything.
   */
  async function sequelOf(
    row: Poll,
    invitees: Invitee[] | null,
  ): Promise<{ voter: string; given: number }[] | string | null> {
    // A question takes one variant at most, so a time question stays one.
    if (!SEQUENTIAL_KINDS.includes(row.kind) || row.schedule != null) return null
    const [sheetRes, resultsRes, skippedRes] = await Promise.all([
      supabase.rpc('poll_ballots', { p_poll_id: row.id }),
      supabase.rpc('get_poll_results', { p_poll_id: row.id }),
      supabase.rpc('get_poll_carried_weights', { p_poll_id: row.id }),
    ])
    const failure = sheetRes.error ?? resultsRes.error ?? skippedRes.error
    if (failure) {
      return `Couldn't fill in the earlier voters from that poll: ${failure.message}`
    }
    const sheet = parseAnswer(ballotSheetSchema, 'poll_ballots', sheetRes.data)
    const results = parseAnswer(pollResultsSchema, 'get_poll_results', resultsRes.data)
    const skipped = Array.isArray(skippedRes.data)
      ? (skippedRes.data as { voter: string; given: number }[])
      : []
    if (sheet.error !== null || results.error !== null) {
      return `Couldn't fill in the earlier voters from that poll: ${sheet.error ?? results.error}`
    }
    const rows = carriedFrom(sheet.value, results.value, skipped)
    if (!invitees) return rows
    // An invite poll's earlier voters are addresses. The sheet names a poll's
    // voters as the poll shows them, so on a poll that names them each name
    // is turned back into the address it stands for (the creator is sent
    // both). One taken off the list since has nothing to vote with.
    const byLabel = new Map<string, string>()
    for (const invitee of invitees) {
      if (!invitee.email) continue
      byLabel.set(invitee.email.toLowerCase(), invitee.email)
      if (invitee.name) byLabel.set(invitee.name.toLowerCase(), invitee.email)
    }
    return rows.flatMap((r) => {
      const email = byLabel.get(r.voter.toLowerCase())
      return email ? [{ ...r, voter: email }] : []
    })
  }

  // Duplicating fills the form from the source poll; nothing is created until
  // submit. Read through ordinary RLS, so only a poll the user can see.
  useEffect(() => {
    if (!sourceId) return
    let cancelled = false

    async function prefill(sourceId: string) {
      // An edit asks first whether there is anything left to edit: the
      // database refuses once anybody has answered, and the form should not
      // be filled in only to be turned down.
      if (editing) {
        const { data } = await supabase.rpc('poll_page', { p_poll_id: sourceId })
        if (cancelled) return
        const page = data as { kind?: string; editable?: boolean | null } | null
        if (page?.kind !== 'account' || page.editable !== true) {
          setEditRefused(
            page?.editable === false
              ? 'Somebody has already answered this poll, or it has been closed, so it can no longer be edited. You can duplicate it instead.'
              : "That poll couldn't be found to edit. It may have been deleted, or it isn't one of yours.",
          )
          setPrefilling(false)
          return
        }
      }

      const pollRes = await supabase
        .from('polls')
        .select('*, candidates(*)')
        .eq('id', sourceId)
        .order('sort_order', { referencedTable: 'candidates' })
        .maybeSingle()
      if (cancelled) return

      if (pollRes.error) {
        setError(
          `Couldn't load the poll to ${editing ? 'edit' : 'duplicate'}: ${pollRes.error.message}`,
        )
        setPrefilling(false)
        return
      }

      // No row: deleted, mistyped, or not this reader's to see, which row-level
      // security answers the same way. The form is left blank to fill in.
      if (!pollRes.data) {
        setError(
          `That poll couldn't be found to ${editing ? 'edit' : 'duplicate'}. It may have been deleted, or it isn't one of yours.`,
        )
        setPrefilling(false)
        return
      }

      const { candidates, ...source } = pollRes.data as Poll & { candidates: PollOption[] }

      setTitle(source.title)
      setDescription(source.description ?? '')
      setMode(source.mode)
      setLiveResults(source.live_results ?? false)
      setShowVoters(source.show_voters)
      setShowBallots(source.show_ballots)
      setSolicitOptions(source.solicit_options)

      /**
       * One question of the copy. A time question copies as a time question;
       * its schedule is validated rather than cast, since bad numbers would
       * break the window arithmetic far from here.
       */
      // Each time question's painting as copied, for the date step.
      const copiedTimes = new Map<string, Set<GranuleKey>>()
      const clock: { today?: ScheduleDay } = {}

      const draftFrom = (row: Poll, rows: PollOption[]): QuestionDraft => {
        const fresh = blankQuestion()
        // The source's kind and number come across; a number it did not set
        // leaves the form's default for that kind. A budget's number is its
        // budget, which has a box of its own, and its kind is a choice with
        // the budget variant.
        const number = row.kind_value ?? null
        const budgeted = isBudgetKind(row.kind)
        const timed = row.schedule != null
        const blank: QuestionDraft = {
          ...fresh,
          kind: choiceOfKind(row.kind),
          kindNumbers:
            number === null || budgeted
              ? fresh.kindNumbers
              : { ...fresh.kindNumbers, [choiceOfKind(row.kind)]: number },
          budget: budgeted && number !== null ? number : '',
          similar: row.kind !== 'mixed_groups',
          variant: budgeted ? 'budget' : timed ? 'time' : null,
        }
        const parsed = timed ? pollScheduleSchema.safeParse(row.schedule) : null
        const grid = parsed?.success ? parsed.data : null

        if (timed) {
          if (!grid) {
            setError(
              "That poll's calendar could not be read, so this copy has its title and settings but none of its times. Mark the days and hours below.",
            )
            return { ...blank, title: row.question_title ?? '' }
          }

          // The copy's length, overlap and offset are the source's, and its
          // grid is the one the form draws for them, which an older poll
          // (stepped on half-hour cells) may not have been drawn on.
          const length = meetingMinutes(grid)
          const base = {
            timezone: grid.timezone,
            window: grid.window,
            granularity: granularityFor(length),
            desired_slots: length / granularityFor(length),
          }
          const overlap = overlaps(grid)
          const drawn = gridFor(base, length, overlap)
          const hours = isDaily(drawn) ? grid.window : snapHours(grid.window, drawn.granularity)

          // Read the painting off the options, onto that grid, then move it
          // forward whole weeks past today (on the poll's clock).
          const read = boundsOf(
            rows.map((option) => option.name),
            grid,
          )
          const copied =
            isDaily(drawn) || drawn.granularity === grid.granularity
              ? read
              : regrid(read, grid.granularity, drawn.granularity, toMinutes(hours.start))
          // A copy moves forward past today; an edit keeps its dates.
          const renewed = editing
            ? { bounds: copied, weeks: 0 }
            : carryForward(copied, todayIn(grid.timezone))
          if (copied.size > 0 && !editing) {
            copiedTimes.set(blank.key, copied)
            clock.today ??= todayIn(grid.timezone)
          }
          return {
            ...blank,
            title: row.question_title ?? '',
            // The source's offset and overlap are choices, so later changes
            // to the dates or the kind must not move them.
            schedule: base,
            overlap,
            // An assignment's places per time copy as the box it was given in.
            placesPerTime: grid.places ?? '',
            offsetPicked: true,
            marked: renewed.bounds,
            days: daysOf(renewed.bounds),
            hours,
            datesMoved: renewed.weeks,
          }
        }

        // A table read, so an option's cost or places are its column, `kind_value`.
        const drafted = rows.map((o) => ({
          ...blankOption(),
          name: o.name,
          description: o.description,
          number: (o as PollOption & { kind_value?: number | null }).kind_value ?? '',
        }))
        return {
          ...blank,
          title: row.question_title ?? '',
          options:
            drafted.length >= 2 ? drafted : [...drafted, blankOption(), blankOption()].slice(0, 2),
        }
      }

      // The questions copied, in order, for a sequel's ballots.
      let sourceRows: Poll[] = []
      if (source.group_id) {
        // Copy every question of the group. Each question carries the whole
        // invite list, so RLS lets the reader see all siblings.
        const groupRes = await supabase
          .from('polls')
          .select('*, candidates(*)')
          .eq('group_id', source.group_id)
          .order('question_position')
          .order('sort_order', { referencedTable: 'candidates' })
        if (cancelled) return

        const rows = (groupRes.data as (Poll & { candidates: PollOption[] })[] | null) ?? []
        sourceRows = rows.length > 1 ? rows : [source as Poll]
        if (rows.length > 1) {
          setMultiQuestion(true)
          setQuestions(rows.map((row) => draftFrom(row, row.candidates ?? [])))
        } else {
          setMultiQuestion(false)
          setQuestions([draftFrom(source as Poll, candidates ?? [])])
        }
      } else {
        setMultiQuestion(false)
        setQuestions([draftFrom(source as Poll, candidates ?? [])])
      }

      let invitees: Invitee[] | null = null
      if (source.mode === 'invite') {
        // `poll_invitees` raises on open polls.
        const { data: inviteeData } = await supabase.rpc('poll_invitees', {
          p_poll_id: sourceId,
        })
        if (cancelled) return
        const rows = (inviteeData as Invitee[]) ?? []
        // The creator is sent every address, beside its name where there is one.
        const allEmails = rows.flatMap((i) => (i.email ? [i.email] : []))
        invitees = rows
        setInviteeNames(
          Object.fromEntries(rows.flatMap((i) => (i.email && i.name ? [[i.email, i.name]] : []))),
        )
        // The creator's own address is the checkbox, not a tag.
        setIncludeSelf(allEmails.includes(myEmail))
        setEmails(allEmails.filter((e) => e !== myEmail))
      }

      // Weighted voters copy across with their weights, which only the
      // creator can read. A question that weighs its voters stays one in a
      // sequel too, since a question takes one variant.
      const sources = source.group_id ? sourceRows : [source as Poll]
      const weighed = await Promise.all(
        sources.map(async (row) => {
          const { data } = await supabase.rpc('get_poll_voter_weights', { p_poll_id: row.id })
          return Array.isArray(data) ? (data as { voter: string; weight: number }[]) : []
        }),
      )
      if (cancelled) return
      if (weighed.some((rows) => rows.length > 0)) {
        setQuestions((prev) =>
          prev.map((question, i) =>
            weighed[i]?.length
              ? {
                  ...question,
                  variant: 'weighted',
                  weights: weighed[i].map((row) => blankCarried(row.voter, row.weight)),
                }
              : question,
          ),
        )
      }

      if (sequel) {
        const carried = await Promise.all(
          sources.map((row, i) => (weighed[i]?.length ? null : sequelOf(row, invitees))),
        )
        if (cancelled) return
        const failed = carried.find((c) => typeof c === 'string')
        if (failed) setError(failed)
        setQuestions((prev) =>
          prev.map((question, i) => {
            const rows = carried[i]
            if (!Array.isArray(rows)) return question
            return {
              ...question,
              variant: 'sequential',
              carried: rows.length
                ? rows.map((row) => blankCarried(row.voter, row.given))
                : [blankCarried()],
            }
          }),
        )
      }

      // A copy of a time poll is nearly always about other dates, so ask for
      // them first. Several time questions move together, from the earliest.
      const today = clock.today
      if (copiedTimes.size > 0 && today) {
        const from = [...copiedTimes.values()].map((bounds) => daysOf(bounds)[0]).sort()[0]
        const suggested = daysOf(carryForward(new Set([granuleKey(from, 0)]), today).bounds)[0]
        setDatePick({ from, suggested, today, copied: copiedTimes })
      }

      setPrefilling(false)
    }

    prefill(sourceId)
    return () => {
      cancelled = true
    }
  }, [sourceId, editing, myEmail, sequel])

  function patchOptions(question: number, edit: (options: OptionDraft[]) => OptionDraft[]) {
    setQuestions((prev) =>
      prev.map((q, i) => (i === question ? { ...q, options: edit(q.options) } : q)),
    )
  }

  function updateOption(question: number, index: number, patch: Partial<OptionDraft>) {
    patchOptions(question, (options) =>
      options.map((o, i) => (i === index ? { ...o, ...patch } : o)),
    )
  }

  function addOption(question: number) {
    const added = blankOption()
    patchOptions(question, (options) => [...options, added])
    setArriving(added.key)
  }

  /**
   * Start a row's exit. It is emptied immediately -- a blank row counts for
   * nothing in validation or submit -- and dropped when its animation ends.
   */
  function removeOption(question: number, key: string) {
    setLeaving((prev) => new Set(prev).add(key))
    patchOptions(question, (options) =>
      options.map((o) => (o.key === key ? { ...o, name: '', description: null } : o)),
    )
  }

  function dropOption(question: number, key: string) {
    setLeaving((prev) => {
      const rest = new Set(prev)
      rest.delete(key)
      return rest
    })
    patchOptions(question, (options) => options.filter((o) => o.key !== key))
  }

  /**
   * Enter in an option's name or description goes to the next option's name,
   * making one at the end of the list, so a list can be typed without the
   * mouse. Shift+Enter still breaks a line in a description.
   */
  function onOptionEnter(e: KeyboardEvent<HTMLElement>, question: number, index: number) {
    if (e.key !== 'Enter' || e.shiftKey || e.nativeEvent.isComposing) return
    e.preventDefault()
    const options = questions[question].options
    const next = options.slice(index + 1).find((o) => !leaving.has(o.key))
    if (next) document.getElementById(optionNameId(next.key))?.focus()
    else if (options.length < MAX_OPTIONS) addOption(question)
  }

  function updateQuestionTitle(index: number, value: string) {
    setQuestions((prev) => prev.map((q, i) => (i === index ? { ...q, title: value } : q)))
  }

  function openOrAddQuestion(value: string | null) {
    if (value === ADD_QUESTION) addQuestion()
    else setOpenKey(value)
  }

  /** Every edit goes through `reconcileGrid`, which carries the painting onto any new grid. */
  function patchQuestion(index: number, edit: Partial<QuestionDraft>) {
    setQuestions((prev) =>
      prev.map((q, i) => {
        if (i !== index) return q
        const next = reconcileGrid(q, { ...q, ...edit })
        // Given weighted voters, a question starts from another question's
        // weights where it has none of its own: one person, one weight.
        if (variantOf(next) === 'weighted' && variantOf(q) !== 'weighted') {
          const weights = copiedWeights(next, prev)
          if (weights) return { ...next, weights }
        }
        return next
      }),
    )
  }

  function pickOffset(index: number, next: string) {
    patchQuestion(index, {
      schedule: { ...questions[index].schedule, timezone: next },
      offsetPicked: true,
    })
  }

  /**
   * New days, with the offset following them while it is still a guess (this
   * browser's offset on the first day, not today's). Done here rather than in
   * an effect to avoid a state loop.
   */
  function pickDays(index: number, next: string[], marked: Set<GranuleKey>) {
    const question = questions[index]
    const on = [...next].sort()[0]
    const timezone = !question.offsetPicked && on ? viewerOffsetOn(on) : question.schedule.timezone

    patchQuestion(index, {
      days: next,
      marked,
      schedule: { ...question.schedule, timezone },
      datesMoved: 0,
    })
  }

  function addQuestion() {
    const added = blankQuestion()
    setQuestions((prev) => [...prev, added])
    setOpenKey(added.key)
  }

  function removeQuestion(index: number) {
    const left = questions.filter((_, i) => i !== index)
    // Move off a removed open tab to its left neighbour. Set outside the
    // updater, which StrictMode calls twice.
    if (questions[index]?.key === openKey) {
      setOpenKey(left[Math.max(0, index - 1)]?.key ?? null)
    }
    setQuestions(left)
    // One question left is a poll asking one; unlike the switch, this keeps
    // whichever question was not removed.
    if (left.length < 2) setMultiQuestion(false)
  }

  /** On adds an empty second question; off keeps question 1 and drops the rest. */
  function toggleMultiQuestion(on: boolean) {
    setMultiQuestion(on)
    if (on) {
      setQuestions((prev) => (prev.length >= 2 ? prev : [...prev, blankQuestion()]))
    } else {
      setQuestions((prev) => prev.slice(0, 1))
    }
  }

  // Hiding a description discards it, so a poll never carries one its creator can't see.
  function toggleDescription(question: number, index: number) {
    patchOptions(question, (options) =>
      options.map((o, i) =>
        i === index ? { ...o, description: o.description === null ? '' : null } : o,
      ),
    )
  }

  /**
   * `naming` is the answer to VoterNamesModal, which an invite poll showing
   * its voters asks before anything is sent.
   */
  async function handleSubmit(naming?: 'emails' | 'names') {
    setError(null)
    setShowErrors(true)
    if (hasErrors(errors)) {
      // Open the first tab with a problem, then focus the first invalid field
      // (two frames, once the errors and tab are rendered). Errors not on a
      // field are announced instead.
      if (multiQuestion) {
        const firstBad = questions.findIndex((_, index) => questionHasError(errors, index))
        if (firstBad >= 0) setOpenKey(questions[firstBad].key)
      }
      requestAnimationFrame(() =>
        requestAnimationFrame(() => {
          const first = document.querySelector<HTMLElement>('main [aria-invalid="true"]')
          if (first) first.focus()
          else announce('Some of the form needs fixing before the poll can be made')
        }),
      )
      return
    }

    // Shown by address or by name: the creator decides here, once the form is
    // otherwise sound, so the list being named is the one being sent.
    if (!isOpen && votersShown && naming === undefined) {
      setInviteeNames((names) => withKnownNames(names, invitedList ?? [], knownNames))
      setNamingOpen(true)
      return
    }

    // A time question's options are its enumerated windows, sent as ordinary
    // options. Blank option rows are dropped, with their descriptions.
    const cleaned = questions.map((question) => {
      if (!isTimeQuestion(question)) {
        return {
          title: question.title.trim(),
          kind: sentKind(question),
          kind_value: kindValueOf(question),
          schedule: null,
          carried: listedOf(question, isOpen),
          options: question.options
            .map((o) => ({
              name: o.name.trim(),
              description: o.description?.trim() || null,
              number: numberOf(question, o),
            }))
            .filter((o) => o.name),
        }
      }
      // Days that have gone (e.g. form left open past midnight) are dropped,
      // as `validate` counted.
      const marked = fromDay(question.marked, todayIn(question.schedule.timezone))
      const grid = settle(gridOf(question), marked, question.hours)
      return {
        title: question.title.trim(),
        kind: sentKind(question),
        kind_value: kindValueOf(question),
        schedule: grid,
        carried: listedOf(question, isOpen),
        options: enumerateWindows(grid, marked).map((name) => ({
          name,
          description: null,
          // An assignment's windows each carry the places per time.
          number: question.kind === 'assignment' ? (grid.places ?? null) : null,
        })),
      }
    })

    const typedEmails = emails.map((e) => e.trim().toLowerCase()).filter(Boolean)
    const allEmails = Array.from(new Set(includeSelf ? [...typedEmails, myEmail] : typedEmails))
    const only = cleaned[0]
    const inviteeNamesSent =
      !isOpen && naming === 'names'
        ? Object.fromEntries(allEmails.map((email) => [email, inviteeNames[email]?.trim() ?? '']))
        : undefined

    // Each option's number goes as what its kind calls it: `cost` or `places`.
    const groupQuestions = cleaned.map(({ options, ...question }) => {
      const numbered = optionNumberOf(question.kind)
      return {
        ...question,
        options: options.map(({ number, ...o }) => (numbered ? { ...o, [numbered]: number } : o)),
      }
    })

    setSubmitting(true)

    // An edit is one call whatever the poll asks, in the group's shape; the
    // database keeps the first question's row, which is the poll's link.
    if (editing) {
      const { error: rpcError } = await supabase.rpc('update_poll', {
        p_poll_id: editing,
        p_title: title.trim(),
        p_description: description.trim(),
        p_questions: groupQuestions,
        p_emails: isOpen ? [] : allEmails,
        p_mode: mode,
        p_show_voters: votersShown,
        p_show_ballots: publishBallots,
        p_live_results: liveResults,
        p_solicit_options: solicitOptions,
        p_invitee_names: inviteeNamesSent,
      })
      setSubmitting(false)
      setNamingOpen(false)
      if (rpcError) {
        setError(rpcError.message)
        return
      }
      notifications.show({ message: 'Poll updated', color: 'green' })
      navigate(pollPath(editing))
      return
    }

    // One transaction either way, so a failure leaves no half-built poll.
    const { data, error: rpcError } = multiQuestion
      ? await supabase.rpc('create_poll_group', {
          p_title: title.trim(),
          // Required (no DEFAULT in SQL); '' and null end up the same.
          p_description: description.trim(),
          p_questions: groupQuestions,
          p_emails: isOpen ? [] : allEmails,
          p_mode: mode,
          p_show_voters: votersShown,
          p_show_ballots: publishBallots,
          p_live_results: liveResults,
          p_solicit_options: solicitOptions,
          p_invitee_names: inviteeNamesSent,
        })
      : await supabase.rpc('create_poll', {
          p_title: title.trim(),
          p_description: description.trim(),
          p_options: only.options.map((o) => o.name),
          p_emails: isOpen ? [] : allEmails,
          p_mode: mode,
          p_show_voters: votersShown,
          p_show_ballots: publishBallots,
          p_live_results: liveResults,
          p_solicit_options: solicitOptions,
          p_invitee_names: inviteeNamesSent,
          p_carried: only.carried ?? undefined,
          p_kind: only.kind,
          p_schedule: only.schedule ?? undefined,
          p_kind_value: only.kind_value ?? undefined,
          // Omitted when nothing is described. '' stands for none: the SQL
          // nullifies blanks, and `text[]` can't type nullable elements.
          p_option_descriptions: only.options.some((o) => o.description)
            ? only.options.map((o) => o.description ?? '')
            : undefined,
          // A budget's costs or an assignment's places, paired by position
          // like the descriptions. `numeric[]` can't type nullable elements
          // either, but the SQL reads a null place as one.
          p_option_costs: isBudgetKind(only.kind)
            ? only.options.map((o) => o.number ?? 0)
            : only.kind === 'assignment'
              ? (only.options.map((o) => o.number) as number[])
              : undefined,
        })
    setSubmitting(false)
    // Closed either way: a refusal is shown under the form, like any other.
    setNamingOpen(false)

    if (rpcError) {
      setError(rpcError.message)
      return
    }

    notifications.show({ message: 'Poll created', color: 'green' })
    savePollDefaults({
      // Without an account the mode was not a choice, so the saved one stands.
      mode: anonymous ? defaults.mode : mode,
      liveResults,
      showVoters,
      showBallots: publishBallots,
      solicitOptions,
      multiQuestion,
    })
    // The new poll's heading is fully known, so hand it over like a list card
    // does; the title flies from the field to the page. See lib/headingFlight.ts.
    const id = data as string
    const heading: PollHeadingProps = {
      title: title.trim(),
      description: description.trim() || null,
      createdBy: 'you',
      mode,
      showVoters: votersShown,
      showBallots: publishBallots,
      turnout: {
        soliciting: solicitOptions,
        mode,
        votedCount: 0,
        invitedCount: isOpen ? 0 : allEmails.length,
        confirmedCount: 0,
        optionCount: only.options.length,
        questionCount: cleaned.length,
      },
      state: {
        soliciting: solicitOptions,
        resultsAvailable: false,
        closed: false,
        inGroup: multiQuestion,
      },
    }
    launchTitleFlight(id, titleField.current)
    navigate(pollPath(id), { state: { title: heading.title, heading } })
  }

  /**
   * What the question asks for (`kind`), the variant it takes on top (one at
   * most, and only those its choice can take), and its number where it takes
   * one: a dropdown of winners or places, or a budget poll's budget, which is
   * how many winners it can buy. The number is a dropdown rather than a
   * number field: the database counts at most `SCORING_ROWS_MAX` of anything,
   * so there are ten answers at most. What each choice and variant does is
   * explained on `/choices` and `/variants`, each behind the info icon on its
   * own label, which opens in a new tab so the form is not lost.
   */
  function choiceFields(question: QuestionDraft, questionIndex: number) {
    const variant = variantOf(question)
    const budget = variant === 'budget'
    const number = budget ? undefined : CHOICE_NUMBER[question.kind]
    const timed = isTimeQuestion(question)
    const id = `choice-${question.key}`
    const variantId = `variant-${question.key}`
    const columns = 2 + (number || budget ? 1 : 0)
    const variants = VARIANT_ORDER.filter((v) => variantAllowed(v, question.kind))

    return (
      <Stack gap="xs">
        <SimpleGrid cols={{ base: 1, xs: columns }} spacing="xs">
          <Stack gap={2}>
            <InfoLabel htmlFor={id} label="Choice type" about="What each choice does">
              Visit the{' '}
              <Anchor component={Link} to="/choices" target="_blank" inherit>
                list of choices
              </Anchor>{' '}
              to learn about what these options mean.
            </InfoLabel>
            <Select
              id={id}
              allowDeselect={false}
              value={question.kind}
              onChange={(v) => v && patchQuestion(questionIndex, { kind: v as Choice })}
              // On a calendar each reads as times.
              data={CHOICE_ORDER.map((kind) => ({ value: kind, label: choiceLabel(kind, timed) }))}
            />
          </Stack>
          <Stack gap={2}>
            <InfoLabel htmlFor={variantId} label="Variant" about="What each variant does">
              Visit the{' '}
              <Anchor component={Link} to="/variants" target="_blank" inherit>
                poll variants
              </Anchor>{' '}
              to learn about what these options mean.
            </InfoLabel>
            <Select
              id={variantId}
              allowDeselect={false}
              value={variant ?? NO_VARIANT}
              onChange={(v) =>
                v &&
                patchQuestion(questionIndex, { variant: v === NO_VARIANT ? null : (v as Variant) })
              }
              data={[
                { value: NO_VARIANT, label: 'None' },
                ...variants.map((v) => ({ value: v, label: VARIANTS[v].label })),
              ]}
            />
          </Stack>
          {number && (
            <Stack gap={2} justify="flex-end">
              <Select
                label={choiceNumberLabel(question.kind, timed)}
                allowDeselect={false}
                value={String(question.kindNumbers[question.kind] ?? number.numbers.at(-1))}
                onChange={(v) =>
                  v &&
                  patchQuestion(questionIndex, {
                    kindNumbers: { ...question.kindNumbers, [question.kind]: Number(v) },
                  })
                }
                data={number.numbers.map((n) => String(n))}
              />
            </Stack>
          )}
          {budget && (
            // A number field rather than a dropdown: a budget is any amount, in
            // whatever unit the poll is about, so it says none. It stands where
            // the number of winners would: the winners are what it buys.
            <Stack gap={2} justify="flex-end">
              <NumberInput
                label="Budget"
                placeholder="How much there is to spend"
                value={question.budget}
                onChange={(v) => patchQuestion(questionIndex, { budget: v })}
                min={1}
                max={AMOUNT_MAX}
                allowDecimal={false}
                allowNegative={false}
                thousandSeparator=","
                error={shown.budgets[questionIndex]}
              />
            </Stack>
          )}
        </SimpleGrid>
        {question.kind === 'groups' && (
          // Which way the groups are formed: a kind of its own when sent
          // (`sentKind`), a second answer to the one choice here.
          <Select
            label="Objective"
            allowDeselect={false}
            value={question.similar ? 'alike' : 'mixed'}
            onChange={(v) => v && patchQuestion(questionIndex, { similar: v === 'alike' })}
            data={[
              { value: 'alike', label: 'Maximize group similarity' },
              { value: 'mixed', label: 'Minimize group similarity' },
            ]}
          />
        )}
      </Stack>
    )
  }

  /** One question's fields, the same whether in a tab panel or the bare form. */
  function questionFields(question: QuestionDraft, questionIndex: number) {
    return (
      <Stack gap="xs">
        {multiQuestion && (
          <TextInput
            label="Title"
            placeholder="What is this question asking?"
            value={question.title}
            onChange={(e) => updateQuestionTitle(questionIndex, e.currentTarget.value)}
            error={shown.questionTitles[questionIndex]}
            required
          />
        )}

        {choiceFields(question, questionIndex)}

        {variantOf(question) === 'weighted' && (
          <CarriedVoters
            variant="weighted"
            rows={question.weights}
            isOpen={isOpen}
            onChange={(rows) => patchQuestion(questionIndex, { weights: rows })}
            listError={shown.carried[questionIndex]}
            voterError={(i) => shown.carriedVoters[optionKey(questionIndex, i)]}
            givenError={(i) => shown.carriedGiven[optionKey(questionIndex, i)]}
          />
        )}

        {variantOf(question) === 'sequential' && (
          <CarriedVoters
            variant="sequential"
            rows={question.carried}
            isOpen={isOpen}
            onChange={(rows) => patchQuestion(questionIndex, { carried: rows })}
            listError={shown.carried[questionIndex]}
            voterError={(i) => shown.carriedVoters[optionKey(questionIndex, i)]}
            givenError={(i) => shown.carriedGiven[optionKey(questionIndex, i)]}
          />
        )}

        {isTimeQuestion(question) ? (
          <>
            {question.datesMoved > 0 && (
              <Alert color="blue" title="These dates have moved">
                The poll you copied is in the past, so this one asks about the same days of the week{' '}
                {question.datesMoved === 1 ? 'a week' : `${question.datesMoved} weeks`} later. Mark
                different days on the calendar below if that is not where you want it.
              </Alert>
            )}
            {solicitOptions && (
              <Text size="xs" c="dimmed">
                Voters will be able to add more times to the calendar later.
              </Text>
            )}
            {question.kind === 'assignment' && (
              // One number for every window, since there is no row to type
              // one beside; kept in the schedule for windows added later.
              <NumberInput
                label="Capacity per time"
                description="How many voters each time can go to. Voters will not see it."
                placeholder="1"
                value={question.placesPerTime}
                onChange={(v) => patchQuestion(questionIndex, { placesPerTime: v })}
                min={1}
                max={AMOUNT_MAX}
                allowDecimal={false}
                allowNegative={false}
                thousandSeparator=","
                error={shown.places[questionIndex]}
              />
            )}
            <ScheduleFields
              schedule={gridOf(question)}
              overlap={overlapOf(question)}
              several={picksSeveral(question.kind)}
              count={countWindows(
                gridOf(question),
                fromDay(question.marked, todayIn(question.schedule.timezone)),
              )}
              onLengthChange={(minutes) => {
                const granularity = granularityFor(minutes)
                patchQuestion(questionIndex, {
                  schedule: {
                    ...question.schedule,
                    granularity,
                    desired_slots: minutes / granularity,
                  },
                })
              }}
              onOverlapChange={(next) => patchQuestion(questionIndex, { overlap: next })}
              days={question.days}
              hours={question.hours}
              marked={question.marked}
              onDaysChange={(next, marked) => pickDays(questionIndex, next, marked)}
              onHoursChange={(next) => patchQuestion(questionIndex, { hours: next })}
              onOffsetChange={(next) => pickOffset(questionIndex, next)}
              error={shown.schedules[questionIndex]}
            />
          </>
        ) : (
          <>
            <Text size="xs" c="dimmed">
              {solicitOptions
                ? 'Voters will be able to add to this list later.'
                : 'Use + to add a description to an option.'}
              {isBudgetQuestion(question) &&
                ' Give every option a cost. Voters will not see the costs.'}
              {question.kind === 'assignment' &&
                ' Give an option a capacity above 1 to let it go to more than one voter; a blank one has a capacity of 1. Voters will not see the capacities.'}
            </Text>

            {question.options.map((option, index) => (
              <div
                key={option.key}
                className={`${listRow.row} ${option.key === arriving ? listRow.joining : ''} ${
                  leaving.has(option.key) ? listRow.leaving : ''
                }`}
                // Only on a leaving row, so the entrance's end isn't mistaken for it.
                onAnimationEnd={
                  leaving.has(option.key) ? () => dropOption(questionIndex, option.key) : undefined
                }
              >
                <Group className={listRow.content} gap="xs" align="flex-start" wrap="nowrap">
                  <Stack gap={4} style={{ flex: 1 }}>
                    <TextInput
                      value={option.name}
                      onChange={(e) =>
                        updateOption(questionIndex, index, { name: e.currentTarget.value })
                      }
                      placeholder={`Option ${index + 1}`}
                      error={shown.optionNames[optionKey(questionIndex, index)]}
                      autoFocus={option.key === arriving}
                      id={optionNameId(option.key)}
                      enterKeyHint="next"
                      onKeyDown={(e) => onOptionEnter(e, questionIndex, index)}
                    />
                    {option.description !== null && (
                      <DescriptionField
                        value={option.description}
                        onChange={(e) =>
                          updateOption(questionIndex, index, { description: e.currentTarget.value })
                        }
                        placeholder={`Option ${index + 1} description`}
                        error={shown.optionDescriptions[optionKey(questionIndex, index)]}
                        autoFocus
                        enterKeyHint="next"
                        onKeyDown={(e) => onOptionEnter(e, questionIndex, index)}
                      />
                    )}
                  </Stack>
                  {optionNumberOf(sentKind(question)) && (
                    // Voters never see it: they rate each option on its own
                    // merits, and the count weighs the cost or fills the places.
                    <NumberInput
                      w={110}
                      value={option.number}
                      onChange={(v) => updateOption(questionIndex, index, { number: v })}
                      placeholder={isBudgetQuestion(question) ? 'Cost' : 'Capacity'}
                      aria-label={`Option ${index + 1} ${isBudgetQuestion(question) ? 'cost' : 'capacity'}`}
                      min={1}
                      max={AMOUNT_MAX}
                      allowDecimal={false}
                      allowNegative={false}
                      thousandSeparator=","
                      hideControls
                      error={shown.optionNumbers[optionKey(questionIndex, index)]}
                    />
                  )}
                  <DescriptionToggle
                    open={option.description !== null}
                    subject={`option ${index + 1}`}
                    onToggle={() => toggleDescription(questionIndex, index)}
                  />
                  <ActionIcon
                    variant="subtle"
                    color="red"
                    onClick={() => removeOption(questionIndex, option.key)}
                    aria-label="Remove option"
                  >
                    &times;
                  </ActionIcon>
                </Group>
              </div>
            ))}

            {shown.options[questionIndex] && (
              <Text c="var(--mantine-color-error)" size="sm">
                {shown.options[questionIndex]}
              </Text>
            )}
          </>
        )}

        {/* Removing a question is a named button at the foot of the question,
            kept apart from the option rows' × so the two never look alike. */}
        <Group gap="sm" align="center" justify="space-between">
          {isTimeQuestion(question) ? (
            <span />
          ) : (
            <Button
              variant="light"
              size="xs"
              onClick={() => addOption(questionIndex)}
              disabled={question.options.length >= MAX_OPTIONS}
              leftSection={<PlusIcon size={14} aria-hidden />}
            >
              Add option
            </Button>
          )}
          {multiQuestion && (
            <Button
              variant="light"
              size="xs"
              color="orange"
              onClick={() => removeQuestion(questionIndex)}
              w="fit-content"
              leftSection={<TrashIcon size={14} aria-hidden />}
            >
              Remove question
            </Button>
          )}
        </Group>
      </Stack>
    )
  }

  if (prefilling) return <FormSkeleton />

  if (editRefused) {
    return (
      <Stack maw={720} mx="auto" gap="md">
        <Title order={1} size="h2" ta="center">
          Edit poll
        </Title>
        <Alert color="yellow">
          <Stack gap="xs" align="flex-start">
            <Text size="sm">{editRefused}</Text>
            {editing && (
              <Anchor component={Link} to={pollPath(editing)} size="sm">
                Back to the poll
              </Anchor>
            )}
          </Stack>
        </Alert>
      </Stack>
    )
  }

  if (datePick) {
    return (
      <DuplicateDates
        from={datePick.from}
        suggested={datePick.suggested}
        today={datePick.today}
        onPick={(first) => {
          // Every time question moves by the same days from where it was
          // copied, so their spacing holds.
          setQuestions((prev) =>
            prev.map((question) => {
              const copied = datePick.copied.get(question.key)
              if (!isTimeQuestion(question) || !copied) return question
              const marked = startingOn(copied, first, datePick.from)
              return { ...question, marked, days: daysOf(marked), datesMoved: 0 }
            }),
          )
          setDatePick(null)
        }}
      />
    )
  }

  return (
    <Stack maw={720} mx="auto" gap="md">
      <Title order={1} size="h2" ta="center">
        {editing
          ? 'Edit poll'
          : sequel
            ? 'Sequel poll'
            : duplicateOf
              ? 'Duplicate poll'
              : 'New poll'}
      </Title>

      <Stack gap={2}>
        <Title order={2} size="h4" id="poll-title-label">
          Title
          <span aria-hidden="true" style={{ color: 'var(--mantine-color-red-6)' }}>
            {' *'}
          </span>
        </Title>
        <TextInput
          ref={titleField}
          placeholder="A title for your poll"
          value={title}
          onChange={(e) => setTitle(e.currentTarget.value)}
          aria-labelledby="poll-title-label"
          error={shown.title}
          required
        />
      </Stack>

      <Stack gap={2}>
        <Title order={2} size="h4" id="poll-title-description">
          Description
        </Title>
        <Textarea
          placeholder="Optional additional details"
          value={description}
          onChange={(e) => setDescription(e.currentTarget.value)}
          aria-labelledby="poll-title-description"
          error={shown.description}
          autosize
          minRows={2}
        />
      </Stack>

      <Stack gap={2}>
        <Title order={2} size="h4">
          Voters
        </Title>
        <Card withBorder p="sm">
          <Stack gap="xs">
            <SegmentedControl
              value={mode}
              onChange={(v) => setMode(v as PollMode)}
              data={[
                { value: 'invite', label: 'Invited people', disabled: anonymous },
                { value: 'open', label: 'Anyone with the link' },
              ]}
            />
            {anonymous && (
              <Text size="sm" c="dimmed">
                <Anchor component={Link} to="/sign-in" state={{ from: '/new' }}>
                  Sign in
                </Anchor>{' '}
                to invite people by email.
              </Text>
            )}
            {isOpen ? (
              <Alert color="yellow" title="Unauthenticated">
                <Stack gap={4}>
                  <Text size="sm">People can vote more than once by using multiple browsers.</Text>
                </Stack>
              </Alert>
            ) : (
              <>
                <TagsInput
                  description={
                    <>
                      <span className={styles.emailDescriptionShort}>
                        Type an email and press Enter to add it.
                      </span>
                      <span className={styles.emailDescriptionLong}>
                        Type an email and press Enter to add it or paste a comma separated list of
                        emails.
                      </span>
                    </>
                  }
                  placeholder="them@example.com"
                  // A phone keyboard inside a form labels its key "Next" and
                  // moves to the next field without sending Enter, which is
                  // what adds an address. Asking for Enter gets one, so a list
                  // can be typed without leaving the box. The rest keeps the
                  // keyboard from capitalising or correcting an address.
                  enterKeyHint="enter"
                  inputMode="email"
                  autoCapitalize="none"
                  autoCorrect="off"
                  spellCheck={false}
                  value={emails}
                  onChange={setEmails}
                  error={shown.emails}
                  // Past invitees, found by name or address. The value is the
                  // address alone, so the pill shows what is sent; the name
                  // rides in the label, which is what the filter searches.
                  data={inviteeOptions}
                  limit={8}
                  selectFirstOptionOnChange
                  renderOption={({ option }) => {
                    const name = knownNames.get(option.value)
                    return name ? (
                      <Text size="sm" span>
                        {name}{' '}
                        <Text size="sm" c="dimmed" span>
                          {option.value}
                        </Text>
                      </Text>
                    ) : (
                      option.value
                    )
                  }}
                />
                <Group justify="space-between" gap="xs">
                  <Checkbox
                    label={`Include me as a voter (${myEmail})`}
                    checked={includeSelf}
                    onChange={(e) => setIncludeSelf(e.currentTarget.checked)}
                  />
                  {canPickContacts && (
                    <Button
                      variant="default"
                      size="xs"
                      leftSection={<AddressBookIcon size={14} aria-hidden />}
                      onClick={() => void addFromContacts()}
                    >
                      From contacts
                    </Button>
                  )}
                </Group>
              </>
            )}
          </Stack>
        </Card>
      </Stack>

      <Stack gap={2}>
        <Title order={2} size="h4">
          Configuration
        </Title>
        <Card withBorder p="sm">
          <Stack gap="sm">
            <Switch
              checked={liveResults}
              onChange={(e) => setLiveResults(e.currentTarget.checked)}
              label="Show in-progress results"
            />

            {tiedSettings ? (
              <Switch
                checked={votersShown && publishBallots}
                disabled={namingVoters || anyWeighted}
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
                  disabled={namingVoters}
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
            />

            <Switch
              checked={multiQuestion}
              onChange={(e) => toggleMultiQuestion(e.currentTarget.checked)}
              label="Multiple questions"
            />
          </Stack>
        </Card>
      </Stack>

      <Stack gap={2}>
        <Title order={2} size="h4">
          {sectionTitle}
        </Title>
        <Card withBorder p="sm">
          <Stack gap="sm">
            {multiQuestion ? (
              /* One question per tab, mirroring QuestionStrip on the voting
                 side. Every question is validated regardless, and a tab with
                 a problem is marked. */
              <Tabs value={openQuestion} onChange={openOrAddQuestion} keepMounted={false}>
                <Tabs.List>
                  {questions.map((question, questionIndex) => (
                    <Tabs.Tab
                      key={question.key}
                      value={question.key}
                      rightSection={
                        questionHasError(shown, questionIndex) ? (
                          <Text component="span" c="var(--mantine-color-error)" fw={700} size="sm">
                            !
                          </Text>
                        ) : undefined
                      }
                    >
                      <Text component="span" size="sm" truncate maw={160}>
                        {`Question ${questionIndex + 1}`}
                      </Text>
                    </Tabs.Tab>
                  ))}
                  {/* Never the open tab: pressing it adds a question and opens that. */}
                  <Tabs.Tab
                    value={ADD_QUESTION}
                    disabled={questions.length >= MAX_QUESTIONS}
                    aria-label="Add a question"
                    title={
                      questions.length >= MAX_QUESTIONS
                        ? `A poll can ask ${MAX_QUESTIONS} questions.`
                        : 'Add a question to this poll'
                    }
                  >
                    +
                  </Tabs.Tab>
                </Tabs.List>

                {shown.questions && (
                  <Text c="var(--mantine-color-error)" size="sm" mt="xs">
                    {shown.questions}
                  </Text>
                )}

                {questions.map((question, questionIndex) => (
                  <Tabs.Panel key={question.key} value={question.key} pt="xs">
                    {questionFields(question, questionIndex)}
                  </Tabs.Panel>
                ))}
              </Tabs>
            ) : (
              questionFields(questions[0], 0)
            )}
          </Stack>
        </Card>
      </Stack>

      {error && (
        <Text role="alert" c="red" size="sm">
          {error}
        </Text>
      )}

      <Group justify="flex-end">
        <Button
          onClick={() => void handleSubmit()}
          loading={submitting && !namingOpen}
          leftSection={
            editing ? (
              <CheckIcon size={16} aria-hidden />
            ) : duplicateOf ? (
              <CopyIcon size={16} aria-hidden />
            ) : (
              <PlusIcon size={16} aria-hidden />
            )
          }
        >
          {editing
            ? 'Save changes'
            : sequel
              ? 'Create sequel'
              : duplicateOf
                ? 'Create copy'
                : 'Create poll'}
        </Button>
      </Group>

      <VoterNamesModal
        opened={namingOpen}
        emails={invitedList ?? []}
        names={inviteeNames}
        onNamesChange={setInviteeNames}
        onUseEmails={() => void handleSubmit('emails')}
        onUseNames={() => void handleSubmit('names')}
        onClose={() => setNamingOpen(false)}
        submitting={submitting}
      />
    </Stack>
  )
}

/**
 * A field's label with an info mark beside it, opening a popover that points
 * at the page explaining the field. Its links open a new tab, so the form
 * being filled in survives.
 */
function InfoLabel({
  htmlFor,
  label,
  about,
  children,
}: {
  htmlFor: string
  label: string
  /** The info mark's accessible name. */
  about: string
  children: ReactNode
}) {
  return (
    <Group gap={4} wrap="nowrap">
      <Text component="label" htmlFor={htmlFor} size="sm" fw={500}>
        {label}
      </Text>
      <Popover width={260} position="bottom-start" withArrow shadow="md" trapFocus>
        <Popover.Target>
          <ActionIcon variant="subtle" color="gray" size="sm" radius="xl" aria-label={about}>
            <InfoIcon size={16} aria-hidden />
          </ActionIcon>
        </Popover.Target>
        <Popover.Dropdown>
          <Text size="sm">{children}</Text>
        </Popover.Dropdown>
      </Popover>
    </Group>
  )
}

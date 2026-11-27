import {
  blankSchedule,
  countWindows,
  daysOf,
  cellsInHours,
  DEFAULT_HOURS,
  describeLength,
  fromDay,
  gridFor,
  isDaily,
  meetingMinutes,
  regrid,
  snapHours,
  spanOf,
  todayIn,
  toMinutes,
  type Bounds,
  type GranuleKey,
} from './schedule'
import {
  AMOUNT_MAX,
  GIVEN_MAX,
  MAX_CARRIED,
  MAX_INVITEES,
  MAX_OPTIONS,
  MAX_QUESTIONS,
  OPTION_DESCRIPTION_MAX,
  OPTION_NAME_MAX,
  POLL_DESCRIPTION_MAX,
  TITLE_MAX,
  tooLong,
  VOTER_NAME_MAX,
  WEIGHT_MAX,
} from './limits'
import type { DailyWindow, PollKind, PollSchedule } from './types'
import {
  budgetKindOf,
  groupsKindOf,
  CHOICE_NUMBER,
  CHOICE_ORDER,
  DEFAULT_CHOICE_NUMBER,
  optionNumberOf,
  picksSeveral,
  variantAllowed,
  type Choice,
  type Variant,
  VARIANT_ORDER,
} from './choices'

/*
 * The create form's draft model and validation, apart from the page that
 * renders it.
 */

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/

/** One option row. `description` is null when its field is hidden (no description). */
export interface OptionDraft {
  /** Stable identity so a row can animate out; never sent. */
  key: string
  name: string
  description: string | null
  /**
   * The option's number: its cost on a budget question, its places on an
   * option assignment (`optionNumberOf`). What the number box holds, '' while
   * it is empty. Kept whatever the kind, like the calendar, and sent only on a
   * kind that reads one.
   */
  number: number | string
}

let optionSeq = 0

export function blankOption(): OptionDraft {
  optionSeq += 1
  return { key: `option-${optionSeq}`, name: '', description: null, number: '' }
}

/**
 * One question being written. The form always holds a list of these; a
 * single-question poll is one entry whose `title` is never read.
 */
export interface QuestionDraft {
  /** Stable identity for the tab strip; never sent. */
  key: string
  title: string
  options: OptionDraft[]
  /**
   * What the question asks for: the form's *Choice*. A budget poll is stored
   * as a kind of its own (`sentKind`), so this is never a budget kind.
   */
  kind: Choice
  /**
   * The kind's number (winners, places), kept per kind so switching between
   * them and back loses nothing. Only the chosen kind's is sent.
   */
  kindNumbers: Partial<Record<PollKind, number>>
  /** A budget poll's budget, as the number box holds it: '' while empty. */
  budget: number | string
  /**
   * Group formation's direction: groups as alike as can be, or as mixed.
   * Stored as a kind of its own (`sentKind`).
   */
  similar: boolean
  /**
   * The form's *Variant*, or null for none: a time poll, a sequential poll or
   * a budget poll, one at most. Kept whatever the choice, like everything
   * below, and read through `variantOf`, since a choice that cannot take it
   * leaves the question without one.
   */
  variant: Variant | null
  /*
   * The time-poll fields are kept whatever the toggle, so switching a
   * question to a list and back loses nothing on either side; so are the
   * options.
   */
  /**
   * The meeting's length, offset and axis, at the usual cells (half an hour,
   * or a day): what the *Length* select says. The grid actually painted on
   * is `gridOf`, which can draw a back-to-back meeting as one cell.
   */
  schedule: PollSchedule
  /**
   * Whether the times may overlap, or null while that follows the kind
   * (`overlapOf`). Like the offset, a guess until it is chosen.
   */
  overlap: boolean | null
  /** An assignment of times: the places every window gets, '' for one. */
  placesPerTime: number | string
  /** The days on the calendar. Not stored. */
  days: string[]
  /** What a whole-day fill lays down. Not stored. */
  hours: DailyWindow
  /** The painted cells, which become the options. */
  marked: Set<GranuleKey>
  /** Whether the offset was chosen, or is still a guess that follows the dates. */
  offsetPicked: boolean
  /** Weeks a duplicate's dates were moved forward; 0 otherwise. */
  datesMoved: number
  /**
   * A sequential poll's earlier voters: every ballot counts at the weight its
   * voter's stars for earlier winners leave it. Kept whatever the variant.
   */
  carried: CarriedDraft[]
  /**
   * Weighted voters: every voter the question lists, with the weight their
   * ballot counts at. Only they may vote. Kept whatever the variant.
   */
  weights: CarriedDraft[]
}

/**
 * One voter a question lists, by name (an address on an invite poll), with
 * one number: on a sequential question the stars they gave the winners of
 * earlier polls, on one with weighted voters their weight. `number` is what
 * the number box holds, '' while it is empty.
 */
export interface CarriedDraft {
  /** Stable identity for the row; never sent. */
  key: string
  voter: string
  number: number | string
}

let carriedSeq = 0

export function blankCarried(voter = '', number: number | string = ''): CarriedDraft {
  carriedSeq += 1
  return { key: `carried-${carriedSeq}`, voter, number }
}

/**
 * Whether a row was left empty, and so is ignored rather than refused. On an
 * invite poll every invitee has a row (`carriedForInvitees`), so one with no
 * stars is somebody new to the run, counted at the average weight.
 */
const isBlankCarried = (row: CarriedDraft, isOpen: boolean) =>
  row.number === '' && (!isOpen || !row.voter.trim())

/**
 * An invite poll's earlier voters are its invitees, so the rows are the
 * invite list, in its order, each keeping the stars already typed for that
 * address. Rows for anybody not invited go. Returns `rows` itself when
 * nothing would change, so a caller can tell.
 */
export function carriedForInvitees(rows: CarriedDraft[], invited: string[]): CarriedDraft[] {
  const byVoter = new Map(rows.map((row) => [row.voter.trim().toLowerCase(), row]))
  const next = invited.map(
    (email) => byVoter.get(email) ?? { key: `carried-invitee-${email}`, voter: email, number: '' },
  )
  const same = next.length === rows.length && next.every((row, i) => row === rows[i])
  return same ? rows : next
}

/** The earlier voters a question sends, or null for a question that is not sequential. */
export function carriedOf(
  question: QuestionDraft,
  isOpen: boolean,
): { voter: string; given: number }[] | null {
  if (variantOf(question) !== 'sequential') return null
  return question.carried
    .filter((row) => !isBlankCarried(row, isOpen))
    .map((row) => ({
      voter: isOpen ? row.voter.trim() : row.voter.trim().toLowerCase(),
      given: Number(row.number),
    }))
}

/**
 * A question's weighted voters as sent, or null for a question without the
 * variant. Every invitee has a row, and none may be left without a weight
 * (`validateWeights`); an open poll's rows left wholly empty are dropped.
 */
export function weightsOf(
  question: QuestionDraft,
  isOpen: boolean,
): { voter: string; weight: number }[] | null {
  if (variantOf(question) !== 'weighted') return null
  return question.weights
    .filter((row) => !isBlankWeight(row, isOpen))
    .map((row) => ({
      voter: isOpen ? row.voter.trim() : row.voter.trim().toLowerCase(),
      weight: Number(row.number),
    }))
}

/** An open poll's weighted-voter row left wholly empty, and so ignored. */
const isBlankWeight = (row: CarriedDraft, isOpen: boolean) =>
  isOpen && row.number === '' && !row.voter.trim()

/**
 * The list a question sends as its `carried` voters: a sequence's or the
 * weights, whichever its variant takes, and null for neither.
 */
export const listedOf = (question: QuestionDraft, isOpen: boolean) =>
  carriedOf(question, isOpen) ?? weightsOf(question, isOpen)

/**
 * A fresh copy of another question's weighted voters, for a question just
 * given the variant: one person has one weight across a poll, so it is typed
 * once. Null where there is none to copy, or where this question's own list
 * has anything in it already.
 */
export function copiedWeights(
  question: QuestionDraft,
  questions: QuestionDraft[],
): CarriedDraft[] | null {
  if (question.weights.some((row) => row.number !== '' || row.voter.trim())) return null
  const source = questions.find(
    (other) =>
      other.key !== question.key &&
      variantOf(other) === 'weighted' &&
      other.weights.some((row) => row.number !== ''),
  )
  return source ? source.weights.map((row) => blankCarried(row.voter, row.number)) : null
}

let questionSeq = 0

export function blankQuestion(): QuestionDraft {
  questionSeq += 1
  return {
    key: `question-${questionSeq}`,
    title: '',
    options: [blankOption(), blankOption()],
    kind: 'option',
    kindNumbers: { ...DEFAULT_CHOICE_NUMBER },
    budget: '',
    similar: true,
    variant: null,
    schedule: blankSchedule(),
    overlap: null,
    placesPerTime: '',
    days: [],
    hours: { ...DEFAULT_HOURS },
    marked: new Set(),
    offsetPicked: false,
    datesMoved: 0,
    carried: [blankCarried()],
    weights: [blankCarried()],
  }
}

/**
 * A blank question started on the choice and variant a *Try it out* button
 * names (`tryPath`), each ignored unless it is one the form offers. A variant
 * its choice cannot take moves the choice rather than dropping the variant:
 * the press was about the variant, so a budget starts on proportional winners
 * (where the *Variant* select would start it) and a sequence on the best
 * option.
 */
export function startingQuestion(choice: string | null, variant: string | null): QuestionDraft {
  const blank = blankQuestion()
  const picked = CHOICE_ORDER.find((c) => c === choice) ?? blank.kind
  const taken = VARIANT_ORDER.find((v) => v === variant) ?? null
  const kind =
    !taken || variantAllowed(taken, picked) ? picked : taken === 'budget' ? 'multiple' : 'option'
  return reconcileGrid(blank, { ...blank, kind, variant: taken })
}

/** The variant a question takes: the one picked, where its choice can take it. */
export function variantOf(question: QuestionDraft): Variant | null {
  return question.variant && variantAllowed(question.variant, question.kind)
    ? question.variant
    : null
}

/** Whether a question's options are a calendar's windows: the *Time poll* variant. */
export function isTimeQuestion(question: QuestionDraft): boolean {
  return variantOf(question) === 'time'
}

/** Whether a question's options carry costs bought out of a budget: the *Budget poll* variant. */
export function isBudgetQuestion(question: QuestionDraft): boolean {
  return variantOf(question) === 'budget'
}

/**
 * The kind a question is stored as: its choice, that choice with a budget, or
 * group formation kept alike or mixed.
 */
export function sentKind(question: QuestionDraft): PollKind {
  if (isBudgetQuestion(question)) return budgetKindOf(question.kind)
  if (question.kind === 'groups') return groupsKindOf(question.similar)
  return question.kind
}

/**
 * Whether a time question's times overlap: the creator's choice, or else
 * back to back where the question picks several (`picksSeveral`) and
 * overlapping where it picks one, since a start half an hour later can be the
 * one everybody makes.
 */
export function overlapOf(question: QuestionDraft): boolean {
  return question.overlap ?? !picksSeveral(question.kind)
}

/**
 * The grid a time question is painted on, counted on and sent as
 * (`gridFor`), with, on an assignment, the places every window gets. `marked`
 * is in this grid's cells. `window` is settled from the painting separately
 * (`settle`).
 */
export function gridOf(question: QuestionDraft): PollSchedule {
  const grid = gridFor(question.schedule, meetingMinutes(question.schedule), overlapOf(question))
  const places =
    question.kind === 'assignment' && question.placesPerTime !== ''
      ? Number(question.placesPerTime)
      : null
  return places === null ? grid : { ...grid, places }
}

/**
 * A question after an edit, with its painting carried onto the grid the edit
 * leaves it on. A length, a kind or the overlap switch can change the cell
 * size, and with cells of a whole meeting the earliest start is where they
 * count from; whichever moved, the hours are put on the new lattice
 * (`snapHours`) and the painting is re-cut onto it (`regrid`), keeping only
 * whole blocks. Crossing between hours and whole days keeps the days that had
 * anything on them, or lays the hours down on each.
 */
export function reconcileGrid(before: QuestionDraft, after: QuestionDraft): QuestionDraft {
  const was = gridOf(before)
  const now = gridOf(after)
  if (isDaily(was) !== isDaily(now)) {
    const hours = snapHours(after.hours, now.granularity)
    const days = [...new Set([...after.marked].map((key) => key.slice(0, 10)))].sort()
    const marked = new Set<GranuleKey>(
      days.flatMap((day) => cellsInHours(day, hours, now.granularity)),
    )
    return { ...after, hours, marked, days: daysOf(marked) }
  }
  if (isDaily(now)) return after

  const hours = snapHours(after.hours, now.granularity)
  const moved = now.granularity >= 60 && hours.start !== before.hours.start
  if (was.granularity === now.granularity && !moved) return { ...after, hours }
  const marked = regrid(after.marked, was.granularity, now.granularity, toMinutes(hours.start))
  return { ...after, hours, marked, days: daysOf(marked) }
}

/** The number a question sends with its kind: null where the kind takes none. */
export function kindValueOf(question: QuestionDraft): number | null {
  if (isBudgetQuestion(question)) return question.budget === '' ? null : Number(question.budget)
  return CHOICE_NUMBER[question.kind] ? (question.kindNumbers[question.kind] ?? null) : null
}

/**
 * An option's number as sent: a budget's cost or an assignment's places, and
 * null while empty or on any other kind.
 */
export function numberOf(question: QuestionDraft, option: OptionDraft): number | null {
  if (!optionNumberOf(sentKind(question)) || option.number === '') return null
  return Number(option.number)
}

/**
 * The refusal for a budget or a cost that is not a whole number from 1 to
 * `AMOUNT_MAX`, as `validate_amount` has it; null where it is one. '' is
 * empty, which the caller words.
 */
export function amountError(value: number | string): string | null {
  const n = Number(value)
  if (value === '' || !Number.isInteger(n) || n < 1 || n > AMOUNT_MAX) {
    return `A whole number from 1 to ${AMOUNT_MAX.toLocaleString('en-US')}.`
  }
  return null
}

/** Key for an option-level message: question index and row index. */
export function optionKey(question: number, option: number): string {
  return `${question}:${option}`
}

/** One message per field, keyed the way the form is laid out. */
export interface FormErrors {
  title?: string
  description?: string
  emails?: string
  /** About the list of questions as a whole. */
  questions?: string
  /** By question index. */
  schedules: Record<number, string>
  questionTitles: Record<number, string>
  options: Record<number, string>
  /** By `optionKey()`. */
  optionNames: Record<string, string>
  optionDescriptions: Record<string, string>
  /** A cost or a number of places, by `optionKey()`. */
  optionNumbers: Record<string, string>
  /** A budget poll's budget, by question index. */
  budgets: Record<number, string>
  /** An assignment of times' places per time, by question index. */
  places: Record<number, string>
  /**
   * A sequential question's list of earlier voters, or a weighted one's
   * voters, by question index. A question takes one variant, so the two never
   * share a key.
   */
  carried: Record<number, string>
  /** One listed voter's name and number, by `optionKey()` (question, row). */
  carriedVoters: Record<string, string>
  carriedGiven: Record<string, string>
}

export function noErrors(): FormErrors {
  return {
    schedules: {},
    questionTitles: {},
    options: {},
    optionNames: {},
    optionDescriptions: {},
    optionNumbers: {},
    budgets: {},
    places: {},
    carried: {},
    carriedVoters: {},
    carriedGiven: {},
  }
}

export function hasErrors(errors: FormErrors): boolean {
  return Boolean(
    errors.title ||
    errors.description ||
    errors.emails ||
    errors.questions ||
    Object.keys(errors.schedules).length ||
    Object.keys(errors.questionTitles).length ||
    Object.keys(errors.options).length ||
    Object.keys(errors.optionNames).length ||
    Object.keys(errors.optionDescriptions).length ||
    Object.keys(errors.optionNumbers).length ||
    Object.keys(errors.budgets).length ||
    Object.keys(errors.places).length ||
    Object.keys(errors.carried).length ||
    Object.keys(errors.carriedVoters).length ||
    Object.keys(errors.carriedGiven).length,
  )
}

/** Whether a question has anything wrong with it, for the mark on its tab. */
export function questionHasError(errors: FormErrors, questionIndex: number): boolean {
  if (
    errors.questionTitles[questionIndex] ||
    errors.options[questionIndex] ||
    errors.schedules[questionIndex] ||
    errors.budgets[questionIndex] ||
    errors.places[questionIndex] ||
    errors.carried[questionIndex]
  ) {
    return true
  }
  // The colon keeps question 1 from matching 10.
  const prefix = `${questionIndex}:`
  return (
    Object.keys(errors.optionNames).some((key) => key.startsWith(prefix)) ||
    Object.keys(errors.optionDescriptions).some((key) => key.startsWith(prefix)) ||
    Object.keys(errors.optionNumbers).some((key) => key.startsWith(prefix)) ||
    Object.keys(errors.carriedVoters).some((key) => key.startsWith(prefix)) ||
    Object.keys(errors.carriedGiven).some((key) => key.startsWith(prefix))
  )
}

/**
 * A sequential question's earlier voters. Mirrors `insert_carried_weights`:
 * named, once each, an invitee on an invite poll, with stars from 0 to
 * `GIVEN_MAX`. A row left wholly empty is ignored, as is an invitee's row
 * with no stars.
 */
function validateCarried(
  question: QuestionDraft,
  questionIndex: number,
  isOpen: boolean,
  invited: Set<string>,
  errors: FormErrors,
) {
  const rows = question.carried.filter((row) => !isBlankCarried(row, isOpen))
  if (rows.length === 0) {
    errors.carried[questionIndex] = isOpen
      ? 'Add the voters from earlier polls, or choose another variant.'
      : 'Give the stars of at least one invitee who voted in earlier polls, or choose another variant.'
    return
  }
  if (rows.length > MAX_CARRIED) {
    errors.carried[questionIndex] =
      `A sequential poll can carry ${MAX_CARRIED} earlier voters; this one has ${rows.length}.`
  }

  const seen = new Map<string, number>()
  question.carried.forEach((row, index) => {
    if (isBlankCarried(row, isOpen)) return
    const key = optionKey(questionIndex, index)
    const voter = row.voter.trim()
    const folded = voter.toLowerCase()

    if (!voter) {
      errors.carriedVoters[key] = isOpen ? 'Give this voter a name.' : 'Give this voter an email.'
    } else if (!isOpen && !EMAIL_RE.test(folded)) {
      errors.carriedVoters[key] = `"${voter}" doesn't look like an email address.`
    } else if (!isOpen && !invited.has(folded)) {
      errors.carriedVoters[key] = 'Not on the invite list above.'
    } else if (isOpen && voter.length > VOTER_NAME_MAX) {
      errors.carriedVoters[key] = tooLong('A name', voter.length, VOTER_NAME_MAX)
    } else {
      const first = seen.get(folded)
      if (first !== undefined) errors.carriedVoters[key] = `Same as voter ${first + 1}.`
      else seen.set(folded, index)
    }

    const given = row.number === '' ? NaN : Number(row.number)
    if (row.number === '') {
      errors.carriedGiven[key] = 'How many stars did they give earlier winners?'
    } else if (!Number.isFinite(given) || given < 0 || given > GIVEN_MAX) {
      errors.carriedGiven[key] = `From 0 to ${GIVEN_MAX.toLocaleString('en-US')}.`
    }
  })
}

/**
 * A question's weighted voters. Mirrors `insert_carried_weights` and
 * `validate_voter_weight`: named, once each, an invitee on an invite poll,
 * each with a weight (`weightError`). Only listed voters vote, so no
 * invitee's row may be left empty; an open poll's row left wholly empty is
 * ignored.
 */
function validateWeights(
  question: QuestionDraft,
  questionIndex: number,
  isOpen: boolean,
  invited: Set<string>,
  errors: FormErrors,
) {
  const rows = question.weights.filter((row) => !isBlankWeight(row, isOpen))
  if (rows.length === 0) {
    errors.carried[questionIndex] = isOpen
      ? 'Add the voters and their weights, or choose another variant.'
      : 'Add people to the invite list to give them weights, or choose another variant.'
    return
  }
  if (rows.length > MAX_CARRIED) {
    errors.carried[questionIndex] =
      `A poll can list ${MAX_CARRIED} weighted voters; this one has ${rows.length}.`
  }

  const seen = new Map<string, number>()
  question.weights.forEach((row, index) => {
    if (isBlankWeight(row, isOpen)) return
    const key = optionKey(questionIndex, index)
    const voter = row.voter.trim()
    const folded = voter.toLowerCase()

    if (!voter) {
      errors.carriedVoters[key] = 'Give this voter a name.'
    } else if (!isOpen && !invited.has(folded)) {
      errors.carriedVoters[key] = 'Not on the invite list above.'
    } else if (isOpen && voter.length > VOTER_NAME_MAX) {
      errors.carriedVoters[key] = tooLong('A name', voter.length, VOTER_NAME_MAX)
    } else {
      const first = seen.get(folded)
      if (first !== undefined) errors.carriedVoters[key] = `Same as voter ${first + 1}.`
      else seen.set(folded, index)
    }

    const weight = weightError(row.number)
    if (weight) errors.carriedGiven[key] = weight
  })
}

/**
 * The refusal for a weight: '' is none, and otherwise it must be above 0, at
 * most `WEIGHT_MAX`, to two decimal places, as `validate_voter_weight` has it.
 * Null where it is one.
 */
export function weightError(value: number | string): string | null {
  if (value === '') return 'Give them a weight.'
  const n = Number(value)
  if (
    !Number.isFinite(n) ||
    n <= 0 ||
    n > WEIGHT_MAX ||
    Math.abs(Math.round(n * 100) - n * 100) > 1e-6
  ) {
    return `More than 0 and up to ${WEIGHT_MAX.toLocaleString('en-US')}, to two decimal places.`
  }
  return null
}

/**
 * The stored schedule: `window` becomes the union of what is actually
 * painted, or the creator's hours where nothing is (a poll collecting its
 * times), so the grid voters add to starts where the creator's did.
 */
export function settle(schedule: PollSchedule, marked: Bounds, hours: DailyWindow): PollSchedule {
  return { ...schedule, window: marked.size === 0 ? hours : spanOf(marked, schedule) }
}

/**
 * Every rule, in one pass. The page computes this each render and shows it
 * from the first submit on, so a fixed field clears as it is fixed. These
 * mirror `create_poll` and `insert_option`; the database still decides.
 */
export function validate(form: {
  title: string
  description: string
  questions: QuestionDraft[]
  multiQuestion: boolean
  emails: string[]
  includeSelf: boolean
  myEmail: string
  isOpen: boolean
  solicitOptions: boolean
}): FormErrors {
  const errors: FormErrors = noErrors()

  const title = form.title.trim()
  if (!title) errors.title = 'Give the poll a title.'
  else if (title.length > TITLE_MAX) errors.title = tooLong('A title', title.length, TITLE_MAX)

  const description = form.description.trim()
  if (description.length > POLL_DESCRIPTION_MAX) {
    errors.description = tooLong('A description', description.length, POLL_DESCRIPTION_MAX)
  }

  if (form.multiQuestion) {
    if (form.questions.length < 2) {
      errors.questions = 'A multi-question poll needs at least two questions.'
    } else if (form.questions.length > MAX_QUESTIONS) {
      errors.questions = `A poll can ask ${MAX_QUESTIONS} questions; this one asks ${form.questions.length}.`
    }
  }

  // Who an invite poll's earlier voters may be: the people it invites.
  const invited = new Set(
    [...form.emails, ...(form.includeSelf ? [form.myEmail] : [])].map((e) =>
      e.trim().toLowerCase(),
    ),
  )

  form.questions.forEach((question, questionIndex) => {
    if (variantOf(question) === 'sequential') {
      validateCarried(question, questionIndex, form.isOpen, invited, errors)
    }
    if (variantOf(question) === 'weighted') {
      validateWeights(question, questionIndex, form.isOpen, invited, errors)
    }

    if (form.multiQuestion) {
      const questionTitle = question.title.trim()
      if (!questionTitle) {
        errors.questionTitles[questionIndex] = 'Give the question a title.'
      } else if (questionTitle.length > TITLE_MAX) {
        errors.questionTitles[questionIndex] = tooLong(
          'A question title',
          questionTitle.length,
          TITLE_MAX,
        )
      }
    }

    if (isTimeQuestion(question)) {
      // Counted from the same set the submit enumerates (past days dropped),
      // so the numbers quoted here match the options made.
      const marked = fromDay(question.marked, todayIn(question.schedule.timezone))
      const days = daysOf(marked)
      const total = countWindows(gridOf(question), marked)

      if (question.kind === 'assignment' && question.placesPerTime !== '') {
        const places = amountError(question.placesPerTime)
        if (places) errors.places[questionIndex] = places
      }
      const length = describeLength(meetingMinutes(question.schedule))

      // A question collecting its times may start empty.
      if (form.solicitOptions && total === 0) {
        if (days.length > 0) {
          errors.schedules[questionIndex] =
            `Nothing you have marked is ${length} long. Mark a longer stretch, shorten the meeting, or leave the calendar empty and let people add times themselves.`
        }
      } else if (days.length === 0) {
        errors.schedules[questionIndex] = 'Mark the times people can meet on the calendar.'
      } else if (total === 0) {
        errors.schedules[questionIndex] =
          `Nothing you have marked is ${length} long, so there are no times to choose between. Mark a longer stretch, or shorten the meeting.`
      } else if (total < 2 && !form.solicitOptions) {
        errors.schedules[questionIndex] =
          'That leaves one window to choose from. Mark more of the day, shorten the meeting, or add a day.'
      } else if (total > MAX_OPTIONS) {
        errors.schedules[questionIndex] =
          `That is ${total} windows, and a ballot can hold ${MAX_OPTIONS}. ${overlapOf(question) ? 'Turn off overlapping times, or use' : 'Use'} a longer meeting, fewer days, or a narrower part of the day.`
      }
      return
    }

    if (isBudgetQuestion(question)) {
      const budget = amountError(question.budget)
      if (budget) {
        errors.budgets[questionIndex] = question.budget === '' ? 'Give the budget.' : budget
      }
    }

    // Duplicates are case-insensitive and only within one question.
    const seen = new Map<string, number>()
    question.options.forEach((option, index) => {
      const key = optionKey(questionIndex, index)
      const name = option.name.trim()
      if (name.length > OPTION_NAME_MAX) {
        errors.optionNames[key] = tooLong('An option name', name.length, OPTION_NAME_MAX)
      } else if (name) {
        const first = seen.get(name.toLowerCase())
        // Marked on the later row; the first keeps the name.
        if (first !== undefined) errors.optionNames[key] = `Same as option ${first + 1}.`
        else seen.set(name.toLowerCase(), index)
      }

      const optionDescription = option.description?.trim() ?? ''
      if (optionDescription.length > OPTION_DESCRIPTION_MAX) {
        errors.optionDescriptions[key] = tooLong(
          'A description',
          optionDescription.length,
          OPTION_DESCRIPTION_MAX,
        )
      }

      // Every option a budget counts has a cost; a blank row is not an
      // option. An assignment's places may be left blank, for one.
      if (isBudgetQuestion(question) && name) {
        const cost = amountError(option.number)
        if (cost) errors.optionNumbers[key] = option.number === '' ? 'Give it a cost.' : cost
      }
      if (question.kind === 'assignment' && name && option.number !== '') {
        const places = amountError(option.number)
        if (places) errors.optionNumbers[key] = places
      }
    })

    const filled = question.options.filter((o) => o.name.trim()).length
    // A collecting poll may start with none; the floor applies when it opens.
    if (!form.solicitOptions && filled < 2) {
      errors.options[questionIndex] = 'A question needs at least two options.'
    } else if (filled > MAX_OPTIONS) {
      errors.options[questionIndex] =
        `A ballot can only hold ${MAX_OPTIONS} options; this one has ${filled}.`
    }
  })

  if (!form.isOpen) {
    const typed = form.emails.map((e) => e.trim().toLowerCase()).filter(Boolean)
    const invalid = typed.filter((e) => !EMAIL_RE.test(e))
    if (invalid.length) {
      errors.emails =
        invalid.length === 1
          ? `"${invalid[0]}" doesn't look like an email address.`
          : `These don't look like email addresses: ${invalid.join(', ')}.`
    } else {
      // The tag input refuses exact repeats, but not ones differing in case.
      const repeated = typed.filter((e, i) => typed.indexOf(e) !== i)
      if (repeated.length) {
        errors.emails = `${repeated[0]} is on the list twice.`
      } else if (form.includeSelf && typed.includes(form.myEmail)) {
        errors.emails = `You're invited by the checkbox below; remove ${form.myEmail} from the list, or untick it.`
      } else if (typed.length === 0 && !form.includeSelf) {
        errors.emails = 'Invite at least one voter, or include yourself.'
      } else if (typed.length + (form.includeSelf ? 1 : 0) > MAX_INVITEES) {
        errors.emails = `A poll can invite ${MAX_INVITEES} people; this one invites ${typed.length + (form.includeSelf ? 1 : 0)}.`
      }
    }
  }

  return errors
}

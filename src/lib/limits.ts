/**
 * How long the things people type are allowed to be, in one place.
 *
 * Every one of them is also enforced in the database — `insert_option` for
 * the three about an option, `validate_poll_row` for the title and description,
 * `create_poll_group` for the question count — and this file exists so the
 * form can say *which box* is wrong instead of relaying a refusal. Change a
 * number here and change it there in the same breath; the two disagreeing is
 * a field the form accepts and the server rejects.
 *
 * All of them are checked on submit rather than enforced by the field. A
 * `maxLength` that silently swallows the tail of a pasted paragraph tells the
 * writer nothing; a field that goes red and says how far over it is tells
 * them what to cut. The exception is a voter's name, which is one word and
 * already had a hard cap.
 */

export const TITLE_MAX = 100
export const POLL_DESCRIPTION_MAX = 500

/**
 * Matches `insert_option`. Raised from 100, which turned out to be a label's
 * length rather than an option's: real options carry a subtitle, an author, a
 * date, a "(vegetarian)", and a writer eight characters over was being asked
 * to abbreviate the thing being voted on. 150 is still a label; anything
 * longer belongs in the description.
 */
export const OPTION_NAME_MAX = 150
/**
 * Matches `insert_option`. Raised from 500 alongside the name: a description
 * is the one field on a ballot allowed to be prose — the case for an option,
 * a menu, a couple of caveats — and 500 was a paragraph where people were
 * writing two.
 */
export const OPTION_DESCRIPTION_MAX = 900
/**
 * Matches `insert_option` and `insert_poll_options`. Raised from 50 by
 * `0055_schedule_polls.sql`, and the reason it moved is a change of question.
 *
 * 50 was a ceiling on how long a list a person will read to the end before
 * scoring any of it, which is the right question to ask of a list of options
 * and the wrong one to ask of a calendar: a working week of half-hour starts
 * is over a hundred windows, and nobody reads a grid, they scan it. What 500
 * is a ceiling on instead is what the tally can be asked to do while a voter
 * waits for it -- see "A poll that finds a time" in AGENTS.md for what that
 * actually costs.
 *
 * Applied to every poll rather than only to the new kind, because one number
 * is one thing to keep in step, and a ballot long enough to be a problem was
 * never going to be stopped at the fiftieth option anyway.
 */
export const MAX_OPTIONS = 500

/** A name beside a tick on an open poll's roster, not a field to write in. */
export const VOTER_NAME_MAX = 60

/**
 * A sequential question's earlier voters, and the stars each may have given
 * earlier winners. Both match `insert_carried_weights`; the stars are bounded
 * only so a typo of extra zeros is caught, since no run of polls gives that
 * many.
 */
export const MAX_CARRIED = 500
export const GIVEN_MAX = 10000

/**
 * How many people one poll may invite. Matches `guard_invitee_changes`, which
 * also holds an account to a number of invitations a day: every invitation is
 * an email from this app's domain, so both are bounded.
 */
export const MAX_INVITEES = 500

/**
 * A budget poll's budget and each option's cost: whole numbers from 1 to
 * this. Matches `validate_amount`; the ceiling is only there to catch a typo
 * of extra zeros, since the count compares amounts and never sums enough of
 * them to strain a number.
 */
export const AMOUNT_MAX = 1_000_000_000

/**
 * A weighted voter's weight: above 0 and at most this, to two decimal places
 * (units, shares, a percentage). Matches `validate_voter_weight`; the
 * ceiling only catches a typo, as the budget's does.
 */
export const WEIGHT_MAX = 1_000_000_000

/**
 * "Too long, by this much" — the number a writer needs is how much to cut,
 * not what the ceiling was.
 */
export function tooLong(what: string, length: number, max: number): string {
  return `${what} can be ${max} characters; this one is ${length}. Trim ${length - max}.`
}

/**
 * How many questions one poll can ask. Matches `create_poll_group`.
 *
 * A ballot per question, each with its own options to read: a poll long
 * enough that people stop partway has later questions answered by fewer
 * people than its early ones, and there is no honest way to report that as
 * one result.
 */
export const MAX_QUESTIONS = 20

/**
 * The contact form's two fields. Both match `send_contact_message`. The
 * address is the longest a mail server will route; the message is a few
 * screens of text, which is more than a bug report needs and less than
 * anybody filling the table needs.
 */
export const CONTACT_EMAIL_MAX = 254
export const CONTACT_MESSAGE_MAX = 5000

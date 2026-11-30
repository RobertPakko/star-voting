/** Live results: see polls.live_results and `LiveResults`. */

/**
 * Whether a question's tally is drawn while it is still taking votes: the poll
 * was made with live results, the options are a ballot, and somebody has
 * voted. The database's own test is `poll_results_readable`; once the results
 * are final the page draws them the usual way instead.
 */
export function showsLiveResults(state: {
  live: boolean | undefined
  soliciting: boolean
  finished: boolean
  votedCount: number
}): boolean {
  return !!state.live && !state.soliciting && !state.finished && state.votedCount > 0
}

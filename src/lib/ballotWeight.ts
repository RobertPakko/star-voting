import type { BallotSheet } from './types'

/**
 * What a ballot counts as, on a question whose ballots carry weights. The
 * figures are the database's own (`poll_ballot_weights`), so the weights
 * beside the grid are the tally's, and every count is a sum of them.
 *
 * - **Sequential**: drawn from the stars it had given earlier winners
 *   (`given`, N): 5 / (5 + N), scaled so the strongest ballot on the sheet
 *   counts as one. The scale changes no result.
 * - **Weighted voters**: the weight the creator gave its voter (`weight`),
 *   as written. Nothing is scaled, so a total reads in the creator's units.
 */

/** Each ballot's weight, in the sheet's order; null on a sheet that carries none. */
export function sheetWeights(sheet: BallotSheet): number[] | null {
  if (sheet.ballots.some((b) => b.weight !== undefined)) {
    return sheet.ballots.map((b) => b.weight ?? 1)
  }
  if (!sheet.ballots.some((b) => b.given !== undefined)) return null
  const low = Math.min(...sheet.ballots.map((b) => b.given ?? 0))
  return sheet.ballots.map((b) => (5 + low) / (5 + (b.given ?? 0)))
}

/**
 * Each ballot's weight as the grid writes it, in the sheet's order; null on a
 * sheet that carries none. A weighted voter's is the number the creator
 * typed; a sequential ballot's is `formatWeight`'s fraction.
 */
export function sheetWeightLabels(sheet: BallotSheet): string[] | null {
  if (sheet.ballots.some((b) => b.weight !== undefined)) {
    return sheet.ballots.map((b) => String(b.weight ?? 1))
  }
  if (!sheet.ballots.some((b) => b.given !== undefined)) return null
  const low = lowestGiven(sheet)
  return sheet.ballots.map((b) => formatWeight(b.given ?? 0, low))
}

const gcd = (a: number, b: number): number => (b === 0 ? a : gcd(b, a % b))

/**
 * A sequential weight as a reader checks it: an exact fraction where the
 * stars are whole (`2/3`), two places where a newcomer's share made them
 * otherwise, and `1` for a ballot at full strength.
 */
export function formatWeight(given: number, low: number): string {
  const top = 5 + low
  const bottom = 5 + given
  if (Number.isInteger(top) && Number.isInteger(bottom)) {
    const d = gcd(top, bottom)
    return bottom / d === 1 ? String(top / d) : `${top / d}/${bottom / d}`
  }
  return String(Math.round((top / bottom) * 100) / 100)
}

/** The lowest N on a sheet, which every sequential weight on it is scaled by. */
export function lowestGiven(sheet: BallotSheet): number {
  return Math.min(...sheet.ballots.map((b) => b.given ?? 0))
}

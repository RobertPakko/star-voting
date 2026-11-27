import { describe, expect, it } from 'vitest'
import { formatWeight, sheetWeightLabels, sheetWeights } from './ballotWeight'
import type { BallotSheet } from './types'

const sheet = (given: (number | undefined)[]): BallotSheet => ({
  voters_named: true,
  options: [],
  ballots: given.map((g, i) => ({
    voter: `v${i}`,
    scores: {},
    ...(g === undefined ? {} : { given: g }),
  })),
})

describe('ballot weights', () => {
  it('are absent on a sheet with no N', () => {
    expect(sheetWeights(sheet([undefined, undefined]))).toBeNull()
  })

  it('scale the strongest ballot to one', () => {
    expect(sheetWeights(sheet([5, 0, 10]))).toEqual([1 / 2, 1, 1 / 3])
    expect(sheetWeights(sheet([5, 15]))).toEqual([1, 1 / 2])
  })

  it('read as exact fractions where the stars are whole', () => {
    expect(formatWeight(0, 0)).toBe('1')
    expect(formatWeight(5, 0)).toBe('1/2')
    expect(formatWeight(1, 0)).toBe('5/6')
    expect(formatWeight(15, 5)).toBe('1/2')
  })

  it('and to two places where they are not', () => {
    expect(formatWeight(1.923077, 0)).toBe('0.72')
  })
})

describe("weighted voters' weights", () => {
  const weighted = (weights: number[]): BallotSheet => ({
    voters_named: true,
    options: [],
    ballots: weights.map((weight, i) => ({ voter: `v${i}`, scores: {}, weight })),
  })

  it('are as the creator wrote them, nothing scaled', () => {
    expect(sheetWeights(weighted([2, 1, 3]))).toEqual([2, 1, 3])
    expect(sheetWeightLabels(weighted([2.5, 1]))).toEqual(['2.5', '1'])
  })

  it('and a sequential sheet is still labelled by its fractions', () => {
    expect(sheetWeightLabels(sheet([5, 0]))).toEqual(['1/2', '1'])
    expect(sheetWeightLabels(sheet([undefined]))).toBeNull()
  })
})

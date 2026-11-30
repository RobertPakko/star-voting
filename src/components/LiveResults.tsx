import { Suspense } from 'react'
import { Results } from './deferred'
import { ResultsSkeleton } from './Skeletons'
import type { ResultsSource } from './Results'
import type { PollResults, PollSchedule } from '../lib/types'

/**
 * The tally of a poll still taking votes, its bar naming the current winner
 * (see `Results`' `live`). Drawn by
 * both poll pages under the question, where a finished poll draws its result.
 * `version` is whatever the page re-reads on each live signal, so the tally
 * follows the votes.
 */
export function LiveResults({
  source,
  initial,
  options,
  meeting,
  version,
}: {
  source: ResultsSource
  initial: PollResults | null
  options: readonly { id: string; description: string | null }[]
  meeting: { title: string; schedule: PollSchedule } | null
  version: unknown
}) {
  return (
    <Suspense fallback={<ResultsSkeleton options={options.length || undefined} />}>
      <Results
        source={source}
        initial={initial}
        options={options}
        meeting={meeting}
        version={version}
        live
      />
    </Suspense>
  )
}

import { Suspense } from 'react'
import { Stack, Title } from '@mantine/core'
import { Results } from './deferred'
import { ResultsSkeleton } from './Skeletons'
import type { ResultsSource } from './Results'
import type { PollResults, PollSchedule } from '../lib/types'

/**
 * The tally of a poll still taking votes, under a heading saying so. Drawn by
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
    <Stack gap={2}>
      <Title order={2} size="h4">
        Results so far
      </Title>
      <Suspense fallback={<ResultsSkeleton options={options.length || undefined} />}>
        <Results
          source={source}
          initial={initial}
          options={options}
          meeting={meeting}
          version={version}
        />
      </Suspense>
    </Stack>
  )
}

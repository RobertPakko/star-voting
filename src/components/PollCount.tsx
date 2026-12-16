import { useCallback, useState } from 'react'
import { Text } from '@mantine/core'
import { supabase } from '../lib/supabase'
import { useLiveStream } from '../lib/useLiveStream'
import { RollingBadge } from './PollTags'

/** Where the last count this browser saw is kept, to draw before the read lands. */
const KEY = 'star-voting:poll-count'

/** The topic `count_poll_created` tells whenever a poll is made. */
const TOPIC = 'poll-count'

function remembered(): number | null {
  try {
    const held = Number(localStorage.getItem(KEY))
    return Number.isSafeInteger(held) && held > 0 ? held : null
  } catch {
    return null
  }
}

/**
 * The home page's subtitle: "Used for N polls and counting". N is `poll_count()`, a
 * running total the database only ever raises (polls are purged, the count
 * is not), and it rolls over like the poll pages' count badge whenever a poll
 * is made while the page is open.
 *
 * The line is drawn at once from the last count this browser saw, so the read
 * landing moves nothing but the number. A browser that has never seen one
 * holds the line's place, invisible, until the read lands; one whose read
 * fails finishes the heading another way ("using STAR and other tools").
 */
export function PollCount() {
  const [count, setCount] = useState(remembered)
  const [failed, setFailed] = useState(false)

  const read = useCallback(async () => {
    const { data, error } = await supabase.rpc('poll_count')
    if (error || typeof data !== 'number' || !Number.isSafeInteger(data)) {
      setFailed(true)
      return false
    }
    setCount(data)
    setFailed(false)
    try {
      localStorage.setItem(KEY, String(data))
    } catch {
      // A browser that refuses storage reads afresh every visit.
    }
  }, [])
  useLiveStream(TOPIC, read)

  if (count === null && failed)
    return (
      <Text size="xl" c="dimmed">
        using STAR and other tools
      </Text>
    )

  // Unknown yet: the same line, holding its place, with nothing to read.
  const shown = count ?? 0
  return (
    <Text
      component="div"
      size="xl"
      c="dimmed"
      style={count === null ? { visibility: 'hidden' } : undefined}
      aria-hidden={count === null || undefined}
    >
      Used for <RollingBadge label={shown.toLocaleString()} size="lg" />{' '}
      {shown === 1 ? 'poll' : 'polls'} and counting
    </Text>
  )
}

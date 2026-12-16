import {
  test as base,
  expect,
  type Locator,
  type Page,
  type WebSocketRoute,
} from '@playwright/test'
import AxeBuilder from '@axe-core/playwright'

/** How many polls the home page is told have been made, unless a test says otherwise. */
export const POLL_COUNT = 1234

/**
 * Stands in for Supabase Realtime: every channel the page joins is joined,
 * every push answered, and `broadcast` sends a message on a topic as the
 * database would. Phoenix's text frames are `[join_ref, ref, topic, event,
 * payload]`.
 */
export interface Realtime {
  broadcast: (topic: string, event: string) => void
}

/** Each page's open sockets, for `realtime` to send on. */
const sockets = new WeakMap<Page, Set<WebSocketRoute>>()

/**
 * What every test here shares: a page that fails the test when it reaches for
 * the database or logs an error, and an accessibility check.
 */
export const test = base.extend<{ page: Page; realtime: Realtime }>({
  realtime: async ({ page }, use) => {
    await use({
      broadcast: (topic, event) => {
        const message = { type: 'broadcast', event, payload: {} }
        for (const ws of sockets.get(page) ?? [])
          ws.send(JSON.stringify([null, null, `realtime:${topic}`, 'broadcast', message]))
      },
    })
  },
  page: async ({ page }, use) => {
    const open = new Set<WebSocketRoute>()
    sockets.set(page, open)
    await page.routeWebSocket(/^ws:\/\/127\.0\.0\.1:9\//, (ws) => {
      open.add(ws)
      ws.onClose(() => open.delete(ws))
      ws.onMessage((raw) => {
        if (typeof raw !== 'string') return
        const [joinRef, ref, topic] = JSON.parse(raw) as [string | null, string | null, string]
        if (ref !== null)
          ws.send(
            JSON.stringify([joinRef, ref, topic, 'phx_reply', { status: 'ok', response: {} }]),
          )
      })
    })
    const problems: string[] = []
    // Nothing these pages draw needs the backend; see playwright.config.ts.
    await page.route('http://127.0.0.1:9/**', (route) => {
      problems.push(`request to the database: ${route.request().method()} ${route.request().url()}`)
      return route.abort()
    })
    // The one read the home page makes, answered. Registered after the rule
    // above, so it is tried first.
    await page.route('http://127.0.0.1:9/rest/v1/rpc/poll_count', (route) =>
      route.fulfill({ json: POLL_COUNT }),
    )
    // The donate page's count, answered here rather than by Every.org: a
    // test that passes or fails on somebody else's server is not a test.
    await page.route('https://partners.every.org/**', (route) =>
      route.fulfill({
        json: {
          currency: 'USD',
          raised: '123400',
          supporters: 12,
          goalAmount: '200000',
          goalType: 'AUTOMATIC',
        },
      }),
    )
    page.on('pageerror', (error) => problems.push(`uncaught: ${error.message}`))
    page.on('console', (message) => {
      if (message.type() === 'error') problems.push(`console: ${message.text()}`)
    })
    await use(page)
    expect(problems, 'the page reached for the database or reported an error').toEqual([])
  },
})

export { expect }

/**
 * Waits for every finite animation and transition on the page to finish, so
 * axe measures what the reader is left looking at. A popover, modal or menu
 * fading in is text at part opacity, which axe reads as a contrast failure
 * (and a menu half mounted as a missing child), depending on how far the fade
 * had got when it looked. Mantine starts a transition a frame or two after
 * mounting, so the page is checked again after two frames until nothing is
 * moving; endless ones (skeletons, spinners) are left alone.
 */
async function settled(page: Page) {
  await page.evaluate(async () => {
    const frame = () => new Promise((resolve) => requestAnimationFrame(resolve))
    for (let round = 0; round < 20; round++) {
      await frame()
      await frame()
      const moving = document
        .getAnimations()
        .filter(
          (a) => a.playState === 'running' && a.effect?.getComputedTiming().iterations !== Infinity,
        )
      if (moving.length === 0) return
      await Promise.all(moving.map((a) => a.finished.catch(() => undefined)))
    }
  })
}

/**
 * Runs axe over what is on screen and fails on anything it finds, at any
 * impact. Checked against the WCAG 2.1 A and AA rules, which is the bar the
 * app is held to, plus axe's best-practice set.
 */
export async function expectAccessible(page: Page, label?: string) {
  await settled(page)
  const { violations } = await new AxeBuilder({ page })
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'best-practice'])
    .analyze()
  const summary = violations.map(
    (v) =>
      `${v.id} (${v.impact}): ${v.help}\n${v.nodes.map((n) => `  ${n.target.join(' ')}`).join('\n')}`,
  )
  expect(summary, `accessibility violations${label ? ` on ${label}` : ''}`).toEqual([])
}

/** Switches the app's colour scheme the way the theme menu does, before load. */
export async function setColorScheme(page: Page, scheme: 'light' | 'dark') {
  await page.emulateMedia({ colorScheme: scheme })
  await page.addInitScript((value) => {
    try {
      localStorage.setItem('mantine-color-scheme-value', value)
    } catch {
      // A page that refuses storage still follows the emulated media query.
    }
  }, scheme)
}

/**
 * One star's radio in a ballot row, found by the name a screen reader hears.
 */
export function starRadio(group: Locator, stars: number) {
  return group.getByRole('radio', {
    name: `${stars} ${stars === 1 ? 'star' : 'stars'}`,
    exact: true,
  })
}

/**
 * Score a row, the keyboard way: focus the star's radio and press Space,
 * which `Rating` takes as choosing it.
 *
 * Not a click. Mantine hides the radios at zero size, so Playwright will not
 * click one, and the star's label is no better: while a row's score is 0,
 * `Rating` stacks the hidden 0's label over the first star until a pointer
 * hovers the row. A reader's mouse always does, but Playwright checks what is
 * under the point before it moves there, and scrolls the row on each retry,
 * so the hover never settles.
 */
export async function pressStar(group: Locator, stars: number) {
  await starRadio(group, stars).focus()
  await group.page().keyboard.press('Space')
}

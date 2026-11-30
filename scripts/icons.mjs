// Draws the logo and every icon made from it: public/favicon.svg, logo.png,
// icon-192.png, icon-512.png, icon-maskable-512.png and apple-touch-icon.png.
// Run it after changing the logo: node scripts/icons.mjs
// The link-preview image draws its own copy of the star (og-image.html, then
// node scripts/og-image.mjs), and the intro's footage shows the header's
// logo.png as it was when recorded. See "The icons" in AGENTS.md.
// Needs the Chromium the browser suite uses (npx playwright install chromium).
import { chromium } from '@playwright/test'
import { writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

const out = (name) => fileURLToPath(new URL(`../public/${name}`, import.meta.url))

/** The star, on a 24-unit square. */
const STAR =
  'M12 2 14.94 7.95 21.51 8.91 16.76 13.55 17.88 20.09 12 17 6.12 20.09 7.25 13.55 2.49 8.91 9.06 7.95Z'

/**
 * The logo on a 24-unit square: the star, its points rounded, fading from
 * white to a pale lavender and lifted off the tile by a soft shadow, on the
 * app's diagonal gradient. `rounded` gives the tile its corners (the `any`
 * icons, the favicon, logo.png); without, it is full-bleed (maskable, iOS).
 * `star` is the star's scale about the middle: the maskable icon keeps it
 * inside the middle 80%, which is all Android promises to show.
 */
function logo({ rounded = true, star = 0.865, px } = {}) {
  const size = px ? ` width="${px}" height="${px}"` : ''
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"${size}>
  <defs>
    <linearGradient id="tile" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#7d14ff"/>
      <stop offset="1" stop-color="#47bfff"/>
    </linearGradient>
    <linearGradient id="star" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#fff"/>
      <stop offset="1" stop-color="#e6dcff"/>
    </linearGradient>
    <filter id="lift" x="-20%" y="-20%" width="140%" height="150%">
      <feDropShadow dx="0" dy="0.5" stdDeviation="0.6" flood-color="#2a0a66" flood-opacity="0.35"/>
    </filter>
  </defs>
  <rect width="24" height="24"${rounded ? ' rx="4.3"' : ''} fill="url(#tile)"/>
  <path transform="translate(12 12) scale(${star}) translate(-12 -12)" filter="url(#lift)" fill="url(#star)" stroke="url(#star)" stroke-width="1.2" stroke-linejoin="round" d="${STAR}"/>
</svg>
`
}

writeFileSync(out('favicon.svg'), logo())

const icons = [
  // Transparent outside the corners.
  { name: 'icon-512.png', px: 512 },
  { name: 'icon-192.png', px: 192 },
  // Emails and the header draw this one; its corners are white, which the
  // header's own rounding (a larger radius) clips away.
  { name: 'logo.png', px: 512, background: '#fff' },
  // Square and opaque: Android and iOS apply their own masks.
  { name: 'icon-maskable-512.png', px: 512, rounded: false, star: 0.78 },
  { name: 'apple-touch-icon.png', px: 180, rounded: false },
]

const browser = await chromium.launch()
for (const { name, px, background, rounded, star } of icons) {
  const tab = await browser.newPage({ viewport: { width: px, height: px } })
  await tab.setContent(
    `<body style="margin:0;background:${background ?? 'transparent'}">` +
      `<div style="display:block;line-height:0">${logo({ rounded, star, px })}</div></body>`,
  )
  await tab.screenshot({ path: out(name), omitBackground: !background })
  await tab.close()
}
await browser.close()

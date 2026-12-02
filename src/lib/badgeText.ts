/**
 * How a badge holding somebody's own words is lettered.
 *
 * Mantine draws a badge in bold capitals, which suits the app's own short
 * labels (*Open link*, *In progress*) and nothing anybody typed: a question
 * or an email address in capitals is hard to read and shouts, and capitals
 * change what was written. So a badge whose text came from a person — a
 * question's title, a voter's name or address, the winning option — is
 * spread with this, and keeps its case at a lighter weight. Lower case at a
 * badge's own 11px is too small to read, so it is drawn at 14px, and the
 * badge's fixed height gives way to fit it. The app's fixed labels are left
 * as Mantine draws them.
 */
export const typedBadge = { tt: 'none', fw: 500, fz: 14, h: 'auto', py: 2 } as const

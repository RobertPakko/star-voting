/**
 * The sentences that say why a poll's settings switch is on and held there,
 * shared by the create form and the creator's *Edit configuration*, which
 * apply the same rules (`insert_poll_row`, `insert_carried_weights`,
 * `update_poll_settings`).
 */

/**
 * Why the voter switch is on and fixed while a question is an option
 * assignment or group formation, each of which names voters.
 */
export const ASSIGNMENT_SHOWS_VOTERS = 'An option assignment says who gets which option.'
export const GROUPS_SHOW_VOTERS = 'Group formation says who is in which group.'
/**
 * Why both switches are on and fixed while a question weighs its voters: a
 * weight the creator chose could read a private ballot off the totals, and
 * everybody can check the weights only on a published sheet.
 */
export const WEIGHTS_SHOWN = 'A weighted poll shows who voted and each ballot with its weight.'

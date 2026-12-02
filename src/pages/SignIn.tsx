import { useState } from 'react'
import { ArrowRightIcon, EnvelopeSimpleIcon, SignInIcon } from '@phosphor-icons/react'
import { Link, useLocation, useNavigate } from 'react-router-dom'
import {
  Anchor,
  Button,
  Center,
  Paper,
  PinInput,
  SegmentedControl,
  Stack,
  Text,
  TextInput,
  Title,
} from '@mantine/core'
import { useAuth } from '../lib/auth'
import { BackToHome } from '../components/BackToHome'
import { rememberDestination } from '../lib/shareLink'
import {
  CODE_LENGTH,
  MIN_CODE_LENGTH,
  rememberedSignInMethod,
  rememberSignInMethod,
  type SignInMethod,
} from '../lib/signInMethod'
import { usePageTitle } from '../lib/pageTitle'

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/

/**
 * The whole of the way in, and the choice of two ways in.
 *
 * A link is the default and is easier whenever it works; a code is for the
 * readers it does not work for, and there is no way to tell which those are
 * from here — see lib/signInMethod.ts. The choice is made before the email
 * goes out, because it is what decides which email goes out, and it is
 * remembered so that a reader who needs a code has to say so once.
 *
 * Three states, in one card: the form, then whichever of the two the email
 * that went out was. Only the code state has anything left to do here, which
 * is the point of it — the session it ends in is minted in this window, so
 * nothing about the reader's inbox, its browser, or whether this app is
 * installed can come between them and it.
 *
 * Signed out, the form also offers a way past it: **Continue without an
 * account**, which signs in anonymously and lands on a poll list of one's own,
 * for somebody who wants to run an open poll without giving an address. A
 * reader who took it reaches this card again from the header's Sign in, at
 * `/sign-in`, and is told that what they made comes with them — see
 * lib/carryOver.ts.
 *
 * *Back to homepage* sits above the card on the form and nowhere else: this
 * card is often not a route of its own, and following a link away from it
 * while a code is on its way would throw away the address the code belongs
 * to — and Supabase will not send another for a minute.
 */
export function SignIn() {
  usePageTitle('Sign in')
  const { anonymous, signInWithEmail, verifySignInCode, continueWithoutAccount } = useAuth()
  const location = useLocation()
  const navigate = useNavigate()
  // Where a reader signed in without an account came here from, which is
  // where to put them back once they have one. Their own address is the sign-in
  // screen's, and nobody wants to land on that.
  const from = (location.state as { from?: string } | null)?.from
  const [continuing, setContinuing] = useState(false)
  const [email, setEmail] = useState('')
  const [method, setMethod] = useState<SignInMethod>(rememberedSignInMethod)
  const [sending, setSending] = useState(false)
  // Which email actually went out, and null while none has. Held rather than
  // read back off `method` so the card goes on describing the email in the
  // reader's inbox and not a control they can no longer see.
  const [sent, setSent] = useState<SignInMethod | null>(null)
  const [code, setCode] = useState('')
  const [verifying, setVerifying] = useState(false)
  const [error, setError] = useState<string | null>(null)

  async function handleSubmit() {
    setError(null)
    const trimmed = email.trim().toLowerCase()
    if (!EMAIL_RE.test(trimmed)) {
      setError('Enter a valid email address.')
      return
    }
    setSending(true)
    try {
      // Held for `App` to send the reader on with once there is a session.
      // A link drops the hash route on the way back and has always needed
      // this; a code goes nowhere and keeps the route it was asked from, but
      // the hand-off on the other side is the same one either way, so this
      // is not worth making conditional.
      // At its own address, the screen a reader chose to come to, it sends
      // them on to their list rather than back to itself.
      if (from) rememberDestination(from)
      else if (!anonymous)
        rememberDestination(location.pathname === '/sign-in' ? '/polls' : location.pathname)
      rememberSignInMethod(method)
      await signInWithEmail(trimmed, method)
      // The address the email actually went to, which is the one to name on
      // the card and the one a code has to be redeemed against. Normalising
      // the field rather than holding a second copy of it also means starting
      // over lands back on the form with it already tidied.
      setEmail(trimmed)
      setCode('')
      setSent(method)
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Failed to send the sign-in email.')
    } finally {
      setSending(false)
    }
  }

  async function handleVerify(value: string) {
    if (verifying) return
    setError(null)
    setVerifying(true)
    try {
      await verifySignInCode(email, value)
      // Nothing to do on success. The client saves the session and announces
      // it, `AuthProvider` picks it up, and this screen stops being a route.
    } catch {
      // Supabase answers a wrong code and an expired one with the same
      // message, deliberately, and neither is worth passing on verbatim.
      setError('That code did not work. Check it, or start over for a new one.')
    } finally {
      setVerifying(false)
    }
  }

  async function handleContinue() {
    setError(null)
    setContinuing(true)
    try {
      await continueWithoutAccount()
      // Home rather than wherever the catch-all left them: this card stands in
      // for every address a signed-out reader has no route to, and the list
      // is where a session without an account starts. The one exception is
      // the create form, which is where the intro's *Make your own poll*
      // sends a reader, and a session without an account can make a poll.
      navigate(location.pathname === '/new' ? '/new' : '/polls', { replace: true })
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Could not continue without an account.')
      setContinuing(false)
    }
  }

  function startOver() {
    setSent(null)
    setCode('')
    setError(null)
  }

  return (
    // The main landmark, since this card is drawn outside the app shell.
    <Center component="main" mih="100dvh" px="md" py="xl">
      <Stack gap={0} w={360} maw="100%">
        {!sent && (
          <div>
            <BackToHome />
          </div>
        )}
        <Paper withBorder shadow="sm" p="xl" radius="md" w="100%">
          <Stack align="center" gap="md">
            {/* Decorative: the title beside it already names the app, and this
                card has no header to carry the mark the rest of the app does. */}
            <img
              src={`${import.meta.env.BASE_URL}logo.png`}
              alt=""
              width={64}
              height={64}
              style={{ borderRadius: 14, display: 'block' }}
            />
            <Title order={1} size="h2">
              ChoiceLab
            </Title>
            {sent === 'code' ? (
              <>
                <Text ta="center">
                  Enter the code sent to <strong>{email}</strong>
                </Text>
                <PinInput
                  length={CODE_LENGTH}
                  type="number"
                  // Sized to the card rather than to taste: eight boxes at the
                  // default size are wider than the 360px this sits in.
                  size="xs"
                  gap={6}
                  autoFocus
                  ariaLabel="Sign-in code"
                  value={code}
                  error={!!error}
                  disabled={verifying}
                  onChange={(value) => {
                    setCode(value)
                    setError(null)
                  }}
                  // A full set of boxes is the whole of the intent, and a phone
                  // filling them in from the notification should not then have
                  // to be told to go ahead. The button below is for a code that
                  // was wrong the first time — and for one shorter than the
                  // boxes built for it, which is the mismatch above.
                  onComplete={handleVerify}
                />
                {error && (
                  <Text role="alert" c="red" size="sm" ta="center">
                    {error}
                  </Text>
                )}
                <Button
                  fullWidth
                  loading={verifying}
                  disabled={code.length < MIN_CODE_LENGTH}
                  onClick={() => handleVerify(code)}
                  leftSection={<SignInIcon size={16} aria-hidden />}
                >
                  Sign in
                </Button>
                <Anchor component="button" type="button" size="sm" onClick={startOver}>
                  Start over
                </Anchor>
              </>
            ) : sent === 'link' ? (
              <>
                <Text ta="center">
                  Check <strong>{email}</strong> for a sign-in link. You can close this tab.
                </Text>
                {/* The way out of the case this whole choice exists for: the
                  link arrived and signed them in somewhere that was not
                  here. Back to the form, with the code option a tap away. */}
                <Anchor component="button" type="button" size="sm" onClick={startOver}>
                  Start over
                </Anchor>
              </>
            ) : (
              <>
                <Text c="dimmed" ta="center">
                  Enter your email to sign in
                </Text>
                {anonymous && (
                  <Text size="sm" ta="center">
                    The polls you made without an account will move to the account you sign in to.
                  </Text>
                )}
                <TextInput
                  w="100%"
                  placeholder="you@example.com"
                  value={email}
                  onChange={(e) => setEmail(e.currentTarget.value)}
                  onKeyDown={(e) => e.key === 'Enter' && handleSubmit()}
                />
                <SegmentedControl
                  w="100%"
                  value={method}
                  onChange={(value) => setMethod(value as SignInMethod)}
                  data={[
                    { value: 'link', label: 'Email a link' },
                    { value: 'code', label: 'Email a code' },
                  ]}
                />
                {error && (
                  <Text role="alert" c="red" size="sm">
                    {error}
                  </Text>
                )}
                <Button
                  fullWidth
                  onClick={handleSubmit}
                  loading={sending}
                  leftSection={<EnvelopeSimpleIcon size={16} aria-hidden />}
                >
                  {method === 'link' ? 'Send sign-in link' : 'Send sign-in code'}
                </Button>
                {/* The way past the form, for a reader who wants to run an
                    open poll and give no address; or, for one who already
                    took it, the way back to what they were doing. */}
                {anonymous ? (
                  <Anchor component={Link} to={from && from !== '/' ? from : '/polls'} size="sm">
                    {from && from !== '/' ? 'Go back' : 'Back to your polls'}
                  </Anchor>
                ) : (
                  <Stack gap={4} align="center" w="100%">
                    <Button
                      fullWidth
                      variant="default"
                      onClick={handleContinue}
                      loading={continuing}
                      rightSection={<ArrowRightIcon size={16} aria-hidden />}
                    >
                      Continue without an account
                    </Button>
                  </Stack>
                )}
              </>
            )}
          </Stack>
        </Paper>
      </Stack>
    </Center>
  )
}

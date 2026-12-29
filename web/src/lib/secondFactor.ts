// Two-factor step of sign-in and of a password change. The server asks for the
// code only from people who turned two-factor on, and only after the password
// was right, so the panel shows the field when the server asks and never before.

/** True when the server's refusal means "send a two-factor code (again)". */
export function asksForCode(status: number, message: string): boolean {
  return (
    (status === 401 && message === 'invalid totp code') ||
    (status === 400 && (message === 'totp_code is required' || message === 'invalid verification code'))
  )
}

/** What to tell the person, given whether they had already sent a code. */
export function codeMessage(sentCode: boolean): string {
  return sentCode
    ? 'That code was not accepted. Wait for a new code in your authenticator app, or use a recovery code.'
    : 'Enter the code from your authenticator app, or a recovery code.'
}

/** The request field for a typed code; absent when nothing was typed. */
export function codeField(code: string | undefined): { totp_code?: string } {
  const c = (code ?? '').trim()
  if (!c) return {}
  // Authenticator apps show "123 456"; recovery codes go as typed.
  const digits = c.replace(/\s+/g, '')
  return { totp_code: /^\d{6}$/.test(digits) ? digits : c }
}

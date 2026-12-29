// Login screen — split layout with a branded gradient panel and a clean form.
// Shown when the user is not authenticated.

import { ThemeCycleButton } from '../components/ThemeCycleButton'
import React from 'react'
import { ApiError, login } from '../lib/api'
import { asksForCode, codeMessage } from '../lib/secondFactor'
import { setTokens, setEmail as setSessionEmail } from '../lib/auth'
import { Button, Spinner } from '../components/primitives'
import { AboutFooter } from '../components/AboutFooter'
import './LoginPage.css'

interface LoginPageProps {
  onLoggedIn: () => void
}

export function LoginPage({ onLoggedIn }: LoginPageProps) {
  const [email, setEmail] = React.useState('')
  const [password, setPassword] = React.useState('')
  const [code, setCode] = React.useState('')
  // Set once the server asks for a two-factor code for this account.
  const [needCode, setNeedCode] = React.useState(false)
  const [submitting, setSubmitting] = React.useState(false)
  const [error, setError] = React.useState<string | null>(null)
  const formRef = React.useRef<HTMLFormElement>(null)

  const submit = async (e: React.FormEvent) => {
    e.preventDefault()
    if (submitting) return
    setError(null)
    setSubmitting(true)
    try {
      const tokens = await login(email.trim(), password, needCode ? code : undefined)
      setTokens(tokens)
      setSessionEmail(email.trim())
      onLoggedIn()
    } catch (err) {
      if (err instanceof ApiError && asksForCode(err.status, err.message)) {
        setError(needCode ? codeMessage(code.trim() !== '') : null)
        setNeedCode(true)
        setCode('')
      } else {
        setError(err instanceof Error ? err.message : 'Sign in failed')
      }
    } finally {
      setSubmitting(false)
    }
  }

  return (
    <div className="wb-login">
      <ThemeCycleButton className="wb-theme-cycle-login" />
      <aside className="wb-login-aside">
        <div className="wb-login-brand">
          <span className="wb-login-mark" aria-hidden="true">
            <img
              className="wb-login-logo"
              src="/admin/brand/orbitly-icon-on-accent.svg"
              alt=""
            />
          </span>
          <span className="wb-login-wordmark">Orbitly</span>
        </div>
        <div className="wb-login-aside-body">
          <h2 className="wb-login-aside-title">Self-hosted location sharing, in your control.</h2>
          <p className="wb-login-aside-text">
            See your people on the live map, revisit their day, and manage your
            circle — the same things you can do in the mobile apps. Server
            administrators also get user, build, and server-wide tools.
          </p>
        </div>
        <div className="wb-login-aside-foot"><AboutFooter /></div>
      </aside>

      <main className="wb-login-main">
        <div className="wb-login-card">
          <div className="wb-login-mobile-brand" aria-hidden="true">
            <span className="wb-login-mark">
              <img className="wb-login-logo" src="/admin/brand/orbitly-icon-on-accent.svg" alt="" />
            </span>
            <span className="wb-login-wordmark">Orbitly</span>
          </div>
          <h1 className="wb-login-h1">Sign in</h1>
          <p className="wb-login-sub">Use your Orbitly account to continue.</p>

          <form ref={formRef} onSubmit={submit} className="wb-login-form" noValidate>
            <div className="wb-field">
              <label className="wb-label" htmlFor="wb-email">
                Email
              </label>
              <input
                id="wb-email"
                className="wb-input"
                type="email"
                autoComplete="username"
                placeholder="you@example.com"
                value={email}
                onChange={(e) => {
                  setEmail(e.target.value)
                  setNeedCode(false)
                  setCode('')
                }}
                required
                autoFocus
              />
            </div>

            <div className="wb-field">
              <label className="wb-label" htmlFor="wb-password">
                Password
              </label>
              <input
                id="wb-password"
                className="wb-input"
                type="password"
                autoComplete="current-password"
                placeholder="••••••••"
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                required
              />
            </div>

            {needCode && (
              <div className="wb-field">
                <label className="wb-label" htmlFor="wb-code">
                  Two-factor code
                </label>
                <input
                  id="wb-code"
                  className="wb-input"
                  type="text"
                  autoComplete="one-time-code"
                  autoCapitalize="none"
                  spellCheck={false}
                  aria-describedby="wb-code-help"
                  value={code}
                  onChange={(e) => setCode(e.target.value)}
                  required
                  autoFocus
                />
                <span id="wb-code-help" className="wb-login-code-help">
                  {codeMessage(false)}
                </span>
              </div>
            )}

            {error && (
              <div className="wb-login-error" role="alert">
                <svg width="16" height="16" viewBox="0 0 24 24" fill="none" aria-hidden="true">
                  <path
                    d="M12 8v5m0 3.5h.01M10.3 3.9 2.7 17a2 2 0 0 0 1.7 3h15.2a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0Z"
                    stroke="currentColor"
                    strokeWidth="1.6"
                    strokeLinecap="round"
                    strokeLinejoin="round"
                  />
                </svg>
                <span>{error}</span>
              </div>
            )}

            <Button type="submit" disabled={submitting} className="wb-login-submit">
              {submitting ? (
                <>
                  <Spinner size={16} /> Signing in…
                </>
              ) : (
                'Sign in'
              )}
            </Button>
          </form>

          <p className="wb-login-footnote">
            Don’t have an account? Ask your server administrator to provision one.
          </p>
        </div>
      </main>
    </div>
  )
}

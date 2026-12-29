import React from 'react'
import { getServerVersion } from './api'
import { isAuthenticated, subscribeAuth } from './auth'

/**
 * The running server's build (a commit such as 1a2b3c4, or a git tag such as
 * v0.7.3), or null until known. The server only tells signed-in users, so
 * nothing is asked while signed out; signing in (without a reload) asks then.
 */
export function useServerVersion(): string | null {
  const signedIn = React.useSyncExternalStore(subscribeAuth, isAuthenticated)
  const [version, setVersion] = React.useState<string | null>(null)
  React.useEffect(() => {
    if (!signedIn) return
    let cancelled = false
    getServerVersion()
      .then((r) => {
        if (!cancelled) setVersion(r.version)
      })
      .catch(() => {})
    return () => {
      cancelled = true
    }
  }, [signedIn])
  return signedIn ? version : null
}

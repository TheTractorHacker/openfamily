// Settings > Account: the signed-in person's profile picture, name and
// password, plus Sign out. Everyone sees this page.

import React from 'react'
import {
  ApiError,
  changePassword,
  deleteProfileAvatar,
  getProfile,
  getProfileAvatar,
  updateProfile,
  uploadProfileAvatar,
} from '../lib/api'
import { asksForCode, codeMessage } from '../lib/secondFactor'
import type { Profile } from '../lib/types'
import { useUnsavedChanges } from '../lib/unsaved'
import { Button, Card, Spinner } from '../components/primitives'

const MAX_AVATAR_BYTES = 5 * 1024 * 1024
const ACCEPTED_AVATAR_TYPES = new Set(['image/jpeg', 'image/png'])
const MAX_NAME_LENGTH = 120
const MIN_PASSWORD_LENGTH = 8

type AvatarMutation = 'uploading' | 'removing' | null
type ProfileMessage = { tone: 'success' | 'error'; text: string } | null

interface LoadedProfile {
  profile: Profile
  avatarUrl: string | null
}

interface AccountSettingsProps {
  email: string | null
  onLogout: () => void
}

async function loadProfileWithAvatar(): Promise<LoadedProfile> {
  const profile = await getProfile()
  if (!profile.has_avatar) return { profile, avatarUrl: null }

  try {
    const avatar = await getProfileAvatar()
    return { profile, avatarUrl: URL.createObjectURL(avatar) }
  } catch (error) {
    // A recently removed avatar can race the profile response. Treat a missing
    // image as no avatar, while keeping other failures visible to the user.
    if (error instanceof ApiError && error.status === 404) {
      return {
        profile: { ...profile, has_avatar: false, avatar_updated_at: null },
        avatarUrl: null,
      }
    }
    throw error
  }
}

function profileInitials(name: string): string {
  const words = name.trim().split(/\s+/).filter(Boolean)
  if (words.length === 0) return '?'
  if (words.length === 1) return words[0].slice(0, 2).toUpperCase()
  return `${words[0][0]}${words[words.length - 1][0]}`.toUpperCase()
}

function displayRole(role: Profile['role'] | undefined): string {
  switch (role) {
    case 'admin':
      return 'Administrator'
    case 'member':
      return 'Member'
    case 'child':
      return 'Child'
    default:
      return '—'
  }
}

function avatarUpdatedLabel(profile: Profile | null): string {
  if (!profile?.has_avatar) return 'No profile picture uploaded.'
  if (!profile.avatar_updated_at) return 'Profile picture uploaded.'

  const updated = new Date(profile.avatar_updated_at)
  if (Number.isNaN(updated.getTime())) return 'Profile picture uploaded.'
  return `Updated ${updated.toLocaleString()}.`
}

function messageFromError(error: unknown, fallback: string): string {
  if (error instanceof ApiError) return error.message || fallback
  if (error instanceof Error) return error.message || fallback
  return fallback
}

/**
 * Client-side password form checks. Confirm-match can only happen here; length
 * and "must differ from current" are also enforced by the API.
 */
function passwordFormIssue(
  currentPassword: string,
  newPassword: string,
  confirmPassword: string,
): string | null {
  if (!currentPassword || !newPassword || !confirmPassword) {
    return 'Enter your current password and a new password twice.'
  }
  if (newPassword.length < MIN_PASSWORD_LENGTH) {
    return `New password must be at least ${MIN_PASSWORD_LENGTH} characters.`
  }
  if (newPassword !== confirmPassword) {
    return 'New password and confirmation do not match.'
  }
  if (currentPassword === newPassword) {
    return 'Choose a password that is different from your current one.'
  }
  return null
}

export function AccountSettings({ email, onLogout }: AccountSettingsProps) {
  const fileInputRef = React.useRef<HTMLInputElement>(null)
  const avatarObjectUrlRef = React.useRef<string | null>(null)
  const requestVersionRef = React.useRef(0)
  const [profile, setProfile] = React.useState<Profile | null>(null)
  const [avatarUrl, setAvatarUrl] = React.useState<string | null>(null)
  const [profileLoading, setProfileLoading] = React.useState(true)
  const [profileError, setProfileError] = React.useState<string | null>(null)
  const [mutation, setMutation] = React.useState<AvatarMutation>(null)
  const [avatarMessage, setAvatarMessage] = React.useState<ProfileMessage>(null)
  const [nameDraft, setNameDraft] = React.useState('')
  const nameReadyRef = React.useRef(false)
  const [nameSaving, setNameSaving] = React.useState(false)
  const [nameMessage, setNameMessage] = React.useState<ProfileMessage>(null)
  const [currentPassword, setCurrentPassword] = React.useState('')
  const [newPassword, setNewPassword] = React.useState('')
  const [confirmPassword, setConfirmPassword] = React.useState('')
  const [passwordCode, setPasswordCode] = React.useState('')
  // Set once the server asks for a two-factor code.
  const [needCode, setNeedCode] = React.useState(false)
  const [passwordSaving, setPasswordSaving] = React.useState(false)
  const [passwordMessage, setPasswordMessage] = React.useState<ProfileMessage>(null)

  const replaceAvatarUrl = React.useCallback((nextUrl: string | null) => {
    const previousUrl = avatarObjectUrlRef.current
    if (previousUrl && previousUrl !== nextUrl) URL.revokeObjectURL(previousUrl)
    avatarObjectUrlRef.current = nextUrl
    setAvatarUrl(nextUrl)
  }, [])

  React.useEffect(() => () => {
    if (avatarObjectUrlRef.current) URL.revokeObjectURL(avatarObjectUrlRef.current)
  }, [])

  const refreshProfile = React.useCallback(async (): Promise<boolean> => {
    const requestVersion = ++requestVersionRef.current
    setProfileLoading(true)
    setProfileError(null)

    try {
      const loaded = await loadProfileWithAvatar()
      if (requestVersion !== requestVersionRef.current) {
        if (loaded.avatarUrl) URL.revokeObjectURL(loaded.avatarUrl)
        return false
      }
      setProfile(loaded.profile)
      setNameDraft((current) => (nameReadyRef.current ? current : loaded.profile.name))
      nameReadyRef.current = true
      replaceAvatarUrl(loaded.avatarUrl)
      return true
    } catch (error) {
      if (requestVersion === requestVersionRef.current) {
        setProfileError(messageFromError(error, 'Could not load your account.'))
      }
      return false
    } finally {
      if (requestVersion === requestVersionRef.current) setProfileLoading(false)
    }
  }, [replaceAvatarUrl])

  React.useEffect(() => {
    void refreshProfile()
    return () => {
      // Ignore an in-flight response after unmount or Strict Mode cleanup.
      requestVersionRef.current += 1
    }
  }, [refreshProfile])

  const onFileChange = async (event: React.ChangeEvent<HTMLInputElement>) => {
    const file = event.currentTarget.files?.[0]
    // Allow selecting the same image again after a validation or upload error.
    event.currentTarget.value = ''
    if (!file || mutation) return

    if (!ACCEPTED_AVATAR_TYPES.has(file.type)) {
      setAvatarMessage({ tone: 'error', text: 'Choose a JPEG or PNG image.' })
      return
    }
    if (file.size > MAX_AVATAR_BYTES) {
      setAvatarMessage({ tone: 'error', text: 'Choose an image smaller than 5 MB.' })
      return
    }

    setAvatarMessage(null)
    setMutation('uploading')
    try {
      await uploadProfileAvatar(file)
      const refreshed = await refreshProfile()
      setAvatarMessage(
        refreshed
          ? { tone: 'success', text: 'Profile picture updated.' }
          : {
              tone: 'error',
              text: 'Your picture was uploaded, but the updated profile could not be loaded. Refresh to confirm it.',
            },
      )
    } catch (error) {
      setAvatarMessage({ tone: 'error', text: messageFromError(error, 'Could not upload your profile picture.') })
    } finally {
      setMutation(null)
    }
  }

  const removeAvatar = async () => {
    if (!profile?.has_avatar || mutation) return

    setAvatarMessage(null)
    setMutation('removing')
    try {
      await deleteProfileAvatar()
      const refreshed = await refreshProfile()
      setAvatarMessage(
        refreshed
          ? { tone: 'success', text: 'Profile picture removed.' }
          : {
              tone: 'error',
              text: 'Your picture was removed, but the updated profile could not be loaded. Refresh to confirm it.',
            },
      )
    } catch (error) {
      setAvatarMessage({ tone: 'error', text: messageFromError(error, 'Could not remove your profile picture.') })
    } finally {
      setMutation(null)
    }
  }

  const saveName = async (event: React.FormEvent) => {
    event.preventDefault()
    if (!profile || nameSaving) return

    const name = nameDraft.trim()
    if (!name) {
      setNameMessage({ tone: 'error', text: 'Name is required.' })
      return
    }
    if ([...name].length > MAX_NAME_LENGTH) {
      setNameMessage({ tone: 'error', text: `Name must be ${MAX_NAME_LENGTH} characters or fewer.` })
      return
    }
    if (name === profile.name) return

    setNameMessage(null)
    setNameSaving(true)
    try {
      const updated = await updateProfile(name)
      setProfile((current) => (current ? { ...current, name: updated.name } : current))
      setNameDraft(updated.name)
      setNameMessage({ tone: 'success', text: 'Name updated.' })
    } catch (error) {
      setNameMessage({ tone: 'error', text: messageFromError(error, 'Could not update your name.') })
    } finally {
      setNameSaving(false)
    }
  }

  const savePassword = async (event: React.FormEvent) => {
    event.preventDefault()
    if (passwordSaving) return

    const issue = passwordFormIssue(currentPassword, newPassword, confirmPassword)
    if (issue) {
      setPasswordMessage({ tone: 'error', text: issue })
      return
    }

    setPasswordMessage(null)
    setPasswordSaving(true)
    try {
      await changePassword(currentPassword, newPassword, needCode ? passwordCode : undefined)
      setCurrentPassword('')
      setNewPassword('')
      setConfirmPassword('')
      setPasswordCode('')
      setNeedCode(false)
      setPasswordMessage({ tone: 'success', text: 'Password updated. You are still signed in here.' })
    } catch (error) {
      if (error instanceof ApiError && asksForCode(error.status, error.message)) {
        setPasswordMessage({ tone: 'error', text: codeMessage(passwordCode.trim() !== '') })
        setNeedCode(true)
        setPasswordCode('')
      } else {
        setPasswordMessage({ tone: 'error', text: messageFromError(error, 'Could not update your password.') })
      }
    } finally {
      setPasswordSaving(false)
    }
  }

  const displayName = profile?.name.trim() || profile?.email || email || 'Your account'
  const displayEmail = profile?.email || email || '—'
  const hasAvatar = Boolean(profile?.has_avatar && avatarUrl)
  const avatarControlsDisabled = !profile || mutation !== null
  const nameUnchanged = Boolean(profile && nameDraft.trim() === profile.name)
  useUnsavedChanges(Boolean(profile) && !nameUnchanged, 'Profile name')
  useUnsavedChanges(Boolean(currentPassword || newPassword || confirmPassword), 'Password')

  return (
    <Card className="wb-settings-account">

      <section className="wb-profile-avatar-section" aria-labelledby="wb-profile-picture-title">
        <div className="wb-profile-avatar">
          {avatarUrl ? (
            <img src={avatarUrl} alt={`${displayName}'s profile picture`} />
          ) : profileLoading && !profile ? (
            <Spinner size={24} />
          ) : (
            <span role="img" aria-label={`No profile picture for ${displayName}`}>
              {profileInitials(displayName)}
            </span>
          )}
        </div>

        <div className="wb-profile-avatar-content">
          <h4 id="wb-profile-picture-title" className="wb-profile-avatar-title">Profile picture</h4>
          <p id="wb-profile-picture-help" className="wb-profile-avatar-help">
            JPEG or PNG, up to 5 MB. {avatarUpdatedLabel(profile)}
          </p>
          <input
            ref={fileInputRef}
            id="wb-profile-picture-input"
            className="wb-profile-visually-hidden"
            type="file"
            accept="image/jpeg,image/png,.jpg,.jpeg,.png"
            aria-label="Choose a profile picture"
            aria-describedby="wb-profile-picture-help"
            disabled={avatarControlsDisabled}
            onChange={onFileChange}
          />
          <div className="wb-profile-avatar-actions">
            <Button
              type="button"
              variant="secondary"
              loading={mutation === 'uploading'}
              disabled={avatarControlsDisabled}
              onClick={() => fileInputRef.current?.click()}
            >
              {hasAvatar ? 'Change picture' : 'Upload picture'}
            </Button>
            {profile?.has_avatar && (
              <Button
                type="button"
                variant="danger"
                loading={mutation === 'removing'}
                disabled={avatarControlsDisabled}
                onClick={() => void removeAvatar()}
              >
                Remove
              </Button>
            )}
          </div>
          {avatarMessage && (
            <p
              className={`wb-profile-message wb-profile-message-${avatarMessage.tone}`}
              role={avatarMessage.tone === 'error' ? 'alert' : 'status'}
              aria-live={avatarMessage.tone === 'error' ? 'assertive' : 'polite'}
            >
              {avatarMessage.text}
            </p>
          )}
        </div>
      </section>

      {profileError && (
        <div className="wb-profile-load-error" role="alert">
          <span>{profileError}</span>
          <Button type="button" variant="secondary" size="sm" onClick={() => void refreshProfile()}>
            Try again
          </Button>
        </div>
      )}

      <form className="wb-settings-section" onSubmit={(event) => void saveName(event)}>
        <h4 className="wb-settings-section-title">Profile</h4>
        <label className="wb-field" htmlFor="wb-settings-name">
          <span className="wb-label">Name</span>
          <input
            id="wb-settings-name"
            className="wb-input"
            value={nameDraft}
            onChange={(event) => setNameDraft(event.target.value)}
            maxLength={MAX_NAME_LENGTH}
            autoComplete="name"
            disabled={!profile || nameSaving}
            required
          />
        </label>
        <label className="wb-field" htmlFor="wb-settings-email">
          <span className="wb-label">Email</span>
          <input
            id="wb-settings-email"
            className="wb-input"
            value={profileLoading && !profile ? 'Loading…' : displayEmail}
            readOnly
            autoComplete="username"
          />
        </label>
        <div className="wb-field">
          <span className="wb-label">Role</span>
          <p className="wb-settings-readonly">
            {profileLoading && !profile ? 'Loading…' : displayRole(profile?.role)}
          </p>
        </div>
        <div className="wb-settings-form-actions">
          <Button type="submit" loading={nameSaving} disabled={!profile || nameSaving || nameUnchanged}>
            Save name
          </Button>
        </div>
        {nameMessage && (
          <p
            className={`wb-profile-message wb-profile-message-${nameMessage.tone}`}
            role={nameMessage.tone === 'error' ? 'alert' : 'status'}
            aria-live={nameMessage.tone === 'error' ? 'assertive' : 'polite'}
          >
            {nameMessage.text}
          </p>
        )}
      </form>

      <form className="wb-settings-section" onSubmit={(event) => void savePassword(event)}>
        <h4 className="wb-settings-section-title">Password</h4>
        <p className="wb-settings-section-help">
          At least {MIN_PASSWORD_LENGTH} characters. You stay signed in on this browser; other devices are signed out and public
          share links stop working.
        </p>
        <label className="wb-field" htmlFor="wb-settings-current-password">
          <span className="wb-label">Current password</span>
          <input
            id="wb-settings-current-password"
            className="wb-input"
            type="password"
            value={currentPassword}
            onChange={(event) => setCurrentPassword(event.target.value)}
            autoComplete="current-password"
            disabled={passwordSaving}
            required
          />
        </label>
        <label className="wb-field" htmlFor="wb-settings-new-password">
          <span className="wb-label">New password</span>
          <input
            id="wb-settings-new-password"
            className="wb-input"
            type="password"
            value={newPassword}
            onChange={(event) => setNewPassword(event.target.value)}
            autoComplete="new-password"
            minLength={MIN_PASSWORD_LENGTH}
            disabled={passwordSaving}
            required
          />
        </label>
        <label className="wb-field" htmlFor="wb-settings-confirm-password">
          <span className="wb-label">Confirm new password</span>
          <input
            id="wb-settings-confirm-password"
            className="wb-input"
            type="password"
            value={confirmPassword}
            onChange={(event) => setConfirmPassword(event.target.value)}
            autoComplete="new-password"
            minLength={MIN_PASSWORD_LENGTH}
            disabled={passwordSaving}
            required
          />
        </label>
        {needCode && (
          <label className="wb-field" htmlFor="wb-settings-password-code">
            <span className="wb-label">Two-factor code or recovery code</span>
            <input
              id="wb-settings-password-code"
              className="wb-input"
              type="text"
              value={passwordCode}
              onChange={(event) => setPasswordCode(event.target.value)}
              autoComplete="one-time-code"
              autoCapitalize="none"
              spellCheck={false}
              disabled={passwordSaving}
              required
              autoFocus
            />
          </label>
        )}
        <div className="wb-settings-form-actions">
          <Button type="submit" loading={passwordSaving} disabled={passwordSaving}>
            Change password
          </Button>
        </div>
        {passwordMessage && (
          <p
            className={`wb-profile-message wb-profile-message-${passwordMessage.tone}`}
            role={passwordMessage.tone === 'error' ? 'alert' : 'status'}
            aria-live={passwordMessage.tone === 'error' ? 'assertive' : 'polite'}
          >
            {passwordMessage.text}
          </p>
        )}
      </form>

      <div className="wb-settings-actions">
        <Button variant="danger" onClick={onLogout}>
          Sign out
        </Button>
      </div>
    </Card>
  )
}

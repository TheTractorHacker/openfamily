// API client — a small fetch wrapper that injects the Bearer token, handles
// 401 with a single refresh attempt, and normalizes errors into ApiResult.

import { loadMyGroups } from './myGroups'
import { codeField } from './secondFactor'
import type { MyGroup, MyGroups } from './myGroups'
import { clearTokens, getAccessToken, getRefreshToken, setTokens } from './auth'
import type { DeploymentState, ProfileChoice } from './deploymentProfile'
import type { HaCircleChoice, HaEventKind, HaScope, HaToken } from './haTypes'
import type {
  AdminInvite,
  AdminMember,
  AdminUser,
  ApkStatus,
  ApiResult,
  Family,
  FamilyPlace,
  InviteCode,
  LoginResponse,
  Me,
  Member,
  MemberHistory,
  MyFamily,
  Profile,
  Role,
  SmsSettings,
  DawarichSettings,
  DawarichUser,
  DomainStatus,
  ActivityPage,
  AdminBubble,
  AdminPlace,
  AdminCircle,
  AdminCircleMember,
  AdminBackups,
  BackupSettingsResponse,
  BackupSettingsSubmit,
  AdminHealth,
  AdminBuilds,
  SystemChecks,
  AdminAlertPage,
  MapStyleSettings,
  AdminShareLink,
  AdminSession,
  AuditPage,
  FleetResponse,
  AdminCompat,
} from './types'

const API_BASE = '/api'
const AUTH_BASE = '/auth'

export class ApiError extends Error {
  status: number
  /** Per-field validation messages from the server, when it sent them. */
  fields?: Record<string, string>
  constructor(status: number, message: string, fields?: Record<string, string>) {
    super(message)
    this.status = status
    this.fields = fields
    this.name = 'ApiError'
  }
}

/** Special status meaning "auth required and refresh failed" — handled upstream. */
export const REDIRECT_TO_LOGIN = 'REDIRECT_TO_LOGIN'
export class RedirectToLogin extends Error {
  constructor() {
    super(REDIRECT_TO_LOGIN)
    this.name = 'RedirectToLogin'
  }
}

async function refreshTokens(): Promise<boolean> {
  const refreshToken = getRefreshToken()
  if (!refreshToken) return false
  try {
    const res = await fetch(`${AUTH_BASE}/refresh`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ refresh_token: refreshToken }),
    })
    if (!res.ok) return false
    const tokens = (await res.json()) as LoginResponse
    setTokens(tokens)
    return true
  } catch {
    return false
  }
}

// Paths that already match the Go server (no `/api` prefix). `/family` is
// the same surface the mobile apps use; prepending `/api` 404s and the web
// panel then thinks the signed-in user has no circle.
function isRootApiPath(path: string): boolean {
  return (
    path.startsWith('/api') ||
    path.startsWith('/auth') ||
    path.startsWith('/me') ||
    path.startsWith('/circles') ||
    path.startsWith('/integrations') ||
    path.startsWith('/e2ee') ||
    path.startsWith('/family') ||
    path.startsWith('/ws') ||
    path.startsWith('/devices') ||
    path.startsWith('/locations') ||
    path.startsWith('/alerts') ||
    path.startsWith('/config') ||
    path === '/version' ||
    path.startsWith('/healthz')
  )
}

interface RequestOptions {
  method?: string
  /** A value serialized as JSON. */
  body?: unknown
  /** A body that must be passed to fetch unchanged, such as a File or Blob. */
  rawBody?: BodyInit
  /** Explicit content type for a raw body. */
  contentType?: string
  /** Set to true to skip the auth header (used by login itself). */
  noAuth?: boolean
  /** Expect a binary response instead of JSON. */
  binary?: boolean
  /** Expect a plain-text response instead of JSON. */
  text?: boolean
  /** Override the default Accept header. */
  accept?: string
}

async function request<T>(path: string, opts: RequestOptions = {}): Promise<T> {
  const headers: Record<string, string> = {
    Accept: opts.accept ?? (opts.binary ? '*/*' : 'application/json'),
  }
  if (opts.body !== undefined && opts.rawBody !== undefined) {
    throw new Error('Use either body or rawBody, not both')
  }
  if (opts.body !== undefined) {
    headers['Content-Type'] = 'application/json'
  } else if (opts.rawBody !== undefined && opts.contentType) {
    headers['Content-Type'] = opts.contentType
  }
  if (!opts.noAuth) {
    const token = getAccessToken()
    if (token) headers.Authorization = `Bearer ${token}`
  }

  const requestBody =
    opts.rawBody !== undefined
      ? opts.rawBody
      : opts.body !== undefined
        ? JSON.stringify(opts.body)
        : undefined

  const doFetch = (): Promise<Response> =>
    fetch(path.startsWith('http') ? path : `${isRootApiPath(path) ? '' : API_BASE}${path}`, {
      method: opts.method ?? 'GET',
      headers,
      body: requestBody,
    })

  let res = await doFetch()

  // 401 — try one refresh, then replay once.
  if (res.status === 401 && !opts.noAuth) {
    const refreshed = await refreshTokens()
    if (refreshed) {
      const token = getAccessToken()
      if (token) headers.Authorization = `Bearer ${token}`
      res = await doFetch()
    } else {
      clearTokens()
      throw new RedirectToLogin()
    }
  }

  if (!res.ok) {
    let message = res.statusText || 'Request failed'
    let fields: Record<string, string> | undefined
    try {
      const body = await res.json()
      if (body && typeof body === 'object' && 'fields' in body && body.fields && typeof body.fields === 'object') {
        fields = body.fields as Record<string, string>
      }
      if (body && typeof body === 'object' && 'message' in body) {
        message = String((body as { message: unknown }).message)
      } else if (body && typeof body === 'object' && 'error' in body) {
        message = String((body as { error: unknown }).error)
      }
    } catch {
      // non-JSON error body — keep statusText
    }
    throw new ApiError(res.status, message, fields)
  }

  if (res.status === 204) return undefined as unknown as T
  if (opts.binary) {
    // Caller wants the raw blob.
    return (await res.blob()) as unknown as T
  }
  if (opts.text) {
    // Caller wants plain text (e.g. the updater log tail).
    return (await res.text()) as unknown as T
  }
  return (await res.json()) as T
}

/** Wrap a call so a thrown ApiError becomes a structured ApiResult. */
export async function result<T>(p: Promise<T>): Promise<ApiResult<T>> {
  try {
    const value = await p
    return { ok: true, value }
  } catch (e) {
    if (e instanceof ApiError) {
      return { ok: false, status: e.status, message: e.message }
    }
    // Network / unexpected error.
    return { ok: false, status: 0, message: e instanceof Error ? e.message : 'Network error' }
  }
}

// ---- Auth ----

/** `code`: authenticator or recovery code, for accounts with two-factor on. */
export async function login(email: string, password: string, code?: string): Promise<LoginResponse> {
  return request<LoginResponse>('/auth/login', {
    method: 'POST',
    noAuth: true,
    body: { email, password, ...codeField(code) },
  })
}

// ---- Profile ----

export function getProfile(): Promise<Profile> {
  return request<Profile>('/api/profile')
}

/** Returns the current user's avatar image bytes. */
export function getProfileAvatar(): Promise<Blob> {
  return request<Blob>('/api/profile/avatar', { binary: true, accept: 'image/jpeg, image/png, image/*;q=0.8, */*;q=0.1' })
}

/** Upload a JPEG or PNG avatar as the raw request body. */
export function uploadProfileAvatar(file: File): Promise<void> {
  return request<void>('/api/profile/avatar', {
    method: 'PUT',
    rawBody: file,
    contentType: file.type,
  })
}

/** Remove the current user's avatar. */
export function deleteProfileAvatar(): Promise<void> {
  return request<void>('/api/profile/avatar', { method: 'DELETE' })
}

/** Update the signed-in user's display name. */
export function updateProfile(name: string): Promise<{ name: string }> {
  return request<{ name: string }>('/me', { method: 'PATCH', body: { name } })
}

/**
 * Change the signed-in user's password. Every session ends, so the answer brings
 * new tokens for this browser, which stays signed in. `code`: see login.
 */
export async function changePassword(currentPassword: string, newPassword: string, code?: string): Promise<void> {
  const tokens = await request<LoginResponse>('/auth/password/change', {
    method: 'POST',
    body: { current_password: currentPassword, new_password: newPassword, ...codeField(code) },
  })
  setTokens(tokens)
}

// ---- My account (/me) ----

/** Returns the signed-in account, including role and platform_admin flags. */
export function whoAmI(): Promise<Me> {
  return request<Me>('/me')
}

// ---- My circle — the family-scoped endpoints the mobile apps use ----
// Every authenticated user may call these for their own family; the server
// enforces family-admin rules per action. The web panel uses them so regular
// users get app parity instead of a wall of 403s.

/** Returns the caller's own family plus the caller's role within it. 404 when familyless. */
export function getMyFamily(): Promise<MyFamily> {
  return request<MyFamily>('/family')
}

/** Returns the caller's own circles; the way in for someone who has no family. */
export function listMyCircles(): Promise<MyGroup[]> {
  return request<MyGroup[]>('/circles')
}

/** The caller's family, or their circles when they have no family. 404 only with neither. */
export function getMyGroups(): Promise<MyGroups> {
  return loadMyGroups(getMyFamily, listMyCircles)
}

/** Returns the caller's family members with their last-known location. */
export function listMyFamilyMembers(): Promise<Member[]> {
  return request<Member[]>('/family/members')
}

/** Returns a member of the caller's own family: avatar bytes or 404. */
export function getFamilyMemberAvatar(memberId: string): Promise<Blob> {
  return request<Blob>(`/family/members/${encodeURIComponent(memberId)}/avatar`, {
    binary: true,
    accept: 'image/jpeg, image/png, image/*;q=0.8, */*;q=0.1',
  })
}

/** Returns one member's day trail + visits within the caller's own family. */
export function getFamilyMemberHistory(
  memberId: string,
  from: string,
  to: string,
): Promise<MemberHistory> {
  const q = new URLSearchParams({ from, to })
  return request<MemberHistory>(
    `/family/members/${encodeURIComponent(memberId)}/history?${q.toString()}`,
  )
}

/** Returns saved places shared with the caller's family. 404 when familyless. */
export function listMyPlaces(): Promise<FamilyPlace[]> {
  return request<FamilyPlace[]>('/family/places')
}

/** Renames the caller's family (family admin only). */
export function renameMyFamily(name: string): Promise<{ status: string; name?: string }> {
  return request<{ status: string; name?: string }>('/family', { method: 'PATCH', body: { name } })
}

/** Creates an invite code for the caller's family (family admin only). */
export function createFamilyInviteCode(
  opts?: { role?: Role; max_uses?: number; expires_in_hours?: number },
): Promise<InviteCode> {
  return request<InviteCode>('/family/invites', { method: 'POST', body: opts ?? {} })
}

/** Creates a family and makes the caller its admin. App-parity (not the admin API). */
export function createMyFamily(name: string): Promise<Family> {
  return request<Family>('/families', { method: 'POST', body: { name } })
}

/** Joins a family by consuming an invite code. Only allowed while familyless. */
export function joinFamilyByCode(code: string): Promise<{ status: string }> {
  return request<{ status: string }>('/family/join', { method: 'POST', body: { code } })
}

/** Leaves the caller's family. Blocked for the last admin. */
export function leaveMyFamily(): Promise<{ status: string }> {
  return request<{ status: string }>('/family/leave', { method: 'POST' })
}

/** Changes a member's role inside the caller's family (family admin only). */
export function updateFamilyMemberRole(memberId: string, role: Role): Promise<{ status: string }> {
  return request<{ status: string }>(`/family/members/${encodeURIComponent(memberId)}/role`, {
    method: 'PATCH',
    body: { role },
  })
}

// ---- Admin endpoints ----

export function listFamilies(): Promise<Family[]> {
  return request<Family[]>('/api/admin/families')
}

export function listFamilyMembers(familyId: string): Promise<Member[]> {
  return request<Member[]>(`/api/admin/families/${encodeURIComponent(familyId)}/members`)
}

export function listAllMembers(): Promise<AdminMember[]> {
  return request<AdminMember[]>('/api/admin/members')
}

export function getMemberHistory(memberId: string, from: string, to: string): Promise<MemberHistory> {
  const q = new URLSearchParams({ from, to })
  return request<MemberHistory>(
    `/api/admin/members/${encodeURIComponent(memberId)}/history?${q.toString()}`,
  )
}

/** Downloads a member's raw fixes (admin only) as a GPX or CSV file blob. */
export function exportMemberHistory(
  memberId: string,
  format: 'gpx' | 'csv',
  from: string,
  to: string,
): Promise<Blob> {
  const q = new URLSearchParams({ format, from, to })
  return request<Blob>(
    `/api/admin/members/${encodeURIComponent(memberId)}/history/export?${q.toString()}`,
    { binary: true, accept: format === 'gpx' ? 'application/gpx+xml' : 'text/csv' },
  )
}

/** Returns a member's avatar bytes through the authenticated admin endpoint. */
export function getAdminMemberAvatar(memberId: string): Promise<Blob> {
  return request<Blob>(`/api/admin/members/${encodeURIComponent(memberId)}/avatar`, {
    binary: true,
    accept: 'image/jpeg, image/png, image/*;q=0.8, */*;q=0.1',
  })
}

export function createFamily(name: string): Promise<Family> {
  return request<Family>('/api/admin/families', { method: 'POST', body: { name } })
}

export function renameFamily(familyId: string, name: string): Promise<{ status: string }> {
  return request<{ status: string }>(`/api/admin/families/${encodeURIComponent(familyId)}`, {
    method: 'PATCH',
    body: { name },
  })
}

export function deleteFamily(familyId: string): Promise<{ status: string }> {
  return request<{ status: string }>(`/api/admin/families/${encodeURIComponent(familyId)}`, {
    method: 'DELETE',
  })
}

export function moveMember(
  memberId: string,
  familyId: string,
  role?: Role,
): Promise<{ status: string }> {
  return request<{ status: string }>(`/api/admin/members/${encodeURIComponent(memberId)}/family`, {
    method: 'PATCH',
    body: { family_id: familyId, role },
  })
}

export function listUsers(): Promise<AdminUser[]> {
  return request<AdminUser[]>('/api/admin/users')
}

export function createUser(input: {
  email: string
  password: string
  name: string
  role: Role
  family_id?: string
}): Promise<AdminUser> {
  return request<AdminUser>('/api/admin/users', { method: 'POST', body: input })
}

export function updateUser(
  userId: string,
  input: { name?: string; email?: string; phone?: string },
): Promise<AdminUser> {
  return request<AdminUser>(`/api/admin/users/${encodeURIComponent(userId)}`, {
    method: 'PATCH',
    body: input,
  })
}

export function assignUser(userId: string, familyId: string | null): Promise<AdminUser> {
  return request<AdminUser>(`/api/admin/users/${encodeURIComponent(userId)}/family`, {
    method: 'PATCH',
    body: { family_id: familyId },
  })
}

export function updateUserRole(userId: string, role: Role): Promise<AdminUser> {
  return request<AdminUser>(`/api/admin/users/${encodeURIComponent(userId)}/role`, {
    method: 'PATCH',
    body: { role },
  })
}

export function resetUserPassword(userId: string, password: string): Promise<void> {
  return request<void>(`/api/admin/users/${encodeURIComponent(userId)}/password`, {
    method: 'PATCH',
    body: { password },
  })
}

export function listInvites(): Promise<AdminInvite[]> {
  return request<AdminInvite[]>('/api/admin/invites')
}

export function createInvite(
  familyId: string,
  opts?: { role?: Role; max_uses?: number; expires_in_hours?: number },
): Promise<InviteCode> {
  return request<InviteCode>('/api/admin/invites', {
    method: 'POST',
    body: { family_id: familyId, ...opts },
  })
}

/** Returns a blob; caller should trigger a download. */
export function downloadApk(): Promise<Blob> {
  return request<Blob>('/api/admin/apk', { binary: true })
}

/** Returns metadata for the latest published Android release. */
export function getApkStatus(): Promise<ApkStatus> {
  return request<ApkStatus>('/api/admin/apk/status')
}

export type ThemeSettings = { default_accent: string; default_units?: 'imperial' | 'metric' }

export function getThemeSettings(): Promise<ThemeSettings> {
  return request<ThemeSettings>('/api/admin/settings/theme')
}

export function updateThemeSettings(defaultAccent: string): Promise<ThemeSettings> {
  return request<ThemeSettings>('/api/admin/settings/theme', {
    method: 'PUT',
    body: { default_accent: defaultAccent },
  })
}

// Sends only default_units, so the accent colour is left as it is.
export function updateDefaultUnits(defaultUnits: 'imperial' | 'metric'): Promise<ThemeSettings> {
  return request<ThemeSettings>('/api/admin/settings/theme', {
    method: 'PUT',
    body: { default_units: defaultUnits },
  })
}

export function getSmsSettings(): Promise<SmsSettings> {
  return request<SmsSettings>('/api/admin/settings/sms')
}

export function updateSmsSettings(input: {
  account_sid: string
  auth_token: string
  from: string
  public_base_url: string
}): Promise<SmsSettings> {
  return request<SmsSettings>('/api/admin/settings/sms', { method: 'PUT', body: input })
}

export function clearSmsSettings(): Promise<SmsSettings> {
  return request<SmsSettings>('/api/admin/settings/sms', { method: 'DELETE' })
}

// ---- Dawarich sync (platform admin) ----

export function getDawarich(): Promise<DawarichSettings> {
  return request<DawarichSettings>('/api/admin/settings/dawarich')
}

export function updateDawarich(input: {
  base_url: string
  local_url: string
  api_key: string
  enabled: boolean
  send_unmapped: boolean
  backfill_days: number
}): Promise<DawarichSettings> {
  return request<DawarichSettings>('/api/admin/settings/dawarich', { method: 'PUT', body: input })
}

export function clearDawarich(): Promise<DawarichSettings> {
  return request<DawarichSettings>('/api/admin/settings/dawarich', { method: 'DELETE' })
}

export function testDawarich(): Promise<{ status: string; reached: string }> {
  return request('/api/admin/settings/dawarich/test', { method: 'POST' })
}

export function syncDawarichNow(): Promise<DawarichSettings> {
  return request<DawarichSettings>('/api/admin/settings/dawarich/sync', { method: 'POST' })
}

export function listDawarichUsers(): Promise<DawarichUser[]> {
  return request<DawarichUser[]>('/api/admin/settings/dawarich/users')
}

export function saveDawarichUser(
  userId: string,
  input: { api_key: string; label: string; enabled: boolean; backfill_days: number }
): Promise<DawarichUser[]> {
  return request<DawarichUser[]>(`/api/admin/settings/dawarich/users/${encodeURIComponent(userId)}`, {
    method: 'PUT',
    body: input,
  })
}

export function removeDawarichUser(userId: string): Promise<DawarichUser[]> {
  return request<DawarichUser[]>(`/api/admin/settings/dawarich/users/${encodeURIComponent(userId)}`, {
    method: 'DELETE',
  })
}

// ---- Domain status (platform admin) ----

export function getDomainStatus(): Promise<DomainStatus> {
  return request<DomainStatus>('/api/admin/domain/status')
}

// ---- Server version (any signed-in user, read-only) ----

/** Running server version. Upgrades are done on the host with scripts/upgrade.sh. */
export function getServerVersion(): Promise<{ version: string }> {
  return request<{ version: string }>('/version')
}


// ---- Places editor (platform admin) ----

export function listAdminPlaces(): Promise<AdminPlace[]> {
  return request<AdminPlace[]>('/api/admin/places')
}

export interface AdminPlaceInput {
  family_id?: string
  name?: string
  type?: string
  lat?: number
  lon?: number
  radius_meters?: number
  address?: string
  /** Circle id to share with; null = whole group (update only). */
  circle_id?: string | null
}

export function createAdminPlace(input: AdminPlaceInput): Promise<AdminPlace> {
  return request<AdminPlace>('/api/admin/places', { method: 'POST', body: input })
}

export function updateAdminPlace(id: string, input: AdminPlaceInput): Promise<AdminPlace> {
  return request<AdminPlace>(`/api/admin/places/${encodeURIComponent(id)}`, {
    method: 'PUT',
    body: input,
  })
}

export function deleteAdminPlace(id: string): Promise<{ status: string }> {
  return request<{ status: string }>(`/api/admin/places/${encodeURIComponent(id)}`, {
    method: 'DELETE',
  })
}

// ---- Audit log + sessions (platform admin) ----

export interface AuditQuery {
  before_id?: number
  user_id?: string
  action?: string
  q?: string
  from?: string
  to?: string
  limit?: number
}

function queryString(params: Record<string, string | number | undefined>): string {
  const q = new URLSearchParams()
  for (const [k, v] of Object.entries(params)) {
    if (v !== undefined && v !== '') q.set(k, String(v))
  }
  const s = q.toString()
  return s ? `?${s}` : ''
}

export function listAudit(query: AuditQuery): Promise<AuditPage> {
  return request<AuditPage>(`/api/admin/audit${queryString({ ...query })}`)
}

export function listAuditActions(): Promise<string[]> {
  return request<string[]>('/api/admin/audit/actions')
}

export function listAdminSessions(userId?: string): Promise<AdminSession[]> {
  return request<AdminSession[]>(`/api/admin/sessions${queryString({ user_id: userId })}`)
}

export function revokeAdminSession(id: string): Promise<void> {
  return request<void>(`/api/admin/sessions/${encodeURIComponent(id)}`, { method: 'DELETE' })
}

// ---- Activity feed (platform admin) ----

export function listActivity(query: {
  before?: string
  type?: string
  family_id?: string
  limit?: number
}): Promise<ActivityPage> {
  return request<ActivityPage>(`/api/admin/activity${queryString({ ...query })}`)
}

// ---- Bubbles (platform admin, read-only) ----

export async function listAdminBubbles(): Promise<AdminBubble[]> {
  const r = await request<{ bubbles: AdminBubble[] }>('/api/admin/bubbles')
  return r.bubbles
}

// ---- Share links, circles, invites (platform admin) ----

export function listAdminShareLinks(): Promise<AdminShareLink[]> {
  return request<AdminShareLink[]>('/api/admin/share-links')
}

export function revokeAdminShareLink(id: string): Promise<{ status: string }> {
  return request<{ status: string }>(`/api/admin/share-links/${encodeURIComponent(id)}`, {
    method: 'DELETE',
  })
}

export function listAdminCircles(): Promise<AdminCircle[]> {
  return request<AdminCircle[]>('/api/admin/circles')
}

/** Ends a temporary circle now, or adds hours to its expiry. */
export function updateAdminCircle(
  id: string,
  change: { end: true } | { extend_hours: number },
): Promise<{ status: string }> {
  return request<{ status: string }>(`/api/admin/circles/${encodeURIComponent(id)}`, {
    method: 'PATCH',
    body: change,
  })
}

export function revokeAdminInvite(id: string): Promise<{ status: string }> {
  return request<{ status: string }>(`/api/admin/invites/${encodeURIComponent(id)}`, {
    method: 'DELETE',
  })
}

// ---- Audit CSV export (platform admin) ----

/** Downloads the audit log as CSV with the same filters as the viewer. */
export function exportAuditCsv(query: Omit<AuditQuery, 'before_id' | 'limit'>): Promise<Blob> {
  return request<Blob>(`/api/admin/audit/export${queryString({ ...query })}`, { binary: true, accept: 'text/csv' })
}

// ---- Circle members (platform admin) ----

export function listAdminCircleMembers(circleId: string): Promise<AdminCircleMember[]> {
  return request<AdminCircleMember[]>(`/api/admin/circles/${encodeURIComponent(circleId)}/members`)
}

/** Puts an existing account into a circle (no invite code is used). */
export function addAdminCircleMember(
  circleId: string,
  userId: string,
  role: 'member' | 'admin',
): Promise<{ status: string; circle_id: string }> {
  return request<{ status: string; circle_id: string }>(
    `/api/admin/circles/${encodeURIComponent(circleId)}/members`,
    { method: 'POST', body: { user_id: userId, role } },
  )
}

export function removeAdminCircleMember(circleId: string, userId: string): Promise<{ status: string }> {
  return request<{ status: string }>(
    `/api/admin/circles/${encodeURIComponent(circleId)}/members/${encodeURIComponent(userId)}`,
    { method: 'DELETE' },
  )
}

// ---- System health (platform admin) ----

export function getAdminHealth(): Promise<AdminHealth> {
  return request<AdminHealth>('/api/admin/health')
}

// ---- Backups card (platform admin) ----

export function getAdminBackups(): Promise<AdminBackups> {
  return request<AdminBackups>('/api/admin/backups')
}

/** Queues an immediate backup on the backup service. */
export function runBackupNow(): Promise<{ id: number; status: string }> {
  return request<{ id: number; status: string }>('/api/admin/backups/run', { method: 'POST' })
}

/** Queues an S3 write/read/delete probe on the backup service. */
export function testBackupS3(form?: BackupSettingsSubmit): Promise<{ id: number; status: string }> {
  return request<{ id: number; status: string }>('/api/admin/backups/test-s3', { method: 'POST', body: form })
}

export function getBackupSettings(): Promise<BackupSettingsResponse> {
  return request<BackupSettingsResponse>('/api/admin/backups/settings')
}

/** Saves the form. Credentials are write-only: omit them to keep the stored ones. */
export function putBackupSettings(form: BackupSettingsSubmit): Promise<BackupSettingsResponse> {
  return request<BackupSettingsResponse>('/api/admin/backups/settings', { method: 'PUT', body: form })
}

// ---- Alerts and SOS (platform admin, no coordinates) ----

export async function listAdminAlerts(query: {
  status?: string
  type?: string
  before?: string
  limit?: number
}): Promise<AdminAlertPage> {
  return request<AdminAlertPage>(`/api/admin/alerts${queryString({ ...query })}`)
}

// ---- Map style (platform admin) ----

export function getMapStyleSettings(): Promise<MapStyleSettings> {
  return request<MapStyleSettings>('/api/admin/settings/map-style')
}

export function saveMapStyleSettings(mapStyleUrl: string): Promise<MapStyleSettings> {
  return request<MapStyleSettings>('/api/admin/settings/map-style', {
    method: 'PUT',
    body: { map_style_url: mapStyleUrl },
  })
}

/** Checks a style URL (or the effective one when empty) without saving it. */
export function testMapStyle(mapStyleUrl: string): Promise<{ status: string }> {
  return request<{ status: string }>('/api/admin/settings/map-style/test', {
    method: 'POST',
    body: { map_style_url: mapStyleUrl },
  })
}

// ---- End-to-end encryption keys (platform admin; public data only) ----

export interface E2eeAdminDevice {
  user_id: string
  user_name: string
  email: string
  device_id: string
  fingerprint: string
  digits: string
  short: string
  kind: 'device' | 'recovery'
  label: string
  created_at: string
  revoked_at: string | null
  revoked_reason?: string
}

export interface E2eeAdminCircle {
  id: string
  name: string
  mode: 'off' | 'private'
  epoch: number
  rekey_required: boolean
  updated_at: string | null
  members: number
  wrapped_keys: number
  // Processing lanes (counts only; this page cannot see or change any member's choice).
  // Absent on a server that predates them.
  server_assist?: boolean
  members_server_assisted?: number
  members_phone_only?: number
  legacy_trusted_server?: boolean
}

export function listE2eeKeys(): Promise<{ devices: E2eeAdminDevice[]; circles: E2eeAdminCircle[] }> {
  return request<{ devices: E2eeAdminDevice[]; circles: E2eeAdminCircle[] }>('/api/admin/e2ee/keys')
}

// ---- Private (end-to-end encrypted) circles: raw seam used by src/e2ee ----
// These calls carry only public keys, wrapped (encrypted) keys and ciphertext.
export const e2eeHttp = {
  get: <T,>(path: string): Promise<T> => request<T>(path),
  post: <T,>(path: string, body: unknown): Promise<T> => request<T>(path, { method: 'POST', body }),
  put: <T,>(path: string, body: unknown): Promise<T> => request<T>(path, { method: 'PUT', body }),
  del: <T,>(path: string, body?: unknown): Promise<T> => request<T>(path, { method: 'DELETE', body }),
}

// ---- Web access from any browser (admin switch; docs/design/WEB_VIEWER_ANYWHERE.md) ----
export type ViewerVaultAdmin = {
  enabled: boolean
  off_by_operator: boolean
  pepper_available: boolean
  pepper_error: string
  vaults: number
}

export function getViewerVaultAdmin(): Promise<ViewerVaultAdmin> {
  return request<ViewerVaultAdmin>('/api/admin/settings/e2ee-viewer-vault')
}

export function setViewerVaultAdmin(enabled: boolean): Promise<ViewerVaultAdmin> {
  return request<ViewerVaultAdmin>('/api/admin/settings/e2ee-viewer-vault', { method: 'PUT', body: { enabled } })
}

// ---- Home Assistant integration tokens (any adult account; own tokens only) ----

export function listHaCircles(): Promise<HaCircleChoice[]> {
  return request<HaCircleChoice[]>('/circles')
}

export function listHaTokens(): Promise<HaToken[]> {
  return request<HaToken[]>('/integrations/ha/tokens')
}

export function createHaToken(input: { name: string; scopes: HaScope[]; circle_ids: string[] }): Promise<HaToken> {
  return request<HaToken>('/integrations/ha/tokens', { method: 'POST', body: input })
}

export function updateHaToken(
  id: string,
  input: {
    name?: string
    webhook_url?: string
    webhook_allow_private?: boolean
    webhook_events?: HaEventKind[]
    rotate_webhook_secret?: boolean
  }
): Promise<HaToken> {
  return request<HaToken>(`/integrations/ha/tokens/${encodeURIComponent(id)}`, { method: 'PATCH', body: input })
}

export function revokeHaToken(id: string): Promise<void> {
  return request<void>(`/integrations/ha/tokens/${encodeURIComponent(id)}`, { method: 'DELETE' })
}

export function testHaWebhook(id: string): Promise<{ ok: boolean; status_code: number; error: string }> {
  return request(`/integrations/ha/tokens/${encodeURIComponent(id)}/test`, { method: 'POST' })
}

// ---- Fleet health (platform admin) ----

export function getFleetHealth(): Promise<FleetResponse> {
  return request<FleetResponse>('/api/admin/fleet')
}

export type TrustedServerDefault = {
  trusted_server_default: boolean
  token_configured: boolean
  server_device_pinned: boolean
}

export function getTrustedServerDefault(): Promise<TrustedServerDefault> {
  return request<TrustedServerDefault>('/api/admin/settings/e2ee-trusted-default')
}

export function setTrustedServerDefault(on: boolean): Promise<TrustedServerDefault> {
  return request<TrustedServerDefault>('/api/admin/settings/e2ee-trusted-default', {
    method: 'PUT',
    body: { trusted_server_default: on },
  })
}

export function getAdminCompat(): Promise<AdminCompat> {
  return request<AdminCompat>('/api/admin/compat')
}

/** Sets the minimum-version override ("" clears it) and/or write enforcement. */
export function saveAdminCompat(body: { min_supported_override?: string; enforce_writes?: boolean }): Promise<AdminCompat> {
  return request<AdminCompat>('/api/admin/compat', { method: 'PUT', body })
}

export function getDeploymentProfile(): Promise<DeploymentState> {
  return request<DeploymentState>('/api/admin/settings/deployment-profile')
}

export function setDeploymentProfile(profile: ProfileChoice, confirmHome: boolean): Promise<DeploymentState> {
  return request<DeploymentState>('/api/admin/settings/deployment-profile', {
    method: 'PUT',
    body: { profile, confirm_home: confirmHome },
  })
}

export function dismissServerSetup(dismiss: boolean): Promise<DeploymentState> {
  return request<DeploymentState>('/api/admin/settings/deployment-profile', {
    method: 'PUT',
    body: { dismiss_setup: dismiss },
  })
}

// ---- Documentation embedded in the server ----

export function getDocsManifest(): Promise<import('./docs').DocsManifest> {
  return request('/api/docs/manifest.json')
}

/** Raw Markdown of a doc (path relative to docs/, e.g. "user/chat.md"). */
export function getDocText(path: string): Promise<string> {
  return request<string>(`/api/docs/${path.split('/').map(encodeURIComponent).join('/')}`, { text: true, accept: 'text/plain' })
}

/** An image from the docs as a Blob (images need the bearer token, so they are fetched, not linked). */
export function getDocImage(path: string): Promise<Blob> {
  return request<Blob>(`/api/docs/${path.split('/').map(encodeURIComponent).join('/')}`, { binary: true })
}

// ---- Builds page and System checklist ----

export function getAdminBuilds(refresh = false): Promise<AdminBuilds> {
  return request<AdminBuilds>(`/api/admin/builds${refresh ? '?refresh=1' : ''}`)
}

export function getSystemChecks(): Promise<SystemChecks> {
  return request<SystemChecks>('/api/admin/system/checks')
}

// ---- Admin hygiene (platform admin) ----

export interface StaleDevicesResult {
  count: number
  devices: { id: string; user_name: string; platform: string; name: string; last_seen: string | null }[]
}

/** Preview (dryRun) or hide device rows not seen for `days`. */
export function hideStaleDevices(days: number, dryRun: boolean): Promise<StaleDevicesResult> {
  return request<StaleDevicesResult>('/api/admin/fleet/hide-stale', { method: 'POST', body: { days, dry_run: dryRun } })
}

export interface BulkRevokeRequest {
  mode: 'all_except_current' | 'inactive'
  days?: number
  user_id?: string
  dry_run?: boolean
  include_current?: boolean
}

export function bulkRevokeSessions(body: BulkRevokeRequest): Promise<{ count: number; revoked?: number; dry_run: boolean }> {
  return request('/api/admin/sessions/bulk-revoke', { method: 'POST', body })
}

export interface SecuritySettings {
  session_idle_days: number
  max_sessions_per_user: number
}

export function getSecuritySettings(): Promise<{ settings: SecuritySettings; defaults: SecuritySettings }> {
  return request('/api/admin/settings/security')
}

export function putSecuritySettings(s: SecuritySettings): Promise<{ settings: SecuritySettings }> {
  return request('/api/admin/settings/security', { method: 'PUT', body: s })
}

// ---- Member defaults (platform admin; endpoint may not exist on older servers) ----

export interface MemberDefaults {
  default_lane: 'server' | 'phone'
  auto_apply: boolean
}

export function getMemberDefaults(): Promise<MemberDefaults> {
  return request<MemberDefaults>('/api/admin/settings/member-defaults')
}

export function putMemberDefaults(v: MemberDefaults): Promise<MemberDefaults> {
  return request<MemberDefaults>('/api/admin/settings/member-defaults', { method: 'PUT', body: v })
}

// ---- Server processing overview (platform admin) ----

export interface ProcessingMember {
  user_id: string
  name: string
  lane: 'server' | 'phone' | 'not_chosen'
  last_data_at: string | null
  points_today: number
  last_private_update_at: string | null
}
export interface ProcessingOverview {
  server_key: { state: 'approved' | 'waiting' | 'none'; device?: string; label?: string }
  circles: { id: string; name: string; server_assist: boolean; members: ProcessingMember[] }[]
}

export function getProcessingOverview(): Promise<ProcessingOverview> {
  return request<ProcessingOverview>('/api/admin/processing-overview')
}

// Dashboard / live map page. The map is full-bleed within the content region.
// A slim stat strip sits above it; both fill the available content height.
//
// Permissions mirror the mobile apps: platform admins see server-wide stats,
// everyone else sees their own circle via the same family endpoints the apps
// use — never the admin API.

import React from 'react'
import { getMyGroups, listAllMembers, listFamilies, listMyFamilyMembers } from '../lib/api'
import { groupsLabel } from '../lib/myGroups'
import { useAsync } from '../lib/useAsync'
import { useMe } from '../lib/me'
import { MapArea } from '../components/MapArea'
import { Badge, Card, EmptyState, Spinner, Button } from '../components/primitives'
import './pages.css'
import { ServerProcessingPanel } from './ServerProcessingPanel'
import { PrivateAccessChip } from '../components/PrivateAccessChip'
import './DashboardPage.css'

export function DashboardPage() {
  const { isPlatformAdmin, loading: meLoading } = useMe()

  // Platform admins read the server-wide admin API; regular users read their
  // own family, or their circles when they have no family, like the app's map screen.
  const families = useAsync(
    () => (isPlatformAdmin ? listFamilies() : getMyGroups().then((mine) => mine.groups)),
    [isPlatformAdmin],
  )
  const members = useAsync(
    () => (isPlatformAdmin ? listAllMembers() : listMyFamilyMembers()),
    [isPlatformAdmin],
  )

  const groupName = isPlatformAdmin ? null : groupsLabel(families.data ?? [])
  const totalFamilies = families.data?.length ?? 0
  const totalMembers = members.data?.length ?? 0
  const online = React.useMemo(() => {
    const now = Date.now()
    const list = members.data ?? []
    return list.filter((m) => {
      if (!m.ts) return false
      const age = now - new Date(m.ts).getTime()
      return age < 5 * 60 * 1000
    }).length
  }, [members.data])

  // A regular user without a circle can still act — the app lets them create
  // or join one from this state rather than showing an error.
  const noFamily =
    !meLoading &&
    !isPlatformAdmin &&
    !families.loading &&
    families.error?.status === 404

  if (noFamily) {
    return (
      <div className="wb-page">
        <Card>
          <EmptyState
            title="You’re not in a circle yet"
            description="Create a new circle or join one with an invite code — then your people show up here live."
            action={
              <Button size="sm" onClick={() => navigateToFamilies()}>
                Set up your circle
              </Button>
            }
          />
        </Card>
      </div>
    )
  }

  const loading = meLoading || families.loading || members.loading
  const empty = !loading && totalFamilies === 0 && totalMembers === 0

  return (
    <div className="wb-dashboard">
      <div className="wb-dashboard-strip">
        <div className="wb-dashboard-stats">
          {isPlatformAdmin ? (
            <StatCard label="Groups" value={loading ? null : totalFamilies} />
          ) : (
            <StatCard label={totalFamilies > 1 ? 'Your circles' : 'Your circle'} value={loading ? null : groupName ?? '—'} />
          )}
          <StatCard label="Members" value={loading ? null : totalMembers} />
          <StatCard
            label="Live now"
            value={loading ? null : online}
            hint={loading ? undefined : 'Updated in the last 5 minutes'}
            accent="green"
          />
        </div>
        <div className="wb-dashboard-status">
          {loading ? (
            <span className="wb-dashboard-status-loading">
              <Spinner size={14} /> Loading…
            </span>
          ) : families.error || members.error ? (
            <Badge tone="red" dot>
              Connection error
            </Badge>
          ) : (
            <Badge tone="green" dot>
              Streaming
            </Badge>
          )}
          <PrivateAccessChip />
        </div>
      </div>

      <div className="wb-dashboard-map">
        <Card padded={false} className="wb-dashboard-mapcard">
          {empty ? (
            <EmptyState
              title="No groups yet"
              description="Create a circle in the app and its members will appear here on the live map."
            />
          ) : (
            <MapArea />
          )}
        </Card>
      </div>
      {isPlatformAdmin && <ServerProcessingPanel />}
    </div>
  )
}

function navigateToFamilies(): void {
  if (typeof window !== 'undefined') window.location.hash = '#/families'
}

interface StatCardProps {
  label: string
  value: number | string | null
  hint?: string
  accent?: 'green' | 'purple'
}

function StatCard({ label, value, hint, accent }: StatCardProps) {
  const valueClass = accent === 'green' ? ' wb-stat-value-green' : accent === 'purple' ? ' wb-stat-value-purple' : ''
  return (
    <Card className="wb-dashboard-stat">
      <div className="wb-stat-label">{label}</div>
      <div className={`wb-stat-value${valueClass}`}>
        {value === null ? <span className="wb-stat-skeleton" /> : value}
      </div>
      {hint && <div className="wb-stat-hint">{hint}</div>}
    </Card>
  )
}

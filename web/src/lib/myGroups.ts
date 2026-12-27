// The signed-in person's own groups on the web: their family, or, for someone
// who joined a circle by invite and has no family (GET /family answers 404),
// the circles from GET /circles. Only the caller's own circles ever come back,
// so this shows nothing the mobile apps would not.

export interface MyGroup {
  id: string
  name: string
  created_at: string
}

export interface MyGroups {
  groups: MyGroup[]
  /** True when the groups are circles, so people and places belong to them by circle id. */
  byCircle: boolean
}

/** A row of GET /family/members, as far as grouping needs it. */
interface GroupedRow {
  circle_ids?: string[] | null
}

/**
 * Loads the caller's groups. A failure other than "no family" is passed on, and
 * so is the 404 itself when there is no circle either.
 */
export async function loadMyGroups(
  family: () => Promise<MyGroup>,
  circles: () => Promise<MyGroup[]>,
): Promise<MyGroups> {
  const pick = ({ id, name, created_at }: MyGroup): MyGroup => ({ id, name, created_at })
  try {
    return { groups: [pick(await family())], byCircle: false }
  } catch (e) {
    if ((e as { status?: number } | null)?.status !== 404) throw e
    const mine = await circles()
    if (mine.length === 0) throw e
    return { groups: mine.map(pick), byCircle: true }
  }
}

/** One label for all groups: the name of the only one, else how many. */
export function groupsLabel(groups: MyGroup[]): string | null {
  if (groups.length === 0) return null
  return groups.length === 1 ? groups[0]!.name : `${groups.length} circles`
}

/** Tags member rows with the groups they belong to (`group_ids`), the way the map filters and labels them. */
export function tagMembers<T extends GroupedRow>(
  rows: T[],
  mine: MyGroups,
): (T & { family_id: string; family_name: string; group_ids: string[] })[] {
  return rows.map((row) => {
    const groups = mine.byCircle
      ? mine.groups.filter((g) => (row.circle_ids ?? []).includes(g.id))
      : mine.groups
    return {
      ...row,
      family_id: groups[0]?.id ?? '',
      family_name: groups.map((g) => g.name).join(', '),
      group_ids: groups.map((g) => g.id),
    }
  })
}

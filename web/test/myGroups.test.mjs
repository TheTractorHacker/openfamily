import { test } from 'node:test'
import assert from 'node:assert/strict'
import { groupsLabel, loadMyGroups, tagMembers } from '../src/lib/myGroups.ts'
import { circlePlacesFromApi } from '../src/map/placeMapping.ts'
import { applyPlaceAddress, deriveMember, inGroup } from '../src/map/status.ts'

const failing = (status) => async () => {
  throw Object.assign(new Error(`HTTP ${status}`), { status })
}
const circle = (id, name) => ({ id, name, created_at: '2026-01-01T00:00:00Z' })
const two = { byCircle: true, groups: [circle('c1', 'One'), circle('c2', 'Two')] }

test('a person with a family sees that family and circles are not asked for', async () => {
  let asked = 0
  const mine = await loadMyGroups(async () => circle('f1', 'Fam'), async () => (asked++, []))
  assert.deepEqual(mine, { groups: [circle('f1', 'Fam')], byCircle: false })
  assert.equal(asked, 0)
})

test('a person without a family gets their circles', async () => {
  const mine = await loadMyGroups(failing(404), async () => two.groups)
  assert.deepEqual(mine, two)
})

test('a person in neither keeps the 404 the pages show as "not in a circle"', async () => {
  await assert.rejects(loadMyGroups(failing(404), async () => []), { status: 404 })
})

test('any other failure is passed on and never replaced by circles', async () => {
  for (const status of [401, 403, 500]) {
    await assert.rejects(loadMyGroups(failing(status), async () => two.groups), { status })
  }
  await assert.rejects(loadMyGroups(failing(404), failing(500)), { status: 500 })
})

test('the label names the only group, or counts them', () => {
  assert.equal(groupsLabel([]), null)
  assert.equal(groupsLabel([circle('c1', 'One')]), 'One')
  assert.equal(groupsLabel(two.groups), '2 circles')
})

test('members are tagged only with circles the caller is in', () => {
  const [both, second, unknown] = tagMembers(
    [{ circle_ids: ['c1', 'c2'] }, { circle_ids: ['other', 'c2'] }, { circle_ids: ['other'] }], two)
  assert.deepEqual(both.group_ids, ['c1', 'c2'])
  assert.equal(both.family_name, 'One, Two')
  assert.deepEqual(second.group_ids, ['c2'])
  assert.equal(second.family_id, 'c2')
  assert.deepEqual(unknown.group_ids, [])
})

test('family members all belong to the family', () => {
  const [m] = tagMembers([{ id: 'a' }], { byCircle: false, groups: [circle('f1', 'Fam')] })
  assert.equal(m.family_id, 'f1')
  assert.equal(m.family_name, 'Fam')
})

test('circle places carry the circle, and name the spot of any member of that circle only', () => {
  const [p] = circlePlacesFromApi([
    { id: 'p', family_id: '', circle_id: 'c2', circle_name: 'Two', name: 'Library', type: 'other', lat: 1, lon: 2, radius_meters: 150 },
  ])
  assert.equal(p.familyId, 'c2')
  assert.equal(p.familyName, 'Two')
  const at = { id: 'a', display_name: 'A', lat: 1, lon: 2, circle_ids: [] }
  const member = (ids) => ({ ...deriveMember(at, ids[0], 'x', '#fff', '#fff', Date.now()), groupIds: ids })
  assert.equal(inGroup(member(['c1', 'c2']), 'c2'), true)
  assert.equal(inGroup(member(['c1']), 'c2'), false)
  assert.match(JSON.stringify(applyPlaceAddress(member(['c1', 'c2']), [p])), /Library/)
  assert.doesNotMatch(JSON.stringify(applyPlaceAddress(member(['c1']), [p])), /Library/)
  assert.deepEqual(circlePlacesFromApi({ error: 'x' }), [])
})

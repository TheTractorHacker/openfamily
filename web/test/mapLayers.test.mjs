// The map wrapper: prop comparison helpers, and no dependency on a map wrapper package.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { classNames, definedOnly, sameLatLng, sameOptions, samePath } from '../src/map/layerSync.ts'

test('positions are compared by value', () => {
  assert.equal(sameLatLng([1, 2], [1, 2]), true)
  assert.equal(sameLatLng([1, 2], [1, 3]), false)
  assert.equal(samePath([[1, 2], [3, 4]], [[1, 2], [3, 4]]), true)
  assert.equal(samePath([[1, 2]], [[1, 2], [3, 4]]), false)
  assert.equal(samePath([[1, 2], [3, 4]], [[1, 2], [3, 5]]), false)
  assert.equal(samePath([], []), true)
})

test('style options are compared shallowly', () => {
  assert.equal(sameOptions({ color: '#fff', weight: 2 }, { weight: 2, color: '#fff' }), true)
  assert.equal(sameOptions({ color: '#fff' }, { color: '#000' }), false)
  assert.equal(sameOptions({ color: '#fff' }, { color: '#fff', weight: 2 }), false)
  assert.equal(sameOptions({ a: undefined }, { b: undefined }), false)
})

test('undefined options do not reach Leaflet, falsy ones do', () => {
  assert.deepEqual(definedOnly({ a: undefined, b: false, c: 0, d: null }), { b: false, c: 0, d: null })
})

test('class lists are split on any whitespace', () => {
  assert.deepEqual(classNames(' a  b\n'), ['a', 'b'])
  assert.deepEqual(classNames(undefined), [])
})

test('Leaflet is used directly, without react-leaflet', () => {
  const lock = JSON.parse(readFileSync(new URL('../package-lock.json', import.meta.url), 'utf8'))
  assert.deepEqual(Object.keys(lock.packages).filter((k) => k.includes('react-leaflet')), [])
  assert.ok(lock.packages['node_modules/leaflet'])
})

// The source offer: signed-in users get the exact version the server runs.
import { test, before } from 'node:test'
import assert from 'node:assert/strict'
import { mkdirSync, mkdtempSync } from 'node:fs'
import { join } from 'node:path'
import { pathToFileURL, fileURLToPath } from 'node:url'
import { rolldown } from 'rolldown'
import React from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { REPO_URL, UPSTREAM_URL, sourceUrlFor } from '../src/lib/brand.ts'

let AboutFooter
let getServerVersion
before(async () => {
  // Inside the project so the bundles resolve react from node_modules.
  const base = fileURLToPath(new URL('../node_modules/.cache/', import.meta.url))
  mkdirSync(base, { recursive: true })
  const dir = mkdtempSync(join(base, 'wb-source-'))
  const load = async (src, out) => {
    const bundle = await rolldown({
      input: fileURLToPath(new URL(src, import.meta.url)),
      external: ['react', 'react/jsx-runtime'],
    })
    await bundle.write({ file: join(dir, out), format: 'esm' })
    return import(pathToFileURL(join(dir, out)).href)
  }
  ;({ AboutFooter } = await load('../src/components/AboutFooter.tsx', 'footer.mjs'))
  ;({ getServerVersion } = await load('../src/lib/api.ts', 'api.mjs'))
})

test('a commit or a release tag links to exactly that version', () => {
  assert.equal(sourceUrlFor('176b6a7'), `${REPO_URL}/tree/176b6a7`)
  assert.equal(sourceUrlFor('a'.repeat(40)), `${REPO_URL}/tree/${'a'.repeat(40)}`)
  assert.equal(sourceUrlFor('v0.26.56'), `${REPO_URL}/tree/v0.26.56`)
  assert.equal(sourceUrlFor('v1.0.0-rc.1'), `${REPO_URL}/tree/v1.0.0-rc.1`)
  assert.equal(sourceUrlFor('v0.26.56-3-g176b6a7'), `${REPO_URL}/tree/176b6a7`)
})

test('anything else links to the repository', () => {
  for (const v of [null, undefined, '', 'dev', 'main', '123', 'v', '176b6a7-dirty', 'v1.2.3-dirty', 'v1/../../x', '176b6a7?x', 'dryrun-176b6a7']) {
    assert.equal(sourceUrlFor(v), REPO_URL, String(v))
  }
})

test('the version comes from the route every signed-in user may read', async () => {
  const store = new Map([['wb_access_token', 'tok']])
  globalThis.localStorage = {
    getItem: (k) => store.get(k) ?? null,
    setItem: (k, v) => void store.set(k, v),
    removeItem: (k) => void store.delete(k),
  }
  let seen
  globalThis.fetch = async (url, init) => {
    seen = { url, auth: init.headers.Authorization }
    return new Response(JSON.stringify({ version: '176b6a7' }), { status: 200 })
  }
  assert.deepEqual(await getServerVersion(), { version: '176b6a7' })
  assert.deepEqual(seen, { url: '/version', auth: 'Bearer tok' })
})

test('the footer links the exact version when known, the repository when signed out; the upstream credit stays', () => {
  const signedIn = renderToStaticMarkup(React.createElement(AboutFooter, { version: '176b6a7' }))
  const signedOut = renderToStaticMarkup(React.createElement(AboutFooter))
  assert.ok(signedIn.includes(`href="${REPO_URL}/tree/176b6a7"`))
  assert.ok(signedOut.includes(`href="${REPO_URL}"`))
  assert.ok(!signedOut.includes('/tree/'))
  for (const out of [signedIn, signedOut]) assert.ok(out.includes(`href="${UPSTREAM_URL}"`))
})

/**
 * Product name and project links in one place, so a repository rename or a
 * rebrand only touches this file (and scripts/rebrand.sh).
 *
 * Internal identifiers (package openfamily-admin, DB names, API paths, the
 * IndexedDB name, crypto labels) stay unchanged on purpose: docs/developers/naming.md.
 */
export const BRAND_NAME = 'Orbitly'
export const BRAND_TAGLINE = 'Your people, in orbit.'
export const BRAND_DESCRIPTION = 'Self-hosted location sharing for your circles.'

/** This project's source (AGPL-3.0 section 13: source offer for network users). */
// Still the old repository name until the owner renames it (GitHub then redirects this address).
export const REPO_URL = 'https://github.com/TheTractorHacker/openfamily'

/**
 * Where the source of the running server is: the page of its exact release tag
 * or commit, so users get the version they are using. `version` is what the
 * server reports (GET /version, signed-in users only): a short commit, a tag
 * such as v1.2.3, or `git describe` output such as v1.2.3-4-gabc1234. Anything
 * else ("dev", unknown) gives the repository front page.
 */
export function sourceUrlFor(version: string | null | undefined): string {
  const v = (version ?? '').trim()
  const described = /^v\d[\w.-]*-\d+-g([0-9a-f]{7,40})$/.exec(v)
  const ref = described ? described[1] : v
  const known = /^[0-9a-f]{7,40}$/.test(ref) || /^v\d+(\.\d+){1,3}(-(alpha|beta|rc)[.\d]*)?$/.test(ref)
  return known ? `${REPO_URL}/tree/${ref}` : REPO_URL
}

/** The project Orbitly is a fork of. Credit must stay visible. */
export const UPSTREAM_NAME = 'OpenFamily'
export const UPSTREAM_URL = 'https://github.com/wheresfrank/openfamily'
export const UPSTREAM_CREDIT = 'Based on OpenFamily by wheresfrank and contributors (AGPL-3.0)'

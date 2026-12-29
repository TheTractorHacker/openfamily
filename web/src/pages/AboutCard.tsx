import { BRAND_DESCRIPTION, BRAND_NAME, BRAND_TAGLINE, sourceUrlFor, UPSTREAM_NAME, UPSTREAM_URL } from '../lib/brand'
import { docHash } from '../lib/docs'
import { useServerVersion } from '../lib/serverVersion'
import { Card, Mono } from '../components/primitives'

/** Settings > About: name, version, credit to the upstream project and the source offer. */
export function AboutCard() {
  const version = useServerVersion()
  const sourceUrl = sourceUrlFor(version)
  const shown = version && version !== 'dev' ? version : null

  return (
    <Card className="wb-update-card">
      <h3 className="wb-settings-title">About {BRAND_NAME}</h3>
      <p className="wb-settings-section-help">
        {BRAND_TAGLINE} {BRAND_DESCRIPTION}
      </p>
      <div className="wb-update-ref">
        <span className="wb-update-ref-label">Server version</span>
        {shown ? <Mono truncate="none">{shown}</Mono> : <span className="wb-update-ref-unknown">Not reported</span>}
      </div>
      <p className="wb-settings-section-help">
        Based on{' '}
        <a href={UPSTREAM_URL} target="_blank" rel="noopener noreferrer">
          {UPSTREAM_NAME}
        </a>{' '}
        by wheresfrank and contributors (AGPL-3.0). {BRAND_NAME} is free software under the GNU Affero General Public
        License v3.0. Everyone who uses this server may get the source code of the version it runs:{' '}
        <a href={sourceUrl} target="_blank" rel="noopener noreferrer">
          {sourceUrl.replace('https://', '')}
        </a>
        . More: <a href={docHash('about/credits-and-license.md')}>credits and license</a>.
      </p>
    </Card>
  )
}

# Privacy

Orbitly is a self-hosted location sharing app for your circles. This document describes
what the software stores and who can see it. The operator of each deployment
is the data controller for that instance. The app requires an HTTPS server URL
and refuses cleartext HTTP connections.

## What is stored

- **Accounts:** email, display name, optional phone number, password hash
  (Argon2id), optional avatar bytes.
- **Family membership and roles:** admin, member, or child.
- **Devices:** platform, name, push endpoint, last seen.
- **Live and historical location:** coordinates, time, accuracy, battery,
  motion. History is kept for **90 days** (TimescaleDB retention). The last
  known point per person (`member_positions`) is kept until the account is
  deleted so inactive members still appear on the map.
- **Places and geofences:** names, points, radii, arrive/leave flags.
- **Safety alerts:** SOS / Help / Check-in notes and short-lived share tokens
  (24 hours).
- **Emergency contacts:** name and phone (for optional SMS).
- **Audit log:** auth and admin actions. Location ingest logs a device id, not
  raw coordinates (once that backend change is deployed).

There is **no analytics SDK**, crash reporter, or vendor location pipeline in
the app.

## About this website

The project website pages in `site/` are static and separate from the software.
They set no cookies and ship no analytics or tracking code.

## Who can see location

- Members of the same family (including the child role, who can view the map
  but cannot edit places).
- The platform admin of that server (`/admin`), if one is configured.
- Emergency contacts, only when SOS fires and optional Twilio SMS is enabled.
  The SMS carries a 24-hour share URL on *your* server when `PUBLIC_BASE_URL`
  is HTTPS; otherwise it may fall back to lat/lon.

## What leaves your server

- **Map tiles:** by default the phone loads public OpenStreetMap (street) and
  Esri (satellite) images. Those hosts see the map viewport (roughly where you
  are looking). The small maps on the Places screen load from the same hosts,
  so opening it shows them the area around each saved place. Set
  `TILE_URL` / `SATELLITE_TILE_URL` on the server to use another provider or
  your own tiles; the app ignores tile URLs that do not use
  HTTPS. A key in that URL is visible to every
  phone and to anyone who can call `GET /config`.
- **Address search (on by default):** when a place is created or edited, the
  address text typed and the pin's coordinates go from your server (not the
  phone) to the geocoder, by default the public Photon at photon.komoot.io,
  which sees them and your server's IP. No user identity is sent and your
  server does not log them. Set `GEOCODER_URL=` (empty) to turn it off, or
  self-host Photon; see `docs/maps.md`. When someone presses Search and Photon
  finds no exact house, that same text (and the pin's position rounded to about
  100 m) may also be sent from your server to the public Nominatim
  (nominatim.openstreetmap.org) and, for US addresses, the US Census geocoder
  (geocoding.geo.census.gov). Disable with `GEOCODER_FALLBACK_URL=` and
  `GEOCODER_CENSUS_ENABLED=false`.
- **Android push:** your ntfy server (or another UnifiedPush distributor).
  Payloads omit the tracked person's name unless `VERBOSE_PUSH=true`.
- **iOS push:** APNs (platform requirement). Payloads do not include
  coordinates.
- **iPhone app (TestFlight/App Store):** Apple sees the usual app distribution
  and push-token traffic; Orbitly adds no analytics or tracking
  (`NSPrivacyTracking` is false in the app's privacy manifest). The iPhone app
  asks for precise location (also in the background, "Always"), notifications,
  and optionally the camera, photo library and Face ID; it does not request
  Motion & Fitness. On iPhone the secrets of end-to-end encrypted circles are
  wrapped by a key in the Secure Enclave where the phone has one, stay on that
  device only (not in iCloud Keychain, not in backups), and are removed when the
  app is reinstalled. Driving sensor detection (hard braking, phone use, crash
  detection) is not available on iPhone yet and nothing is collected for it.
- **Optional SMS:** Twilio sees destination numbers and the share URL.
- **Optional Home Assistant:** only if someone creates an integration token
  (Settings, Integrations). Your Home Assistant then *pulls* data with that
  token, and, if a webhook URL is configured, your server *pushes* signed events
  (arrival, departure, SOS, possible crash, trip start/end, low battery) to
  that one URL. What can leave is limited to the token's circles and scopes: no
  position unless the token has the `location` scope, nothing for a member who
  turned sharing off or paused it, and **never anything about a Private
  (end-to-end encrypted) circle's positions unless that circle is in
  trusted-server mode** (then the server already holds them). Webhooks to
  loopback, link-local or cloud-metadata addresses are refused; private LAN
  addresses need an explicit administrator setting. Tokens are revocable, hashed
  at rest, rate limited, and their creation, use and webhook changes are written
  to the audit log. See `docs/integrations/home-assistant.md`.

## Your controls

- **Location sharing** toggle: this device stops reporting.
- **Change or delete account** in the Android app (delete is blocked if you
  are the last admin of a family that still has other people).
- **Biometric unlock** covers the UI; it does not encrypt background
  credentials used to report location.

## Private circles (end-to-end encryption)

Circles can opt in to end-to-end encryption ("Private circle"). In a Private
circle, live positions, location history, places, arrival and departure events
and the position of check-ins and SOS are encrypted on each phone. The server
stores and forwards ciphertext only, kept for a short live window (48 hours by
default) and, for history, for your location-retention setting; it deletes it
when the circle is switched back to normal. The operator can no longer read
positions of Private circles, but still sees metadata: who is in which circle,
when (to the minute) a phone is online and how often and how much it uploads,
and client IP addresses. Chat in a Private circle is end-to-end encrypted too (messages, edits, deletes and photos); in a Normal circle chat is stored readable on the server.
Trips, driving reports and the weekly summary are not available for Private
circles, and the server-side admin map and the server's own Dawarich export
cannot see them. Instead you can approve **read-only viewers** yourself:
a browser viewer in the admin web app, and an `e2ee-bridge` program that
forwards to your own Dawarich. Each is a key you approve on your phone; it then
reads (decrypts) every Private circle you are in, and whoever controls that
browser (and the web app code it runs) or that bridge host can read those
circles, so approve only devices and hosts you trust. The server does not see
the positions either way. You can revoke a viewer at any time; it keeps what it
already received. If you are also in a normal circle, your
position is still sent in the normal way to that circle. The key log is append
only by design, so it keeps ids, hashes and signatures (no names or positions)
even after an account is deleted. Losing every phone and the recovery phrase
makes the encrypted data unrecoverable.

### Optional: trusted server member (the server CAN read the circle)

If the person who runs this server turns it on (an environment variable and a
separate container, off by default), the Orbitly server can become an approved
member device of a Private circle, **only if every member of that circle allows it
on their own phone** and a circle admin hands it the circle key. From then on the
server can decrypt that circle and **keeps plaintext copies of positions in its
database** (so the admin map, history, trips, place alerts and the server's own
Dawarich export work again). Such a circle is labelled "Server can read" in the
app, not "End-to-end encrypted". Anyone who controls the server host, its backups
or its database can read those copies. It still protects the data in transit and
sealed data in the database from leaks that do not include the server's own key
file. Any member can withdraw at any time (the server stops reading at once) and
delete the server's copies for their own positions; an admin can delete all copies
of the circle. Copies that were already exported (for example to Dawarich) or
turned into trips, alerts or backups are not removed by that. The server host's
operator is trusted in this mode; do not allow it unless that is you.

## Operator duties

Encrypt the disk (or Postgres) at rest, keep backups private, set
`APP_ENV=production`, and close open registration with `PLATFORM_ADMIN_EMAIL`.
See [docs/self-hosting.md](docs/self-hosting.md).

## Contact and deletion

For a request about account data on a deployment, contact that server's
operator; the software publisher cannot access or delete data on an
independently operated server. Users can delete an account in the app or
follow the public [account deletion instructions](https://foleyit.com/delete-account.html).
For Orbitly software support or help finding the right deletion steps,
contact `info@foleyit.com`. The public [privacy policy](https://foleyit.com/privacy.html)
describes data handling and external services.

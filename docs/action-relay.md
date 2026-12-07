# Background member action relay

The `VIRTUOUS_A1` transport handles `raid.signup`, `ticket.material.create`,
`ticket.absence.create` and `ticket.reply`. All work stays local until a current
Virtuous member has an authenticated desktop bridge. It has no member-facing
relay controls or helper identities.

## Authority and privacy

Both sides check native senders against the live guild roster, including unique
Forever first/full-name aliases and realm checks. A helper accepts only a direct
request whose origin resolves to that native sender. Known server/guild changes
cancel the session; compatible late guild club metadata preserves queued work.

The website authenticates the helper's desktop session, resolves a unique
registered origin character and owner, and checks that owner's current guild
membership, raid-team access and Main assignment. Supplied account IDs and
character IDs never grant authority. The server records the authenticated
helper as the witness. This deliberately trusts guild desktop witnesses;
native chat identity cannot be cryptographically proven to the HTTPS server.
Payload fingerprints detect changes and corruption, not author signatures.

Raid signup resolves the current participating Main and its specialization from
the owner's website profile. Logged-in alts and client-supplied role choices
cannot override that Main. The A1 `raidRole` field remains for older witnesses,
but updated addons send it empty and the server derives the effective role.

Only the action payload is forwarded by targeted addon whispers. A helper can
read that payload. Personal ticket history, account snapshots, desktop tokens,
and officer tools are never sent through this relay. Public raid/profession
sharing remains a separate protocol with separate caches.

## Envelope and transfer

The envelope is `{id,type,createdAt,sequence,origin:{guid,name,realm},payload,
fingerprint}`. The canonical fingerprint input is concatenated netstrings
`<UTF-8-byte-length>:<value>`, with fields:

1. `1`, id, type, decimal createdAt, decimal sequence, GUID, name, realm.
2. The allowlisted payload fields in order: raid `eventId,action,raidRole`;
   material `materials,purpose,bis,notes`; absence `firstDate,lastDate,reason`;
   reply `ticketKind,ticketId,message`. Optional strings are empty.

The fingerprint is Adler32 followed by the rolling 5381/33 hash, each eight
lowercase hex digits. The shared test vector documented in the desktop
protocol is `eeb123febfd3c862`. The maximum wire payload is 6 KiB.

Helpers advertise `C|scopeHash|epochExpiry` on the guild channel, responding to
randomized `Q|scopeHash` discovery. An active lease comes only from a modern
authenticated server sync and expires. It never grants personal permissions.

Bulk data uses guild-member addon whispers:

- `H|scopeHash|e-or-r|transferId|fingerprint|chunks|bytes` starts an event/receipt.
- `Y|transferId` accepts the header; `D|transferId|part|body` carries 180 bytes.
- `N|transferId|parts` requests missing chunks; `0` requests the header again.
- `K|transferId` acknowledges validated local storage, not server execution.

One outgoing stream and two incoming streams are allowed, with bounded control
queues and retries. Sessions expire after 120 seconds of active time. Relay
work pauses in combat and shares the global four-frame-per-second budget.
Complete length, fingerprint, fixed schema and sender checks precede storage.

## Persistence, ordering and receipts

The player's own `outbox` remains pending after a helper receives the request.
A helper keeps a separate `relayOutbox` of at most 100 requests. The desktop
spools at most 128 requests in its own user-data directory, sends at most 25
and 64 KiB per HTTP batch, and retains up to 256 terminal receipts for seven
days. Requests expire after seven days with an explicit rejection.

The server deduplicates action IDs independently of which helper uploaded them.
Raid mutations have durable per-owner/event ordering using original timestamp,
sequence and ID; the publisher rechecks the latest accepted action before
execution. An older delayed signup cannot reverse a newer withdrawal. Modern
direct owner uploads participate in the same ordering.

Receipts carry the exact action ID, origin and fingerprint plus
`accepted`, `rejected` or `retry`. The origin clears only a correlated terminal
receipt from an assigned helper. Recently completed receipts remain idempotent
across reloads. Receipt acknowledgement stops retransmission; offline recipients
have bounded backoff so they cannot starve discovery or later actions.

WoW exports SavedVariables only on normal reload/logout. The helper's next save
exports its relay queue; a later reload imports the downloaded receipts. No
forced reload, live SavedVariables edit, external injection or synchronous
delivery is promised. `accepted` means the website queued the member command,
not that the bot has already applied the Discord change.

## Local verification

`tests/action-relay.test.lua` runs independent simulated guild clients through
native addon events, including packet loss/reordering, exact receipts, privacy,
combat, guild changes and malformed payloads. Desktop tests exercise durable
spooling and retries. Website and bot tests cover owner/access validation,
cross-helper idempotency, durable ordering and publisher cancellation.

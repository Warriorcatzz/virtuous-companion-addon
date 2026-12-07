# Profession sharing

`ProfessionSharingData.lua` owns a separate `professionShared` SavedVariables
cache. `ProfessionSharing.lua` synchronizes it through `VIRTUOUS_P1`. The private
desktop inbox, outbox, account characters and uploadable `professionScans` remain
separate.

## Character dates and conflicting knowledge

Each character/profession dataset has a stable key, original metadata date, a
complete-scan watermark and dated recipe observations. Its advertised revision
is the latest observation date, rather than the date another client received it.
The key uses the character's normalized guild name and realm, with unique live
guild aliases joining Forever's first-name and full roleplay-name forms.

- A newer complete scan establishes all known recipes for that character and
  profession. Recipes absent from it are no longer claimed.
- A partial scan updates positives and negatives only for its checked recipe
  IDs. Knowledge outside that coverage survives.
- A newer partial observation can override the corresponding recipe in an
  older complete scan. Complementary partial coverage merges in either order.
- Unlearning leaves a durable complete-scan removal watermark. Older copies
  cannot resurrect it. A later real scan can establish relearned knowledge.
- Equal-time positive/negative conflicts prefer the negative. Conflicting
  complete snapshots at the same time intersect their known recipe sets.
- Desktop directory positives retain their per-crafter `scannedAt` date. The
  directory download date does not prove that a crafter was scanned again.
  A positive-only download cannot authorize deleting unknown recipes.

Recipe metadata is stored separately by profession/recipe ID. Missing recipe
records merge across clients, independently of who can craft them. Native
observations are bound to the guild and running client build. Cached desktop
catalogues and peer fragments supply candidate recipe IDs even without the
receiver's own desktop app. The receiver queries its native spell knowledge and
records only confirmed positives when that candidate list is incomplete or
targets an older build. Such a list never authorizes negative observations.
These observations stay in `professionPeerScans`, separate from authenticated
desktop uploads. A matching complete local catalogue and a ready profession
sentinel are required to automatically record covered negatives.

A gathering profession with no spellbook opener does not block other
professions. New shared recipe candidates schedule a coalesced native check.
Manual Refresh uses a ready native profession window first. Complete native
scans and explicit unlearning retain their dated replacement/removal authority.

Guild transport verifies the current sender's membership. Fingerprints detect
changes/corruption; they are not signatures proving the historical author of a
relayed observation. Client clocks are bounded against implausible future dates.

## Incremental exchange

1. Prepare immutable record envelopes and 64 cached bucket fingerprints in
   bounded background steps.
2. Send a randomized, small guild discovery message. Matching roots need no
   manifests or data.
3. Randomized offers elect one partner. A session is bound to the peer's live
   roster identity, guild scope and client build.
4. Exchange eight bucket hashes per message. Request manifests only for
   differing buckets, then request only missing or differing records.
5. Send the requested manifest or dataset in numbered 180-byte chunks over
   addon whispers to the requesting guild member. Other clients do not receive
   bulk profession records.
6. Reassemble and validate length, schema, scope/build and fingerprint before
   applying a complete record. Missing chunks are requested again. Duplicate
   packets are harmless; completed transfer IDs prevent acknowledgement loss
   from causing a fresh download.

The two addon protocols jointly send at most four frames per second, including
discovery and retry attempts. Profession work pauses in combat. Each client has
one active peer session, one incoming stream and one outgoing stream; pending
streams and control queues are bounded. Sessions expire rather than keeping a
disconnected peer alive forever. Cached records retain their original dates.

Record payloads are limited to 128 KiB, recipe metadata to 20,000 records,
character/profession datasets to 2,000 and observations per dataset to 4,000.
The combined encoded peer cache is capped at 8 MiB and 200,000 observations.
Record preparation and acceptance are cooperative; UI refreshes are coalesced.
Persistent deletion watermarks are retained instead of evicting them as ordinary
old recipe positives.

## Verification

`python scripts/test-windows.py` runs isolated Lua 5.1 clients with independent
globals and databases. The profession-sharing fixture covers complementary
two-way synchronization, addon-only relay, coverage conflicts, complete scans,
unlearn/relearn behavior, stale replay, privacy, guild departure, combat pacing,
unchanged hashes, packet loss/reordering and many-client fanout. Package tests
verify that generated member data and development files cannot enter the ZIP.

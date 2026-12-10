# Profession sharing

`RecipeCatalogue.lua` contains the pinned public ForeverDB catalogue, with
precomputed search and sort fields. It contains no character or crafter data.
The browser and native recipe detection can use it immediately without desktop
credentials or a peer download. Newer desktop metadata can override individual
fields; current character knowledge remains a separate dated dataset.

Updated clients prepare the same seed record fingerprints, so common catalogue
rows require no recipe payload transfer. Older clients can still request those
records through the existing P1 protocol. The older seed supplies positive native
spell candidates only and cannot establish missing or unlearned recipes.

`ProfessionSharingData.lua` owns a separate `professionShared` SavedVariables
cache. `ProfessionSharing.lua` synchronizes it through `VIRTUOUS_P1`. The private
desktop inbox, outbox, account characters and uploadable `professionScans` remain
separate.

The profession cache survives login while native guild information is loading
and stays saved when a non-guild alt is active. It remains inaccessible to
nonmembers; the current guild identity and client build must match before it
can be displayed or shared again. Temporary API unavailability never deletes
saved profession observations.

## Character dates and conflicting knowledge

Each character/profession dataset has a stable key, original metadata date, a
complete-scan watermark and dated recipe observations. Its advertised revision
is the latest observation date, rather than the date another client received it.
The key uses the character's normalized guild name and realm. Verified native
guild-roster GUIDs resolve cached short names to full roleplay names; unique
live guild aliases remain the fallback when the native GUID is unavailable.
Cached GUID claims that disagree with a member's known native GUID are omitted.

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

Recipe detection reads the sanitized metadata map directly, without rebuilding
the display directory. Background native queries cache both true and false
results until native spell/skill events invalidate them. Preparation, display
projection, transport indexing and browser indexing yield between small work
units and check a one-millisecond cooperative work budget. Hidden guild panels
do not render the catalogue. Large sorts use yielding merge sorts.
The display projection has its own timer and can load cached recipes without
an active sharing session. All twelve profession filters remain available
while it loads; the UI marks the catalogue as loading until its display and
search indexes are complete.

An in-progress index finishes its captured snapshot even when newer records
arrive; the next index includes the pending changes. Simultaneous peer offers
use a deterministic initiator, and canonical discovery accompanies legacy
discovery. Bounded `professionSyncStatus` fields retain the latest send/receive
and rejection counters for troubleshooting; they produce no background chat.

Offline members retain their recorded crafts, but profession and action
transfers require an online peer. A matching native player-not-found error
or a direct `TargetOffline` send result blocks further automatic whispers to
that peer until an offline-to-online roster transition or an incoming addon
whisper confirms recovery. The original
chat message remains visible. Bounded `guildWhisperStatus` fields record the
latest failed target, protocol, packet type, reason and time without packet
contents.
The attempt is recorded before calling the native sender so an immediate error
is attributed correctly; duplicate event/return failures count as one attempt.
Secret system messages are ignored without parsing or changing peer reachability.

Crafter details show native guild presence separately from sync reachability.
An offline crafter can show an online registered alt. Ownership comes from
dated public character-name links generated from registered account ownership;
equal Discord display names never establish an alt link. The optional G1 `c`
dataset relays these links without changing the legacy Discord directory or
including account identifiers. Empty/newer snapshots replace old associations.
Clicking a crafter checks the native roster again and opens the whisper composer
for that character or an online linked alt; it never sends a message itself.

## Verification

`python scripts/test-windows.py` runs isolated Lua 5.1 clients with independent
globals and databases. The profession-sharing fixture covers complementary
two-way synchronization, addon-only relay, coverage conflicts, complete scans,
unlearn/relearn behavior, stale replay, privacy, guild departure, combat pacing,
unchanged hashes, packet loss/reordering and many-client fanout. Package tests
verify that generated member data and development files cannot enter the ZIP.

# Virtuous Companion WoW addon

The in-game Virtuous guild client. One Companion tab in Blizzard's Guild & Communities window contains Tickets, Raid Signups and Professions, with navigation in the grey header. Officers also receive separate server-authorised Guild Ranks and Recruitment tabs. Material and absence forms live together under Tickets. Use `/virtuous` or `/vt` to open Companion.

## Install

Copy this folder as `VirtuousCompanion` inside the target client's addon directory, for example:

```text
World of Warcraft/_forever_/Interface/AddOns/VirtuousCompanion/
```

The addon targets the Forever/Camelot client with interface `16001`.

The official source is [Warriorcatzz/virtuous-companion-addon](https://github.com/Warriorcatzz/virtuous-companion-addon). Download the packaged ZIP from [GitHub Releases](https://github.com/Warriorcatzz/virtuous-companion-addon/releases), not GitHub's source-code ZIP. Extract its `VirtuousCompanion` folder into `Interface/AddOns`. Guild characters can receive raid overviews and Discord display names from other online guild members without the desktop app. Your own desktop Companion is required for Discord sign-in, private tickets and signup actions. **Log in to the [Virtuous website](https://virtuous.dk), then download the Windows desktop app from [virtuous.dk/companion](https://virtuous.dk/companion).** Desktop installers are available only through the website after login. Once installed and connected to Discord, the app receives automatic updates privately.

The project's CurseForge description is maintained in [docs/curseforge-description.md](docs/curseforge-description.md).

## Automatic releases

Pushes to `main` and pull requests check all Lua files, run the addon tests against pinned Forever client UI sources, and build an installable ZIP. These checks have no publishing credentials. The build artifact is available under the workflow run's **Artifacts**.

For a public release:

1. Set `## Version` in `VirtuousCompanion.toc` to the new version, for example `0.8.6`.
2. Commit and push, then create a matching GitHub release/tag such as `v0.8.6`.
3. GitHub Actions runs checks, attaches the addon ZIP to the GitHub release and uploads it to CurseForge when configured. Tags ending in `-alpha.1` or `-beta.1` publish the corresponding prerelease type; the TOC version must match.

The workflow uses [BigWigs Packager v2.7.0](https://github.com/BigWigsMods/packager/releases/tag/v2.7.0), pinned to its commit. It detects Forever `1.60.1` from interface `16001`; do not substitute a Retail or Classic interface merely for packaging.

### One-time CurseForge setup

The addon and release workflow are connected to **Virtuous Companion**, CurseForge project **1831149**, for the Forever client. In this GitHub repository's **Settings → Secrets and variables → Actions**, add:

| Type | Name | Value |
| --- | --- | --- |
| Repository secret | `CF_API_TOKEN` | An upload token generated at [CurseForge API tokens](https://www.curseforge.com/account/api-tokens) |
| Optional repository variable | `CURSEFORGE_PROJECT_ID` | Overrides the configured project ID `1831149` |

Enter the token directly in GitHub Secrets. It does not belong in source files or chat. Without the token, GitHub releases still work and the workflow summary explicitly says CurseForge publishing is pending. To publish an existing tag after adding the token, open **Actions → Check and release addon → Run workflow**, enter that tag in `release_tag`, and run it. A successful upload is recorded on the GitHub release so normal retries skip publishing it again. Actual upload failures fail the job.

On the CurseForge project's **Source** tab, set the source URL to `https://github.com/Warriorcatzz/virtuous-companion-addon`. This displays the GitHub link; automatic file uploads are handled by the release workflow above. The first uploaded addon file starts CurseForge's project moderation process.

Only the main addon is distributed. The desktop-generated `VirtuousCompanion_Data` addon, SavedVariables, member data, credentials, tests and development files are excluded from the ZIP. CurseForge updates therefore leave the generated inbox in its separate folder.

## In-game features

- Create structured guild-bank material requests.
- Create structured absence tickets with first/last dates and a private reason.
- Open any synced ticket to see its status and recent replies from Discord, virtuous.dk, or WoW, then queue an answer back to the same private Discord channel.
- View upcoming raids for the teams assigned to your account, your Main, and your own signup status.
- Sign up with the Main assigned to that raid's team in the database, regardless of the currently logged-in WoW character, or withdraw the signup.
- Use the Main's website specialization for signup, including Feral Combat Druids, without a local role selector.
- Persist actions in a retry-safe SavedVariables outbox with stable IDs.
- Import the authorised ticket, character, raid, and signup snapshots.
- Read professions, skill ranks and learned recipes automatically for your guild characters. Your own crafts appear immediately; reload or log out to let the desktop Companion share them with the guild database.
- Search the Professions page by item, recipe or profession to find a character and their owner's Discord server display name. Searches also match character and Discord names. The directory uses registered character ownership and current guild membership; tickets and officer permissions are never included.
- Show a Discord column to the right of Note in the normal guild roster. Known character owners use their synced Discord server display name; unknown or ambiguous names stay blank. Hover a row to read the full Discord name. Native chat and profession/achievement views keep their existing layout.
- Show the current character's professions and skill ranks automatically, without opening a profession window.
- Browse the bundled 2,494-recipe catalogue immediately, including crafts without a recorded guild crafter. No desktop app or peer download is needed for the base catalogue. Desktop updates can supply newer metadata corrections. Search items, recipes and crafters; filter by profession, category, armour type, equipment slot and guild availability, and sort by name, profession, crafter count or required skill.
- Click a craft to see every recorded guild character who can make it, with their Discord display names and live guild presence. When a crafter is on a registered alt, the Online column shows that character. Click the row to open a whisper to the available character.
- Review confirmed guild-rank mismatches in a compact Character / Current / Expected list. Correct ranks, missing characters and ambiguous assignments are omitted. Full roleplay names resolve through a unique first name when needed, while Guild Master and Guild Officer ranks remain independent. Officers can promote or demote one rank step at a time.
- Rank changes use Blizzard's out-of-combat action-button template and native guild commands, recheck the current rank when clicked, and report success only after the live roster confirms a change.
- Keep the protocol ready for future versioned loot/mail events.

## Important sync behaviour

### Officer recruitment

The **Officer** side tab contains **Guild ranks** and **Recruitment** header tabs, matching the normal Companion navigation. Both pages use the same server-verified officer access. Recruitment displays current database needs and raid schedules delivered privately through the existing Companion inbox. General is the default destination: the addon asks WoW for General's current channel number, so moving channels or changing zones does not redirect an advertisement. Choose another joined channel, Guild, Officer or Say using **Post to**. Standard channels are remembered by their stable zone-channel identity and custom channels by exact name, never by their temporary number. A missing channel stops posting instead of falling back to another destination.

Team and destination selectors sit together above the read-only message preview. Message paging appears only when a team has multiple messages or a previously selected message was removed. The footer shows where to find the automatic macro or why it is waiting. A missing recruitment snapshot shows a waiting-for-sync state and hides the empty form. This differs from a valid snapshot with no active recruitment: check that the latest website is published, sync the Companion and reload before changing any team records.

The addon automatically creates **VRecruit** in **/macro → General Macros** with the red question-mark icon when your authorized recruitment snapshot is available, even if the officer panel is never opened. This is one shared account macro. Drag it from that list onto your action bar. Its dispatcher resolves the active character's selected destination, current officer authorization and latest imported website text each time you press it. Changes to the selected team/message or destination take effect immediately without rewriting the macro, including channel reordering while in combat. Each press posts just one selected message. There is no timer or automatic posting. If creation is blocked by combat, it retries when combat ends; macro-slot changes trigger another attempt. Full General slots or a different existing VRecruit macro are reported without overwriting user macros. Creating the dispatcher does not require joining the destination first; a missing channel still prevents posting. The client can restrict chat during encounters; try again when that restriction ends.

When upgrading, the addon verifies the General copy before removing its old character-specific copies. Drag the General copy onto your bar once after migration. An offline alt's old copy is removed when that character next logs in with authorized recruitment data. User-edited macros are preserved; a different macro named VRecruit must be renamed before automatic setup can continue.

The displayed command and outgoing message must fit within 255 UTF-8 bytes; the addon refuses oversized text rather than truncating it. Destination and team/message selection are character UI preferences, not independent recruitment records. Recruitment content and officer authorization remain database-backed; private officer snapshots are never broadcast to peers. Let the Companion sync and use `/reload` to import website changes. A removed team or message stops the existing macro until a new selection is made. Loss of officer access hides the tab, clears displayed text and disables posting through the macro.

### Sharing between guild members

The addon operates only while the currently logged-in character belongs to **Virtuous** in game. Having a guild main or a desktop login does not enable it on non-guild alts. Leaving the guild hides the Companion UI, disables actions and stops pending transfers. The live guild roster also checks incoming senders. Party and raid messages are ignored; background addon whispers require a current guild member and the appropriate protocol handshake.

On login and periodically thereafter, addons exchange small version/hash offers over WoW's guild addon channel. Each raid team and the Discord display-name directory have their own desktop-sync timestamp and content fingerprint. Timestamps establish which version is newer; a hash alone cannot establish age. Only newer, different content is requested. Matching content at a newer timestamp updates the version without retransmitting it. Same-version conflicts have a deterministic fingerprint tie-breaker. These fingerprints detect changes and transfer corruption; they are not digital signatures.

Raid transfers run in the background at no more than four messages per second, with 180-byte data chunks (about 720 bytes of data per second). Incoming data replaces a snapshot only after complete reassembly, schema validation and a matching hash. Partial transfers expire, oversized transfers are rejected, and older versions cannot overwrite newer ones. Team updates preserve other teams; a newer empty team snapshot clears cancelled raids. Cached public data can be relayed by addon-only guild members, preserving the original version. Raid display data expires after seven days without a fresh desktop sync.

Desktop helpers import public events for all teams separately from their own private raid snapshot. A dated public access dataset maps registered character aliases to eligible event IDs using their owner's approved team memberships. Addon-only members see only matching events, including when playing a linked alt; signup lists, display names and the helper's team never establish membership. Missing, expired or ambiguous access data hides raids until usable information arrives. Empty replacements revoke old access. Older addons ignore this additive access dataset; updated addons do not fall back to showing every cached team.

Public raid sharing includes raid titles, teams, times, signup character names and the character-to-Discord-display-name directory. Profession sharing additionally includes public recipe metadata and dated character/profession knowledge. These public snapshots never include private tickets/replies, absence reasons, website character IDs, Discord IDs, personal signup state, credentials, action acknowledgements or officer tools. Public peer caches remain separate from personal inboxes and uploadable character scans. Member actions use the separate targeted relay described below. No reload is needed to receive guild messages; a desktop user still reloads to import a newly downloaded website snapshot before sharing it.

### Background member actions

Current Virtuous characters can queue raid signup/withdrawal, material requests, absence requests and replies to their existing tickets without a desktop app of their own. Raids shared by guild members use the account's Main for that raid team, resolved on the server. Characters still need a unique registered account link on virtuous.dk. Personal ticket history is imported only through the owner's own desktop connection; relay helpers never forward their personal inbox or officer tools.

An authenticated desktop user's addon advertises a short-lived background bridge lease. Requests go directly by addon whisper to that guild member in numbered 180-byte chunks. The receiver verifies the native sender against the current Virtuous roster and checks that the request's character matches that sender. The desktop uploads a separate bounded, durable queue. Server receipts return only to the requesting character, correlated by the original action ID, origin and fingerprint. A transport acknowledgement means the helper stored the request; only a terminal server receipt clears the player's pending action. Retries through different helpers share the same server idempotency key and durable raid-action ordering.

This is the guild desktop witness trust model: the website trusts an authenticated guild desktop to report its native sender check. It separately resolves registered ownership and current guild/team access. WoW chat does not provide a cryptographic proof of the original sender to HTTPS, and a helper can read the action payload it forwards. Action content is never broadcast over guild chat. No account credentials or elevated actions are relayed. There are no relay controls or helper names in the member workflow.

WoW still writes SavedVariables only on reload/logout. The requester can transmit while playing, but a helper exports its stored queue on its next normal reload/logout and imports the server response on a later reload. The desktop never edits live SavedVariables or forces a reload. Requests remain pending while no helper can finish the round trip. See [the action relay protocol](docs/action-relay.md).

### Incremental profession sharing

Each character has separate dated profession datasets. A newer Cooking scan does not replace Engineering or another character's recipes. Relays preserve the original observation dates. Complete native scans replace older knowledge for that character/profession; partial catalogue scans update only recipes they actually checked. Explicitly unlearning a profession leaves a dated removal watermark, so an old peer cannot restore obsolete recipes. Equal-time conflicts resolve deterministically towards absence.

Clients compare cached bucket fingerprints, exchange manifests only for differing buckets, and request missing or different recipe/character records. Small randomized guild discovery messages elect one peer. Data transfers use addon whispers to that live guild member, not the whole guild. Membership is checked again for sends and incoming packets. Catalogue data is scoped to the current client build; partial peer downloads never qualify as a complete catalogue for automatic spell scans.

The raid, profession and action protocols share one four-message-per-second budget, including metadata and retries. Recipe chunks contain at most 180 bytes. Index preparation, payload validation and merging run in bounded background work, UI refreshes are coalesced, and profession traffic pauses in combat. Interrupted chunks are retried; corrupt or incomplete records never replace a dataset. An unchanged client exchanges hashes without downloading the same recipes again. See [the profession sharing protocol](docs/profession-sharing.md) for merge rules and limits.

### Your own desktop sync

WoW addons cannot call the guild HTTPS API. WoW writes SavedVariables during `/reload` or logout, and can overwrite external edits while running. Therefore:

1. Queue a ticket or signup change in game.
2. Use `/reload` or log out so WoW saves it.
3. The running desktop helper detects and uploads the changed file automatically.
4. The helper writes acknowledgements and incoming data to the separate `VirtuousCompanion_Data` addon, like TSM AppHelper.
5. Use `/reload` again to import tickets, raids, and signup changes. Closing WoW is not required.

The desktop application is intentionally only a secure transport helper. Guild workflows stay inside this addon. Loot fulfillment should be added as a new event type only after the Forever mail events and attachment APIs are verified in the actual client.

### Profession recipes

Your profession names and current skill ranks are read automatically from the character's native skill list. The Professions page does not need a recipe scan to show them. A temporarily loading skill list preserves the previously captured profile.

Learned recipes are pulled automatically at login, when spell knowledge changes, and as guild recipe information arrives. The addon checks bundled candidate recipe IDs against the player's native spell knowledge; it does not open profession windows or cast profession spells. Guild and desktop updates can add or correct metadata later. An older or incomplete catalogue records confirmed positives only and preserves unchecked knowledge. Covered negatives require a complete local catalogue matching the running client build and a ready spellbook entry for that profession. A gathering skill without an opener does not block other professions.

Your own crafts immediately show "You can craft" in the browser, and your character is marked "(you)" in the crafter list. Native-positive observations share directly with current guild members in the background. Desktop database uploads still follow normal reload/logout saves. Peer-assisted detections stay separate from authenticated desktop uploads. Refresh prefers an already open, ready native profession window and otherwise checks available recipe candidates.

Automatic catalogue checks update only the recipes covered by that catalogue version and preserve previously recorded recipes outside its coverage. Opening a native profession window also records a full learned-recipe snapshot, including recipes absent from the catalogue. Native scans retry briefly while data loads and keep the previous full snapshot if the source is filtered, linked from another player or unavailable. The Companion browser's filters do not affect native scans. Opening a second profession or logging into another character preserves the other scans. Explicitly unlearning a profession removes its recipes after sync.

The recipe browser combines the bundled catalogue with recorded guild crafters. Catalogue entries remain visible when no guild crafter is known. Desktop and guild updates can correct metadata without being required to load the base catalogue. Use the footer source link to read the data attribution. Current catalogue integration uses [ForeverDB.net](https://foreverdb.net) client records. The displayed source coverage does not claim that every client record is currently obtainable in game.

Choose a profession, category, armour type or equipment slot to narrow the list. The availability filter separates crafts with recorded guild crafters from those without one. The compact table fits the native guild panel; hover a craft for its item details. Clicking an item or recipe opens the complete character/Discord list, with pages when needed. Searching also matches crafter and Discord display names.

Link each character to your account on virtuous.dk before uploading its recipes to the server. The server verifies ownership rather than trusting a character name from the addon. Profession uploads are separate from ticket and signup actions, so a failed profession sync keeps the previous directory and does not hold up those actions. In-game Virtuous members can also discover recipes and crafters through the peer cache without their own desktop connection. Peer profession observations never become authenticated server uploads or grant account permissions. Background member actions are validated separately.

## Tests

The pinned public recipe snapshot is `data/forever-catalogue.json`. After updating it, run `python scripts/build-recipe-catalogue.py`; use `--check` to verify reproducibility. Keep `FOREVERDB-NOTICE.txt`, `FOREVERDB-LICENSE.txt` and `FOREVERDB-COPYING.txt` with the generated Lua. Only public metadata belongs in this snapshot.

On Linux, install Lua 5.1 and run `bash scripts/test.sh`. It syntax-checks the Lua files, downloads the unmodified Forever [SecureTemplates.lua](https://raw.githubusercontent.com/Gethe/wow-ui-source/c01a87b549bbc19e0f284c1616d18654c91297de/Interface/AddOns/Blizzard_FrameXML/SecureTemplates.lua) and corresponding XML at that pinned commit, then runs `tests/*.test.lua`. The fixtures live in ignored `.test-fixtures/`. Direct Lua test runs can set `VIRTUOUS_WOW_UI_FIXTURES` to that directory; the existing workspace cache in `../.tools` remains the fallback. Rank-changing commands are mocked; the tests never change a live guild rank.

On Windows, `python scripts/test-windows.py` runs the same suite using the `lupa.lua51` runtime (the existing workspace runtime is detected automatically). Guild-sharing tests simulate multiple independent clients, including hash/version negotiation, throttling, multi-chunk corruption and interruption, team updates, relay and per-character membership.

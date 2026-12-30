# Changelog

## 0.13.17 - 2026-12-30

- Leave Guild & Communities demand-loaded during login and background guild sync; attach Companion tabs when Blizzard loads its window normally.
- Open Companion through the native guild-window path and keep an already-open Chat or Roster window open when using /vt.

## 0.13.16 - 2026-12-30

- Fix the Discord roster column interrupting Blizzard's Guild & Communities window when WoW supplies a protected character name.
- Leave Discord names blank while native identity or realm data is protected, then restore them on a normal roster update.

## 0.13.15 - 2026-12-28

- Create VRecruit in General Macros with the red question-mark icon, shared across the account.
- Safely replace addon-created character copies after verifying the shared macro; clean up an alt's old copy when that character next has authorized recruitment data.
- Preserve user-edited macros and retry blocked migration after combat or when a General macro slot becomes available.
- Keep the active character's selected team, message and destination when using the shared macro. Drag the General copy onto an action bar once after migration.

## 0.13.14 - 2026-12-28

- Combine Guild Ranks and Recruitment under one Officer side tab with internal navigation matching the Companion pages.
- Automatically create the character-specific VRecruit macro on login or sync, without opening the panel. Find it in /macro and drag it to an action bar.
- Remove Create macro and Select text buttons; show automatic macro readiness or a useful blocked status below the recruitment preview.
- Retry creation after combat or macro-slot changes without overwriting user macros or posting any chat in the background.

## 0.13.13 - 2026-12-28

- Rebuild Recruitment as a compact panel with matching team and destination selectors, a readable preview and grouped macro/copy actions.
- Hide unnecessary message paging and show a clear waiting-for-sync state instead of an empty form claiming no raid teams exist.
- Preserve the selected team, message, destination and officer-only posting checks across sync changes.

## 0.13.12 - 2026-12-28

- Default recruitment to General using its live channel identity, regardless of channel ordering or client language.
- Choose another joined channel, Guild, Officer or Say; remember the destination and selected team/message per character.
- Create the character macro VRecruit and pick it up for your action bar. Each press uses the current imported website text and resolves the chosen channel again.
- Recheck officer access, active team, chat availability and the full 255-byte limit before each post. Missing channels or removed teams stop posting.

## 0.13.11 - 2026-12-28

- Add an officer-only Recruitment tab beside Guild Ranks.
- Sync the website's current database-backed team recruitment macros through the existing desktop inbox.
- Browse teams and separate macros, see the 255-byte limit, and select text for copying without sending chat automatically.

## 0.13.10 - 2026-12-14

- Sync native profession skill levels independently of recipe catalogue scans.
- Preserve the real observation time and record explicit unlearning without treating missing game data as a removal.

## 0.13.9 - 2026-12-10

- Ignore secret system messages before parsing whisper errors to prevent protected-string Lua failures.
- Stop automatic sync retries when the client directly reports that the target is offline.
- Attribute immediate player-not-found errors before the native send call returns.
- Record the failure reason once while preserving character records, saved crafts and native chat messages.

## 0.13.8 - 2026-12-08

- Show live online status beside each guild crafter, including an online registered alt.
- Click a crafter to open a whisper to the available character, with presence checked again at click time.
- Share dated character-owner links separately from the Discord directory, without exposing account identifiers.

## 0.13.7 - 2026-12-08

- Preserve saved guild crafts while guild information loads at login and when a non-guild alt is active.
- Stop profession and action sync whispers to offline or unreachable guild members while keeping their recorded crafts.
- Record bounded diagnostics for native player-not-found failures and resume after confirmed peer recovery.

## 0.13.6 - 2026-12-08

- Show addon-only members their own eligible raids using dated public character access data, including linked alts and shared raids.
- Share public events for all teams separately from the desktop owner's private signup snapshot.
- Hide unrelated raids while membership data is missing, expired or ambiguous, and recheck eligibility when an action is clicked.
- Remove the Feral Tank/Melee selector; signup uses the current Main and specialization recorded on the website.

## 0.13.5 - 2026-12-07

- Ship the public 2,494-recipe ForeverDB catalogue inside the addon, available immediately without a desktop app or a peer download.
- Reuse precomputed recipe search and sorting data, and update character crafters through small overlays.
- Keep desktop catalogue corrections optional and avoid transferring common bundled recipes between updated peers.
- Simplify the grey header navigation and hide the native voice control while Companion pages are open.
- Match cached crafter names through verified native guild character GUIDs, including ambiguous short roleplay names.

## 0.13.4 - 2026-12-07

- Move the Companion navigation into the grey guild-window header and give its content pages more vertical space.

## 0.13.3 - 2026-12-07

- Keep all twelve profession filters available while the guild recipe catalogue loads.
- Load the profession browser independently of background peer transfers.
- Show a loading indicator until the background catalogue has finished instead of presenting local recipes as the complete catalogue.

## 0.13.2 - 2026-12-07

- Split recipe detection, catalogue rendering and sync indexing into small background work steps.
- Reuse native spell queries until recipe or skill events invalidate them, and skip catalogue rendering while the guild panel is hidden.
- Let sync indexes finish while new records arrive and resolve simultaneous peer offers without waiting for a timeout.
- Advertise the compatible server scope consistently so peers with different available guild metadata can discover each other.
- Keep bounded sync diagnostics for troubleshooting without background chat messages.

## 0.13.1 - 2026-12-07

- Let addon-only members detect their own learned recipes from recipe information shared by guild members, including cached desktop data.
- Preserve existing recipes when an older or incomplete catalogue cannot establish which recipes are missing.
- Keep one profession without a ready spellbook opener from blocking other professions.
- Refresh recipe detection as shared recipe information arrives and prefer a ready native profession window for manual refresh.
- Transfer initial recipe metadata in bounded batches and handle compatible late guild/realm metadata during sharing.
- Show current profession detection status instead of the desktop's unrelated last-sync date on the Professions page.

## 0.13.0 - 2026-12-07

- Queue raid signup changes and member ticket actions without the player's own desktop app.
- Relay requests in the background through authenticated guild desktops, accepting requests only from the live Virtuous roster.
- Keep original actions pending until a matching server receipt returns; retry dropped chunks and interrupted helpers without duplicating requests.
- Recheck linked character ownership and current account/team access on the server. Retain durable signup ordering so delayed older changes cannot replace newer ones.
- Keep helper queues and receipts separate from personal inboxes, officer tools and profession scans. Share the existing traffic limit and pause relay work in combat.

## 0.12.0 - 2026-12-07

- Share profession recipes and guild crafter knowledge directly between current Virtuous guild members, including clients without the desktop app.
- Keep dated datasets per character and profession, preserving original scan dates when relaying.
- Merge complementary coverage; newer complete scans and unlearn records remove obsolete knowledge without losing unrelated characters or professions.
- Compare cached fingerprints and request only missing or different records. Transfer small chunks privately to the requesting guild member under the shared four-message-per-second limit.
- Pause profession sharing in combat, retry missing chunks, and validate complete transfers before applying them.
- Keep peer caches separate from private tickets, account data, uploadable character scans and desktop permissions.

## 0.11.2 - 2026-12-03

- Pull learned recipes automatically from native player spell knowledge using the complete, matching-build recipe catalogue.
- Show your own crafting availability immediately and identify your character in the crafter list.
- Preserve recorded recipes outside a catalogue check's coverage and retain previous scans while data loads.
- Retry native profession scans after delayed data loading or missed open events.
- Support Forever characters whose display realm is empty, using the native server identifier.

Includes the Professions browser and layout updates from the earlier private 0.11 builds.

## 0.11.1 — private workspace build

- Rebuild Professions for the native 608×253 guild content area.
- Use compact dropdown filters and a left-aligned table with item details on hover.
- Fit visible rows to the available height and keep both pagers above the footer.
- Move the data credit to a small footer link and scanning instructions to the scan tooltip.
- Remove stray substitution counts from profession text.

## 0.11.0 — private workspace build

- Show the current character's professions and skill ranks automatically.
- Browse the synced recipe catalogue, including crafts without a known guild crafter.
- Filter by profession, category, armour type, slot and guild availability; sort by name, profession, crafter count or required skill.
- Click a craft to view every recorded crafter and their Discord display name.
- Keep catalogue source/build attribution with the synced data.
- Preserve complete learned-recipe scans while native profession data is loading or filtered; keep rapid learn/unlearn/relearn changes in order.

Learned recipes still require opening each native profession window and completing the reload/desktop-sync cycle. This version has not been published.

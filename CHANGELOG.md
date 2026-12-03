# Changelog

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

# Virtuous Companion

**The official addon for the Virtuous guild on WoW Forever.** Virtuous Companion brings useful guild tools into the game and connects them with the Virtuous website, Discord and desktop companion.

## Guild tools in game

- **Tickets:** Send guild-bank material requests and absence notices, check their status and reply to synced conversations.
- **Raid signups:** View your teams' upcoming raids and sign up with the Main character assigned to each team, even when you are playing an alt.
- **Discord names:** See linked members' Discord server names in the guild roster.
- **Professions:** See your professions and skill ranks automatically. Browse the catalogue supplied by your desktop sync, filter by profession, craft category, armour type, equipment slot or guild crafter availability, and click a craft to see all recorded characters and their Discord display names. Crafts with no recorded guild crafter stay visible.
- **Guild sharing:** Receive read-only raid overviews and Discord display names from other online guild members, even without the desktop app. Version/hash checks transfer newer data slowly in the background.
- **Guild ranks:** Authorised officers can review synced rank mismatches and make supported in-game corrections.

Open the **Guild & Communities** window to find one Companion tab with Tickets, Raid Signups and Professions. Officer tools have a separate authorised tab. You can also type **`/vt`** or **`/virtuous`**.

The addon works only on the character currently in the **Virtuous in-game guild**. It stays inactive on non-guild alts. Private tickets, replies, personal signup state and officer tools are never shared between members.

## Getting started

1. Install **Virtuous Companion** through CurseForge.
   Guild characters can immediately receive shared information when another updated guild addon is online. For private tickets and your own signup actions, continue with the desktop setup below.
2. **Log in to the [Virtuous website](https://virtuous.dk), then download the Windows desktop companion from [virtuous.dk/companion](https://virtuous.dk/companion).** The desktop app is available only on the website after login.
3. Open the desktop app, choose your World of Warcraft folder and connect your Virtuous Discord account.
4. Enable the addon in WoW and use **`/reload`** to load your guild data.

The desktop companion runs quietly in the background and receives automatic updates after you connect Discord. You can change its Windows startup and background settings inside the app.

## How syncing works

When you submit a ticket or change a signup in game, use **`/reload`** or log out so WoW saves the change. The desktop companion sends it to the guild services and prepares incoming data. Use **`/reload`** again to see the latest information. WoW can remain open while the desktop app syncs.

To share learned recipes, open each of your own profession windows once with its native search and restrictive filters cleared, then use the same reload/sync cycle. Profession names and ranks appear without this scan. The recipe catalogue and the guild's learned-recipe records are separate: no recorded crafter means nobody has uploaded that craft yet. Catalogue source/build attribution is available from the source button in game; the current integration uses [ForeverDB.net](https://foreverdb.net) client records.

## Requirements

- A supported **WoW Forever** client.
- Membership of the **Virtuous in-game guild** on the character being played.
- Membership of the **Virtuous guild Discord** and the **Virtuous desktop companion for Windows** for private tickets, personal signup actions and fresh website syncs.

Visit [virtuous.dk](https://virtuous.dk) for guild information and support. [Addon source code](https://github.com/Warriorcatzz/virtuous-companion-addon).

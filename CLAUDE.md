# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Spy is a World of Warcraft addon for detecting and alerting players to the presence of nearby enemy players. It targets WoW Forever (Interface: 16001, version 2.0.9). The Anniversary/TBC version lives separately in Superduper09/Spy-KOS-Sync.

## Technology Stack

- **Language**: Lua (WoW addon API)
- **Framework**: Ace3 library suite (AceAddon, AceDB, AceEvent, AceConsole, AceComm, AceTimer, AceLocale, AceConfig, AceGUI)
- **Dependencies**: LibSharedMedia-3.0, HereBeDragons-2.0 (map pins), LibChatAnims

## Architecture

### Core Files

- **Spy.lua**: Main addon logic, initialization, options configuration, event registration, guild KOS sync (its `CombatLogEvent` is dead code on Forever)
- **ForeverDetection.lua**: Forever replacements for the combat log: `Spy:ScanUnit` (target, mouseover, nameplates, rescanned every second), stealth from `UNIT_SPELLCAST_SUCCEEDED`, the "targeting you" alert, wins from `PARTY_KILL` plus a pet-kill fallback on `UNIT_DIED`, losses from the Death Recap killing blow or the one enemy who targeted you, the GUID-to-name cache and `/spy nameplates`. Handlers are wrapped so an error is reported once, not every second
- **SpyData.lua**: Data layer module handling player storage, session management, PvP tracking, and win/loss statistics
- **SpyStats.lua**: Statistics window module for displaying enemy encounter history with sorting/filtering
- **MainWindow.lua**: Main UI window creation, bar management, tooltips, alert window, map pins
- **List.lua**: Large file containing list management logic (Nearby, Last Hour, Ignore, Kill On Sight lists)
- **Widgets.lua**: Base frame creation utilities
- **Colors.lua**: Color management and registration system
- **Fonts.lua**: Font string management
- **Watch.lua**: Local watch list for friendly players: detection, alerts (nearby, group, whisper), tooltip line, right-click menu entries via `Menu.ModifyMenu`, the reason popup, Recent Allies marks (Forever's list is `SocialUIFrame.RecentAlliesList`, a tree whose nodes hold `characterData`) and slash command handlers. A watched name saved without a realm matches any realm. Data lives in `SpyDB.WatchData[realm]`, separate from `PlayerData` (which Spy deletes for non-enemies), and must never be sent over addon comms
- **WindowOrder.lua**: Window z-order management

### Data Storage

- **SpyDB**: Global saved variables (cross-character data including KoS data per realm/faction)
- **SpyPerCharDB**: Per-character saved variables containing:
  - `PlayerData`: Enemy player information (name, level, class, race, guild, wins, loses, timestamps, location)
  - `KOSData`: Kill on Sight list
  - `IgnoreData`: Ignored players list

### Key Systems

1. **Detection System**: See ForeverDetection.lua. Forever treats registering `COMBAT_LOG_EVENT_UNFILTERED` as a forbidden action ("blocked from an action" popup), and `pcall` does not catch it, so never register it. Values from the API can be secret (`issecretvalue`); read them through `Readable`. `GetPlayerInfoByGUID` returns a Forever surname in the realm slot, so match GUIDs through `Spy.GUIDNames` (filled by the scan) first
2. **Alert System**: Visual/audio alerts for detected enemies, stealth detection, and KoS players
3. **List Management**: Four lists (Nearby, Last Hour, Ignore, Kill On Sight) with automatic expiration
4. **Communication**: Shares detected players with party/raid/guild via AceComm
5. **Map Integration**: Shows detected players on world map and minimap using HereBeDragons pins

### Localization

Localization files in `Locales/` directory (enUS, deDE, esES, esMX, frFR, itIT, koKR, ptBR, ruRU, zhTW, zhCN). The `L` table from AceLocale is used throughout for all user-facing strings.

## Development Notes

### Addon Load Order (from Spy.toc)

1. Embeds.xml (loads Libs/)
2. Spy.xml (main XML templates)
3. Locale files
4. Core Lua files in dependency order

### Common Patterns

- Modules created via `Spy:NewModule("ModuleName", mixins...)`
- Options use AceConfig declarative table structure in `Spy.options`
- UI elements use WoW frame API with BackdropTemplate
- Color/font registration via `Spy.Colors:Register*` methods

### Release Process

Publishing a GitHub release automatically triggers `.github/workflows/release.yml`, which builds `Spy.zip` and attaches it to the release. The zip contains a top-level `Spy/` folder so users can extract it directly into their AddOns directory without renaming. Files excluded from the zip (docs, git files, `.github`, `.claude`) are controlled by `export-ignore` rules in `.gitattributes`.

To build the zip manually if ever needed:

```
git archive --format=zip --prefix=Spy/ -o Spy.zip <tag>
gh release upload <tag> Spy.zip --clobber
```

Never upload a hand-made zip — after publishing a release, verify the `Spy.zip` asset is attached.

### Commit Messages

Do not add `Co-Authored-By: Claude` trailers or "Generated with Claude Code" lines to commits or pull requests in this repo.

### Slash Commands

- `/spy` - Show command list
- `/spy enable` - Enable and show window
- `/spy show` - Show window
- `/spy reset` - Reset window position
- `/spy clear` - Clear nearby list
- `/spy config` - Open options
- `/spy ignore <name>` - Toggle ignore
- `/spy watch <name|target>, <reason>` - Add a player to the local watch list (names can contain spaces on Forever, so a comma ends the name)
- `/spy unwatch <name|target>` - Remove a player from the watch list
- `/spy watchlist` - Print the watch list
- `/spy stats` - Open statistics window
- `/spy nameplates` - Turn on enemy nameplates and Always show nameplates

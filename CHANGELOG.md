# Party Board changelog

Everyone in the party should run the same version. From 0.4.1 on, Party Board tells you when a teammate's version differs.

## 0.4.7

### Added
- **Key bindings:** a Party Board section in the game's Key Bindings, to show or hide the board and to open its settings.
- **Shift-click a quest title** to link the quest in chat.
- **"Everyone ready" sound:** the ready-check sound plays when every party member can turn in the same quest, with a message in the footer, or in chat if the board is closed. Turn it off in settings.
- **Quest log size** in each player's column tooltip, such as "Quest log: 23/25 quests". The column shows **Log full** when that player can't take more quests, so you know before sharing.

### Changed
- The Party Board page in **Options > AddOns** now uses the game's own settings controls and look: checkboxes, dropdowns, sliders, section headers, and the game's **Defaults** button. The gear button and `/pb settings` still open Party Board's own settings window. Both change the same settings.

## 0.4.6

### Added
- **Settings button** (gear) in the board's title bar, next to the close button.
- **Window opacity** setting, from 100% down to 40%.
- **Moving opacity** setting: how far the board fades while you move, from 80% down to 20% (default 45%). Works with **Dim board while moving**.
- **Reset layout** also sets both opacity settings back to their defaults.

## 0.4.5

### Added
- **Waypoints** setting: choose where a **Turn in** click points you. **Automatic** (TomTom if installed, otherwise the map pin), **TomTom**, **Map pin**, or **TomTom and map pin**. The map pin is the game's own waypoint and is tracked, so the game's arrow and arrows that follow it, such as EllesmereUI's, point at the turn-in.
- `/pb pins` also shows which Waypoints setting is in use.

## 0.4.4

### Added
- **Turn-in waypoints.** Click a **Turn in** cell to point a waypoint at the quest's turn-in NPC or object. Uses TomTom when it's installed, otherwise the game's own map pin. If the NPC appears in more than one place, it picks the closest spot on your current map. Locations come from QuestieDB or Questie; without either, it still works for your own completed quests, using the game's quest map pins. Type `/pb pins` to see which sources your game has.
- **Share the turn-in spot.** Shift-click a **Turn in** cell to also post the location to party chat (raid chat in a raid), with zone and coordinates and a clickable map pin link where the game supports it.
- **Style** setting: **Dark** (default, flat with your class color as the accent), **Slate** (blue-grey), or **Classic** (the previous brown and gold colors). Changes apply instantly.
- **Texture** setting: **Flat**, three of the game's own bar textures, or any bar texture from LibSharedMedia when another addon provides it.
- Settings are also available in the game's **Options > AddOns > Party Board**.

### Changed
- New flat look: dark panels with thin borders, flat buttons, a flat search box and a slim scrollbar, replacing the gold dialog border and red buttons.
- The settings window matches the new look.

## 0.4.3

### Added
- When a teammate asks you to share a quest, a dialog pops up on your screen with **Share** and **Not now**, even if your board is closed. Before, the request only appeared as a small button at the bottom of the board.

### Changed
- Turn in cells are a soft green with a ready-check tick instead of a solid bright-green block. Your own stay slightly brighter.
- Quest titles use a larger font, so they stand out from the rest of the row.
- Open zones are amber and collapsed zones are grey, with more space between zones.
- Alternating row shading is easier to see.
- Player columns are at most 150 pixels wide. Extra space goes to quest titles, so your single column no longer takes a quarter of the window when you play solo.
- Your own column no longer shows "Local", and the Refresh button is hidden when you are solo.
- The scrollbar sits inside the window border instead of overlapping it.

## 0.4.2

### Fixed
- **Share** now shares the quest with your party directly, the same as the quest log's Share Quest button. Before, it only tried to open the quest log, which did nothing on WoW Forever.
- Answering an **Ask** request now shares the quest right away, so the asking player gets the game's accept prompt.

### Changed
- Each player's column is tinted in their class color, with a matching line under their name.
- A line under each quest title sums up the party, such as "2/3 have · 1 ready · 1 missing" or "Everyone ready". Hidden when solo or on a narrow board.
- Every other quest row is shaded for easier reading.
- Cells say **Missing** and **Unknown** instead of a dash and a question mark. Narrow columns still use the symbols.
- Quests the game won't let you share say "Not shareable" where the Share button would be.
- A crown marks the party leader.
- More share results are recognized: Dead, Wrong faction, Reputation and Daily done.

## 0.4.1

### Fixed
- Characters with surnames now sync. Before, a teammate with a surname always showed "No log", and Ask never reached them.

### Added
- **Version check.** If a teammate has a newer version, you are told to update and your column shows Update. If a teammate has an older version, you are asked to tell them to update and their column shows Outdated.
- **Share results.** After you share a quest, each teammate's column heading shows the game's result for one minute: Accepted, Already done, Log full, Too far, Level too low, and so on.
- Your column shows **Done** for quests you have already completed. "Missing from my log" no longer lists them, and Ask is hidden for them.
- Each column heading shows how recently that player's quest log was confirmed, such as "Synced" or "45s ago".

### Changed
- Sync sends more slowly and backs off when the game throttles addon messages, so large quest logs are less likely to lose data.
- Sync no longer fails when message pieces arrive out of order.
- When you log out or reload, teammates' boards drop you right away instead of after about two and a half minutes.
- `/pb debug` shows each teammate's version, the current send rate, and how often the game throttled messages.

## 0.4.0

### Added
- **Refresh** button to request fresh quest logs from the party.
- Click a teammate's column heading to collapse it, and click the plus to restore it.
- Expanded quests show each player's objectives under that player's column. Narrow boards stack them instead.
- `/pb debug` prints sync status for each party member.

### Changed
- New window style using the game's dialog frame and buttons. The default window is larger.
- Column headings show class-colored names and whether each log is synced.
- Sync sends a small check every 55 seconds instead of the whole quest log. The full log is only resent when something changed or a teammate asks for it, which keeps the party channel much quieter.
- A teammate who misses part of your quest log asks for a resend within seconds, instead of waiting up to a minute.
- Messages such as "Request sent" stay in the footer long enough to read.
- A quest log too large to sync shows a warning instead of failing silently.

### Compatibility
- 0.4.0 still syncs with 0.3.x. It keeps sending full quest logs while a 0.3.x player is in the party.

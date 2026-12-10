Party Board 0.4.7
WoW Forever 1.60.1 (Interface 16001)

Install
1. Quit the game.
2. Unzip the PartyBoard folder into World of Warcraft/_forever_/Interface/AddOns/.
3. At character select, enable Party Board in AddOns.
4. Left-click the minimap icon or type /pb to toggle the board.
   Right-click the icon, click the gear in the board's title bar, or type
   /pb settings for settings. The same settings are also in the game's
   Options > AddOns > Party Board, shown with the game's own controls.
   Key Bindings > Party Board can bind keys to show the board and open its
   settings. Drag the icon around the minimap to move it. Drag the board's
   bottom-right corner to resize.
   The board can shrink to 356 x 200 at 100% addon scale.
   Window opacity sets how see-through the board is, from 100% to 40%.
   The board also dims while your character moves. Hover over it or stop
   moving to return to your chosen opacity. Moving opacity sets how far it
   fades (80% to 20%, default 45%), and Dim board while moving turns it off.
   Use /pb debug to print sync status for each party member.
   Use /pb reset to center the board, or Reset layout to restore the default
   size, scale, and positions. Settings also include default view, collapsed
   zones, window scale, position lock, highlighting your own turn-ins, and
   a sound when everyone is ready to turn in the same quest.
   Style switches between Dark (class-colored accent), Slate, and Classic.
   Texture switches between Flat, the game's bar textures, and any bar
   texture from LibSharedMedia when another addon provides it.

Use
Each party member installs Party Board for full automatic quest-log sync.
For teammates without it, the board can show progress or quest presence
reported by WoW for quests already on the board. The board
shows all active quests from synced members, grouped by quest-log zone or
category, with color-coded quest levels relative to your character's level.
Click a zone header to collapse or expand it. Search by quest or zone. Choose
Ready to turn in to see quests any synced player can hand in. Green Turn in
badges mark which players are ready. My turn-ins filters to your character. Zone totals count quests, not players.
Click a quest row to compare individual objectives beneath the party columns.
Shift-click a quest title to link it in chat.
At narrow widths, the detail lines stack for readability. Click a teammate's
column heading to collapse it, or click the plus to restore it. Each heading
shows how recently that player's quest log was confirmed, or No log. After you
share a quest, the heading shows the game's result for that player, such as
Accepted, Already done, or Log full, for one minute. A heading's tooltip
shows that player's quest log size, and the heading says Log full when the
log can't take more quests. Refresh requests fresh
party quest logs. Done in your column means you already completed the quest.
Missing means absent from the player's active log, and Unknown means progress
is unavailable. Narrow columns show a dash and a question mark instead.
Each column is tinted in the player's class color, and a crown marks the party
leader. In a party, a line under each quest title sums up the party, such as
2/3 have, 1 ready, 1 missing, or Everyone ready. Quests that can't be shared
say Not shareable where the Share button would be.

Share appears on your quests that a synced teammate is missing. Click it to
share the quest with your party, the same as Share Quest in the quest log.
Each teammate's column then shows the game's result, such as Accepted or
Already done. Ask appears on quests you don't have but a synced teammate does.
Pick the teammate, and a dialog pops up on their screen asking them to share
it, even if their board is closed. When they click Share, the quest is shared
with the party and you get the game's accept prompt. Not now declines. If they
close the dialog with Escape, the request stays available from the Share
request button at the bottom of their board for 90 seconds. Ask needs both of you to run Party Board and show as synced.
The game determines eligibility. A quest absent from a log may already have
been completed.

This build supports regular parties, instance parties, and solo use. The addon
sends quest data over the active group's addon channel. Quest logs are held in memory for the
current session. Window size, window and icon positions, and settings are saved between sessions.
Everyone in the party should use the same version. Party Board compares
versions automatically: if a teammate has a newer version, you are told to
update and your column shows Update. If a teammate has an older version, you
are told to ask them to update and their column shows Outdated. Characters
with surnames now sync correctly; earlier versions could not see them.

Optional QuestieDB
An enabled QuestieDB addon can fill in missing zones and quest levels and
show turn-in NPC or object names in completed cells and expanded rows. Data
depends on the installed database's coverage. No database is bundled.

Turn-in waypoints
Click a Turn in cell to set a waypoint to the turn-in NPC or object, choosing
the closest spot on your current map. The Waypoints setting picks where it
goes: Automatic (TomTom when installed, otherwise the map pin), TomTom, Map
pin, or TomTom and map pin. The map pin is the game's own waypoint and is
tracked, so the game's arrow and arrows that follow it, such as EllesmereUI's,
point there. The map pin is not changed during combat. Shift-click to also
post the location (zone, coordinates, and a map pin link where supported) to
party chat; your own map pin is left as it was. Sharing is limited to once
every 3 seconds.
Locations come from, in order: the QuestieDB addon, the Questie addon's
database, or the game's own quest map pins. The game's pins only cover your
own quests that are ready to turn in. Type /pb pins to list which sources
your game has and where each of your ready quests resolves.

Quick in-game check
Group up with someone who has a different active quest. Open /pb on both
characters, verify the sync count, and advance an objective on one character.
Verify the count updates in both boards. Ask your friend to share a quest,
accept it through the game prompt, and check that it appears in both columns.

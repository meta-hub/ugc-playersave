# Player save

A mod for gta6-ugc-mp servers. It keeps what each player carries and gives it
back on every visit, once they have chosen a character and arrived:

- cash and bank balance
- weapons, each with its ammo
- health

It needs the Spawn mod (`meta-hub/ugc-spawn`), whose `spawn:playerSpawned`
event says when the choice is made. There is nothing to set up.

**When it saves.** A player's game looks at what they carry every 2 seconds and
sends it when it changed. A crash or a quit loses a few seconds at most.
Records are in the server's storage (`resource-data/playersave/`), one for each
player identity, so names don't matter. Delete a record while its player is
offline to start them afresh.

**Changing character.** A new character is a new ped with empty pockets, so
`/character` gives everything back too. Nothing is saved from a ped until its
things are back, and what the game refuses to give stays in the record.

**Death.** Nothing is saved while a player is dead. After that, what the game
left them with is what they have.

**Not kept:** weapon attachments and tints, tools, food and other items, and
weapons that aren't in `weapons.lua`. Scripts can't read those yet. Armour
isn't either: no native for it is known.

**Trust.** The game's own cash and bank are the balances, so the server saves
what the player's game says. It refuses impossible records, not a cheater's
plausible ones.

`tests/server.lua` runs the server half against a fake host and
`tests/client.lua` the client half against a fake game: `lua tests/client.lua .`
(any Lua 5.4).

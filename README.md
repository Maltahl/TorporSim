# TorporSim

A World of Warcraft **Forever** addon (Interface 16001) that works with the simulator at **https://wowsim.torpor.dk**.

## Install
Download `TorporSim-4.20.0.zip` from the latest [release](../../releases/latest) and extract both folders, `TorporSim` and `TorporSim_Data`,
into `World of Warcraft/_forever_/Interface/AddOns/`. Then `/reload`. `TorporSim_Data` holds the item tables and loads only when they are first needed.
TorporSim 4.20.0 goes with [TorporSync](https://github.com/Maltahl/TorporSync) 0.4.0: update both together.

## Features
- **Export your character** to the sim (`/tsim`), and **import the sim's plan** (`/tsim import`): stat weights, gear plan, wanted list.
- **Gear planner**, upgrades at every level, BiS lists, dungeon tracker, gear value tooltips, characters overview.
- 4.20: optional TorporSim bags, action bars, cast bars, raid frames and world map; auction house groups, sniper and craft operations;
  guild LFG board. See [addon/TorporSim/CHANGELOG.md](addon/TorporSim/CHANGELOG.md).

## Development
Tests run outside the game with a WoW API mock: `cd addon && luajit tests/run.lua`.
The string formats are documented in [docs/addon-strings.md](docs/addon-strings.md).

## License
GPL-3.0-or-later, see [LICENSE](LICENSE). Third-party notices are in [addon/TorporSim/NOTICE](addon/TorporSim/NOTICE). UX inspired by OneForAll by Smoergi.

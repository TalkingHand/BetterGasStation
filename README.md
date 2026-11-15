# Better Gas Station

A Project Zomboid Build 42 mod that makes refuelling at vanilla gas stations less fiddly.

## What it changes

- **Wider pump range.** Vanilla only finds a pump within 2 tiles of the fuel cap and gives up when one square nearby isn't loaded. Here the range is a sandbox option (default 4 tiles), missing squares are skipped, and the nearest pump that still has fuel (with power first) is used.
- **Fuel amounts in the menus.** The vehicle's *Refuel from Gas Pump* option (context menu and radial menu) shows how much will go in, the tank's amount and capacity, and what the pump has left: `Refuel from Gas Pump (+38 L, tank 12/50 L, pump 1234 L)`. Right-clicking a pump shows *Fuel left in pump*. After each fill the amount left pops up over your head.
- **Why you can't refuel.** Instead of the option just missing, it is greyed out with the reason: the pump has no power, the pump is empty, the tank is full, the fuel cap is too far from the pump (with the distance), or the engine is running. Nothing is added when no pump is near.
- **Fill all petrol cans.** Right-click a pump: *Fill all petrol cans (N)* fills every empty petrol can and every container that already holds petrol, one after another. The tooltip shows how much is needed and what the pump has. When the pump runs short, the split is planned so no can takes fuel the pump doesn't have. Water bottles and other empty containers are left alone (vanilla's *Take Gas from Pump* is still there for them).

## Sandbox option

| Option | Default | Meaning |
|---|---|---|
| Pump range (tiles) | 4 | How far the pump may be from the fuel cap, in tiles in each direction. Vanilla is 2. |

## Compatibility

- Lua only. The menus run on the client; the refuel and fill actions are vanilla actions, and the server rebuilds them from the pump the client picked without checking the distance, so a wider range works in multiplayer. The server needs the mod in its list for the sandbox option.
- Hooks are installed after every mod has loaded (`OnGameStart`) and decorate the vanilla menus instead of replacing files, so vehicle mods that add their own menu entries keep working. Pumps added by other mods are found when they report fuel the vanilla way (`getPipedFuelAmount`).
- Safe to add to or remove from a save.
- Checked in single player (42 in-game test checks, real mouse right-clicks on a pump and a car). Multiplayer: not tested yet.

## Install

[Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3840184128), or copy `Contents/mods/BetterGasStation` into `%USERPROFILE%\Zomboid\mods\`.

## Testing

`pzt live` in this folder (PZTestHarness). Scenarios: pump at 3 and 4 tiles (vanilla misses 3), range 2, nearest pump with fuel past an empty one, refuel label in the context and radial menu, pump-limited amount, every reason (tank full, no power, empty, too far, no pump near), pump info line, fill all with a pump that runs short (three cans, a water bottle left alone), no power, unlimited fuel, a real refuel from 3 tiles, the engine reason, a never-powered pump, and real mouse right-clicks at a Gas 2 Go station (`bash tests/tools/uitest.sh`).

## Support

If this mod helps you, you can support it via [Ko-fi](https://ko-fi.com/talkinghands2285) or [PayPal](https://www.paypal.com/paypalme/TalkingHands619/3). It's optional; every feature stays free.

[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/talkinghands2285)

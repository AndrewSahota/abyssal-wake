# DevGuiController

## Overview
DevGuiController provides an on-screen developer and playtesting dashboard for Kraken Seas. Accessible via a persistent floating toggle button or the F2 keyboard shortcut, it equips developers and QA testers with 1-click testing controls for boat speed adjustment (25, 75, 120, 200 studs/s), encounter summoning (Kraken boss fight, pirate skiff encounters), and instant teleportation across all 8 archipelago island landmarks and deep kraken waters. Access is strictly gated to Studio sessions, place owners, or verified administrator accounts.

## Interface
- Public Functions:
  - `DevGuiController.toggle()`: Toggles the on-screen visibility of the primary playtest controls window.
  - `DevGuiController.init()`: Verifies authorization credentials, constructs the `DevMenuGui` ScreenGui (DisplayOrder 100), sets up buttons, connects the F2 keyboard shortcut, and registers client listeners for `DevCommand` remote responses.
- Subdirectories:
  - None (leaf module).

## Invariants
- Strict Authorization Gate: The interface refuses to construct or display in live production games unless the client's `LocalPlayer.UserId` matches the pinned administrator account (`971637216`), matches `game.CreatorId`, or is running within `RunService:IsStudio()`.
- Server-Authoritative Execution: The panel does not manipulate character transforms, boat physics values, or boss instances locally; all actions transmit structured commands via `DevCommand:FireServer(command, arg)` for authoritative server execution.
- Non-Intrusive Layout: Sits on top display layer (`DisplayOrder = 100`) with a minimized floating toggle button in the top-right corner, avoiding interference with standard player gameplay HUDs.

## Side Effects
- Creates and parents `ScreenGui` named `DevMenuGui` into `PlayerGui`.
- Fires remote event `DevCommand:FireServer(command, arg)`.
- Listens to server messages on `DevCommand.OnClientEvent` to update status readout.
- Binds keyboard input listener via `UserInputService.InputBegan` for `Enum.KeyCode.F2`.

## Verification
- Run: `lune run src/tests/run.luau`

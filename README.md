<p align="center">
  <img src="docs/banner.png" alt="Gamepad Unlocked: four sets of eight buttons, with the right-trigger set selected" width="100%">
</p>

<h1 align="center">Gamepad Unlocked</h1>

<p align="center"><i>A fork of <a href="https://github.com/skytruax/FreeControl">FreeControl</a> by Sky Truax that has grown its own way.</i></p>

<p align="center">
  <b>The controller cross hotbar for World of Warcraft: Forever, in the normal interface.</b><br>
  LT, RT or both reach the LT, RT and RT + LT bars. Profiles, pages, and bars of their own for each stance.
</p>

<p align="center">
  <a href="https://github.com/apoguita/GamepadUnlocked/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/apoguita/GamepadUnlocked?label=release&color=d9a441"></a>
  <a href="https://github.com/apoguita/GamepadUnlocked/actions/workflows/tests.yml"><img alt="Tests" src="https://github.com/apoguita/GamepadUnlocked/actions/workflows/tests.yml/badge.svg"></a>
  <img alt="World of Warcraft: Forever 1.60.1" src="https://img.shields.io/badge/WoW%20Forever-1.60.1-3b82c4">
  <a href="LICENSE"><img alt="Licence: MIT" src="https://img.shields.io/badge/licence-MIT-3fa55b"></a>
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#how-it-plays">How it plays</a> ·
  <a href="#settings">Settings</a> ·
  <a href="#how-it-compares">How it compares</a> ·
  <a href="#developing">Developing</a>
</p>

---

Forever's built-in Gamepad UI has a great idea at its heart: hold a trigger, and the D-pad and face
buttons become a new set of abilities. It is the layout console MMO players know from Final Fantasy
XIV. Switching that mode on also takes over your targeting, your menus and your interface layout.

**Gamepad Unlocked is that hotbar on its own.** The game stays in its normal mode, and you pick up the
controller and play.

<p align="center">
  <img src="docs/demo.gif" alt="The bar with no trigger held, then LT, then LT and RT, then RT. The held set grows and the others fade." width="900">
</p>

## What you get

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="curseforge/gallery/02-sets.png" alt="The four sets: no trigger, LT, RT, and LT with RT">
      <b>32 buttons under your thumbs, on every page.</b> Four bars of eight on the D-pad and face
      buttons: Main, LT, RT and RT + LT. The held bar grows, and the others step back.
    </td>
    <td width="50%" valign="top">
      <img src="curseforge/gallery/03-drop.png" alt="A spell being dragged onto an empty slot of the bar">
      <b>Drop anything, anywhere.</b> Spells, items and macros go on any slot by drag and drop, and
      show cooldowns with a countdown, counts and range like a normal action bar.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="curseforge/gallery/04-interact.png" alt="The Interact button: loot, talk, open, attack">
      <b>One button for the world.</b> Interact loots the corpse next to you, talks to the NPC in
      front of you, opens the chest, and attacks your target when nothing else is in reach.
    </td>
    <td width="50%" valign="top">
      <img src="curseforge/gallery/05-normal-mode.png" alt="A sketch of the normal interface with the Gamepad Unlocked bar as the one thing added">
      <b>Everything else stays yours.</b> The menus are the ones you know, and your action bars
      are not rearranged.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="curseforge/gallery/06-combat.png" alt="Slots showing a cooldown, out of range, not enough mana, not usable, an item count and an action in progress">
      <b>Made for combat.</b> Sets switch in the middle of a fight, the button sinks under your
      thumb, and its cooldown shows the moment it starts. Pages turn and stance versions swap in a
      fight too.
    </td>
    <td width="50%" valign="top">
      <img src="curseforge/gallery/07-controllers.png" alt="The same set with Xbox, PlayStation and Nintendo labels">
      <b>Speaks your controller.</b> Xbox, PlayStation and Nintendo labels, matched to the pad you
      plug in or picked in the settings.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="curseforge/gallery/09-mouse-mode.png" alt="Mouse mode: Y brings the pointer out, the left stick click is the left mouse button and the right stick click the right">
      <b>A mouse on your sticks.</b> Press Y and the right stick steers the pointer. Click the left
      stick to left-click and drag, the right stick to right-click. Move or jump and it is gone.
    </td>
    <td width="50%" valign="top">
      <img src="curseforge/gallery/08-controls.png" alt="The empty bar with each set labelled">
      <b>Yours to rearrange.</b> Every button, the bumpers and stick clicks included, can be an
      action slot, a job, or your own key binding. <code>/gpu</code> draws your controller with what
      each button does.
    </td>
  </tr>
</table>

<sub>The pictures on this page are illustrations, not screenshots, drawn by <code>tools/make_listing.py</code>
from the addon's own textures and layout numbers. The spell icons in them are Blizzard's, and the
title lettering is LifeCraft, a typeface by Eliot Truelove.</sub>

## Install

**By hand**

1. Download the zip from the [latest release](https://github.com/apoguita/GamepadUnlocked/releases/latest).
2. Unzip it into `World of Warcraft\_forever_\Interface\AddOns\`, so that you end up with
   `...\AddOns\GamepadUnlocked\GamepadUnlocked.toc`.
3. Enable Gamepad Unlocked on the character screen.

Leave **Options > Gamepad > Enable Gamepad UI** off. Gamepad Unlocked stands down while that mode is on,
because Blizzard's bar would be bound to the same buttons.

**Coming from FreeControl?** Install Gamepad Unlocked next to it and log in once with both turned on.
Gamepad Unlocked copies your FreeControl settings (bar, button jobs, wheels, phrases), moves your key
bindings over, and turns FreeControl off for that character; type `/reload` and you are done. Do the
same on each character that had its own FreeControl settings. The game only lets an addon read its
own saved settings, which is why FreeControl has to be on for that one login.

## How it plays

Everything is organized the way the game's own controller bars are: **Profile › Page › Bar › Button**.

| Hold | You get |
| --- | --- |
| nothing | the **Main bar**. Out of the box: D-pad, four action slots; X Interact, Y mouse pointer on / off, B game menu, A Jump. |
| LT | the **LT bar**: eight action slots |
| RT | the **RT bar**: eight action slots |
| LT + RT | the **RT + LT bar**: eight action slots |

- **Filling slots:** drag spells, items and macros from the spellbook or bags onto a slot. As on
  the regular action bars, dragging one *off* a slot needs Shift while the action bars are locked.
- **Hold or toggle:** out of the box a modifier is pressed once to lock its bar and again to come
  back to the Main bar. Unticking *Bars can be toggled* (Settings, Bar; or a button with the
  job *Setting: Bars can be toggled*, which works in a fight too) makes them hold-to-reach instead.
- **Every button is yours:** each of the 32 buttons of a page is an action slot or has a job: one
  of the game's commands (Jump, Interact, Target nearest enemy, a stance...), one of Gamepad
  Unlocked's (the party, grouping up, loot rolls, wheels, the chat keyboard, turning the page),
  any setting (a press goes to its next value), your own game key binding, or nothing. A button
  with a job keeps its slot, hidden: make it an action slot again and its spell is back.
- **Pages:** a profile has as many pages as you want, as far as the controller's slots go (five,
  or four with room for more stance versions). Each page is 32 buttons of its own, with jobs of
  its own. The small plate under the RT + LT bar shows the page and its arrows turn it; any button
  can be given *Next page* or *Previous page*, or *Hold for page 2* or *Hold for page 3*, which
  show that page while held and return to the page you were on. Pages turn in a fight.
- **Bars on and off:** any of the four bars can be turned off, page by page. A bar that is off is
  hidden and its buttons do nothing while it is held.
- **Stances and forms:** for a Warrior, a Druid or a Rogue, any bar of any page can have a
  *version* of its own for a stance or form: eight buttons of its own, shown while you are in it,
  in a fight too. Without one the bar is the same in every stance, so Battle Stance or caster
  form needs nothing. A version starts as a copy of the bar. Other classes spend nothing on it.
  For a **Warlock** the demon that is out plays the part of the form: Imp, Voidwalker, Succubus,
  Felhunter, Felguard. With none out, the bar itself is shown.
- **The buttons outside the bars:** the triggers, bumpers, stick clicks, Back and Start, and if
  your controller has them Share, Guide and the paddles. Any keyboard key, or whatever your
  controller's own software sends, can be added by pressing it. Each can have any job, including
  being one of the two bar modifiers: LT and RT are only the modifiers out of the box. Each is
  either the same everywhere, or has its own job per page, per stance, or both.
- **Profiles:** a profile is a complete set of everything that does something: pages, bars,
  versions, jobs, what is in the slots, and how the controller, the mouse and the wheels work.
  They are handled on the settings window's Profile tab: make one, copy the one in use, rename,
  delete. Your Primary and your Secondary talents each have a list of profiles, one or as many as
  you like: switching to them in the game (or logging in) loads the first on their list, and a
  button with the job *Switch profile* goes to the next on it. Nothing else changes the profile
  in use. Loading a profile refills the controller's slots, which the game allows only outside a
  fight: in one, it loads when the fight ends. How the bar looks is the same in every profile.
- **Same slots as the Gamepad UI:** the slots are the controller's own (181 to 360), separate from
  your normal action bars, which are never touched. Page 1 uses the same slots as the Gamepad UI's
  first page.
- **Interact:** X runs the game's Interact command with "Enable Interact Key" behaviour switched
  on, so it loots the corpse next to you, talks to the NPC in front of you or opens the chest, and
  attacks your target when there is nothing to interact with. While your auto attack is swinging
  it stays on the enemy. With a wand equipped (warlock, mage, priest) it shoots the enemy with the
  wand instead of attacking with the staff; *Interact shoots your wand* in the settings turns that
  off.
- **Mouse mode:** press Y (the button that wears Gamepad Unlocked's mascot, a little black dog that
  is half chihuahua, half beetle) and the right stick steers the mouse pointer. Click the left
  stick for the left mouse button (hold it to drag a spell onto the bar) and the right stick for
  the right one. Press Y again and the pointer goes away; the game also puts it away when you
  jump. The job *Mouse pointer on / off* can go on any button. Switch *Mouse mode* off and such a
  button is an ordinary action slot.
- **Esc and the game menu:** the game has one rule for two things: where a window that opens may
  bring its stick pointer out, the Esc key brings the pointer out and puts it away too, and no
  longer opens the game menu. With mouse mode on you have a button for the pointer, so Gamepad
  Unlocked switches that rule off: Esc and the *Game menu* job open the menu, and a window that
  opens leaves the pointer to you. To have the rule back, tick *Windows and the Esc key bring the
  pointer out* (`/gpu windowpointer on`).
- **Playing with a real mouse as well:** untick *The game may bring the pointer out*
  (`/gpu gamepointer off`), and *Mouse mode* with it, and nothing on the controller takes the
  pointer.
- **Procs:** a button glows gold while its spell has procced. Overpower, Victory Rush, Riposte,
  Counterattack and Mongoose Bite also glow for the moment they can be used, and Ambush when it
  can be used outside stealth (those go by their English names).
- **Spell ranks:** learn a new rank and the copy on the bar moves up to it, once you are out of
  combat. A lower rank you put on a slot yourself is left alone.
- **Stepping through the party:** *Target next party member*, *previous*, *first* and *last* skip
  the places nobody is in and work in a fight. Target party member 1 to 4 go by the order the
  party frames show.
- **Grouping up:** *Invite target*, *Ask to join target's group*, *Leave party*, *Invite target,
  or ask to join*, *Target's menu* and *Accept group invite or request*. All work in a fight.
- **Rolling for loot:** *Loot roll: Need*, *Greed* and *Pass*. Each press answers the next item
  up; for an item that binds when picked up, press the same job again to confirm.
- **Typing in the chat:** give a button the job *Chat keyboard* and it opens the chat with an
  on-screen keyboard; it also comes up whenever the chat is opened another way. The **D-pad or the
  left stick** moves a highlight over the keys, **A** types, **X** deletes (hold it to go on
  deleting), **Y** sends, **B** empties the message and then closes the chat, and **LB and RB**
  go through the channels. Move up from the top row to the suggested words.
- **Quick phrases:** the job *Quick phrases* opens a window of ready-made phrases. The D-pad picks
  one, LB and RB pick the channel, A sends it, X rewrites a phrase, Y opens the keyboard with it,
  B closes.
- **Both work in a fight.** Open as a fight starts, or opened in one by their job, their keys lie
  over the bar's through the bar's own secure code, which is what may change bindings in a fight.
  There Y (A in the phrases) sends the message the way the game's chat box does, **B closes at
  once** (the keyboard keeps what you typed for the next time it opens), and a message that is a
  command (`/wave`) waits for the end of the fight. Out of a fight, while either is open, the bar
  lets go of its buttons and has them back when the window closes.

<details>
<summary><b>Game defaults worth knowing when you set up the rest of your buttons</b></summary>

- **The game's own mouse-click buttons are RT and RB** (`GamePadCursorLeftClick` and
  `GamePadCursorRightClick`). While Gamepad Unlocked is active it points those at the stick clicks
  instead, and puts yours back when you log out. To keep the game's own choice for one of them,
  pick *Leave to the game* in the settings.
- **The game can make a button stand in for Shift, Ctrl or Alt** (`GamePadEmulateShift` and the
  others: LT and LB out of the box). A button used that way only fires its own binding on a quick
  tap, so Gamepad Unlocked switches that off for every button it binds while it is active, and
  puts it back afterwards.

</details>

## Settings

`/gpu` (or the minimap button, or a button with the job *Gamepad Unlocked settings*) opens the
settings window, worked with the controller: LB and RB go through its tabs, the D-pad moves, A
changes or opens, B goes back, and the bar along the bottom says what each button does there.

**The four bars' tabs** (Main, LT, RT, RT + LT) draw your controller with what each button does
on that bar, and the buttons outside the bars in their places. A small diamond on each says what
kind it is: an action slot (gold), a job (blue), your game key binding (green), or nothing. The
D-pad goes from button to button. On a bar's button, A picks its job and X makes it an action slot
again. On a button outside the bars, A picks its job, X switches *per page* and Y *per stance*. The
line at the top is what you are editing, and A on each part opens a short list:

- **Profile:** load another, make a new one (empty or a copy), rename, delete, tie it to a talent
  group.
- **Page:** go to another page, add one (empty or a copy), remove it, and turn its bars on or off.
- **Stance** (Warrior, Druid, Rogue; a Warlock's demons): look at a stance, and add or remove this bar's version for it.
- **Buttons shown:** which buttons your controller has (the paddles are hidden out of the box), and
  *Add a button by pressing it*. A button that is not shown is not used at all.

The other tabs are lists. **Settings** has five parts: *General* (on or off, the minimap button,
ranks, controller input, Interact, targeting, the quest windows), *Bar* (whether bars can be toggled,
position, size, labels and symbols, cooldown numbers, the proc glow, the page selector, the Interact
hint, party and form buttons), *Controller buttons* (which button of the controller is each of the
bars' eight), *Mouse* and *Help* (the status report, a cooldown trace, the tips again). Then
**Wheels** (as many as you add, each with 1 to 12 slots that share the circle equally) and **Chat**
(the keyboard, its size and the words it learned, and the quick phrases).

| Command | |
| --- | --- |
| `/gpu on`, `/gpu off` | Switch Gamepad Unlocked on or off. Off hands every button back to your own bindings. |
| `/gpu unlock`, `/gpu lock` | Show or hide the handle for dragging the bar. |
| `/gpu scale 1.2` | Size of the bar (0.5 to 2). |
| `/gpu reset` | Put the bar back where it started. |
| `/gpu page 2` | Show another page. |
| `/gpu bar lt off` | Turn a bar (`main`, `lt`, `rt`, `both`) of the page shown off (`on` to bring it back). |
| `/gpu toggle off` | Hold a modifier to reach its bar instead of pressing it once (`on` to toggle again). |
| `/gpu pager off` | Take the page selector off the bar (`on` to show it again). |
| `/gpu numbers off` | Hide the countdown numbers on slots that are on cooldown. |
| `/gpu glow off` | Stop buttons glowing when a spell procs. |
| `/gpu ranks` | Move every spell on the bar up to its newest rank now. `/gpu ranks off` stops it happening by itself. |
| `/gpu key 5 PADLSHOULDER` | Use another button or key for one of the eight buttons of the bars (1-4 D-pad left/up/right/down, 5-8 face left/top/right/bottom), for Steam Input layouts that send keys. |
| `/gpu mouse` | Bring the mouse pointer out or put it away. `/gpu mouse off` switches mouse mode off. |
| `/gpu gamepointer off` | Stop the game bringing its mouse pointer out by itself. |
| `/gpu windowpointer on` | With mouse mode on: windows that open, and the Esc key, bring the mouse pointer out; Esc then no longer opens the game menu. |
| `/gpu front on` | Have the game pick only enemies in front of you, as Gamepad UI mode does. |
| `/gpu click left PADLSHOULDER` | Use another button as the left or right click while the pointer is out (`game`: the game's own setting). |
| `/gpu pointer 150` | How fast the stick moves the mouse pointer, in percent (50 to 300). |
| `/gpu scroll off` | Keep the bar modifiers as they are while the mouse pointer is out. On (the default), they are the mouse wheel then. |
| `/gpu keyboard` | Open the chat with the keyboard, or close it. `off` switches the keyboard off. |
| `/gpu keyboard unlock` | Show the keyboard with a grip to drag it by (`lock`, `reset`, `scale 1.2`, `forget`). |
| `/gpu phrases` | Open the quick phrases window, or close it. |
| `/gpu wheel 1` | Set wheel 1 up on screen (any wheel the profile has). `/gpu wheel stick left`, `/gpu wheel fire press`. |
| `/gpu status` | What Gamepad Unlocked sees: controller, profile, slots, keys, anything in the way, and any error. Include this in bug reports. |
| `/gpu trace` | Record what the game reports about the next abilities you use, for reports about cooldowns. |


## What it changes, and puts back

While active, Gamepad Unlocked sets a few console variables and restores your own values at logout or
when you switch it off:

| Variable | Why |
| --- | --- |
| `GamePadEnable = 1` | Lets the game read the controller. This is controller *input*, not Gamepad UI mode. Forever ships with it on, so this usually changes nothing. |
| `GamePadEmulateShift` / `Ctrl` / `Alt` | Set to `none` where one of them names a button Gamepad Unlocked binds (by default LT is Shift and LB Ctrl). |
| `GamePadCursorLeftClick`, `GamePadCursorRightClick` | The two buttons that click while the mouse pointer is out: the stick clicks unless you choose others. Set with mouse mode switched off as well, for the pointer the game brings out by itself. |
| `GamePadCursorCentering = 0` | With it on, the game pins the mouse pointer to the middle of the screen. It is off unless something turned it on. |
| `GamePadCursorAutoEnable = 0` | While mouse mode is on, unless you tick *Windows and the Esc key bring the pointer out*: a window that opens leaves the pointer away, and Esc opens the game menu. Also when you untick *The game may bring the pointer out*. |
| `GamePadCursorForTargeting = 0` | Only when you untick *The game may bring the pointer out*: the game then leaves its stick pointer away when a spell is aimed at the ground. |
| `GamePadCursorSpeedStart`, `...Accel`, `...Max` | Only when you change the pointer speed: all three are scaled together from your own values. |
| `SoftTargetInteract = 3` | The Interact command picks nearby things by itself (Options > Controls > Enable Interact Key). If it goes off while you play (the game's options reset, another addon), it is switched on again; if it does not stay on, you are told in chat. |
| `interactKeyWarningTutorial = 1` | With the Interact key on, the game shows a tip at login until a key is on "Interact With Target" in its Key Bindings screen. It does not count the controller button Gamepad Unlocked gives Interact to, so the tip is marked as read, as its close button does. |
| `SoftTargetInteractArc = 1`, `SoftTargetInteractRange = 20`, `SoftTargetIconGameObject = 1` | The reach Gamepad UI mode uses for Interact. |
| `SoftTargetEnemyArc = 1` | Only when you tick *Gamepad UI enemy targeting*: the enemy the game picks for you has to be in front of you. |

The first and the Interact ones have checkboxes in the settings. Gamepad Unlocked binds every
button it uses with *override* bindings, which sit on top of your saved key bindings without
changing them: switched off, your own bindings are back as they were.

## How it compares

- **Blizzard's Gamepad UI mode** is the game's whole controller interface: hotbar, menus,
  targeting and layout together. Gamepad Unlocked is the hotbar, plus the D-pad, A and B in the quest,
  NPC talk, flight master and mail windows; every other window is worked with the mouse pointer. It shows the same action slots
  and stands down whenever that mode is on, so you can go back and forth without setting anything
  up twice.
- **[ConsolePort](https://github.com/seblindfors/ConsolePort)** is a complete controller interface
  addon, with its own bars, cursor, menus and targeting tools. If you want the whole game built
  around the pad, that is the one to look at. Gamepad Unlocked is for players who want the stock
  interface plus a cross hotbar and nothing more. The two have not been tried together, and both
  bind the controller's buttons, so run one at a time.

## Known limits

- Spell flyouts (a slot holding a group of spells) open below the button and need the mouse
  pointer to pick from. Put the individual spells on the bar instead.
- Mouse mode clicks windows through the game's own controller mouse, which needs a plain button:
  a bar modifier cannot be a click button.
- Loading a profile, and adding or removing a page or a stance version, fill and move the
  controller's slots, which the game allows outside a fight only. Turning pages, changing bars and
  changing stance work in a fight.
- The slots hold 22 blocks of eight: a page takes four, a stance version one. Five pages leave room
  for two versions, four pages for six.
- In a fight, the chat keyboard and the quick phrases send a message the way the game's chat box
  does, but run no command: a message that starts with `/` waits for the end of the fight.
- A button the game has no name for (some controllers' extra buttons) has to be turned into a
  keyboard key by the controller's own software first; then it can be added by pressing it.
- Gamepad UI mode's own way of picking party members (hold a bumper and steer) belongs to that
  mode. Gamepad Unlocked offers party members as jobs instead.
- Which form brings up which stance is the game's own data; `/gpu status` shows what it reports.
- No vehicle or possess bar yet: use the game's own bar for those.
- Hold-to-cast ("press and hold casting") is a client feature reserved for Blizzard's own bars.

Found something else? [Open an issue](https://github.com/apoguita/GamepadUnlocked/issues) and paste
what `/gpu status` prints.

## Developing

The addon is the [GamepadUnlocked/](GamepadUnlocked/) folder; everything else in the repository is
tooling. `Layout.lua` holds the fixed facts (sets, geometry, which action slot each button shows),
`Buttons.lua` the buttons, `Bars.lua` the frames around them, `Profiles.lua` the profiles and
what fills the slots, and `Bindings.lua` the secure header that rebinds the keys when a modifier is
pressed, the page turns or the stance changes, which is what lets all of that happen in combat. Each file's header comment explains its part.

What keeps the bar feeling immediate:

- The keys always act on the press (`useOnKeyDown`), as Blizzard's own controller buttons do.
- Cooldowns are drawn without being read. In combat the game seals a cooldown's start and length
  from addons ("secret values"), and a cooldown frame refuses sealed numbers from addon code with
  an error. So the bar asks only whether a cooldown is running (`isActive`, which is never sealed)
  and hands the frame the game's duration object (`C_ActionBar.GetActionCooldownDuration`,
  `Cooldown:SetCooldownFromDurationObject`). The frame draws the sweep and the countdown itself.
- Cooldowns follow `ACTIONBAR_UPDATE_COOLDOWN`, `SPELL_UPDATE_COOLDOWN` and `BAG_UPDATE_COOLDOWN`.
  Nothing is polled.

Mouse mode ([Mouse.lua](GamepadUnlocked/Mouse.lua)) is the game's own stick pointer with a way to
click. The game keeps two things apart: whether a stick steers the pointer (`SetGamePadCursorControl`)
and whether the controller is steering the camera (`SetGamePadFreeLook`), during which the pointer
is hidden. Version 1.2.0 asked for the first without ending the second, and a player pressing the
button in the middle of play saw nothing. The pointer is now brought out by ending camera mode
first, the order ConsolePort uses, and `/gpu status` prints what the game says about both, how
often the button was pressed and what came of it.

The game treats a mouse button as two things: a click on a window comes from the two buttons named
by `GamePadCursorLeftClick` and `GamePadCursorRightClick`, and a click on the world goes through
key bindings to the commands the real mouse buttons run. Gamepad Unlocked sets the first pair and, while
the pointer is out, binds the same buttons to the second, from the secure header so that it works
in a fight. That two-part behaviour is how ConsolePort describes the client to its users. None of
mouse mode can be tried without the game, so treat it as the least proven part of the addon.

A press of the mouse button has two halves for the same reason: a restricted snippet that rebinds
the click buttons, and ordinary code after it that asks the game for the pointer. With mouse mode
switched off neither acts, and both go by one attribute on the header (`fc-mouse-on`) rather than
by the setting, so they cannot disagree while a setting changed in a fight waits for it to end.
The mouse button's role is taken off the bar at the same time (`ns.SetMouseMode`), which is what
makes it a slot.

Spell ranks ([Ranks.lua](GamepadUnlocked/Ranks.lua)): the game keeps two sets of action bars, one for
mouse and keyboard and one for the controller, and going by what players see it moves a spell up
to a newly learned rank only in the set that is in use. Gamepad Unlocked shows the controller's set in
the normal interface, so it does that itself. The spell book says which spells are lower ranks
(`C_SpellBook.IsSpellBookItemLowRank`) and which spell of the same name is the newest; a slot is
refilled the way a hand would do it (`PickupSpellBookItem`, `PlaceAction`, `ClearCursor`), outside
combat and with an empty cursor. A slot is only moved up if it held the newest rank the last time
it was looked at, which is kept per character in the saved settings.

The proc glow ([Buttons.lua](GamepadUnlocked/Buttons.lua)) asks what Blizzard's own action buttons ask,
`C_SpellActivationOverlay.IsSpellOverlayed`, on the same two events. The short list of abilities
that only come free for a moment is in `Layout.REACTIVE`.

Profiles, pages, bars and stances ([Core.lua](GamepadUnlocked/Core.lua), [Layout.lua](GamepadUnlocked/Layout.lua),
[Profiles.lua](GamepadUnlocked/Profiles.lua), [Bindings.lua](GamepadUnlocked/Bindings.lua)): in a fight an
addon cannot put anything in an action slot, only point its buttons at other slots through its
secure header. So every page and every stance version has slots of its own, all at once, in the
controller's 22 blocks of eight (181 to 360): pages from the first slot up, 32 each; versions from
the last block down, eight each, kept together by moving the last into the place of one removed.
`Buttons:Assign` hands the header every button's slot on every page and in every version, and every
job as a binding; a restricted snippet then sets the buttons' `action` attribute and binds the keys.
Three things run it: turning the page (a secure button, so a key bound to it works in combat), a
state driver that reports the form (`[form:N]`, or `[pet:Imp]` and so on for a Warlock), and a settings change. A profile is loaded by
writing down what every slot holds and filling them from the other profile's record, through the
cursor (`PickupSpell`, `PlaceAction`), outside combat.

The buttons outside the bars are bound by the same snippet, with a job per page and per stance
where the player wants one. So is the chat keyboard in a fight: its keys are handed to the header
beforehand, and a secure button sets which window's keys lie over the bar's.

Targeting: Gamepad UI mode sets some twenty console variables for it
(`Blizzard_Gamepad/Core.lua`). Against a fresh client's values they change little for enemies:
the pick has to be in front of the player (`SoftTargetEnemyArc` 1 instead of 2) and is no longer
made the target by the game itself (`SoftTargetForce` 0), because that mode's own code targets it
on a harmful cast with `TargetUnit`, which is protected. Gamepad Unlocked offers the first as a
setting and leaves the second alone, since without the protected half it would only take
something away.

An error while drawing the bar is never silent: it goes to the game's error handler as usual, the
first one is also said in chat, and `/gpu status` lists them. The game hides addon errors by
default, which is how the bar went on passing sealed numbers to its sweeps up to version 1.1.1.
[LibActionButton](https://github.com/Nevcairiel/LibActionButton-1.0), the button library behind
Bartender4 and ConsolePort, draws cooldowns from duration objects on this client; reading how it
does that is what pointed to the cause.

    python3 tools/make_art.py        # redraw GamepadUnlocked/Art/*.tga      (Pillow, numpy, cairosvg or Inkscape)
    python3 tools/preview.py         # docs/preview.png: the bar as the addon lays it out
    python3 tools/make_listing.py    # the README and CurseForge pictures (uses the Inter font if installed)

The mascot on the mouse button is drawn by hand as an SVG, `tools/art/chihuahua-beetle.svg`;
`make_art.py` sets it into the button's ring, which is what needs cairosvg or Inkscape.

The pictures show a Rogue's spell icons. `tools/game_icons.py` downloads those from a public mirror
of the game's interface art into a git-ignored folder the first time they are needed; add
`--placeholders` to draw stand-ins instead and download nothing.

There are two test suites, and neither needs the game. The addon has also been played in the
Forever 1.60.1 client.

**Mock client** (fast, about 190 scenarios, runs on every push):

    pip install lupa
    python3 tools/tests/run.py       # add --globals to list every client API the addon touches

It loads the addon into Lua 5.1 against `tools/tests/wowmock.lua`, a strict stand-in for the
client set to a fresh Forever install's defaults: protected frames refuse protected calls in
combat, secure snippets run in a restricted environment, a button standing in for Shift does not
report being held, key presses travel through override bindings (and, where there is none, the
player's own bindings) to button clicks, in combat cooldown numbers come back sealed and are
refused by cooldown frames, using the controller puts the client in camera mode where the pointer
stays hidden until that is ended, while the stick pointer is out its two click buttons become
mouse clicks, a button that stands in for Ctrl, Alt or Shift is that key while it is held, and a font string that was given no text answers nil when asked for
it (version 1.5.0 took that answer for a tooltip's title, which the game refuses, as the model's
tooltip now does). State drivers are a port of Blizzard's own, and each class has its stances or
forms by the classic rules. It is a model, so a pass shows the addon is consistent with that model, not that the game agrees.

**Simulator** (Blizzard's real interface code, 50 tests, about fifteen seconds):

    tools/sim/lab/build-image.sh     # once: fetches the simulator (about 180 MB) and builds its image
    tools/sim/run.sh

<details>
<summary>What the simulator run covers, and what it cannot</summary>

This loads Gamepad Unlocked next to all 272 of Blizzard's Forever interface addons (build
1.60.1.70707) in [wow-ui-sim](https://github.com/Osso/wow-ui-sim), inside throw-away Docker
containers with no network. The secure templates, the restricted environment, the state drivers
and the settings panel are Blizzard's own Lua there, and the simulator models combat lockdown and
taint, so it checks things the mock cannot: that the buttons really end up with Blizzard's secure
click handler, that the trigger, page and stance snippets are accepted and can rebind keys and
move the buttons in combat, that a key press reaches `UseAction` untainted, and that nothing is
refused along the way. It also compares every API, console variable and event the addon names
against the Forever client's own lists.
`docs/sim-screenshot.png` is the bar as that run draws it; the simulator has no game art, so
filled slots are blank there.

What it cannot show: it implements about half of the client's API, does not seal anything in
combat, has no stick pointer of its own (the tests stand in for it), has no real key or controller
input (the tests click the bound button from a secure call stack instead, so that two buttons
held together reach the combination's binding and not the button's is not something it shows),
has no controller-slot
validity check (so Gamepad Unlocked falls back to the regular bar slots there unless a test stands in
for it), and has no stances or forms. For those the test helper answers `[bonusbar:N]` from
secure code, so Blizzard's state driver and the header's snippets do run for a stance coming up
in a fight; which bar each form of each class brings up is the game's data, and is in neither
suite.
`tools/sim/lab/run-sim.sh --help` lists its options; `tools/sim/tests/` holds the tests and the
screenshot scenario. On a machine that is busy with something else, `SIM_CPUS=13-16 tools/sim/run.sh`
keeps the simulator to the CPUs named.

[UIForever](https://uiforever.com/) is a hosted alternative: a browser simulator for Forever that
you drop an AddOns folder into. Its site says the files stay in the browser; it was not tried here.

</details>

**Releasing:** pushing a tag such as `v1.0.1` runs `.github/workflows/release.yml`. The
[BigWigs packager](https://github.com/BigWigsMods/packager) builds the zip, attaches it to a
GitHub release with `CHANGELOG.md` as the notes, and uploads it to CurseForge once the project id
is in `GamepadUnlocked.toc`. The listing text, form fields and pictures live in [curseforge/](curseforge/).

## Licence and credits

Gamepad Unlocked is released under the [MIT licence](LICENSE). One file is the exception:
`tools/sim/lab/image/Dockerfile` is adapted from [wow-ui-sim](https://github.com/Osso/wow-ui-sim)
and stays under the GPL 3.0, whose text sits next to it. It is test tooling and is not part of the
addon you install.

The chat keyboard's frame, its word prediction, its channel row and the quick phrases
(`GamepadUnlocked/Chat/`) are ported from
[Easy Controller - Forever](https://github.com/moust4ki/EasyControllerWowForever) by moust4ki,
under its MIT licence; the pictures in `GamepadUnlocked/Chat/Textures/` are that addon's. The keys
themselves and their buttons (`Keyboard.lua`, `Input.lua`) are Gamepad Unlocked's own, on that addon's
key layouts. The five
word lists (`Dict_*.lua`) come with it from
[FrequencyWords](https://github.com/hermitdave/FrequencyWords) by Hermit Dave and are under
CC-BY-SA-4.0. Both notices are in
[GamepadUnlocked/Chat/LICENSE-EasyController.txt](GamepadUnlocked/Chat/LICENSE-EasyController.txt), which
ships in the addon's zip.

The rest of the addon's artwork is drawn by the scripts in `tools/`, and the addon ships no Blizzard art. The
spell icons that appear in the pictures are Blizzard Entertainment's, shown the way any screenshot
of the game shows them; they are not part of the addon and are not covered by the MIT licence.
World of Warcraft is a trademark of Blizzard Entertainment. Gamepad Unlocked is a fan-made addon and is
not affiliated with or endorsed by Blizzard.

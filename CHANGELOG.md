# Changelog

## 1.0.4

- **Fixed:** the game's tip "Assign an Interact Key binding under Control options" no longer comes
  up at login while *Interact finds things by itself* is on. The fix is from FreeControl 1.9.1, by
  Sky Truax.

## 1.0.3

- **Fixed: Esc opens the game menu again.** Once the mouse pointer button had been used, Esc (and
  the *Game menu* job) could turn the pointer on and off instead of opening the menu, until a
  reload. The fix is from FreeControl 1.9.1, by Sky Truax.
- With Mouse mode on, a window that opens no longer brings the pointer out by itself: press your
  pointer button. To have that back, Esc included, turn on *Windows and the Esc key bring the
  pointer out* (Settings, Mouse), or type `/gpu windowpointer on`.

## 1.0.0

The first release of Gamepad Unlocked: a controller cross hotbar for the normal interface, forked
from [FreeControl](https://github.com/skytruax/FreeControl) by Sky Truax and grown into a full
controller setup. No Gamepad UI mode needed.

- **Four bars of eight**: Main, LT, RT and RT + LT, held or toggled. Any spell, item or macro on
  any slot; any button can have a job instead (Interact, Jump, party targeting, invites, loot
  rolls, the page, the mouse pointer, any setting).
- **Profiles**: as many as you like, each a whole setup. Your Primary and Secondary talents each
  have a list of them; switching talents loads the first, and the *Switch profile* job goes
  through the rest.
- **Pages**: as many as the controller's slots hold, turned on as you need them, named, and copied
  from one another.
- **Forms, stances and Stealth**: a Druid's, Warrior's or Rogue's bars can have buttons of their
  own in each form, page by page, switching in a fight too.
- **The buttons outside the bars** (bumpers, stick clicks, Start, Back, paddles) have jobs, the
  same everywhere or their own on each page and in each form. The bars' eight buttons can be moved
  to other buttons of the controller.
- **Wheels**: as many as you want, each with 1 to 12 slots of spells, items, macros or jobs,
  brought up by a button and picked with a stick, in a fight too.
- **A settings window worked with the controller**, with a picture of your pad on the Mappings tab.
- **A chat keyboard and quick phrases**, ported from Easy Controller - Forever by moust4ki.
- **Mouse mode**, the D-pad in quest and flight master windows, the item tooltip on loot rolls,
  spells that follow their new ranks, and Xbox, PlayStation and Nintendo labels.
- **Coming from FreeControl?** Log in once with both on: your settings are copied over.

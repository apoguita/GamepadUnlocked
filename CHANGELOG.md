# Changelog

## 1.0.11

- ***Hold for page 2* and *Hold for page 3* go back to the page you were on.** Letting go always
  went to page 1 before. Now a hold from page 3 ends on page 3, so two sets of spells can each have
  a page to live on, with a third that both reach for. From FreeControl 1.10.9, by Sky Truax.
- **Fixed:** a reload, a logout or a changed setting while a hold button was down left the bar on
  page 1, whatever page you had been on.
- **Fixed:** reloading or closing the game in the middle of a fight could lose your own settings for
  the game's Interact key (whether it is on, and how far it reaches). They are kept now, and put
  back when they can be. From FreeControl 1.10.8, by Sky Truax.
- `/gpu status` says when and where it happened if the game refuses something the addon asked for,
  and marks the game settings that cannot be changed in a fight. Nothing of it is said in chat. From FreeControl 1.10.8 too.

## 1.0.9

- **New: a Warlock's bars can change with the demon that is out**, the way a Druid's change with
  forms: Imp, Voidwalker, Succubus, Felhunter and Felguard, each with buttons of its own, switching
  in a fight too. Tick the bars under Profile, Pages (*changes with demons*). With no demon out the
  bar is as it always was. Bumpers, paddles and the like can have a job per demon as well. In a
  client that is not in English, each demon has to be summoned once, outside a fight, before the
  bars know it.
- **New: Interact shoots your wand.** With a wand equipped, the Interact button shoots an enemy
  instead of running up to hit it with your staff, and shows the wand's icon while it would. Pressing
  it again does not stop the wand. Without a wand it attacks as before, and looting, talking and
  using things are unchanged. To turn it off: *Interact shoots your wand* (Settings, General).

## 1.0.8

- **Fixed: mounts no longer vanish from your bars.** A mount on a slot was lost when you went to
  another profile and back, could be lost when you switched talents, and was left out when a page
  was copied. A mount that is already gone has to be put back once. The mount handling is from
  FreeControl 1.10.7, by Sky Truax.
- A mount can be dropped on a wheel's slot, the journal's *Summon Random Favorite Mount* too, and
  the settings window shows a mount by its name.
- **New: *Hold for page 2* and *Hold for page 3***, two jobs for any button. The page is up while
  you hold the button, in a fight too, and letting go returns to page 1. From FreeControl 1.10.0,
  by Sky Truax.
- The addon has its own icon in the addon list, on the minimap button and in the settings window:
  the controller with the open padlock, as on the store page.

## 1.0.7

- **Fixed: the Interact button could stop picking targets without a word.** It needs the game's
  *Enable Interact Key*, and that could go off while you play, as when the game's options are reset.
  It is now switched on again by itself. If it does not stay on, a chat message says so and where
  to turn it on (Options > Controls).

## 1.0.5

- **New: the mailbox on the controller.** The D-pad moves a highlight over the mails, A opens one,
  X takes what is in it and Y is *Open All*. Left and right turn the page, LB and RB go between
  Inbox and Send Mail. In a letter A takes one thing, X everything, and Y replies. A strip under the
  window says what each button does.
- **Writing a mail**: A on a field brings up the chat keyboard (with names to pick from for *To*),
  X shows what in your bags can be mailed, A attaches it, and Y sends. Money and C.O.D. too.
- The game's questions about a mail (delete it, pay for it) are answered with the D-pad and A, and
  start on *No*. Only its warning about money or items for someone you do not know has to be
  clicked: the mouse pointer comes out for it when Mouse mode is on.
- It goes with *Controller in quest, flight and mail windows* (Settings, General), or
  `/gpu menus off`. Not in a fight.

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

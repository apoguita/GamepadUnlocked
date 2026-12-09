# Redesign plan

Started 2026-12-06. A redesign of how Gamepad Unlocked is organized, top to bottom, decided one
level at a time. The current organization grew bottom to top over earlier iterations, and many of
its limits come from that design, not from the game. This document records the decisions made and
the facts they rest on. Built for the first release, 1.0.0; the "does today" notes below describe the build before it, the
version it replaced.

Each level lists what was **decided**, and what the code **does today** where it differs, because
those differences are what a migration has to handle with care.

## Principles

1. **If a feature cannot be reached in combat, it does not work.** There are no out-of-combat-only
   pages, bars or versions.
   - The one exception is a **job** the game itself does not allow in combat. That job may be
     out-of-combat only, and it must say so clearly wherever it is offered and used. A job that is
     out of combat only because of how the addon was built must be made to work in combat.
2. **Appearance is not part of the system.** How the bar looks and where it sits is a separate
   feature, for looks only, and does not belong to any profile.
3. **The game's terms are used:** Page and Bar, as in the game's own controller-bar API
   (`Enum.GamepadStanceBarOverride`: `Page1LeftBar`, `Page2TopBar`, ...).
4. **Limits from the old design are not carried over.** Only limits the game imposes are kept.

## Hierarchy

**Profile › Page › Bar › Button**

| Level | What it is |
|---|---|
| Profile | A complete set of everything functional |
| Page | A set of 32 buttons: four bars |
| Bar | Eight buttons (D-pad ×4, face ×4), reached by holding a modifier, or none |
| Button | One button of a bar |

---

## Level 1: Profiles

### Decided

- **A profile is a complete new set of everything functional**, as if it were a new character on a
  new class. It does not include appearance (principle 2).
- **A profile can be tied to a spec (talent group):** when the spec changes, the profile changes with
  it.
- **A profile can also be switched independently of specs:** by a keybind or from the menu. This
  covers playing tank and DPS, or ranged and melee, on the same spec.
- **Inherit means a one-time copy at creation.** A new profile can start as a copy of an existing
  one (to keep the look and the basic buttons). After that the two are independent, and changing one
  never changes the other.

### Today

- Only talent groups exist (1 or 2), and nothing in the UI shows or selects them. The active group is
  always the one being edited.
- A group switch swaps three separate stores, each keyed by group:
  - `barProfiles[group]` holds the page settings (`BAR_SETTINGS` in `Core.lua`)
  - `specJobs[group]` holds the button jobs (`roles`, `layerRoles`, `pageRoles`, `mainFormRoles`)
  - `specSlots[group]` holds the slot contents (`Specs.lua`, restored through the cursor, out of
    combat)
- Everything else is shared by the whole character: Other buttons, Combinations, mouse, wheels,
  controller settings, chat.

### Notes for the build

- Profile switches rewrite slots through the cursor, so they happen out of combat. That fits
  principle 1, because a profile is a change of character, not something done mid-fight. Pages,
  bars and stance versions must all be reachable in combat.
- `Specs:Restore` saves the slots again right after restoring them. A spell the active talent group
  lacks is left empty and then saved as empty, which loses it from the record. Profiles would make
  that far more common.

---

## Level 2: Pages

### Decided

- **The number of pages is not fixed.** A profile can have one, three, five or more, limited only by
  the slot budget (below).
- **Every page must be reachable in combat** (principle 1).
- **A page is 32 slots in a row**, one block of its own (see Level 3: no borrowed slots).

### Today

- Exactly 3 pages (`NUM_PAGES = 3`, `Layout.lua`), copied from Blizzard's Gamepad UI.
- A page is 28 controller slots plus 4 borrowed from the regular main bar (see Level 3).
- The settings window edits only the page the bar is showing.

### The slot budget

**Decided: controller storage only (slots 181–360).** The regular action bars are not used: they are
what Blizzard's bars and bar addons show, so sharing them would put the same spells in two places.
The "Stored in: regular action bars" choice goes away. This gives 5 full pages, with 20 slots left
for stance versions (or 4 pages and 52).

#### Facts

In combat an addon cannot put anything in an action slot. It can only point its buttons at other
slots, through its secure header. So every page and every stance version must already be in its
own slots, all at the same time.

| Range | Slots | Notes |
|---|---|---|
| 181–360, controller storage | 180 | The game's own; reported valid by the client (`stance-plan.md`) |
| 1–72, regular action bars | 72 | Shown by Blizzard's bars and bar addons; usable only if the player does not use them |
| 73–120, regular stance slots | 48 | Blizzard's main bar turns to these in a stance |
| 121–180 | ? | Untested on Forever |

**Cost per profile = pages × 32 + stance versions × 8.** Profiles do not add up: each profile is
loaded alone, by rewriting the slots out of combat.

With controller storage alone: **5 pages** (160 slots) with 20 slots left for stance versions, or
4 pages with 52 left.

---

## Level 2b: Stances and forms

### Decided

- In a stance or form, **any bar of any page can have its own version**. The player mixes freely:
  several bars on one page, different bars on different pages, different choices per stance. That
  can go up to every bar of every page in every stance, if the budget allows.
- Only the classes whose stances change the bar have this: Warrior, Druid, Rogue
  (`STANCE_CLASSES`, `Layout.lua`). Other classes spend nothing on it.

### Direction (from the code review)

- **One mechanism.** A stance version is its own block of 8 slots from the profile's pool, for exactly
  one (page, bar, stance). When one exists for the current page and stance, the bar's buttons point at
  it; otherwise they keep the normal bar.
- It costs 8 slots per version the player creates, and nothing otherwise.
- The normal bar can itself count as one of the stances (Battle Stance, caster form, unstealthed),
  so that stance needs no extra copy.
- The per-button swap in the secure header (`ASSIGN`, `Bindings.lua`) already works one button at a
  time, in combat. It stays. What changes is where the versions are stored.

### Today

- Versions live in the game's fixed stance slots: 8 controller slots plus 12 regular-bar slots per
  stance. That is at most about 2½ bars per stance.
- Those slots belong to the stance, not the page, so a version is shared by every page. That is why
  changes are limited to one page.
- There are two systems for the same job: stance bars (`[bonusbar]`) and form Main blocks (`[form]`,
  7 × 8 slots, the same on every page), joined by the `fc-keep` workaround.
- 96 slots are reserved for every class, a Mage included.
- The 12 regular-bar slots per stance (73–120) are the ones Blizzard's main bar also shows.

---

## Level 3: Bars

### Decided

- **The base bar is an ordinary bar.** All 8 buttons have real slots in the page's own block, like the
  LT, RT and LT+RT bars. No button is special by default.
- **At most 4 bars per page**, as the game has. More than 4 is not possible.
- **Each bar can be turned on or off, page by page**, so a player can use one, two, three or four,
  and any of them can be off, the base bar included.
- **A bar that is off is hidden, and that is all.** It gets no behavior of its own: its modifier does
  not become a free button, and nothing falls back to other bindings. The bars do what the game's
  own bars do: up to 4 per page, and the page can be turned. Nothing more elaborate.
- A bar that is off has no stance versions.
- Modifiers stay as they are today: no new button functionality at this stage.
- **Hold or toggle is a checkbox**, and is also available as a job, so a button can switch it.
- **Bars are named as the game names them: Top, Left, Right, Bottom** (`Page1TopBar` and so on, in
  the game's controller-bar API). Top is reached with no modifier, Left with LT, Right with RT,
  Bottom with LT + RT. The numbers in the code already follow this order (`Layout.SETS`).
- **Config jobs: every setting becomes a job** a button can have. Hold/toggle is the first one. A
  setting the game blocks in combat says so (principle 1).

### Facts

- Hold/toggle is read by the secure header at each press (`fc-toggle-layers`, `Bindings.lua`). So a
  job that switches it can work in combat, which principle 1 requires: secure code sets the
  attribute, and the saved setting is written once combat ends.

### Today

- Four bars per page, from two modifiers (none, 1, 2, both). The modifiers can be reassigned: LT/RT
  by default, LB, RB or paddles 1–4 (`TRIGGER_KEYS`, `Options.lua`).
- Hold or toggle is one setting for all bars (`toggleLayers`).
- The base bar's four face buttons have no controller slots. They default to jobs (Interact, mouse
  pointer, menu, Jump) and, when made into slots, borrow slots 13–24 from the regular main bar
  (`FACE_SLOTS`, `Layout.lua`, since 1.8.0). This comes from earlier iterations and is to be removed.
  Players who have spells on those buttons have them stored in 13–24 today, which the migration
  must carry over.

*(Level in progress.)*

---

## Level 4: Buttons

### Decided

- **The chat keyboard and the quick phrases must work in combat.** Their combat limit comes from how
  they were built, not from the game: they take over the controller with override bindings set from
  ordinary code, which the game locks in combat (`Chat/Input.lua`, `Chat/Phrases.lua`). The bar's
  own secure header already changes bindings in combat, so their controls must go through secure
  code the same way. To be verified in game.

### Direction (recommended by Claude, accepted)

- **Jobs are per page, with no inheritance.** What is set on a page's button stays on that page;
  every page is self-contained, like every profile. A new page can start as a one-time copy of
  another and is independent after that.
- One table: page › bar › button, holding a job or nothing (nothing = action slot). It replaces
  `roles`, `layerRoles`, `pageRoles` and `mainFormRoles`.
- **A button with a job keeps its slot and what is in it**, hidden. The slot is the button's either
  way, so it costs nothing, and turning the job back into an action brings the spell back.
- **Buttons of a stance version can have jobs** like any other button: a version is just another bar.
- **"My own key binding" and "Something else..." become one option, "Game key binding".** Both let a
  game binding run on that button.

### Facts

- A button is an action slot, a job, "my own key binding", "something else" (a game binding taken
  over), or nothing (`RoleChoices`, `Options.lua`).
- The game's action slots hold only spells, items, macros and the like, so jobs must be kept in the
  addon's own data.
- The settings window is mostly limited by the game: in combat it could open and show things, but
  most settings change protected things (bindings, the secure header) that wait until combat ends.

### Today

- A button is two records: the action slot (the game's) and the job (the addon's). A button with a
  job keeps its slot, hidden, with whatever was in it.
- Jobs are spread over four tables that inherit from each other: base jobs (`roles`), per-bar jobs
  (`layerRoles`), per-page overrides (`pageRoles`), and form jobs (`mainFormRoles`). A job set on one
  page can show up on the other pages unless they have their own.
- The chat keyboard, quick phrases and settings window are out of combat only (`CHAT_JOBS`,
  `Layout.lua`).

*(Level in progress.)*

---

## Level 4b: Buttons outside the page grid

The shoulders, stick clicks, Back/Start, Social/System, paddles, and any keyboard key or remapped
button the player adds.

### Decided

- **Any remapping is allowed.** Such a button can take any job, including being one of the two bar
  modifiers or turning the page. The limit of 4 bars per page still holds.
- **The player chooses, button by button, whether it is global, per page or per stance.**

### Direction (recommended by Claude)

- Two switches per button, "per page" and "per stance". Both off means global (the same on every page
  and in every stance of the profile); both on means each page has its own in each stance.
- They belong to the profile, as everything functional does. Today they belong to the character.
- They are bound through the secure header like the bar buttons, so they change with page and
  stance in combat.

### Facts

- Today they are plain game key bindings (`SetBinding`, `Options.lua`), saved once for the character
  in the character binding set: the same everywhere, and not changeable in combat. The bar buttons are
  bound by the secure header (`SetBindingClick` in restricted code, `Bindings.lua`), which works in
  combat. So per page and per stance are possible: the limit came from the build.
- Already possible today: any of them can be one of the two modifiers (LT, RT, LB, RB, paddles 1–4:
  `TRIGGER_KEYS`), and any of them can bring up a wheel.
- Buttons the game names: LB, RB, stick clicks, Back/Start, Social/System, `PADPADDLE1`–`4`.
- A button remapped on the controller itself reaches the game as the button it is mapped to and
  cannot be told apart. Buttons the game has no name for (SCUF G-keys, SAX buttons) probably need the
  maker's software to send keyboard keys, which the addon accepts. Not tested on an Envision.

---

## Combinations

### Decided

- **Combinations (buttons acting as Shift, Ctrl or Alt) are dropped. The bars are enough.**

### Why

- The game supports them natively, in combat, with no timing: a button set to act as Shift makes
  "Shift + A" a key of its own, with its own binding (`HOLD_MODIFIERS`, `Options.lua`).
- But for bar buttons a bar modifier does the same job better: it changes all 8 buttons at once,
  the bar shows what will be pressed, it can toggle, and it has stance versions. Both use up a
  physical button.
- Combinations have side effects: Alt is the game's default self-cast key, and macros check
  `[mod:shift]` and the like.
- A player who wants several spells on one button can still write a macro with `[mod:...]`
  conditions, in one slot.

---

## The settings window

### Decided

- **The window draws the controller and shows what each button does on it**, as controller apps
  commonly do. The player recognizes a button by where it is on the pad, not by reading a list.
  (Reference seen: a screenshot of another addon's binding window. The idea is taken, not its
  look.)

### Mapping to the hierarchy

| On the window | What it is |
|---|---|
| A line above the tabs: "Bear Tank › Page 2" | The profile and the page being edited. Changing them is its own step, not part of the drawn pad |
| Tabs along the top | The four bars: Top, Left, Right, Bottom |
| The drawn controller | The selected bar's 8 buttons on the D-pad and face buttons; the extra buttons in their real places (shoulders, stick clicks, Back/Start, paddles), each showing its scope (global, per page, per stance) |
| A panel at the side | The selected button: its spell or job, change and clear |
| A colored mark on each button | Its kind: action slot, job, game key binding, nothing |
| A stance switch | Normal / Bear / Cat... for the bar shown: its stance versions |
| The help bar at the bottom | What each controller button does here (already in the window) |

- **Profiles and pages are managed from the line at the top** ("Bear Tank › Page 2"). The D-pad
  reaches it like any other spot in the window, and A opens a short list:
  - on the profile: pick one to edit, new, copy, rename, delete, and link it to a talent group
  - on the page: pick one to edit, add, remove, and turn its bars on or off
  - B closes the list and goes back to the drawn controller
- **The player toggles which buttons show on the drawn controller.** Buttons the controller does not
  have are hidden and not used; the ones it has are shown.
- Direction (Claude): this list belongs to the player's controller, not to a profile, so it is
  shared by every profile and character on the account. A hidden button is not bound.
- Only one thing at a time is pointed at: the D-pad moves over the drawn pad. Controls stay within the
  window's budget: LB/RB switch tabs, A/B/X/Y act.
- Features that are not part of the system (appearance, controller, mouse, wheels, chat) stay as
  lists elsewhere in the window.

---

## Migration

### Decided

- **No migration.** There is one active player (the author), so the new version starts fresh and is
  set up again once. Migration is supported only where it is simple; it is not a requirement.
- **The old settings are left in the save file, untouched.** The new version ignores them, so nothing
  is deleted.
- Spells already in the controller slots stay where they are: if the new pages start at the same
  slots, they show on the same buttons. The base bar's face buttons (slots 13–24) and the stance
  setups are set up again.
- Combinations are dropped: the buttons that stood in for Shift, Ctrl or Alt are handed back.

---

## Open

Nothing at the moment. Every level has its decisions; what is marked "Direction" was
recommended by Claude and can still be changed.

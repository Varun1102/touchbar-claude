# Touchbar Claude

A little Claude guy on your MacBook Touch Bar that shows what Claude Code is doing!

<img width="900" alt="image" src="https://github.com/user-attachments/assets/f6561446-86c8-4908-834e-499452944474" />

<br>

## What it shows (╭ರ_•́)

#### Ready

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 11 59 PM" src="https://github.com/user-attachments/assets/058f16f5-76c1-4f45-9292-b77e7c42cda8" />

<br>

#### Building

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 12 16 PM" src="https://github.com/user-attachments/assets/f3cc5c26-6fd3-4e77-859f-e0691de239e5" />

<br>

#### Needs you

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 14 10 PM" src="https://github.com/user-attachments/assets/0b59dc49-53f1-4e6f-96f6-c5e7075de15d" />

<br>

#### Done

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 12 22 PM" src="https://github.com/user-attachments/assets/a2861c89-4eed-4410-bb4d-6cda91e292b5" />

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-20 at 5 12 19 PM" src="https://github.com/user-attachments/assets/7c75d239-2dea-45ea-bd3e-bbdf167442d4" />

<br>
<br>

## What's new in this fork ٩(◕‿◕)۶

This fork adds a lot more life to the mascot. Everything below can be watched from the menu bar icon → **Preview animation**.

### It shows what Claude is doing

While Claude works, the animation follows the tool it's using:

| Claude is… | The mascot… |
|---|---|
| Thinking (just after your prompt) | Meditates: sits cross-legged with closed eyes and floats while sparkles drift up |
| Reading files | Holds an open book; its eyes follow the lines and a page turns |
| Searching (Grep, Glob) | Sweeps a magnifying glass up and down |
| Editing files | Writes lines on a sheet of paper; the pencil follows each line |
| Running a command | Types on a keyboard while a terminal fills with commands and output |
| Browsing the web | Holds up a spinning pixel globe with a tiny satellite |
| Running a subagent | A mini Claude pops up and hammers away while the big one cheers it on |
| Using a skill | Reads a glowing purple spellbook (the subtitle names the skill) |
| Planning | Ticks boxes on a clipboard |
| Using your computer | A big cursor glides between buttons and clicks them |
| Using a connector (MCP) | Picked by the connector's name: mail and Slack send a flying envelope, Figma and images paint on an easel, sheets and data grow a bar chart, calendars and issues tick a checklist, docs and Drive read a book. Anything else plugs a cable into a socket with data pulsing along it |
| Anything else | The original hammer and brick wall |

Each animation stays on for at least 2 seconds so quick tool changes don't flicker, and it blends smoothly into the next one.

The status line says exactly what's being touched, like "Editing FullBar.swift · step 3/7 · 2m" or "Running `npm test`". When a task is done it sums up what happened: "Edited 3 files · ran 5 commands · 2m 14s".

### It has a personality for each model

It reads the model from your session and dresses up to match:

| Model | Looks | Behaves |
|---|---|---|
| Haiku | Leaf sprout | Quick and zippy, double blinks |
| Sonnet | Poet's beret | Balanced |
| Opus | Crown and a flowing cape | Calm and deliberate |
| Fable | Wizard hat with a star | Sparkles twinkle around it |

### It reacts to what happens

- **A tool fails:** facepalm and a little rain cloud. Two failures in a row make it rain harder, and from the third there's lightning.
- **Tests pass:** a fist pump and a green check mark, plus a trophy after three passing runs in a row.
- **Claude compacts the conversation:** it squashes its backpack flat.
- **A command runs a long time:** taps its foot, with an hourglass.
- **It needs you:** shrugs at first, waves for help after 20 seconds, then holds up a "!" sign after a minute.
- **Done:** a quick task gets a wink and a thumbs-up, a normal one gets confetti and a flag, and a task over 10 minutes gets fireworks.
- **Long jobs:** sweat drops after 5 minutes, coffee sips after 15.
- **Context filling up:** a backpack that grows with the context window, with a little stagger when it's nearly full.

### It lives its own life while you're away

- **Idle tricks** between walks: waves, stretches, yawns, juggles, or chases a ladybug.
- **Meditates** after a minute with no prompt.
- **Sleeps at night** (11pm to 6am) with a nightcap, floating Z's, a moon and stars.

### You can play with it

| Do this on the Touch Bar | It… |
|---|---|
| Tap | Hops (and jumps back to your Claude session) |
| Double tap | Does a flip |
| Tap four times quickly | Gets dizzy, with stars circling its head |
| Swipe left or right on the mascot | Runs that way and back |
| Swipe left or right on the status text | Follows the next session (the status line says "Following …"); keep swiping to go back to following whichever needs you. While several permission prompts wait, it flips between them instead |
| Tap a mini Claude | Shows which subagent it is, like "Subagent 2 of 3: Write docs" |
| Tap an icon in the activity trail | Shows what that tool call was, like "Editing FullBar.swift" or "Running `npm test` · failed" |
| Hold | Shows the session details |

### More than one session

When several Claude sessions are open, each extra one appears as a mini mascot at the right end of the bar, showing whether it's working, waiting or done.

### The whole Touch Bar

With **Use the whole Touch Bar** on (Settings…, on by default), Touchbar Claude takes the full width of the bar instead of sitting next to the Control Strip:

| Stage | Status | Activity trail | Live gauges | Session chips | Buttons |
|---|---|---|---|---|---|
| The mascot with room to move: it walks a path of flags, one per plan step, and one mini Claude appears per running subagent, background ones included (up to 8, then a "+N"). Each acts out what its own subagent is doing (reading, editing, typing…) and waves goodbye when it finishes. A ground line, plus a sun or moon by time of day | What Claude is doing, on which file or command, the plan step and the time | An icon for each of the latest tool calls, failures in red | Model, a context gauge against the model's real window (1M for Opus and Fable), and plan usage (in Terminal) | One chip per other session, with its subagent count: tap to jump to it | **Open** the session, show **Details**, **Hide** the bar to get the Control Strip back |

Tapping the Touch Bar icon in the Control Strip brings it back after you hide it. Turn the setting off to keep macOS's Control Strip (brightness, volume) visible all the time.

If the Touch Bar goes blank or gets stuck (it happens on macOS 26), choose **Reset Touch Bar** from the menu.

### Answer permission prompts on the Touch Bar

When this is switched on (**Settings… → Answer permission prompts on the Touch Bar**, off by default), Claude's permission prompts also show up on the bar, for example "Allow Bash? rm -rf node_modules":

- **Deny:** tap.
- **Allow:** touch and hold, so a stray touch can't approve anything.
- **Always:** touch and hold to allow and add Claude Code's suggested allow rule for it, so it won't ask again. It only appears when Claude Code suggests one, and only passes on "allow" rules and "allow this folder" (never permission-mode changes).
- If you don't answer on the Touch Bar within 20 seconds, Claude Code asks you as usual.
- Several prompts at once (from different sessions) show as "Allow Bash? (1 of 2)"; swipe on the text to flip between them.

Claude Code's own prompt still appears at the same time, so you can answer in either place. If you answer in Claude Code, the Touch Bar buttons go away.

It works through Claude Code's `PermissionRequest` hook (`hooks/claudebar-permission.sh`), tested with Claude Code 2.1.331. The hook does nothing while the setting is off or the app isn't running.

### Settings

Menu bar icon → **Settings…** (⌘,) has every option in one window:

- **Colour:** Clay, Ocean, Forest, Grape, Rose, Gold or Snow.
- **Colour by project:** each project gets its own colour, so you can tell sessions apart.
- **Outfit:** match the model (default), party hat, glasses, scarf, headphones, or nothing.
- **Crisp pixels:** sharp pixel edges (on by default).
- **Smooth motion (60 fps):** on by default. The bar only redraws what moves, and slows down when nothing much is happening (24 fps idle, 12 fps while meditating, and 4 fps once you've been away from the keyboard and trackpad for a minute, when macOS dims the Touch Bar anyway). While Claude works it uses roughly 13% CPU on an Intel MacBook Pro. Turn it off to cap it at 30 fps and save more battery.
- **Play sounds:** a chime when Claude is done and an alert when it needs you (off by default).

<br>

## Tap and hold (｡- .•)

- **Tap** the mascot to jump back to your Claude session.
- **Hold** the mascot to see details about the session.

What you see depends on where you're using Claude Code:

| Detail | Claude app | Terminal |
|---|:---:|:---:|
| Model and effort | ✓ | ✓ |
| Context used | ✓ | ✓ |
| Context limit | – | ✓ |
| 5-hour and weekly usage | – | ✓ |
| Project and branch | ✓ | ✓ |

#### Claude app

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-30 at 1 19 04 AM" src="https://github.com/user-attachments/assets/8e0b7f41-957c-474d-b4ed-5280b057588b" />

<br>

#### Terminal

<img width="1085" height="30" alt="Touch Bar Shot 2026-11-30 at 1 20 00 AM" src="https://github.com/user-attachments/assets/5912ab0d-c8c7-4812-9372-39adf184c05e" />

<br>

### Why can't I see my usage limits? (≖_≖ )

Claude Code only shares usage limits with Touchbar Claude in Terminal, and only for Claude subscriptions, not API keys.

Touchbar Claude hides them when they might be out of date, so you'll see them:

- after Claude's first reply in a Terminal session
- for up to 5 minutes after Claude's latest reply
- when the Touch Bar is showing that Terminal session

If they're missing, send a message in Terminal and hold the mascot again.

If you use your own status line, see [Already have a status line?](#already-have-a-status-line)

<br>

## Install („• ֊ •„)

Open Terminal and get the code (or use a folder you already have):

```bash
git clone https://github.com/Varun1102/touchbar-claude.git
cd touchbar-claude
```

Run the installer. It builds the app, sets up the Claude Code hooks and starts it:

```bash
./install.sh
```

To have it start on its own every time you log in, run this once instead:

```bash
./install.sh --login
```

### Already have a status line?

The installer leaves your status line in place, so the context limit and usage won't show on the Touch Bar.

To get both, add this near the top of your status line script:

```bash
input=$(cat)
[ -x "$HOME/.claude/claudebar/claudebar-statusline.sh" ] && printf '%s' "$input" | "$HOME/.claude/claudebar/claudebar-statusline.sh"
```

If your script already has a line like `input=$(cat)`, add only the second line below it, using your own variable name. This works for shell scripts (bash, zsh or sh).

Thanks to [@TheIrrelevant](https://github.com/TheIrrelevant) for the tip!

<br>

## Everyday use (๑'ᵕ'๑)⸝*

You only need to install once. After that:

- **Start it** (for example after restarting your Mac): `open "build/Touchbar Claude.app"`
- **After changing the code:** `./build.sh`, then quit Touchbar Claude from its menu bar icon and open it again
- **Preview an animation:** menu bar icon → Preview animation (grouped into Moods, Tools, Moments, Idle tricks and Model personalities)
- **Change its look, sounds or Touch Bar options:** menu bar icon → Settings…
- **Stop it:** menu bar icon → Quit Touchbar Claude

### Changing the animations

The mascot is drawn in code from rectangles, frame by frame. The original animations are in `Sources/Mascot.swift`. This fork's additions are in:

- `Sources/Mascot+Living.swift`: poses for each tool, mood and trick.
- `Sources/Mascot+Stage.swift`: how scenes are put together (personalities, transitions, gestures, the wide stage).
- `Sources/Mascot+Props.swift`: props and effects.
- `Sources/FullBar.swift`: the full-width bar layout.
- `Sources/Settings.swift`: the Settings window.

Which tool gets which animation is decided by `activity(for:)` in `Sources/main.swift`, and timings like `meditateAfter` and `minActivityHold` are next to it.

To check that the transcript reading still works (for example after a Claude Code update), run the tests:

```bash
./tools/test.sh
```

To check your changes without waiting for Claude, render every animation into one image:

```bash
./tools/snapshots.sh
```

It writes `build/snapshots.png`. Add a word to render only matching scenes, for example `./tools/snapshots.sh wide`.

<br>

<img width="307" height="233" alt="image" src="https://github.com/user-attachments/assets/55aa0922-937b-41c1-bb30-450b2f58749b" />

<br>

## Updating 〜⁠(⁠꒪⁠꒳⁠꒪⁠)⁠〜

Touchbar Claude doesn't update itself. To get the latest version, go to the project folder and pull the changes:

```bash
cd path/to/touchbar-claude
git pull
```

Then run the installer again. It rebuilds the app, refreshes the Claude Code hooks and restarts Touchbar Claude:

```bash
./install.sh
```

If you set it up to start at login, use `./install.sh --login` instead.

To also bring in changes from the original project ([nokzon/touchbar-claude](https://github.com/nokzon/touchbar-claude)), add it once as `upstream`, then pull from it whenever you like:

```bash
git remote add upstream https://github.com/nokzon/touchbar-claude.git
```

```bash
git pull upstream main
```

To hear about new versions, click **Watch → Custom → Releases** at the top of the GitHub page.

<br>

## Uninstall (•́ ᴖ •̀)

```bash
./install.sh --uninstall
```

<br>

## License

Made by [Janelle Tan](https://github.com/nokzon). Released under the [MIT License](LICENSE). This fork's extra animations build on her work.

If you share or build on this, please keep the copyright notice and link back here.

The MIT License also applies to all earlier versions of this project.

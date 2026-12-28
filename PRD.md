# WhoBrokeMyMac: product requirements

Status: version 0.1 released on 28 December 2026, tested on one Mac. This is the plan the app was built from, so where the two differ, the [README](README.md) describes the app as it is now.

## 1. Summary

WhoBrokeMyMac is a native Mac app that lives in the notch and answers one question: **what is slowing my Mac down right now?**

It looks like a dot-matrix display built into the notch. Each app is a small pixel creature standing on a column. A bar above them shows how much of the whole Mac is in use, and the columns show how that use splits between apps. When an app misbehaves for long enough to matter, its creature turns red, its column shoots up, and it surfaces with a name and a number.

### Goals

1. Name the app responsible within two seconds of looking.
2. Stay silent unless something is really wrong.
3. Look like nothing else on the Mac.
4. Use so little power that WhoBrokeMyMac never becomes the culprit.

### Not in version 1

- Pausing apps, changing process priority or "cleaning" memory
- Disk space analysis (WhoBrokeMyMac tracks disk activity, not storage)
- Temperature and fan readings
- History beyond one hour, or anything saved about app usage
- Accounts, analytics or cloud features
- Mac App Store release (its sandbox conflicts with how WhoBrokeMyMac reads other apps)
- Media controls, file shelves or other general notch features

## 2. Audience

Free and open source, for Mac users who notice slowdowns but don't want to interpret Activity Monitor. Developers are a key group: their load often hides in `node`, `python` or build tools beneath a terminal or editor.

## 3. Experience

### 3.1 The four states

| State | Trigger | What you see |
|---|---|---|
| **Asleep** | Default | A normal notch with, at most, a faint glow along its lower edge that breathes slowly. The glow sits in a thin black lip (about 7 pt) just below the hardware notch, because the notch itself has no pixels and a bare glow vanishes on bright wallpapers. No text. |
| **Surfacing** | A sustained problem (section 5) | The notch stretches for about 5 seconds: one red creature, the app name and the reason, such as "Chrome" and "21% of all CPU, for 4 minutes". Then it sinks back, leaving a warmer glow until the problem ends. |
| **Peek** | Hover for 150 ms | A small drop-down with the top culprit, the reason, and overall CPU and memory use. If nothing is wrong: "All calm". |
| **Open** | Click, or keyboard shortcut (Control-Option-W) | Overall usage, app columns, resource selector, timeline and actions. |

Open closes on Escape, a click outside, the shortcut, or a switch to another app or desktop. Switches caused by quitting an app from WhoBrokeMyMac don't count. A pin keeps it open through clicks and switches, and ends when the panel closes. Surfacing never takes keyboard focus or blocks clicks outside its visible shape.

### 3.2 Open view

```
              ┌──────── notch ────────┐
  ╭───────────┘                       └───────────╮
  │  Chrome is using the most CPU  [Look inside]  │  verdict
  │  21% of all CPU, for 4 minutes                │
  │                                               │
  │  Whole Mac                   24% of CPU used  │  overall
  │  ●●●●●●●●●●●○○○○○○○○○○○○○○○○○○○○○○○○○○○○○○○○  │
  │   ☻                                           │
  │  ███                                          │  app split
  │  ███    ☻      ☻      ☻      ☻      ☻     ☻   │
  │  ███   ▄▄▄    ▄▄▄    ▄▄▄    ▄▄▄    ▄▄▄   ███  │
  │  ▁▁▂▁▁▂▃▂▁▁▁▂▅▇▇█▇▇▇                     now  │  last hour
  │  CPU   Memory   GPU   Energy   Network   Disk │  resources
  ╰───────────────────────────────────────────────╯
```

- **Verdict:** one plain sentence, always first. It names the Mac's biggest problem, whichever resource is selected.
- **Whole Mac:** a bar for the selected resource. Lit dots are in use, split into one block per app; unlit dots are free. CPU, memory and GPU are measured against the Mac's capacity. Energy, network and disk have no fixed capacity, so they are measured against the last hour's peak, and say so.
- **App split:** up to 8 app columns. Smaller apps are combined into one "Other apps" column. Clicking it lists every one of them, and clicking a name looks inside, so any app can be reached. The list keeps its order while open. Columns show each app's share of what is in use, so they stay readable even when the Mac is nearly idle. Apps keep their places rather than re-sorting.
- **Resources:** opens on whichever resource is under most pressure. Each button also shows that resource's overall figure.
- **Timeline:** drag back through the last hour and both the bar and the columns replay that moment.

**One CPU scale.** 100% always means the whole Mac, so app figures add up to the overall figure. Activity Monitor instead counts 100% per core, so its per-app numbers are higher: 210% there is 21% here on a 10-core Mac.

**What stays on other pages.** The panel never changes size, but it shows only what helps on that page:

| Page | Bar | Resource buttons |
|---|---|---|
| All apps | Whole Mac | Whole Mac |
| Inside an app | That app's share of the Mac, bright, with other use dim | That app's figures |
| Meeting a process | None | That process's figures |
| Quit or stop warning, Keep awake | None | None |

### 3.3 Drilling in

Clicking a creature looks inside the app. Its processes appear as their own creatures and labelled columns, with a readable list beside them showing name, process ID and usage. Example: Terminal → `node` 14%, `python3` 3%.

**Meeting a process.** Clicking a process's **i**, or its creature, lets it introduce itself. The creature grows and stands on a small dot animation of its job, such as packets flying for a network helper. A speech bubble says what it does in the first person. Two plain facts sit below: "Busy when" and "If you stop it".

**Where explanations come from**

| Process | Source |
|---|---|
| Common ones | A short guide built into WhoBrokeMyMac, which people can extend on GitHub |
| Helpers inside apps | The helper's type, from its name or launch details |
| Developer tools | What was launched and from which folder, where macOS allows it |
| Anything else | "WhoBrokeMyMac doesn't recognise me", plus only what can be checked: who started it, its location and its developer |

- WhoBrokeMyMac never guesses. It usually can't tell which tab or file a helper belongs to, and doesn't imply that it can.
- Explanations work offline.
- Every "If you stop it" line must be tested by really stopping that process before release.

**Getting around**

- **Back:** a dot-matrix arrow left of the name at the top left, in the same place at both levels. Escape also goes back.
- **Line-up:** the app's other processes stand in a row at the bottom right, such as "4 in Chrome". The current one is lit and underlined, and misbehaving ones are red. Hovering makes one hop and shows its name. Clicking, or ← and →, moves along the line.
- **Stop** stands alone at the top right.

### 3.4 Actions

- **Quit** always warns first: the creature turns red and says what would close. The button that asked disappears, and the answers sit under the speech bubble: **Keep it open** and **Quit anyway**. Then the app is asked to close normally, so it can prompt about unsaved work. If it is still open after a second, it comes to the front so its question can be seen. Not every app asks, and the warning says so.
- The second half of a double-click never counts as an answer.
- Terminal shells ignore the normal request to stop, so they are hung up on instead, as closing a terminal tab does.
- **Force quit** appears if the app hasn't closed after 5 seconds. It always asks for confirmation and warns that unsaved work will be lost.
- Individual processes can be stopped from the drill-in view. **Stop** opens that process's introduction with its creature red, shaking and saying what would be lost, above **Keep it running** and **Stop anyway**. Force quit and force stop offer **Keep waiting** instead.
- Stopping an app's main process closes the whole app, and the warning says so.
- macOS system processes and WhoBrokeMyMac itself never show these actions.
- On success the creature bursts into dots.

**What you got back.** When an app closes, the title says so and, three seconds later, how much memory was freed. That is the drop in the whole Mac's memory use, and never more than the app was using. If little came back, it says what the app was using instead. With the panel closed, the notch says it, but only for 200 MB or more.

### 3.5 Keep awake

The cup at the top right answers "who is keeping my Mac awake?" and lets you do the same.

- **Who:** names the apps asking macOS not to sleep, and opens any of them. Sound is credited to the app playing it. macOS's own "the screen is on" request is left out.
- **Switch:** 1 hour, 2 hours or until turned off. The screen can still turn off unless Settings says otherwise.
- **Never forgotten:** while it is on, a wide-eyed creature and a cup sit either side of the notch.
- **Ends by itself:** when time is up, at 20% battery when unplugged, or if WhoBrokeMyMac quits.
- **Limit:** closing the lid normally still puts the Mac to sleep, and the page says so.

**Until this finishes.** A process's page offers to keep the Mac awake until that process ends. macOS reports the exit, so nothing polls for it. Tools that do one job and close, such as `xcodebuild`, start at once. Anything else asks first, because it may stay open for days. The battery cut-off still applies.

The Keep awake page lists the jobs running now, newest first, each with its own button, so nobody has to find the process. While on, the page says whether macOS itself lists the request. Afterwards it leaves a receipt with the times and whether the Mac slept, measured from two of macOS's clocks: one stops during sleep and the other doesn't. `scripts/awake-test.py` tests it on a real Mac, with a first round that shows the Mac does sleep on its own.

### 3.6 Simulated phones

Each running simulated phone is its own creature, with its name and totals, and says when no window is open. **Shut down** replaces Quit: after a warning it runs Apple's `simctl shutdown` for that phone only, which keeps its apps and data. Only the apps a person installed on the phone can be stopped one by one. Shared rendering helpers can't be tied to a phone, so they stay together as "Simulator helpers".

### 3.7 Leftovers

A command-line process whose parent has closed, that macOS doesn't list as a background job and that uses at least half a core for a minute, is shown by name, such as "Leftover zsh", instead of under "macOS". It says it *may* be a leftover. WhoBrokeMyMac alerts after five minutes and never stops it by itself.

### 3.8 Claude Code sessions

Each session shows whether it is working, idle or waiting for an answer. When one stops after at least a minute of work, the notch says "Claude is done" or "Claude needs you", with the folder. A message waits for up to a minute behind an alert, then is dropped. Messages are off until turned on in Settings.

The status comes from the file Claude Code keeps for each open session. That file isn't documented, so anything unfamiliar is ignored. Only the process number, status and folder are used.

## 4. Visual design

**Principle: every visual property means something.** Nothing glows or moves only for decoration.

| Property | Meaning |
|---|---|
| Lit length of the Whole Mac bar | How much of the resource is in use overall |
| Column height | The app's share of what is in use (square-root scale, so small apps stay visible) |
| Red | This app is over its limit |
| Creature speed | How hard the app is working |
| Creature shape | Which app it is; each app keeps its own |

**Palette**

| Role | Colour |
|---|---|
| Background, matches the notch | `#000000` |
| Unlit dots | `#1C1C1C`, and `#262626` in the Whole Mac bar |
| Lit dots | `#F2F2F2` |
| Over the limit, the only colour | `#FF2D2D` |

- **Material:** every picture is made of round dots on one fixed grid. No glows, gradients or shadows.
- **Seamless edge:** the panel is pure black, so the hardware appears to grow.
- **Type:** dot-matrix lettering (Doto) for the verdict only; a plain sans for labels and numbers.
- **Motion:** creatures hop and blink, quicker under load. Opening takes about 350 ms.
- **Avoid:** card grids, ring gauges, frosted-glass panels, extra colours and generic dashboard charts.

**Accessibility**

- Strain is always shown in words or numbers as well as colour.
- Reduce Motion holds the creatures still.
- VoiceOver reads overall usage, then the apps as a ranked list.
- Every action works from the keyboard.

## 5. Finding the culprit

1. Measure pressure on each resource.
2. The resource under most pressure becomes the focus.
3. The app with the largest share of that resource is the culprit.
4. If nothing is under pressure, say "All calm" rather than blaming the biggest app.

**Starting thresholds, to be tuned through daily use**

| Resource | Surfaces when |
|---|---|
| CPU | One app exceeds 1.5 cores for 30 seconds (15% of a 10-core Mac) |
| Memory | macOS reports critical pressure, or warning pressure for 60 seconds |
| GPU | One app exceeds 80% for 60 seconds, and is not frontmost |
| Energy | Never, until the estimate has been checked against another tool. The rule is written but off: on battery, one app uses at least 3 W and half of all estimated energy for 5 minutes |
| Network | Never surfaces by itself; visible in the open view |
| Disk | One app exceeds 200 MB/s for 60 seconds |

**Manners**

- After surfacing, an app stays quiet for 15 minutes unless it gets much worse.
- Low memory counts as one problem for the whole Mac. It surfaces once, then again only if it turns critical, or returns after ten minutes of normal pressure. The glow stays red meanwhile. Several simulated phones count together.
- Steady memory growth is mentioned once per app: at least 1 GB and half as much again, climbing for 30 minutes or more and still climbing. A single jump, such as opening a big file, doesn't count. It is mentioned again only if it grows by another half, or after a restart. Opening the notch from the message goes to that app.
- No readings or alerts while the screen is locked or asleep.
- No surfacing during full-screen apps. Screen sharing isn't detected yet.
- "Ignore this app" is available inside any app, for expected loads such as video exports.

## 6. Data and feasibility

Tested on 26 December 2026 on an M5 Mac with 16 GB of memory and macOS 26.6, without admin rights.

| Data | Source | Result |
|---|---|---|
| CPU | `proc_pid_rusage` | Accurate. A one-core test load read 9.99% of the Mac; `ps` gave 9.97%. The overall figure was 21.3%; `top` gave 21.1% |
| Memory, per process | Physical footprint, same call | Accurate. Read 404.9 MB; Apple's `footprint` gave 405 MB |
| Memory, overall | App + wired + compressed memory | Meant to match Activity Monitor's "Memory Used". Not yet compared side by side |
| Disk | `proc_pid_rusage` and the I/O Registry | Read 19.8 MB/s for a test writing just under 20 MB/s |
| GPU | `AGXDeviceUserClient` in the I/O Registry | With the GPU fully busy, per-process times added up to 99–100%. Undocumented |
| Network | `nettop` | Read 1.00 MB/s for a download limited to 1 MB/s. By far the most expensive source, about 85% of a full reading |
| Energy | `proc_pid_rusage` | Available, but not checked against another source |
| Grouping | Launch chain, then `responsibility_get_pid_responsible_for_pid` | Tools started from a terminal need the launch chain, because macOS holds each one responsible for itself. The second source is a private function |

### Known limits

- **System processes are partly hidden.** About 200 to 240 of roughly 860 processes refuse to be read, because they belong to macOS or other users. WhoBrokeMyMac groups them as "macOS" and estimates their CPU as the system total minus everything readable. It will not install an admin helper in version 1.
- **Energy is an estimate**, labelled as such. It leaves out the display and the private macOS processes.
- **The driver's own GPU utilisation figure reads high** under partial load, so WhoBrokeMyMac adds up per-process GPU time instead.
- **Undocumented sources can break** in a macOS update. Each one sits behind its own adapter; if it fails, that resource shows "Unavailable" and the rest keeps working. `whobrokemymac --check` tests each source. Every macOS tool the app runs has a time limit, so one that hangs can't stop the readings.
- **A process can turn into another program** without changing its number, as launcher scripts do. Its name is checked again at each reading and just before a stop warning.

## 7. Technical approach

- **Native Swift:** SwiftUI for controls and text, AppKit for the notch window, a small image for the dot display: each dot is one pixel, enlarged by the window server under a black sheet with round holes. This needs no Metal.
- **Supported Macs:** Apple silicon, macOS 15 or later. Only macOS 26.6 has been tested so far.
- **Screens:** uses the real notch where there is one, and a virtual black pill at the top centre of other screens. A Mac that has never shown a notch uses the menu bar pill, and Settings leaves out the notch choices. It appears on the active screen by default.
- **Parts:** sampler → app grouping → culprit engine → one-hour memory buffer → interface. The first four have no interface code, so they can be tested alone.
- **Sampling:** every 5 seconds asleep and every second when open. Network refreshes every 5 seconds when open and every 30 seconds asleep, because it costs the most.
- **Unseen alerts:** readings pause while the screen is asleep or the Mac is locked, and resume only when both have ended, so no alert is spent where nobody can see it.
- **Release build:** the options used for testing are left out of the normal app. It uses the hardened runtime, and is signed for one Mac until a Developer ID is available.
- **Rendering:** the dot display runs at 24 frames a second and stops completely when asleep. The idle glow is a cheap system animation.

### Performance budget

| | Asleep | Open |
|---|---|---|
| CPU, of one core | under 0.5% average | under 8% |
| Memory | under 80 MB | under 150 MB |
| Frame rate | no continuous rendering | 24 fps, which suits the dot look |

Measured for the data engine alone on 26 December 2026: 0.29% of one core at the asleep rate, 2.13% at the open rate, and 6 MB of memory. The interface must fit in what remains.

Measured for the finished app on 26 December 2026: 0.37% to 0.39% of one core and 13 MB asleep; 4.0% to 6.5% and 25 to 65 MB open. Processor use after Keep awake was added: 0.31% asleep and 3.4% open.

WhoBrokeMyMac appears among the creatures like any other app.

### Privacy

No network requests, no analytics, and no usage data written to disk. Only settings are saved. If automatic updates are added later, that will be the sole, clearly disclosed exception.

## 8. Settings

Kept to one small window in the middle of the screen, which never shares it with the panel: launch at login, keyboard shortcut, alert sensitivity (sustained / glow only), ignored apps, and which screen to use.

Keep awake has one setting: keep the screen on too. It is off by default.

## 9. Distribution

- Public GitHub repository, GPL-3.0 licence.
- Building from source needs no paid account.
- A download that opens without security warnings needs Apple notarization, which requires the $99/year Developer Program. Version 0.1 was released without it, so macOS blocks it once and the installer explains how to allow it.
- **Name:** WhoBrokeMyMac, chosen on 27 December 2026. It was Pulse, which several Mac system monitors already use, and then Loadlings, which needed explaining. App stores, Homebrew, GitHub and domain records showed no conflict. It contains Apple's trademark "Mac", so Apple's naming guidelines were read before release, and the use seems to fit them. No formal trademark search has been done.

## 10. Milestones

| | Deliverable | Done when |
|---|---|---|
| **M0** | Interactive visual prototype | All four states feel right, using simulated data |
| **M1** | Data engine, command line only | CPU (after converting scales) and memory, per app and overall, track Activity Monitor closely; GPU and network accuracy are known |
| **M2** | Notch shell | All four states work on the notch and an external monitor |
| **M3** | Dot display | Real data drives the dot display within the performance budget |
| **M4** | Culprit engine and actions | Deliberate CPU and memory hogs are named correctly; quitting works safely |
| **M5** | Timeline, settings, accessibility | One-hour replay works; VoiceOver and Reduce Motion checked |
| **M6** | Public release | Download, README, website and demo video. Notarizing comes later |

M0 comes first because the look is the main bet, and it is cheapest to change before native code exists.

## 11. Success criteria

- In a test with a deliberate CPU hog, WhoBrokeMyMac names the right app within 35 seconds.
- Over a normal working week, it surfaces no more than about three times a day, and nearly every time feels justified.
- It stays within its asleep budget over a full day.
- Someone seeing it for the first time can name the culprit without an explanation.

## 12. Risks

| Risk | Response |
|---|---|
| Beautiful but hard to read | The verdict sentence always leads; test with a first-time user in M0 |
| WhoBrokeMyMac drains the battery | Performance budget checked at every milestone |
| macOS update breaks GPU or network data | Separate adapters and honest "Unavailable" states |
| Conflict with other notch apps | Notice another app's window over the notch, ask once, and offer to move to a pill in the menu bar until that app quits. The pill behaves like other menu bar icons: click to open, right-click for the menu, hidden in full screen unless Settings says otherwise |
| Alerts become annoying | Conservative thresholds, quiet periods and per-app ignore |

## 13. Confirmed defaults

Confirmed on 26 December 2026:

1. Apple silicon only, macOS 15 or later
2. GPL-3.0 licence (changed from MIT on 28 December 2026, before the code was public)
3. No admin helper, so system processes appear as one "macOS" group
4. No sound, apart from a soft chime with the first-launch welcome

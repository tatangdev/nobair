# UX design notes (Nobair)

Figma: **FPV Spectator – UX**, https://www.figma.com/design/lWTWpPnKKJVVQyHgtKI3fx (draft 3, 2026-12-08). It holds 12 screens, a component page with dark tokens, and a UX notes page.

## Decisions (user, 2026-12-08)

- **Two feeds at most:** 1 DJI (Cosmostreamer raw UDP H.264) and 1 analog (USB SDR adapter). HDZero removed 2026-12-10.
- **Side by side is the default** whenever both sources run. Single and picture-in-picture are one click away.
- **Kepyur feature parity** for the analog receiver (https://github.com/gilankpam/kepyur):
  - one analog scan, with a live found-channel list, "Last used" and Stop;
  - tune manually with an R/F/E/B/A × 1–8 grid and recent channels (the video-system switch went with HDZero);
  - quick controls on the analog card: scan, ‹ › channel, band (R → F → E → B → A);
  - link details (signal per antenna, latency, analog standard) in Diagnostics, not on the video (the on-video readout was removed 2026-12-10);
  - hazard stripes when the signal fades;
  - the last frame kept dimmed after a loss.
  - Settings: colour filter and diversity (Combine/Best/One), with costly options marked "More CPU".
  - Keys: C, S, F and Esc.
- **Signal loss:** the default is to keep the last frame dimmed, with the time since the loss. A setting switches to hiding the video. A held frame is never labelled live.

## Design system (draft 3, based on screen 10 "Tune manually")

- **Colour roles:**
  - canvas black for video;
  - surface for sheets, drawers and panels;
  - raised plus a 1 px border for cards, cells and inputs.
- **Accent:** one sky-blue accent (`color/accent/*`) for every selection, primary action, toggle, progress and focus.
- **Status colours:** green, amber and red mean status only.
- **Sources:** told apart by icon and label, not colour.
- **Typography:** Inter for interface text; JetBrains Mono (`Mono/*` text styles) for data such as channels, frequencies, fps, dBm, ports and diagnostics.
- **Segmented controls:** all built from one `SegmentItem` component, with a dark track and a light selected segment.
- **Buttons:**
  - Primary: accent fill.
  - Secondary: raised plus border.
  - Danger: red outline.
- **Overlays on video:** one recipe, black at 55–60 % with a 1 px strong border and radius 6.
- **Sheets:** Tune manually and Settings open full-window, with a ‹ back link.

## Motion (from the local "Interactions Guide", 2026-12-08)

Implemented in `apps/spectator/lib/src/ui/motion.dart`. The guide folder is gitignored and is reference only.

- **Curves:**
  - ease-out (.32, .72, 0, 1) for anything that moves;
  - spring (.34, 1.36, .64, 1) for things that land (toggle thumb);
  - ease-in (.4, 0, 1, 1) for exits only;
  - plain `ease` for colour and opacity: colour never bounces.
- **Durations:** press 120, colour 200, exit 220, release 450, enter 500, open 550, sheet 450, move 620, glide 380, stagger 35 ms (capped at 8 items).
- **Press:** buttons and segments .96, cards and cells .98, list rows .985, icon buttons .92. Press is instant and release is soft.
- **Segmented controls:** one light thumb glides 450 ms.
- **Lists:** one hover highlight glides between rows (Channels, Settings navigation). Rows never paint their own hover.
- **Panels:**
  - Channels slides in from the right (320 ms) and stays mounted until it has left.
  - The backdrop fades 250 / 220 ms.
  - Tune manually and Settings rise 24 px and fade (450 / 220 ms). Settings pages slide 12 px in.
- **Entrances:** channel rows, source cards, grid rows, and settings rows rise 10–14 px and fade, staggered. They replay only when the set changes (stable keys).
- **Tiles:**
  - state messages rise and fade (500 / 220 ms);
  - dimming, borders and hover controls fade 200 ms;
  - hazard stripes fade in;
  - layouts glide between Single, Side by side and PiP (620 ms).
- **Port field error:** one 400 ms shake.
- **Reduce Motion** (macOS Accessibility): every duration is zero, entrances end fully visible, and panels close at once.

## Screens

| #   | Screen                                                                                              |
| --- | --------------------------------------------------------------------------------------------------- |
| 01  | Side by side, both live                                                                             |
| 02  | Side by side, analog signal lost (last frame dimmed)                                                |
| 03  | Picture-in-picture                                                                                  |
| 04  | Single: the main feed only (the corner chip for the other source was removed 2026-12-10)            |
| 05  | Sources panel: **removed 2026-12-10.** Each card has its own control (an On/Off switch on both); the DJI port, listen address and sender filter are in Settings → DJI. |
| 06  | Diagnostics overlay                                                                                 |
| 07  | Fullscreen with controls hidden                                                                     |
| 08  | First run: **removed 2026-12-10.** Both cards are always laid out, each with its On/Off switch.        |
| 09  | Channels while scanning                                                                             |
| 10  | Tune manually                                                                                       |
| 11  | Analog signal fading                                                                                |
| 12  | Settings, Analog                                                                                    |

## Open items

- **Licensing:** decided 2026-12-08: Nobair is GPL-2.0-or-later and builds Kepyur unmodified (see CLAUDE.md).
- **Adapter:** Archer T4U v3 (`2357:0115`) confirmed 2026-12-10; the bridge switches it to USB 3 before opening.
- **CPU budget:** measure with DJI decode and the SDR DSP running at the same time.
- **Fonts:** the mockups use Inter, because Figma here cannot edit SF Pro component text. The app uses the system font.

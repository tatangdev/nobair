# UX design notes (Nobair)

Figma: **FPV Spectator – UX**, https://www.figma.com/design/lWTWpPnKKJVVQyHgtKI3fx (draft 3, 2026-12-08). It holds 12 screens, a component page with dark tokens, and a UX notes page.

## Decisions (user, 2026-12-08)

- **Two feeds at most:** 1 DJI (Cosmostreamer raw UDP H.264) and 1 analog/HDZero (USB SDR adapter).
- **Side by side is the default** whenever both sources run. Single and picture-in-picture are one click away.
- **Kepyur feature parity** for the analog/HDZero receiver (https://github.com/gilankpam/kepyur):
  - one scan for analog and HDZero, with a live found-channel list, "Last used" and Stop;
  - tune manually with an R/F/E/B/A × 1–8 grid, a video-system switch and recent channels;
  - an on-video link readout: channel, frequency, signal per antenna, fps and latency;
  - hazard stripes when the signal fades;
  - the last frame kept dimmed after a loss.
  - Settings: colour filter, diversity (Combine/Best) and HDZero format, with costly options marked "More CPU".
  - Keys: C, S, F and Esc.
- **Signal loss:** the default is to keep the last frame dimmed, with the time since the loss. A setting switches to hiding the video. A held frame is never labelled live.

## Design system (draft 3, based on screen 10 "Tune manually")

- **Colour roles:**
  - canvas black for video;
  - surface for sheets, drawers and panels;
  - raised plus a 1 px border for cards, cells and inputs.
- **Accent:** one sky-blue accent (`color/accent/*`) for every selection, primary action, toggle, progress and focus.
- **Status colours:** green, amber and red mean status only.
- **Sources:** told apart by icon and label, not colour. HDZero keeps its purple system badge.
- **Typography:** Inter for interface text; JetBrains Mono (`Mono/*` text styles) for data such as channels, frequencies, fps, dBm, ports and diagnostics.
- **Segmented controls:** all built from one `SegmentItem` component, with a dark track and a light selected segment.
- **Buttons:**
  - Primary: accent fill.
  - Secondary: raised plus border.
  - Danger: red outline.
- **Overlays on video:** one recipe, black at 55–60 % with a 1 px strong border and radius 6.
- **Sheets:** Tune manually and Settings open full-window, with a ‹ back link.

## Screens

| #   | Screen                                                                                              |
| --- | --------------------------------------------------------------------------------------------------- |
| 01  | Side by side, both live                                                                             |
| 02  | Side by side, analog signal lost (last frame dimmed)                                                |
| 03  | Picture-in-picture                                                                                  |
| 04  | Single, with a live chip for the other source                                                       |
| 05  | Sources panel (per-source start/stop, DJI port, analog receiver and current channel, Scan and Tune) |
| 06  | Diagnostics overlay                                                                                 |
| 07  | Fullscreen with controls hidden                                                                     |
| 08  | First run                                                                                           |
| 09  | Channels while scanning                                                                             |
| 10  | Tune manually                                                                                       |
| 11  | Analog signal fading                                                                                |
| 12  | Settings, Analog / HDZero                                                                           |

## Open items

- **Licensing:** Kepyur is GPL-2.0 and builds on wifi-sdr (GPL-2.0-only). Reusing its receiver code would make distributions of FPV Spectator GPL-2.0 bound. The user must decide this before integration.
- **Adapter:** verify the Archer T4U revision (Kepyur tested v3, USB `2357:0115`) and the USB 3 throughput on the Mac. HDZero needs 40 MS/s.
- **CPU budget:** measure with DJI decode and the SDR DSP running at the same time.
- **Fonts:** the mockups use Inter, because Figma here cannot edit SF Pro component text. The app uses the system font.
- **Existing app:** the Space shortcut bug must be fixed during implementation.

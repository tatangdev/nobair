// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../sdr/sdr_models.dart';
import '../state/sdr_session.dart';
import '../state/settings.dart';
import '../state/ui_state.dart';
import 'dji_receiver_fields.dart';
import 'motion.dart';
import 'theme.dart';
import 'widgets.dart';

enum _Page { video, dji, sdr, about }

/// Full-window settings with a back link, like Tune manually. Options that
/// cost CPU or add latency say so.
class SettingsSheet extends ConsumerStatefulWidget {
  const SettingsSheet({super.key});
  @override
  ConsumerState<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends ConsumerState<SettingsSheet> {
  _Page _page = _Page.video;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('settings-sheet'),
      color: C.surface,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: 260,
            color: C.canvas,
            padding: const EdgeInsets.fromLTRB(12, 24, 12, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InkWell(
                  // Not focusable: Space is the global start/stop shortcut and must not
                  // also press a focused control.
                  canRequestFocus: false,
                  onTap: () => ref.read(panelProvider.notifier).close(),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 0, 12),
                    child: Row(
                      children: [
                        const Icon(Icons.chevron_left, size: 20, color: C.text2),
                        Text('Back to video', style: T.body.copyWith(color: C.text2)),
                      ],
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.only(left: 4, bottom: 12),
                  child: Text('Settings', style: T.section),
                ),
                // One highlight glides to the selected (or hovered) page.
                GlideList(
                  selected: _Page.values.indexOf(_page),
                  color: C.raised,
                  children: [
                    for (final (p, label) in const [
                      (_Page.video, 'Video & display'),
                      (_Page.dji, 'DJI · Cosmostreamer'),
                      (_Page.sdr, 'Analog / HDZero'),
                      (_Page.about, 'About'),
                    ])
                      Pressable(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _page = p),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            child: AnimatedDefaultTextStyle(
                              duration: md(context, Dur.colour),
                              style: _page == p ? T.bodyEm : T.body.copyWith(color: C.text2),
                              child: Text(label),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(40, 32, 48, 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 900),
                // Page switch: the body slides 12 px in from the right and fades (400 ms).
                child: Rise(
                  key: ValueKey(_page),
                  dy: 0,
                  fromScale: 1,
                  duration: const Duration(milliseconds: 400),
                  child: _SlideIn(child: _content()),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _content() {
    final s = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    switch (_page) {
      case _Page.video:
        return _Section(
          title: 'Video & display',
          subtitle: 'Applies to both sources.',
          rows: [
            _Row(
              title: 'When the signal is lost',
              desc:
                  'Keep the last frame dimmed (shows where the quad went down) or hide the video. Never shown as live either way. Takes effect the next time a source starts.',
              control: Segmented<bool>(
                options: const {true: 'Keep last frame', false: 'Hide video'},
                selected: s.keepLastFrame,
                onSelect: n.setKeepLastFrame,
              ),
            ),
            _Row(
              title: 'Show link readout on video',
              desc: 'Channel · frequency, signal on antennas A and B, fps and latency (analog / HDZero).',
              control: AppToggle(value: s.showReadout, onChanged: n.setShowReadout),
            ),
            _Row(
              title: 'Default layout with two sources',
              desc: 'Side by side shows both equally. PiP puts the main feed large with the other inset. ⇄ swaps them.',
              control: Segmented<LayoutMode>(
                options: const {
                  LayoutMode.sideBySide: 'Side by side',
                  LayoutMode.pip: 'PiP',
                  LayoutMode.single: 'Single',
                },
                selected: s.layout,
                onSelect: n.setLayout,
              ),
            ),
          ],
        );
      case _Page.dji:
        return _Section(
          title: 'DJI · Cosmostreamer',
          subtitle: 'Raw UDP H.264 from the Raspberry Pi.',
          rows: [
            _Row(
              title: 'Hardware decoding',
              desc:
                  'VideoToolbox decodes on the GPU and hands frames to the screen without copies. Turn off only to compare. Takes effect the next time DJI starts.',
              control: AppToggle(
                value: s.receiver.preferHardware,
                onChanged: (v) => n.setReceiver(s.receiver.copyWith(preferHardware: v)),
              ),
            ),
            const Padding(padding: EdgeInsets.only(top: 20), child: DjiReceiverFields()),
            _Note('Nobair never changes your network, firewall or Pi.'),
          ],
        );
      case _Page.sdr:
        final sdr = s.sdr;
        void set(SdrSettings x) => ref.read(sdrProvider.notifier).configure(x);
        return _Section(
          title: 'Video',
          subtitle: 'Settings that cost CPU or add latency say so.',
          rows: [
            _Row(
              title: 'Colour filter',
              cpu: true,
              desc: 'Fewer rainbow fringes on fine detail and OSD text. Uses more CPU. Takes effect on the next tune.',
              control: AppToggle(
                value: sdr.colourFilter,
                onChanged: (v) => set(sdr.copyWith(colourFilter: v)),
              ),
            ),
            _Row(
              title: 'Diversity',
              cpu: true,
              desc:
                  'Combine adds both antennas (A and B): the steadiest picture through fades, more CPU. Best receives on the better antenna alone: less CPU. One uses antenna A.',
              control: Segmented<Diversity>(
                options: const {Diversity.combine: 'Combine', Diversity.best: 'Best', Diversity.one: 'One'},
                selected: sdr.diversity,
                onSelect: (d) => set(sdr.copyWith(diversity: d)),
              ),
            ),
            _Row(
              title: 'HDZero format',
              desc:
                  'Auto identifies the format on the selected channel. Legacy 720p60, Nano 720, 540p90 and Narrow 540p60 can be forced if Auto guesses wrong.',
              control: Segmented<String>(
                options: hdzFormats,
                selected: sdr.hdzFormat,
                onSelect: (f) => set(sdr.copyWith(hdzFormat: f)),
              ),
            ),
            _Note('If the readout shows dropped frames, turn the More CPU options off first.'),
          ],
        );
      case _Page.about:
        return _Section(
          title: 'About',
          subtitle: 'Nobair · development build · GPL-2.0-or-later · github.com/tatangdev/nobair',
          rows: [
            _Note('Spectator display for group FPV flying. Never use it as the pilot\'s flight display.'),
            _Note(
              'Analog and HDZero reception is Kepyur by Gilang and contributors (github.com/gilankpam/kepyur), '
              'built on wifi-sdr (snokvist) and devourer (OpenIPC). Nobair builds it unmodified.',
            ),
            _Note(
              'DJI video comes from Cosmostreamer on your Raspberry Pi and is decoded with FFmpeg and Apple VideoToolbox. '
              'Also uses libusb, Flutter and Riverpod.',
            ),
            _Note(
              'Builds with the analog receiver are distributed under GPL-2.0. Full credits and licences: '
              'ACKNOWLEDGMENTS.md and docs/third-party-licenses.md in the repository.',
            ),
            _Note(
              'Developed with extensive AI assistance (Claude Code). Direction, hardware testing and releases are the '
              'project owner\'s responsibility.',
            ),
            _Note('Works fully offline. No accounts, no telemetry.'),
          ],
        );
    }
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.subtitle, required this.rows});
  final String title;
  final String subtitle;
  final List<Widget> rows;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(title, style: T.section),
      const SizedBox(height: 4),
      Text(subtitle, style: T.body.copyWith(color: C.text2)),
      const SizedBox(height: 8),
      for (final (i, r) in rows.indexed) Rise(dy: 10, delay: staggerFor(i), child: r),
    ],
  );
}

class _Row extends StatelessWidget {
  const _Row({required this.title, required this.desc, required this.control, this.cpu = false});
  final String title;
  final String desc;
  final Widget control;
  final bool cpu;
  @override
  Widget build(BuildContext context) {
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(title, style: T.bodyEm),
            if (cpu) ...[const SizedBox(width: 10), const CpuBadge()],
          ],
        ),
        const SizedBox(height: 6),
        Text(desc, style: T.body.copyWith(color: C.text2)),
      ],
    );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 18),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: C.border)),
      ),
      // Side by side when there is room; otherwise the control goes under
      // the description so neither is squeezed.
      child: LayoutBuilder(
        builder: (context, c) => c.maxWidth >= 760
            ? Row(
                children: [
                  Expanded(child: text),
                  const SizedBox(width: 24),
                  control,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  text,
                  const SizedBox(height: 12),
                  SingleChildScrollView(scrollDirection: Axis.horizontal, child: control),
                ],
              ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: Text(text, style: T.caption.copyWith(color: C.text3)),
  );
}

/// Horizontal part of the page-switch entrance (12 px from the right).
class _SlideIn extends StatelessWidget {
  const _SlideIn({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: reducedMotion(context) ? 0 : 12, end: 0),
    duration: md(context, const Duration(milliseconds: 400)),
    curve: Ease.out,
    builder: (_, dx, c) => Transform.translate(offset: Offset(dx, 0), child: c),
    child: child,
  );
}

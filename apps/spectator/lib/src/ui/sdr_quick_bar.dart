// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../sdr/channel_step.dart';
import '../sdr/channels.dart';
import '../sdr/sdr_models.dart';
import '../state/sdr_session.dart';
import '../state/ui_state.dart';
import 'motion.dart';
import 'theme.dart';
import 'widgets.dart';

/// What the bar shows; compared by value so the 4 Hz status polls rebuild it only when this changes.
class _QuickView {
  const _QuickView({required this.ready, required this.scanning, this.watch, this.pilots = const [], this.picked});
  final bool ready;
  final bool scanning;
  final WatchInfo? watch;
  final List<Pilot> pilots;
  final FpvChannel? picked;

  static _QuickView of(SdrView v) {
    final r = v.status.radio;
    return _QuickView(
      ready: v.running && v.status.phase == SdrPhase.ready,
      scanning: r?.scanning ?? false,
      watch: r?.watch,
      pilots: r?.pilots ?? const [],
      picked: v.picked,
    );
  }

  String? get _key => watch == null ? null : '${watch!.system.name}:${watch!.mhz}';

  @override
  bool operator ==(Object other) =>
      other is _QuickView &&
      other.ready == ready &&
      other.scanning == scanning &&
      other._key == _key &&
      other.picked?.name == picked?.name &&
      listEquals(other.pilots, pilots);
  @override
  int get hashCode => Object.hash(ready, scanning, _key, picked?.name, Object.hashAll(pilots));
}

/// Quick controls on the analog / HDZero tile, also in fullscreen: scan, previous / next channel, the channel
/// (opens the list) and the band. ‹ › step through what the last scan found, else through the current band;
/// the band button keeps the channel number (R8 → F8).
class SdrQuickBar extends ConsumerWidget {
  const SdrQuickBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(sdrProvider.select(_QuickView.of));
    if (!v.ready) return const SizedBox.shrink();
    final ctl = ref.read(sdrProvider.notifier);
    void go(ChannelPick? p) {
      if (p != null) ctl.watch(p.ref, channel: p.channel);
    }

    final w = v.watch;
    final canStep = !v.scanning && stepChannel(current: w, pilots: v.pilots, dir: 1, picked: v.picked) != null;
    final named = channelOf(w, picked: v.picked);
    final label = v.scanning
        ? 'Scanning…'
        : (w == null ? 'No channel' : (named == null ? channelLabel(w.mhz) : '${named.name} · ${w.mhz.round()} MHz'));
    final stepTip = v.pilots.isNotEmpty ? 'found channel' : 'channel in this band';
    return Container(
      key: const ValueKey('sdr-quick-bar'),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: C.overlay,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: C.borderStrong),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIconButton(
            key: const ValueKey('quick-scan'),
            icon: v.scanning ? Icons.stop_rounded : Icons.radar,
            tooltip: v.scanning ? 'Stop scan' : 'Scan',
            style: IconButtonStyle.overlay,
            onPressed: v.scanning ? ctl.stopScan : () => ctl.scan(ref.read(sdrProvider).scanScope),
          ),
          const SizedBox(width: 6),
          AppIconButton(
            key: const ValueKey('quick-prev'),
            icon: Icons.chevron_left,
            tooltip: 'Previous $stepTip',
            style: IconButtonStyle.overlay,
            onPressed: canStep ? () => go(stepChannel(current: w, pilots: v.pilots, dir: -1, picked: v.picked)) : null,
          ),
          GestureDetector(
            key: const ValueKey('quick-channel'),
            behavior: HitTestBehavior.opaque,
            onTap: () => ref.read(panelProvider.notifier).open(Panel.channels),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 128),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: T.monoStrong.copyWith(fontSize: 14),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
          AppIconButton(
            key: const ValueKey('quick-next'),
            icon: Icons.chevron_right,
            tooltip: 'Next $stepTip',
            style: IconButtonStyle.overlay,
            onPressed: canStep ? () => go(stepChannel(current: w, pilots: v.pilots, dir: 1, picked: v.picked)) : null,
          ),
          const SizedBox(width: 6),
          _BandButton(
            band: currentBand(w, picked: v.picked),
            onPressed: v.scanning ? null : () => go(nextBand(current: w, picked: v.picked)),
          ),
        ],
      ),
    );
  }
}

/// The current band's letter; a click moves to the next band (R → F → E → B → A).
class _BandButton extends StatefulWidget {
  const _BandButton({required this.band, required this.onPressed});
  final String band;
  final VoidCallback? onPressed;
  @override
  State<_BandButton> createState() => _BandButtonState();
}

class _BandButtonState extends State<_BandButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    // Styled like the overlay icon buttons next to it (AppIconButton), with a letter instead of an icon.
    return ExcludeFocus(
      child: Tooltip(
        message: 'Band (R → F → E → B → A)',
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: Pressable(
            scale: PressScale.icon,
            child: GestureDetector(
              key: const ValueKey('quick-band'),
              behavior: HitTestBehavior.opaque,
              onTap: widget.onPressed,
              child: AnimatedContainer(
                duration: md(context, Dur.colour),
                curve: Ease.colour,
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _hover && enabled ? const Color(0xCC000000) : C.overlay,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: C.borderStrong),
                ),
                child: Text(widget.band, style: T.monoStrong.copyWith(fontSize: 15, color: enabled ? C.text : C.text3)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

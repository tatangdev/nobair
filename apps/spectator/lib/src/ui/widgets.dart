// SPDX-License-Identifier: GPL-2.0-or-later
/// Building blocks matching the Figma components (SegmentItem, Button,
/// IconButton, SourceBadge, StatusPill, SystemBadge, SignalBars, CpuBadge,
/// Toggle). Buttons never take keyboard focus, so global shortcuts (Space,
/// F, C, ...) always reach the app.
library;

import 'package:flutter/material.dart';

import '../sdr/channels.dart';
import '../state/settings.dart';
import '../state/tiles.dart';
import 'theme.dart';

class Segmented<V> extends StatelessWidget {
  const Segmented({super.key, required this.options, required this.selected, required this.onSelect, this.icons});
  final Map<V, String> options;
  final V selected;
  final ValueChanged<V> onSelect;
  final Map<V, IconData>? icons;

  @override
  Widget build(BuildContext context) {
    return ExcludeFocus(
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: C.raised, borderRadius: BorderRadius.circular(R.track)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final e in options.entries)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1),
                child: _SegmentItem(
                  label: e.value,
                  icon: icons?[e.key],
                  selected: e.key == selected,
                  onTap: () => onSelect(e.key),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SegmentItem extends StatelessWidget {
  const _SegmentItem({required this.label, required this.selected, required this.onTap, this.icon});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? C.onAccent : C.text2;
    return Material(
      color: selected ? C.selected : Colors.transparent,
      borderRadius: BorderRadius.circular(R.segment),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.segment),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: 16, color: fg), const SizedBox(width: 6)],
              Text(label, style: T.label.copyWith(color: fg)),
            ],
          ),
        ),
      ),
    );
  }
}

enum ButtonKind { primary, secondary, danger }

class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = ButtonKind.secondary,
    this.icon,
    this.expand = false,
  });
  final String label;
  final VoidCallback? onPressed;
  final ButtonKind kind;
  final IconData? icon;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final (bg, fg, border) = switch (kind) {
      ButtonKind.primary => (C.accent, C.onAccent, Colors.transparent),
      ButtonKind.secondary => (C.raised, C.text, C.borderStrong),
      ButtonKind.danger => (Colors.transparent, C.error, C.error),
    };
    final child = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[Icon(icon, size: 16, color: fg), const SizedBox(width: 8)],
        Text(label, style: T.bodyEm.copyWith(color: fg)),
      ],
    );
    return ExcludeFocus(
      child: Opacity(
        opacity: onPressed == null ? 0.5 : 1,
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(R.button),
            side: BorderSide(color: border),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(R.button),
            onTap: onPressed,
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10), child: child),
          ),
        ),
      ),
    );
  }
}

enum IconButtonStyle { ghost, overlay, active }

class AppIconButton extends StatelessWidget {
  const AppIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    required this.tooltip,
    this.style = IconButtonStyle.ghost,
  });
  final IconData icon;
  final VoidCallback? onPressed;
  final String tooltip;
  final IconButtonStyle style;

  @override
  Widget build(BuildContext context) {
    final deco = switch (style) {
      IconButtonStyle.ghost => const BoxDecoration(),
      IconButtonStyle.active => BoxDecoration(color: C.borderStrong, borderRadius: BorderRadius.circular(8)),
      IconButtonStyle.overlay => BoxDecoration(
        color: C.overlay,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: C.borderStrong),
      ),
    };
    return ExcludeFocus(
      child: Tooltip(
        message: tooltip,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onPressed,
            child: Container(
              width: 36,
              height: 36,
              decoration: deco,
              child: Icon(icon, size: 20, color: C.text),
            ),
          ),
        ),
      ),
    );
  }
}

/// Black 60 % chip with a thin border: the recipe for every overlay on video.
class OverlayChip extends StatelessWidget {
  const OverlayChip({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: C.overlay,
      borderRadius: BorderRadius.circular(R.badge),
      border: Border.all(color: C.borderStrong),
    ),
    child: child,
  );
}

IconData sourceIcon(Source s) => s == Source.dji ? Icons.videocam_outlined : Icons.settings_input_antenna;

class SourceBadge extends StatelessWidget {
  const SourceBadge({super.key, required this.source, required this.label});
  final Source source;
  final String label;
  @override
  Widget build(BuildContext context) => OverlayChip(
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(sourceIcon(source), size: 16, color: C.text),
        const SizedBox(width: 6),
        Text(label, style: T.label),
      ],
    ),
  );
}

Color stateColor(TileState s) => switch (s) {
  TileState.live => C.live,
  TileState.waiting || TileState.receiving || TileState.scanning || TileState.opening || TileState.weak => C.warn,
  TileState.lost || TileState.error => C.error,
  TileState.off => C.off,
};

class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.state, this.detail});
  final TileState state;
  final String? detail;
  @override
  Widget build(BuildContext context) => OverlayChip(
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: stateColor(state), shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(state.pill, key: ValueKey('pill-${state.name}'), style: T.label),
        if (detail != null && detail!.isNotEmpty) ...[
          const SizedBox(width: 6),
          Text(detail!, style: T.mono.copyWith(color: C.text2)),
        ],
      ],
    ),
  );
}

class SystemBadge extends StatelessWidget {
  const SystemBadge({super.key, required this.label});
  final String label; // HDZero | NTSC | PAL | Analog
  @override
  Widget build(BuildContext context) {
    final hdz = label == 'HDZero';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: hdz ? C.hdzero : null,
        borderRadius: BorderRadius.circular(5),
        border: hdz ? null : Border.all(color: C.text2, width: 1.5),
      ),
      child: Text(label, style: T.monoBadge.copyWith(color: hdz ? C.canvas : C.text)),
    );
  }
}

String systemLabel(VideoSystem s, [String? std]) =>
    s == VideoSystem.hdzero ? 'HDZero' : (std == null || std.isEmpty || std == '?' ? 'Analog' : std);

class SignalBars extends StatelessWidget {
  const SignalBars({super.key, required this.level});
  final int level; // 0..4
  @override
  Widget build(BuildContext context) {
    final c = level <= 1
        ? C.error
        : level == 2
        ? C.warn
        : C.text;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (var i = 1; i <= 4; i++)
          Container(
            margin: const EdgeInsets.only(left: 3),
            width: 5,
            height: 4.0 + i * 4,
            decoration: BoxDecoration(color: i <= level ? c : C.borderStrong, borderRadius: BorderRadius.circular(1.5)),
          ),
      ],
    );
  }
}

class CpuBadge extends StatelessWidget {
  const CpuBadge({super.key});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: C.warn, width: 1.5),
    ),
    child: Text('More CPU', style: T.monoBadge.copyWith(color: C.warn)),
  );
}

class AppToggle extends StatelessWidget {
  const AppToggle({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => ExcludeFocus(
    child: GestureDetector(
      onTap: () => onChanged(!value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 52,
        height: 30,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: value ? C.accent : C.borderStrong, borderRadius: BorderRadius.circular(15)),
        alignment: value ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(color: value ? C.onAccent : C.text2, shape: BoxShape.circle),
        ),
      ),
    ),
  );
}

/// Raised card with a 1 px border (cards, cells, inputs).
class RaisedCard extends StatelessWidget {
  const RaisedCard({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.selected = false});
  final Widget child;
  final EdgeInsets padding;
  final bool selected;
  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: C.raised,
      borderRadius: BorderRadius.circular(R.card),
      border: Border.all(color: selected ? C.accent : C.border, width: selected ? 2 : 1),
    ),
    child: child,
  );
}

/// Panel header: title, optional mono detail, trailing actions.
class PanelHeader extends StatelessWidget {
  const PanelHeader({super.key, required this.title, this.detail, this.subtitle, this.actions = const []});
  final String title;
  final String? detail;
  final String? subtitle;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(title, style: T.section),
                  if (detail != null) ...[
                    const SizedBox(width: 10),
                    Text(detail!, style: T.monoValue.copyWith(color: C.text2)),
                  ],
                ],
              ),
              if (subtitle != null) ...[const SizedBox(height: 2), Text(subtitle!, style: T.caption)],
            ],
          ),
        ),
        ...actions,
      ],
    ),
  );
}

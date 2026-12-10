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
import 'motion.dart';
import 'theme.dart';

/// Segmented control: one light thumb glides under the picked option
/// (450 ms ease-out); options press to .96; label colours fade (200 ms).
class Segmented<V> extends StatefulWidget {
  const Segmented({super.key, required this.options, required this.selected, required this.onSelect, this.icons});
  final Map<V, String> options;
  final V selected;
  final ValueChanged<V> onSelect;
  final Map<V, IconData>? icons;

  @override
  State<Segmented<V>> createState() => _SegmentedState<V>();
}

class _SegmentedState<V> extends State<Segmented<V>> {
  final _trackKey = GlobalKey();
  final Map<V, GlobalKey> _keys = {};
  Rect? _thumb;

  GlobalKey _key(V v) => _keys.putIfAbsent(v, GlobalKey.new);

  void _measure() {
    if (!mounted) return;
    final track = _trackKey.currentContext?.findRenderObject() as RenderBox?;
    final item = _key(widget.selected).currentContext?.findRenderObject() as RenderBox?;
    if (track == null || item == null || !track.hasSize || !item.hasSize) return;
    final r = item.localToGlobal(Offset.zero, ancestor: track) & item.size;
    if (r != _thumb) setState(() => _thumb = r);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    return ExcludeFocus(
      child: Container(
        key: _trackKey,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: C.raised, borderRadius: BorderRadius.circular(R.track)),
        child: Stack(
          children: [
            if (_thumb != null)
              AnimatedPositioned(
                left: _thumb!.left - 3,
                top: _thumb!.top - 3,
                width: _thumb!.width,
                height: _thumb!.height,
                duration: md(context, Dur.release),
                curve: Ease.out,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: C.selected, borderRadius: BorderRadius.circular(R.segment)),
                ),
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final e in widget.options.entries)
                  Padding(
                    key: _key(e.key),
                    padding: const EdgeInsets.symmetric(horizontal: 1),
                    child: _SegmentItem(
                      label: e.value,
                      icon: widget.icons?[e.key],
                      selected: e.key == widget.selected,
                      onTap: () => widget.onSelect(e.key),
                    ),
                  ),
              ],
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
    final d = md(context, Dur.colour);
    return Pressable(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  TweenAnimationBuilder<Color?>(
                    tween: ColorTween(end: fg),
                    duration: d,
                    curve: Ease.colour,
                    builder: (_, c, _) => Icon(icon, size: 16, color: c),
                  ),
                  const SizedBox(width: 6),
                ],
                AnimatedDefaultTextStyle(
                  duration: d,
                  curve: Ease.colour,
                  style: T.label.copyWith(color: fg),
                  child: Text(label),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum ButtonKind { primary, secondary, danger }

class AppButton extends StatefulWidget {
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
  State<AppButton> createState() => _AppButtonState();
}

/// Hover colour fades (200 ms ease); press .96 in 120 ms, back in 450 ms.
class _AppButtonState extends State<AppButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final h = _hover && enabled;
    final (bg, fg, border) = switch (widget.kind) {
      ButtonKind.primary => (h ? const Color(0xFF8AD8FF) : C.accent, C.onAccent, Colors.transparent),
      ButtonKind.secondary => (h ? C.borderStrong : C.raised, C.text, C.borderStrong),
      ButtonKind.danger => (h ? C.error.withValues(alpha: .12) : Colors.transparent, C.error, C.error),
    };
    final child = Row(
      mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (widget.icon != null) ...[Icon(widget.icon, size: 16, color: fg), const SizedBox(width: 8)],
        Flexible(
          child: Text(
            widget.label,
            style: T.bodyEm.copyWith(color: fg),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
    return ExcludeFocus(
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Pressable(
          enabled: enabled,
          child: GestureDetector(
            onTap: widget.onPressed,
            child: AnimatedOpacity(
              opacity: enabled ? 1 : 0.5,
              duration: md(context, Dur.colour),
              child: AnimatedContainer(
                duration: md(context, Dur.colour),
                curve: Ease.colour,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(R.button),
                  border: Border.all(color: border),
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum IconButtonStyle { ghost, overlay, active }

class AppIconButton extends StatefulWidget {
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
  State<AppIconButton> createState() => _AppIconButtonState();
}

/// Hover fill fades (200 ms); small icon buttons press to .92.
class _AppIconButtonState extends State<AppIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final Color fill = switch (widget.style) {
      IconButtonStyle.active => C.borderStrong,
      IconButtonStyle.overlay => _hover ? const Color(0xCC000000) : C.overlay,
      IconButtonStyle.ghost => _hover ? C.raised : const Color(0x001C1F24),
    };
    return ExcludeFocus(
      child: Tooltip(
        message: widget.tooltip,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: Pressable(
            scale: PressScale.icon,
            child: GestureDetector(
              onTap: widget.onPressed,
              child: AnimatedContainer(
                duration: md(context, Dur.colour),
                curve: Ease.colour,
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(8),
                  border: widget.style == IconButtonStyle.overlay ? Border.all(color: C.borderStrong) : null,
                ),
                child: Icon(widget.icon, size: 20, color: C.text),
              ),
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
        Flexible(
          child: Text(label, style: T.label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    ),
  );
}

Color stateColor(TileState s) => switch (s) {
  TileState.live => C.live,
  TileState.tuning => C.text2,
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
          Text(detail!, style: T.label.copyWith(color: C.text2)),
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

/// Track fades to the accent (250 ms ease); the thumb slides on the spring
/// curve (400 ms) with a small overshoot.
class AppToggle extends StatelessWidget {
  const AppToggle({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => ExcludeFocus(
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Pressable(
        child: GestureDetector(
          onTap: () => onChanged(!value),
          child: AnimatedContainer(
            duration: md(context, const Duration(milliseconds: 250)),
            curve: Ease.colour,
            width: 52,
            height: 30,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: value ? C.accent : C.borderStrong,
              borderRadius: BorderRadius.circular(15),
            ),
            child: AnimatedAlign(
              duration: md(context, const Duration(milliseconds: 400)),
              curve: Ease.spring,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: AnimatedContainer(
                duration: md(context, const Duration(milliseconds: 250)),
                width: 24,
                height: 24,
                decoration: BoxDecoration(color: value ? C.onAccent : C.text2, shape: BoxShape.circle),
              ),
            ),
          ),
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
                  Flexible(
                    child: Text(title, style: T.section, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  if (detail != null) ...[
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        detail!,
                        style: T.monoValue.copyWith(color: C.text2),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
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

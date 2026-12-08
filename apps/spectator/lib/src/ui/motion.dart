// SPDX-License-Identifier: GPL-2.0-or-later
/// Motion system (from the local "Interactions Guide": three curves, a few
/// durations, press scales). Rules:
///  - press is instant, release is soft;
///  - arrive calmly (ease-out / spring), leave quickly (ease-in);
///  - colour, borders and opacity use plain `ease` and never bounce;
///  - lists stagger (35 ms, capped at 8 items);
///  - one highlight glides between rows;
///  - Reduce Motion makes every change instant and leaves nothing invisible.
library;

import 'dart:math' as math;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';

abstract final class Ease {
  /// Default for anything that moves: fast start, long soft landing.
  static const out = Cubic(.32, .72, 0, 1);

  /// Small overshoot for things that land on purpose (toggles, chips).
  static const spring = Cubic(.34, 1.36, .64, 1);

  /// Exits only.
  static const inn = Cubic(.4, 0, 1, 1);

  /// Colour, background, border and opacity. Never on movement.
  static const colour = Curves.ease;
}

abstract final class Dur {
  static const press = Duration(milliseconds: 120);
  static const colour = Duration(milliseconds: 200);
  static const exit = Duration(milliseconds: 220);
  static const release = Duration(milliseconds: 450);
  static const enter = Duration(milliseconds: 500);
  static const open = Duration(milliseconds: 550);
  static const sheet = Duration(milliseconds: 450);
  static const move = Duration(milliseconds: 620);
  static const glide = Duration(milliseconds: 380);
  static const stagger = Duration(milliseconds: 35);
  static const staggerCap = 8;
}

abstract final class PressScale {
  static const button = .96;
  static const card = .98;
  static const row = .985;
  static const icon = .92;
  static const cell = .9;
}

/// True when the user asked macOS to reduce motion.
bool reducedMotion(BuildContext context) {
  final mq = MediaQuery.maybeOf(context);
  return (mq?.disableAnimations ?? false) || PlatformDispatcher.instance.accessibilityFeatures.reduceMotion;
}

/// [d], or zero under Reduce Motion.
Duration md(BuildContext context, Duration d) => reducedMotion(context) ? Duration.zero : d;

/// Stagger delay for item [i] (capped so long lists never drag).
Duration staggerFor(int i) => Dur.stagger * (i < Dur.staggerCap ? i : Dur.staggerCap);

/// Press feedback: shrinks to [scale] in 120 ms on pointer down and springs
/// back in 450 ms (ease-out) on release. Purely visual; taps are handled by
/// the child.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.scale = PressScale.button, this.enabled = true});
  final Widget child;
  final double scale;
  final bool enabled;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final down = _down && widget.enabled;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: down ? widget.scale : 1,
        duration: md(context, down ? Dur.press : Dur.release),
        curve: down ? Curves.linear : Ease.out,
        child: widget.child,
      ),
    );
  }
}

/// Entrance: rises [dy] px from [fromScale] and fades in after [delay]
/// (550 ms ease-out). Plays once per [key]; give it a key that changes only
/// when the content set changes (new scan results, new page).
class Rise extends StatefulWidget {
  const Rise({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.dy = 14,
    this.fromScale = .98,
    this.duration = const Duration(milliseconds: 550),
  });
  final Widget child;
  final Duration delay;
  final double dy;
  final double fromScale;
  final Duration duration;

  @override
  State<Rise> createState() => _RiseState();
}

class _RiseState extends State<Rise> with SingleTickerProviderStateMixin {
  // The stagger delay is part of the animation (an Interval), not a Timer,
  // so nothing outlives the widget.
  late final int _delayMs = widget.delay.inMilliseconds;
  late final int _totalMs = _delayMs + widget.duration.inMilliseconds;
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _totalMs),
  );
  late final double _start = _totalMs == 0 ? 0 : _delayMs / _totalMs;
  late final Animation<double> _t = CurvedAnimation(
    parent: _c,
    curve: Interval(_start, 1, curve: Ease.out),
  );
  late final Animation<double> _fade = CurvedAnimation(
    parent: _c,
    curve: Interval(_start, _start + (1 - _start) * .45, curve: Ease.colour),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.isAnimating || _c.isCompleted) return;
    if (reducedMotion(context)) {
      _c.value = 1;
    } else {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, child) => Opacity(
      opacity: _fade.value,
      child: Transform.translate(
        offset: Offset(0, widget.dy * (1 - _t.value)),
        child: Transform.scale(scale: widget.fromScale + (1 - widget.fromScale) * _t.value, child: child),
      ),
    ),
    child: widget.child,
  );
}

enum PanelMotion { slideFromRight, sheet }

/// Keeps a panel mounted until its exit has finished ("keep things mounted
/// until they have left"). Slide-in panels: 550 ms ease-out in from the
/// right, 320 ms ease-in out. Sheets: rise 24 px + fade in 450 ms, drop 16 px
/// + fade out 220 ms.
class PanelPresence extends StatefulWidget {
  const PanelPresence({super.key, required this.open, required this.child, this.motion = PanelMotion.slideFromRight});
  final bool open;
  final Widget child;
  final PanelMotion motion;

  @override
  State<PanelPresence> createState() => _PanelPresenceState();
}

class _PanelPresenceState extends State<PanelPresence> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, value: widget.open ? 1 : 0);
  // CurvedAnimation only switches curves when a run completes, so reopening
  // a panel that is still closing continues smoothly instead of jumping.
  late final CurvedAnimation _t = CurvedAnimation(parent: _c, curve: Ease.out, reverseCurve: Ease.inn.flipped);
  Widget? _last;

  @override
  void didUpdateWidget(covariant PanelPresence old) {
    super.didUpdateWidget(old);
    if (widget.open == old.open) return;
    final slide = widget.motion == PanelMotion.slideFromRight;
    if (reducedMotion(context)) {
      _c.value = widget.open ? 1 : 0;
    } else if (widget.open) {
      _c.duration = slide ? Dur.open : Dur.sheet;
      _c.forward();
    } else {
      _c.reverseDuration = slide ? const Duration(milliseconds: 320) : Dur.exit;
      _c.reverse();
    }
  }

  @override
  void dispose() {
    _t.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.open) _last = widget.child;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        if (_c.value == 0 && !widget.open) return const SizedBox.shrink();
        final t = _t.value;
        final child = IgnorePointer(ignoring: !widget.open, child: _last ?? widget.child);
        if (widget.motion == PanelMotion.slideFromRight) {
          return FractionalTranslation(translation: Offset(1 - t, 0), child: child);
        }
        final dy = 24 * (1 - t);
        return Opacity(
          opacity: Ease.colour.transform(_c.value),
          child: Transform.translate(offset: Offset(0, dy), child: child),
        );
      },
    );
  }
}

/// Backdrop behind a panel: fades in 250 ms, out 220 ms.
class FadeScrim extends StatelessWidget {
  const FadeScrim({super.key, required this.visible, required this.onTap});
  final bool visible;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !visible,
    child: AnimatedOpacity(
      opacity: visible ? 1 : 0,
      duration: md(context, visible ? const Duration(milliseconds: 250) : Dur.exit),
      curve: Ease.colour,
      child: GestureDetector(
        onTap: onTap,
        child: const ColoredBox(color: Color(0x73000000)),
      ),
    ),
  );
}

/// One horizontal shake (validation errors), 400 ms. Replays when [trigger]
/// changes to a non-null value.
class Shake extends StatefulWidget {
  const Shake({super.key, required this.trigger, required this.child});
  final Object? trigger;
  final Widget child;
  @override
  State<Shake> createState() => _ShakeState();
}

class _ShakeState extends State<Shake> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 400));

  @override
  void didUpdateWidget(covariant Shake old) {
    super.didUpdateWidget(old);
    if (widget.trigger != null && widget.trigger != old.trigger && !reducedMotion(context)) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, child) {
      final v = _c.value;
      final dx = v == 0 || v == 1 ? 0.0 : 6 * (1 - v) * math.sin(v * math.pi * 6);
      return Transform.translate(offset: Offset(dx, 0), child: child);
    },
    child: widget.child,
  );
}

/// A column whose rows share one highlight pill that glides to the hovered
/// row (or, without hover, to [selected]) in 380 ms ease-out. Its first
/// appearance fades in place (200 ms). Rows never paint their own hover.
class GlideList extends StatefulWidget {
  const GlideList({super.key, required this.children, this.selected, this.color, this.radius = 8});
  final List<Widget> children;
  final int? selected;
  final Color? color;
  final double radius;

  @override
  State<GlideList> createState() => _GlideListState();
}

class _GlideListState extends State<GlideList> {
  Key _idOf(int i) => widget.children[i].key ?? ValueKey<int>(i);

  final _stack = GlobalKey();
  // One measuring key per child identity (the child's own key), so rows
  // keep their state when others are inserted above them.
  final Map<Key, GlobalKey> _keys = {};
  Key? _hover;
  Rect? _rect;
  bool _wasVisible = false;

  void _measure() {
    if (!mounted) return;
    final sel = widget.selected;
    final id = _hover ?? (sel != null && sel < widget.children.length ? _idOf(sel) : null);
    Rect? r;
    if (id != null && _keys[id] != null) {
      final stack = _stack.currentContext?.findRenderObject() as RenderBox?;
      final row = _keys[id]!.currentContext?.findRenderObject() as RenderBox?;
      if (stack != null && row != null && stack.hasSize && row.hasSize) {
        r = row.localToGlobal(Offset.zero, ancestor: stack) & row.size;
      }
    }
    if (r != _rect) setState(() => _rect = r);
  }

  @override
  Widget build(BuildContext context) {
    final ids = [for (var i = 0; i < widget.children.length; i++) _idOf(i)];
    _keys.removeWhere((k, _) => !ids.contains(k));
    for (final id in ids) {
      _keys.putIfAbsent(id, GlobalKey.new);
    }
    if (_hover != null && !ids.contains(_hover)) _hover = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    final visible = _rect != null;
    final glide = visible && _wasVisible;
    _wasVisible = visible;
    return MouseRegion(
      onExit: (_) => setState(() => _hover = null),
      child: Stack(
        key: _stack,
        children: [
          if (_rect != null)
            AnimatedPositioned.fromRect(
              rect: _rect!,
              duration: md(context, glide ? Dur.glide : Duration.zero),
              curve: Ease.out,
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: md(context, Dur.colour),
                builder: (_, o, _) => Opacity(
                  opacity: o,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: widget.color ?? const Color(0x14FFFFFF),
                      borderRadius: BorderRadius.circular(widget.radius),
                    ),
                  ),
                ),
              ),
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, id) in ids.indexed)
                MouseRegion(
                  key: id,
                  onEnter: (_) => setState(() => _hover = id),
                  child: KeyedSubtree(key: _keys[id], child: widget.children[i]),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

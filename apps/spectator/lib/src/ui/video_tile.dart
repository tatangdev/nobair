// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/settings.dart';
import '../state/tiles.dart';
import '../state/video.dart';
import 'motion.dart';
import 'theme.dart';
import 'widgets.dart';

/// One source's video tile: the live texture at the stream's aspect ratio
/// on black, the source badge and status pill, hover controls, a centre
/// message whenever the picture is not live, and the DJI stream info (link details are in Diagnostics). A kept
/// last frame is dimmed and labelled, never shown as live.
class VideoTile extends ConsumerStatefulWidget {
  const VideoTile({
    super.key,
    required this.view,
    this.compact = false,
    this.onStart,
    this.onSwap,
    this.swapTooltip = 'Swap feeds (X)',
    this.onFullScreen,
    this.onDiagnostics,
    this.diagnostics,
    this.chromeVisible = true,
    this.bare = false,
    this.controls,
    this.headerAction,
    this.headerActionAlways = false,
  });
  final TileView view;

  /// PiP inset / small preview: no controls or info.
  final bool compact;
  final VoidCallback? onStart;
  final VoidCallback? onSwap;
  final String swapTooltip;

  /// Show this feed alone, fullscreen (or, when [bare], back to the layout).
  final VoidCallback? onFullScreen;
  final VoidCallback? onDiagnostics;
  final Widget? diagnostics;

  /// False while the app's controls are auto-hidden: the hover buttons hide too.
  final bool chromeVisible;

  /// Fullscreen alone: no rounded corners and no neutral border (a lost or weak signal still shows its colour).
  final bool bare;

  /// Feed controls at the bottom (the analog quick bar); shown with the hover buttons.
  final Widget? controls;

  /// The source's own start / stop control, next to its status. Always shown when [headerActionAlways] (the
  /// source is off); otherwise with the hover buttons, so it never sits on live video.
  final Widget? headerAction;
  final bool headerActionAlways;

  @override
  ConsumerState<VideoTile> createState() => _VideoTileState();
}

class _VideoTileState extends ConsumerState<VideoTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final v = widget.view;
    final textureId = ref.watch(videoTextureIdProvider(v.source)).value;
    final lost = v.state == TileState.lost;
    final weak = v.state == TileState.weak;
    final border = lost
        ? Border.all(color: C.error.withValues(alpha: 0.8), width: 2)
        : weak
        ? Border.all(color: C.warn.withValues(alpha: 0.9), width: 2)
        : widget.bare
        ? Border.all(color: Colors.transparent, width: 0)
        : Border.all(color: C.border);
    final aspect = v.aspect ?? (v.source == Source.sdr ? 4 / 3 : 16 / 9);

    return LayoutBuilder(
      builder: (context, box) {
        // Small tiles (narrow window, PiP inset) get the short message form.
        final room = box.maxWidth - (!widget.compact && widget.diagnostics != null ? 328 : 0);
        final small = widget.compact || room < 560 || box.maxHeight < 320;
        return _tile(context, v, textureId, border, aspect, weak, small);
      },
    );
  }

  Widget _tile(BuildContext context, TileView v, int? textureId, Border border, double aspect, bool weak, bool small) {
    // The bottom-left info chip sits above the feed controls while they show (a narrow tile would overlap them).
    final controlsShown = !widget.compact && widget.controls != null && _hover && widget.chromeVisible;
    final lift = controlsShown ? 70.0 : 14.0;
    final showsMessage = v.title != null && !(v.state == TileState.live || weak);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        key: ValueKey('tile-${v.source.name}'),
        duration: md(context, Dur.colour),
        curve: Ease.colour,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: C.canvas,
          borderRadius: BorderRadius.circular(widget.bare ? 0 : R.card),
          border: border,
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (v.showVideo && textureId != null)
              Center(
                child: AspectRatio(
                  aspectRatio: aspect,
                  child: AnimatedOpacity(
                    opacity: v.dimVideo ? 0.35 : 1,
                    duration: md(context, Dur.colour),
                    curve: Ease.colour,
                    child: Texture(
                      key: ValueKey('texture-${v.source.name}'),
                      textureId: textureId,
                      filterQuality: FilterQuality.medium,
                    ),
                  ),
                ),
              ),
            IgnorePointer(
              child: AnimatedOpacity(
                opacity: weak ? 1 : 0,
                duration: md(context, weak ? const Duration(milliseconds: 250) : Dur.exit),
                curve: Ease.colour,
                child: const CustomPaint(painter: _HazardStripes(), size: Size.infinite),
              ),
            ),
            Positioned.fill(
              // keep the message clear of an open diagnostics panel
              right: !widget.compact && widget.diagnostics != null ? 328 : 0,
              child: Center(
                child: AnimatedSwitcher(
                  duration: md(context, Dur.enter),
                  reverseDuration: md(context, Dur.exit),
                  switchInCurve: Ease.out,
                  switchOutCurve: Ease.inn,
                  transitionBuilder: (child, a) => FadeTransition(
                    opacity: a,
                    child: SlideTransition(
                      position: Tween(begin: const Offset(0, .04), end: Offset.zero).animate(a),
                      child: child,
                    ),
                  ),
                  child: showsMessage
                      ? KeyedSubtree(
                          key: ValueKey('msg-${v.state.name}-${v.title}'),
                          child: _Message(view: v, compact: widget.compact, small: small, onStart: widget.onStart),
                        )
                      : const SizedBox.shrink(key: ValueKey('msg-none')),
                ),
              ),
            ),
            Positioned(
              left: 14,
              top: 14,
              right: 140,
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SourceBadge(source: v.source, label: v.badge),
                  // The state once: the pill where no centre message says it (live, weak), or on a small inset.
                  if (widget.compact || !showsMessage) StatusPill(state: v.state, detail: v.pillDetail),
                  if (!widget.compact && widget.headerAction != null)
                    Builder(
                      builder: (context) {
                        final on = widget.headerActionAlways || (_hover && widget.chromeVisible);
                        return IgnorePointer(
                          ignoring: !on,
                          child: AnimatedOpacity(
                            opacity: on ? 1 : 0,
                            duration: md(context, on ? Dur.colour : Dur.exit),
                            curve: Ease.colour,
                            child: TileControls(child: widget.headerAction!),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
            if (!widget.compact)
              Positioned(
                right: 14,
                top: 14,
                // hidden buttons must not take clicks either
                child: IgnorePointer(
                  ignoring: !(_hover && widget.chromeVisible),
                  child: AnimatedOpacity(
                    opacity: _hover && widget.chromeVisible ? 1 : 0,
                    duration: md(context, _hover ? Dur.colour : Dur.exit),
                    curve: Ease.colour,
                    child: TileControls(
                      child: Row(
                        children: [
                          if (widget.onDiagnostics != null)
                            AppIconButton(
                              icon: Icons.monitor_heart_outlined,
                              tooltip: 'Diagnostics for this feed',
                              style: IconButtonStyle.overlay,
                              onPressed: widget.onDiagnostics,
                            ),
                          if (widget.onSwap != null) ...[
                            const SizedBox(width: 6),
                            AppIconButton(
                              icon: Icons.swap_horiz,
                              tooltip: widget.swapTooltip,
                              style: IconButtonStyle.overlay,
                              onPressed: widget.onSwap,
                            ),
                          ],
                          if (widget.onFullScreen != null) ...[
                            const SizedBox(width: 6),
                            AppIconButton(
                              key: ValueKey('fullscreen-${v.source.name}'),
                              icon: widget.bare ? Icons.fullscreen_exit : Icons.fullscreen,
                              tooltip: widget.bare ? 'Exit fullscreen (Esc)' : 'Fullscreen',
                              style: IconButtonStyle.overlay,
                              onPressed: widget.onFullScreen,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (!widget.compact && widget.diagnostics != null)
              // never taller than the tile: scrolls instead of being cut off; ends above the feed controls so the
              // bar can stay centred on the tile
              Positioned(
                right: 14,
                top: 60,
                bottom: widget.controls != null ? 76 : 14,
                child: Align(
                  alignment: Alignment.topRight,
                  child: TileControls(child: SingleChildScrollView(child: widget.diagnostics!)),
                ),
              ),
            if (!widget.compact && v.info != null && v.state == TileState.live)
              AnimatedPositioned(
                duration: md(context, Dur.colour),
                curve: Ease.colour,
                left: 14,
                bottom: lift,
                child: OverlayChip(child: Text(v.info!, style: T.monoValue)),
              ),
            // Last, so nothing covers it (the info chip above moves up out of its way while it shows).
            if (!widget.compact && widget.controls != null)
              Positioned(
                left: 14,
                right: 14,
                bottom: 14,
                child: Center(
                  child: IgnorePointer(
                    ignoring: !(_hover && widget.chromeVisible),
                    child: AnimatedOpacity(
                      opacity: _hover && widget.chromeVisible ? 1 : 0,
                      duration: md(context, _hover ? Dur.colour : Dur.exit),
                      curve: Ease.colour,
                      child: TileControls(child: widget.controls!),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Marks a tile's own controls: a pointer that goes down on one is a click on that control, not on the video,
/// so two quick clicks on › (or the switch) never count as a double-click that opens fullscreen. The tile's
/// double-click listener sits above these and sees the same pointer after them.
class TileControls extends StatelessWidget {
  const TileControls({super.key, required this.child});
  final Widget child;

  static int? _pointer;

  /// [e] went down on a tile control.
  static bool claimed(PointerDownEvent e) => e.pointer == _pointer;

  @override
  Widget build(BuildContext context) =>
      Listener(behavior: HitTestBehavior.translucent, onPointerDown: (e) => _pointer = e.pointer, child: child);
}

class _Message extends StatelessWidget {
  const _Message({required this.view, required this.compact, required this.small, this.onStart});
  final TileView view;
  final bool compact;
  final bool small;
  final VoidCallback? onStart;

  @override
  Widget build(BuildContext context) {
    final v = view;
    final (icon, color) = switch (v.state) {
      TileState.lost => (Icons.signal_wifi_off, C.error),
      TileState.error => (Icons.error_outline, C.error),
      TileState.off => (Icons.circle_outlined, C.text2), // (not shown: an off card has no icon)
      TileState.scanning => (Icons.radar, C.warn),
      TileState.opening => (Icons.usb, C.warn),
      _ => (v.source == Source.dji ? Icons.videocam_outlined : Icons.settings_input_antenna, C.warn),
    };
    final titleStyle = small ? T.section : T.overlay;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, small ? 64 : 20, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (v.state != TileState.off) ...[
            Icon(icon, size: small ? 24 : 40, color: color),
            const SizedBox(height: 10),
          ],
          Text(
            v.title!,
            key: ValueKey('tile-title-${v.source.name}'),
            textAlign: TextAlign.center,
            style: titleStyle.copyWith(
              color: v.state == TileState.lost || v.state == TileState.error ? C.error : C.text,
            ),
          ),
          if (!compact && v.message != null) ...[
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Text(
                v.message!,
                textAlign: TextAlign.center,
                style: T.body.copyWith(color: C.text2),
              ),
            ),
          ],
          // Only to try again after an error: an off card starts from its own control in the header.
          if (!compact && v.startable && v.state == TileState.error && onStart != null) ...[
            const SizedBox(height: 14),
            TileControls(
              child: AppButton(
                label: 'Try again',
                icon: Icons.refresh_rounded,
                kind: ButtonKind.primary,
                onPressed: onStart,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Amber hazard stripes along the tile edges while the signal fades.
class _HazardStripes extends CustomPainter {
  const _HazardStripes();
  @override
  void paint(Canvas canvas, Size size) {
    const w = 12.0, step = 16.0;
    final p = Paint()..color = C.warn.withValues(alpha: 0.9);
    void band(Rect r, bool vertical) {
      canvas.save();
      canvas.clipRect(r);
      final len = vertical ? r.height : r.width;
      for (double t = -step; t < len + step; t += step) {
        final path = Path();
        if (vertical) {
          path.moveTo(r.left, r.top + t);
          path.lineTo(r.right, r.top + t - w / 2);
          path.lineTo(r.right, r.top + t + w / 2 - w / 2 + step / 2);
          path.lineTo(r.left, r.top + t + step / 2);
        } else {
          path.moveTo(r.left + t, r.bottom);
          path.lineTo(r.left + t + step / 2, r.top);
          path.lineTo(r.left + t + step, r.top);
          path.lineTo(r.left + t + step / 2, r.bottom);
        }
        path.close();
        canvas.drawPath(path, p);
      }
      canvas.restore();
    }

    band(Rect.fromLTWH(0, 0, w, size.height), true);
    band(Rect.fromLTWH(size.width - w, 0, w, size.height), true);
    band(Rect.fromLTWH(0, 0, size.width, 8), false);
    band(Rect.fromLTWH(0, size.height - 8, size.width, 8), false);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

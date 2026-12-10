// SPDX-License-Identifier: GPL-2.0-or-later
import 'dart:async';

import 'package:flutter/gestures.dart' show kDoubleTapSlop, kDoubleTapTimeout, kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/sdr_session.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../state/tiles.dart';
import '../state/ui_state.dart';
import '../state/video.dart';
import 'channels_panel.dart';
import 'diagnostics_panel.dart';
import 'motion.dart';
import 'sdr_quick_bar.dart';
import 'settings_sheet.dart';
import 'theme.dart';
import 'toolbar.dart';
import 'tune_sheet.dart';
import 'video_tile.dart';
import 'widgets.dart';

/// Development aids, off unless passed with --dart-define:
///   FPV_AUTOSTART=true      start the DJI receiver at launch
///   FPV_AUTOSTART_SDR=true  start the analog / HDZero receiver at launch
///   FPV_STATUS_LOG=true     print both sources' status once per second
const _autoStart = bool.fromEnvironment('FPV_AUTOSTART');
const _autoStartSdr = bool.fromEnvironment('FPV_AUTOSTART_SDR');
const _statusLog = bool.fromEnvironment('FPV_STATUS_LOG');

/// Video first. Both cards are always laid out in the chosen layout (Single / Side by side / PiP), each with
/// its own start control. The toolbar fades after 3 s idle while live. Shortcuts:
/// Space start/stop main source · 1/2/3 layouts · X swap · C channels ·
/// D or S diagnostics · F main feed fullscreen (alone, edge to edge; F or Esc returns) · double-click a tile:
/// that feed fullscreen · Esc close panel / leave fullscreen ·
/// ⌘, settings.
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});
  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  static const _hideAfter = Duration(seconds: 3);
  bool _controlsVisible = true;
  Timer? _hideTimer, _logTimer;

  /// Focus mode put the window into fullscreen (it was windowed), so leaving focus takes it out again.
  bool _focusMadeFullScreen = false;

  void _enterFocus(Source? x) {
    if (x == null || !_running(x)) return;
    ref.read(panelProvider.notifier).close();
    ref.read(focusProvider.notifier).focus(x);
    if (!ref.read(fullScreenProvider)) {
      _focusMadeFullScreen = true;
      ref.read(videoChannelProvider).toggleFullScreen();
    }
  }

  void _exitFocus() {
    ref.read(focusProvider.notifier).clear();
    if (_focusMadeFullScreen) {
      _focusMadeFullScreen = false;
      if (ref.read(fullScreenProvider)) ref.read(videoChannelProvider).toggleFullScreen();
    }
  }

  bool _running(Source x) => x == Source.dji ? ref.read(sessionProvider).running : ref.read(sdrProvider).running;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_autoStart) ref.read(sessionProvider.notifier).start();
      if (_autoStartSdr) ref.read(sdrProvider.notifier).start();
    });
    if (_statusLog) {
      _logTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        final d = ref.read(sessionProvider), s = ref.read(sdrProvider).status;
        final w = s.radio?.watch;
        debugPrint(
          '[status] dji=${d.state.name} res=${d.status.width}x${d.status.height} hw=${d.status.hardwareDecoding} '
          'dfps=${d.status.decodedFps?.toStringAsFixed(1)} rfps=${d.status.renderedFps?.toStringAsFixed(1)} '
          'px=${d.status.pixelFormat} stale=${d.status.droppedStaleFrames} reshown=${d.status.reshownFrames} empty=${d.status.emptyDisplayFrames} '
          '| sdr=${s.phase.name} err=${s.error} mode=${s.radio?.mode} watch=${w?.mhz} locked=${w?.locked} '
          'frames=${s.frames} fps=${s.fps?.toStringAsFixed(1)} pilots=${s.radio?.pilots.length}',
        );
      });
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _hideTimer?.cancel();
    _logTimer?.cancel();
    super.dispose();
  }

  bool _typing() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText || ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  /// Global handler: runs before focus traversal, so Space works no matter
  /// which control was clicked last (buttons never take focus either).
  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    final k = e.logicalKey;
    final meta = HardwareKeyboard.instance.isMetaPressed;
    // Esc (close panel) and ⌘, (settings) work even while typing; the other
    // single-letter shortcuts must not steal keys from a text field.
    final always = k == LogicalKeyboardKey.escape || (meta && k == LogicalKeyboardKey.comma);
    if (!always && _typing()) return false;
    final settings = ref.read(settingsProvider.notifier);
    final panel = ref.read(panelProvider.notifier);
    final video = ref.read(videoChannelProvider);
    if (meta && k == LogicalKeyboardKey.comma) {
      panel.toggle(Panel.settings);
    } else if (meta) {
      return false;
    } else if (k == LogicalKeyboardKey.space) {
      _toggleMain();
    } else if (k == LogicalKeyboardKey.keyF) {
      if (ref.read(focusProvider) != null) {
        _exitFocus();
      } else {
        _enterFocus(ref.read(settingsProvider).mainSource);
      }
    } else if (k == LogicalKeyboardKey.escape) {
      final open = ref.read(panelProvider);
      if (open == Panel.tune) {
        panel.open(Panel.channels);
      } else if (open != Panel.none) {
        panel.close();
      } else if (ref.read(focusProvider) != null) {
        _exitFocus();
      } else {
        video.isFullScreen().then((fs) {
          if (fs) video.toggleFullScreen();
        });
      }
    } else if (k == LogicalKeyboardKey.keyD || k == LogicalKeyboardKey.keyS) {
      settings.toggleDiagnostics();
    } else if (k == LogicalKeyboardKey.keyC) {
      panel.toggle(Panel.channels);
    } else if (_layoutKeys.containsKey(k)) {
      final mode = _layoutKeys[k];
      if (mode == null) {
        settings.swap();
      } else {
        settings.setLayout(mode);
      }
    } else {
      return false;
    }
    _poke();
    return true;
  }

  /// X swaps (null), 1/2/3 pick a layout.
  static final _layoutKeys = <LogicalKeyboardKey, LayoutMode?>{
    LogicalKeyboardKey.keyX: null,
    LogicalKeyboardKey.digit1: LayoutMode.single,
    LogicalKeyboardKey.digit2: LayoutMode.sideBySide,
    LogicalKeyboardKey.digit3: LayoutMode.pip,
  };

  void _toggleMain() {
    if (ref.read(settingsProvider).mainSource == Source.dji) {
      ref.read(sessionProvider.notifier).toggle();
    } else {
      ref.read(sdrProvider.notifier).toggle();
    }
  }

  bool _wasLive = false;

  /// Arm auto-hide once when something becomes live (not on every poll,
  /// which would keep resetting the timer).
  void _armIfLive() {
    final live = _anyLive();
    final becameLive = live && !_wasLive;
    _wasLive = live;
    if (becameLive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _poke();
      });
    }
  }

  void _poke() {
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _hideTimer?.cancel();
    _hideTimer = Timer(_hideAfter, () {
      if (!mounted) return;
      if (ref.read(panelProvider) == Panel.none && _anyLive()) setState(() => _controlsVisible = false);
    });
  }

  /// Video is playing (live or weak): the controls may auto-hide. A weak analog signal that flickers between
  /// weak and live must not keep bringing them back.
  static bool _playing(TileState s) => s == TileState.live || s == TileState.weak;

  bool _anyLive() =>
      _playing(ref.read(tileProvider(Source.dji)).state) || _playing(ref.read(tileProvider(Source.sdr)).state);

  @override
  Widget build(BuildContext context) {
    // A source going live after the last mouse move still arms auto-hide.
    // Only coarse state is watched here (running, tile state): the status
    // polls change counters every time, and the tiles watch their own view.
    ref.listen(tileProvider(Source.dji).select((v) => v.state), (_, _) => _armIfLive());
    ref.listen(tileProvider(Source.sdr).select((v) => v.state), (_, _) => _armIfLive());
    // Channels / Tune act on the analog receiver: close them when it stops.
    ref.listen(sdrProvider.select((v) => v.running), (prev, next) {
      if ((prev ?? false) && !next) {
        final p = ref.read(panelProvider);
        if (p == Panel.channels || p == Panel.tune) ref.read(panelProvider.notifier).close();
      }
    });
    final s = ref.watch(settingsProvider);
    final djiRunning = ref.watch(sessionProvider.select((v) => v.running));
    final sdrRunning = ref.watch(sdrProvider.select((v) => v.running));
    final djiState = ref.watch(tileProvider(Source.dji).select((v) => v.state));
    final sdrState = ref.watch(tileProvider(Source.sdr).select((v) => v.state));
    final panel = ref.watch(panelProvider);
    final focus = ref.watch(focusProvider);
    // Leaving fullscreen another way (the green button, ⌃⌘F) ends focus too; so does the feed stopping.
    ref.listen(fullScreenProvider, (prev, next) {
      if ((prev ?? false) && !next && ref.read(focusProvider) != null) {
        _focusMadeFullScreen = false;
        ref.read(focusProvider.notifier).clear();
      }
    });
    if (focus != null && !(focus == Source.dji ? djiRunning : sdrRunning)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ref.read(focusProvider) == focus) _exitFocus();
      });
    }
    final spec = computeLayout(mode: s.layout, main: s.mainSource);
    TileState stateOf(Source x) => x == Source.dji ? djiState : sdrState;
    final anyLive = _playing(djiState) || _playing(sdrState);
    final visible = _controlsVisible || panel != Panel.none || !anyLive;

    Widget tile(Source x, {bool compact = false, bool swappable = false}) => _TileHost(
      source: x,
      compact: compact,
      // From an error state this is a restart: stop first, then start.
      onStart: () {
        if (x == Source.dji) {
          final c = ref.read(sessionProvider.notifier);
          if (ref.read(sessionProvider).running) c.stop();
          c.start();
        } else {
          final c = ref.read(sdrProvider.notifier);
          if (ref.read(sdrProvider).running) c.stop();
          c.start();
        }
      },
      onSwap: swappable ? () => ref.read(settingsProvider.notifier).swap() : null,
      // this feed alone, fullscreen (as F or a double-click); nothing to show while it is off
      onFullScreen: stateOf(x).running ? () => focus == x ? _exitFocus() : _enterFocus(x) : null,
      // nothing to diagnose on a card that is off
      onDiagnostics: stateOf(x).running ? () => ref.read(settingsProvider.notifier).toggleDiagnosticsFor(x) : null,
      diagnostics: s.diagnostics.contains(x) && stateOf(x).running ? DiagnosticsPanel(source: x) : null,
      chromeVisible: visible,
      bare: focus == x,
      controls: x == Source.sdr && stateOf(x).running ? const SdrQuickBar() : null,
      headerAction: x == Source.dji
          ? Tooltip(
              message: djiRunning ? 'Turn the DJI receiver off' : 'Turn the DJI receiver on',
              child: AppToggle(
                key: const ValueKey('card-toggle-dji'),
                value: djiRunning,
                onChanged: (_) => ref.read(sessionProvider.notifier).toggle(),
              ),
            )
          : Tooltip(
              message: sdrRunning ? 'Turn the analog receiver off' : 'Turn the analog receiver on',
              child: AppToggle(
                key: const ValueKey('card-toggle-sdr'),
                value: sdrRunning,
                onChanged: (_) => ref.read(sdrProvider.notifier).toggle(),
              ),
            ),
      headerActionAlways: !(x == Source.dji ? djiRunning : sdrRunning),
    );

    // Both tiles live in one Stack and move between layouts (620 ms
    // ease-out) instead of being rebuilt, so switching Single / Side by side
    // / PiP glides. A source that is not shown fades out where it is.
    final content = LayoutBuilder(
      builder: (context, c) {
        final full = Rect.fromLTWH(16, 16, c.maxWidth - 32, c.maxHeight - 32);
        final screen = Rect.fromLTWH(0, 0, c.maxWidth, c.maxHeight);
        final half = (c.maxWidth - 48) / 2;
        final hh = (half * 9 / 16).clamp(0.0, c.maxHeight - 32);
        final top = (c.maxHeight - hh) / 2;
        final left = Rect.fromLTWH(16, top, half, hh);
        final right = Rect.fromLTWH(32 + half, top, half, hh);
        final iw = (c.maxWidth * 0.28).clamp(240.0, 480.0);
        final inset = Rect.fromLTWH(c.maxWidth - 32 - iw, c.maxHeight - 32 - iw * 9 / 16, iw, iw * 9 / 16);
        final chip = Rect.fromLTWH(c.maxWidth - 32 - 224, c.maxHeight - 32 - 160, 224, 126);

        Rect rectOf(Source x) => focus != null
            ? (x == focus ? screen : (x == spec.main ? full : chip))
            : switch (spec.kind) {
                LayoutKind.sideBySide => x == spec.main ? left : right,
                LayoutKind.pip => x == spec.main ? full : inset,
                LayoutKind.single => x == spec.main ? full : chip,
              };
        bool shown(Source x) => focus != null
            ? x == focus
            : spec.kind == LayoutKind.sideBySide ||
                  x == spec.main ||
                  (spec.kind == LayoutKind.pip && x == spec.secondary);
        final order = spec.main == Source.sdr ? [Source.sdr, Source.dji] : [Source.dji, Source.sdr];
        final dMove = md(context, Dur.move);

        return Stack(
          children: [
            for (final x in order)
              AnimatedPositioned.fromRect(
                key: ValueKey('slot-${x.name}'),
                rect: rectOf(x),
                duration: dMove,
                curve: Ease.out,
                child: IgnorePointer(
                  ignoring: !shown(x),
                  child: AnimatedOpacity(
                    opacity: shown(x) ? 1 : 0,
                    duration: md(context, shown(x) ? Dur.enter : Dur.exit),
                    curve: Ease.colour,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(R.card),
                        boxShadow: spec.kind == LayoutKind.pip && x == spec.secondary
                            ? const [BoxShadow(color: Color(0x99000000), blurRadius: 24, offset: Offset(0, 8))]
                            : const [],
                      ),
                      // The PiP inset: a click swaps it with the large feed (it has no buttons of its own). Any
                      // other tile: a double-click shows it fullscreen alone (or back), from raw pointer events so
                      // the tile's buttons are not delayed by a double-tap gesture.
                      child: focus == null && spec.kind == LayoutKind.pip && x == spec.secondary
                          ? MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: Tooltip(
                                message: 'Swap feeds (X)',
                                child: GestureDetector(
                                  key: ValueKey('inset-${x.name}'),
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => ref.read(settingsProvider.notifier).swap(),
                                  child: tile(x, compact: true),
                                ),
                              ),
                            )
                          : _DoubleClick(
                              onDoubleClick: () => focus == null ? _enterFocus(x) : _exitFocus(),
                              child: shown(x) || stateOf(x).running
                                  ? tile(
                                      x,
                                      // PiP swaps by clicking the inset; Single has nothing beside it to swap with
                                      swappable: spec.kind == LayoutKind.sideBySide,
                                    )
                                  : const SizedBox.shrink(),
                            ),
                    ),
                  ),
                ),
              ),
            // Single: the other source as a chip, running or not (a click shows it large, where it can start).
            if (focus == null && spec.kind == LayoutKind.single)
              Positioned(
                right: 32,
                bottom: 32,
                child: Rise(
                  key: ValueKey('mini-rise-${spec.secondary.name}'),
                  child: _MiniChip(
                    source: spec.secondary,
                    onTap: () => ref.read(settingsProvider.notifier).setMainSource(spec.secondary),
                  ),
                ),
              ),
          ],
        );
      },
    );

    return MouseRegion(
      onHover: (_) => _poke(),
      cursor: visible ? MouseCursor.defer : SystemMouseCursors.none,
      child: Scaffold(
        backgroundColor: C.canvas,
        body: Stack(
          children: [
            // Focus: the feed takes the whole window, under where the toolbar was.
            Positioned.fill(top: focus != null ? 0 : 52, child: content),
            Positioned(
              top: 52,
              right: 0,
              bottom: 0,
              child: PanelPresence(open: panel == Panel.channels, child: const ChannelsPanel()),
            ),
            Positioned.fill(
              top: 52,
              child: PanelPresence(open: panel == Panel.tune, motion: PanelMotion.sheet, child: const TuneSheet()),
            ),
            Positioned.fill(
              top: 52,
              child: PanelPresence(
                open: panel == Panel.settings,
                motion: PanelMotion.sheet,
                child: const SettingsSheet(),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: IgnorePointer(
                ignoring: !visible || focus != null,
                child: AnimatedOpacity(
                  opacity: visible && focus == null ? 1 : 0,
                  duration: md(context, visible && focus == null ? Dur.colour : Dur.exit),
                  curve: Ease.colour,
                  child: const AppToolbar(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Single layout: the other running source as a small live preview.
class _MiniChip extends ConsumerWidget {
  const _MiniChip({required this.source, required this.onTap});
  final Source source;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(tileProvider(source));
    final id = ref.watch(videoTextureIdProvider(view.source)).value;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        key: ValueKey('mini-${view.source.name}'),
        width: 224,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: C.surface,
          borderRadius: BorderRadius.circular(R.card),
          border: Border.all(color: C.borderStrong),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 126,
              child: view.showVideo && id != null
                  ? Opacity(
                      opacity: view.dimVideo ? 0.35 : 1,
                      child: Texture(textureId: id),
                    )
                  : const ColoredBox(color: C.canvas),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: stateColor(view.state), shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${view.source == Source.dji ? 'DJI' : 'Analog'} · ${view.state.pill} · click to switch',
                      style: T.caption.copyWith(color: C.text),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One tile slot: watches only its own source's view, so a poll that
/// changes the other source (or nothing visible) does not rebuild it.
class _TileHost extends ConsumerWidget {
  const _TileHost({
    required this.source,
    required this.compact,
    required this.onStart,
    required this.onSwap,
    required this.onFullScreen,
    required this.onDiagnostics,
    required this.diagnostics,
    required this.chromeVisible,
    required this.bare,
    required this.controls,
    required this.headerAction,
    required this.headerActionAlways,
  });
  final Source source;
  final bool compact;
  final VoidCallback onStart;
  final VoidCallback? onSwap;
  final VoidCallback? onFullScreen;
  final VoidCallback? onDiagnostics;
  final Widget? diagnostics;
  final bool chromeVisible;
  final bool bare;
  final Widget? controls;
  final Widget headerAction;
  final bool headerActionAlways;

  @override
  Widget build(BuildContext context, WidgetRef ref) => VideoTile(
    view: ref.watch(tileProvider(source)),
    compact: compact,
    onStart: onStart,
    onSwap: onSwap,
    onFullScreen: onFullScreen,
    onDiagnostics: onDiagnostics,
    diagnostics: diagnostics,
    chromeVisible: chromeVisible,
    bare: bare,
    controls: controls,
    headerAction: headerAction,
    headerActionAlways: headerActionAlways,
  );
}

/// Calls [onDoubleClick] on two primary clicks within [kDoubleTapTimeout] and [kDoubleTapSlop]. Listens to raw
/// pointer events instead of joining the gesture arena, so taps on the child's own buttons are not delayed.
class _DoubleClick extends StatefulWidget {
  const _DoubleClick({required this.onDoubleClick, required this.child});
  final VoidCallback onDoubleClick;
  final Widget child;
  @override
  State<_DoubleClick> createState() => _DoubleClickState();
}

class _DoubleClickState extends State<_DoubleClick> {
  Duration? _lastAt;
  Offset? _lastPos;

  void _down(PointerDownEvent e) {
    if (e.buttons != kPrimaryButton) return;
    final last = _lastAt, pos = _lastPos;
    if (last != null &&
        pos != null &&
        e.timeStamp - last <= kDoubleTapTimeout &&
        (e.position - pos).distance <= kDoubleTapSlop) {
      _lastAt = null;
      widget.onDoubleClick();
    } else {
      _lastAt = e.timeStamp;
      _lastPos = e.position;
    }
  }

  @override
  Widget build(BuildContext context) =>
      Listener(behavior: HitTestBehavior.translucent, onPointerDown: _down, child: widget.child);
}

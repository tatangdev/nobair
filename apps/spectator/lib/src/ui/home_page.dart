// SPDX-License-Identifier: GPL-2.0-or-later
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../receiver/models.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../state/video.dart';
import 'control_bar.dart';
import 'diagnostics_panel.dart';
import 'video_view.dart';

/// Video first: controls fade out while live and the pointer is idle.
/// Shortcuts: Space start/stop, F fullscreen, Esc leave fullscreen, D diagnostics.
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

/// Development aids, off unless passed with --dart-define:
///   FPV_AUTOSTART=true    start the receiver at launch
///   FPV_STATUS_LOG=true   print the status JSON fields once per second
const _autoStart = bool.fromEnvironment('FPV_AUTOSTART');
const _statusLog = bool.fromEnvironment('FPV_STATUS_LOG');

class _HomePageState extends ConsumerState<HomePage> {
  static const _hideAfter = Duration(seconds: 3);
  bool _controlsVisible = true;
  Timer? _hideTimer;
  Timer? _logTimer;
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    if (_autoStart) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => ref.read(sessionProvider.notifier).start(),
      );
    }
    if (_statusLog) {
      _logTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        final v = ref.read(sessionProvider);
        final s = v.status;
        debugPrint(
          '[status] state=${v.state.name} err=${v.error} res=${s.width}x${s.height} '
          'hw=${s.hardwareDecoding} dgrams=${s.datagrams} bitrate=${s.bitrateBps?.round()} '
          'decoded=${s.decodedFrames} dfps=${s.decodedFps?.toStringAsFixed(1)} '
          'rendered=${s.renderedFrames} rfps=${s.renderedFps?.toStringAsFixed(1)} '
          'stale=${s.droppedStaleFrames} dec_ms=${s.avgDecodeMs?.toStringAsFixed(2)} '
          'errs=${s.decodeErrors} overflow=${s.queueOverflowDatagrams} resets=${s.decoderResets}',
        );
      });
    }
  }

  @override
  void dispose() {
    _logTimer?.cancel();
    _hideTimer?.cancel();
    _focus.dispose();
    super.dispose();
  }

  void _poke() {
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _hideTimer?.cancel();
    _hideTimer = Timer(_hideAfter, () {
      if (mounted && ref.read(sessionProvider).state == SessionState.playing) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    // Don't steal keys from text fields.
    final primary = FocusManager.instance.primaryFocus;
    if (primary != null && primary != _focus && primary.context?.widget is EditableText) {
      return KeyEventResult.ignored;
    }
    final video = ref.read(videoChannelProvider);
    switch (e.logicalKey) {
      case LogicalKeyboardKey.space:
        ref.read(sessionProvider.notifier).toggle();
      case LogicalKeyboardKey.keyF:
        video.toggleFullScreen();
      case LogicalKeyboardKey.escape:
        video.isFullScreen().then((fs) {
          if (fs) video.toggleFullScreen();
        });
      case LogicalKeyboardKey.keyD:
        ref.read(settingsProvider.notifier).toggleDiagnostics();
      default:
        return KeyEventResult.ignored;
    }
    _poke();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final showDiag = ref.watch(settingsProvider.select((s) => s.showDiagnostics));
    final live = ref.watch(sessionProvider.select((s) => s.state == SessionState.playing));
    final visible = _controlsVisible || !live;

    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: MouseRegion(
        onHover: (_) => _poke(),
        cursor: visible ? MouseCursor.defer : SystemMouseCursors.none,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              const VideoView(),
              if (showDiag) const Positioned(top: 16, right: 16, child: DiagnosticsPanel()),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  ignoring: !visible,
                  child: AnimatedOpacity(
                    opacity: visible ? 1 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: const ControlBar(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

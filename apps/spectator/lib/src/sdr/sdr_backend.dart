// SPDX-License-Identifier: GPL-2.0-or-later
import 'dart:ffi';
import 'dart:typed_data';

import '../core/native.dart';
import 'sdr_models.dart';

/// Analog receiver control plane (Kepyur radio in the core, built without HDZero).
abstract interface class SdrBackend {
  /// Returns at once; the adapter opens in the background (phase opening).
  void start(SdrSettings settings, {ChannelRef? watch, required bool keepLastFrame});
  void stop();
  void scan();
  void stopScan();
  void watch(ChannelRef channel);
  void configure(SdrSettings settings);
  SdrStatus status();
}

class FfiSdrBackend implements SdrBackend {
  static int _div(Diversity d) => switch (d) {
    Diversity.one => 0,
    Diversity.combine => 1,
    Diversity.best => 2,
  };

  void _check(int rc, Uint8List err) {
    if (rc != 0) throw NativeException(fromCBuffer(err));
  }

  @override
  void start(SdrSettings s, {ChannelRef? watch, required bool keepLastFrame}) {
    final err = Uint8List(512);
    _check(
      fpvSdrStart(
        watch?.hz ?? 0,
        _div(s.diversity),
        s.colourFilter ? 1 : 0,
        keepLastFrame ? 1 : 0,
        err.address,
        err.length,
      ),
      err,
    );
  }

  @override
  void stop() => fpvSdrStop();

  @override
  void scan() {
    final err = Uint8List(512);
    _check(fpvSdrScan(err.address, err.length), err);
  }

  @override
  void stopScan() => fpvSdrStopScan();

  @override
  void watch(ChannelRef c) {
    final err = Uint8List(512);
    _check(fpvSdrWatch(c.hz, err.address, err.length), err);
  }

  @override
  void configure(SdrSettings s) {
    final err = Uint8List(512);
    _check(fpvSdrConfigure(_div(s.diversity), s.colourFilter ? 1 : 0, err.address, err.length), err);
  }

  @override
  SdrStatus status() {
    final j = takeJson(fpvSdrStatusJson());
    return j == null ? SdrStatus.off : SdrStatus.fromJson(j);
  }
}

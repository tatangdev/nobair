// SPDX-License-Identifier: GPL-2.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpv_spectator/src/ui/motion.dart';

Widget host(Widget child, {bool reduce = false}) => MediaQuery(
  data: MediaQueryData(disableAnimations: reduce),
  child: Directionality(textDirection: TextDirection.ltr, child: child),
);

double opacityOf(WidgetTester t, Finder f) =>
    t.widget<Opacity>(find.ancestor(of: f, matching: find.byType(Opacity)).first).opacity;

void main() {
  test('stagger is 35 ms per item, capped at 8 items', () {
    expect(staggerFor(0), Duration.zero);
    expect(staggerFor(3), const Duration(milliseconds: 105));
    expect(staggerFor(20), const Duration(milliseconds: 280));
  });

  testWidgets('Rise fades in and ends fully visible', (t) async {
    await t.pumpWidget(host(const Rise(child: Text('row'))));
    expect(opacityOf(t, find.text('row')), lessThan(.2));
    await t.pump(const Duration(seconds: 1));
    expect(opacityOf(t, find.text('row')), 1);
  });

  testWidgets('Reduce Motion: Rise is instant, nothing left invisible', (t) async {
    await t.pumpWidget(host(const Rise(delay: Duration(milliseconds: 300), child: Text('row')), reduce: true));
    await t.pump();
    expect(opacityOf(t, find.text('row')), 1);
  });

  testWidgets('PanelPresence keeps the panel mounted until it has left', (t) async {
    Widget panel(bool open) => host(PanelPresence(open: open, child: const Text('panel')));
    await t.pumpWidget(panel(true));
    expect(find.text('panel'), findsOneWidget);
    await t.pumpWidget(panel(false));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('panel'), findsOneWidget, reason: 'still leaving');
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('panel'), findsNothing, reason: 'gone after the 320 ms exit');
  });

  testWidgets('Reduce Motion: panels close at once', (t) async {
    Widget panel(bool open) => host(PanelPresence(open: open, child: const Text('panel')), reduce: true);
    await t.pumpWidget(panel(true));
    await t.pumpWidget(panel(false));
    await t.pump();
    expect(find.text('panel'), findsNothing);
  });

  testWidgets('Pressable shrinks on press and springs back on release', (t) async {
    await t.pumpWidget(host(const Center(child: Pressable(child: SizedBox(width: 100, height: 40)))));
    final g = await t.startGesture(t.getCenter(find.byType(SizedBox)));
    await t.pump(const Duration(milliseconds: 150));
    expect(t.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, PressScale.button);
    await g.up();
    await t.pump(const Duration(milliseconds: 600));
    expect(t.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
  });

  test('curves match the guide', () {
    expect((Ease.out.a, Ease.out.b, Ease.out.c, Ease.out.d), (.32, .72, 0, 1));
    expect((Ease.spring.a, Ease.spring.b, Ease.spring.c, Ease.spring.d), (.34, 1.36, .64, 1));
    expect((Ease.inn.a, Ease.inn.b, Ease.inn.c, Ease.inn.d), (.4, 0, 1, 1));
    expect(Dur.press.inMilliseconds, 120);
    expect(Dur.release.inMilliseconds, 450);
  });
}

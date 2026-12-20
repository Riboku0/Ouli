import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:project/config/dependencies.dart';
import 'package:project/data/services/database_service.dart';
import 'package:project/data/services/thumbnail_service.dart';
import 'package:project/ui/dashboard/widgets/dashboard_screen.dart';
import 'package:project/ui/home/widgets/home_screen.dart';
import 'package:project/ui/shell/app_shell.dart';
import 'package:project/ui/shell/floating_nav_bar.dart';
import 'package:project/ui/study/widgets/study_screen.dart';

class _EmptyDatabase extends DatabaseService {
  @override
  Future<List<Map<String, Object?>>> getLectures() async => [];
  @override
  Future<List<Map<String, Object?>>> getSubjects() async => [];
  @override
  Future<List<Map<String, Object?>>> getChapters() async => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Both PDF destination owl assets are bundled and decode', () async {
    for (final pose in ['thinking', 'pointing']) {
      final bytes = await rootBundle.load('assets/owl/ouli_$pose.png');
      final codec = await ui.instantiateImageCodec(
        Uint8List.sublistView(bytes),
        targetWidth: 400,
      );
      try {
        final frame = await codec.getNextFrame();
        expect(frame.image.width, 400);
        frame.image.dispose();
      } finally {
        codec.dispose();
      }
    }
  });

  test('Thumbnail cache bounds bytes and count, retaining recent entries', () {
    final cache = ThumbnailCache(maxBytes: 6, maxEntries: 2);
    cache['a'] = Uint8List(2);
    cache['b'] = Uint8List(2);
    expect(cache['a'], isNotNull);
    cache['c'] = Uint8List(1);
    expect(cache['b'], isNull);
    cache['c'] = Uint8List(5);
    expect(cache['a'], isNull);
    expect(cache['c']!.length, 5);
    cache['d'] = Uint8List(7);
    expect(cache['d'], isNull);
    cache.clear();
    expect(cache['c'], isNull);
  });

  testWidgets('Tabs start lazily, preserve state and mute hidden animations', (
    tester,
  ) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<DatabaseService>.value(value: _EmptyDatabase()),
          ...appProviders.where(
            (provider) => provider is! Provider<DatabaseService>,
          ),
        ],
        child: const MaterialApp(home: AppShell()),
      ),
    );
    await tester.pump();
    final dashboard = find.byType(DashboardScreen, skipOffstage: false);
    final study = find.byType(StudyScreen, skipOffstage: false);
    final library = find.byType(HomeScreen, skipOffstage: false);
    expect(dashboard, findsOneWidget);
    expect(study, findsNothing);
    expect(library, findsNothing);
    Future<void> open(int tab) async {
      tester.widget<FloatingNavBar>(find.byType(FloatingNavBar)).onChanged(tab);
      await tester.pump();
    }

    await open(1);
    expect(TickerMode.valuesOf(tester.element(dashboard)).enabled, isFalse);
    expect(library, findsNothing);
    final firstStudy = tester.state(study);
    await open(2);
    expect(library, findsOneWidget);
    expect(TickerMode.valuesOf(tester.element(study)).enabled, isFalse);
    await open(1);
    expect(tester.state(study), same(firstStudy));
    expect(TickerMode.valuesOf(tester.element(study)).enabled, isTrue);
    await tester.pumpWidget(const SizedBox());
  });
  for (final direction in TextDirection.values) {
    testWidgets('Tab motion follows $direction and reverses without jumping', (
      tester,
    ) async {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<DatabaseService>.value(value: _EmptyDatabase()),
            ...appProviders.where((p) => p is! Provider<DatabaseService>),
          ],
          child: MaterialApp(
            home: Directionality(
              textDirection: direction,
              child: const AppShell(),
            ),
          ),
        ),
      );
      await tester.pump();
      final bar = find.byType(FloatingNavBar);
      final library = find.byType(HomeScreen, skipOffstage: false);
      final home = find.byType(DashboardScreen, skipOffstage: false);
      Future<void> open(int index) async {
        tester.widget<FloatingNavBar>(bar).onChanged(index);
        await tester.pump();
      }

      await open(2);
      final sign = direction == TextDirection.rtl ? -1 : 1;
      final width = tester.getSize(home).width;
      expect(find.byType(StudyScreen, skipOffstage: false), findsNothing);
      await tester.pump(const Duration(milliseconds: 80));
      final x = tester.getTopLeft(library).dx;
      expect(x * sign, inExclusiveRange(0, width));
      expect((x - tester.getTopLeft(home).dx) * sign, closeTo(width, .01));
      await open(0);
      expect(tester.getTopLeft(library).dx, closeTo(x, .01));
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.getTopLeft(library).dx.abs(), greaterThan(x.abs()));
      await open(1);
      // All three tabs can be visible during a quick change of target.
      for (var frame = 0; frame < 22; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        final positions = [
          for (final tab in [DashboardScreen, StudyScreen, HomeScreen])
            if (find.byType(tab).evaluate().isNotEmpty)
              tester.getTopLeft(find.byType(tab)).dx,
        ]..sort();
        expect(positions.first, lessThanOrEqualTo(.01));
        expect(positions.last, greaterThanOrEqualTo(-.01));
        for (var i = 1; i < positions.length; i++) {
          expect(
            positions[i] - positions[i - 1],
            lessThanOrEqualTo(width + .01),
          );
        }
      }
      await tester.pump();
      expect(tester.getTopLeft(find.byType(StudyScreen)).dx, closeTo(0, .01));
      expect(find.byType(HomeScreen), findsNothing);
      expect(find.byType(DashboardScreen), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('Reduced motion switches directly and the bar responds to taps', (
    tester,
  ) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<DatabaseService>.value(value: _EmptyDatabase()),
          ...appProviders.where((p) => p is! Provider<DatabaseService>),
        ],
        child: const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: Size(800, 600), disableAnimations: true),
            child: AppShell(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Study').last);
    await tester.pump();
    expect(find.byType(DashboardScreen), findsNothing);
    expect(tester.getTopLeft(find.byType(StudyScreen)).dx, 0);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
}

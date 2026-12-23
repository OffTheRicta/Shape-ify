import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart'
    show CircularProgressIndicator, MaterialApp, Opacity, Size, SizedBox, ValueKey;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:roundhound/main.dart';
import 'package:roundhound/measurement/observation.dart';
import 'package:roundhound/protocol/relay_client.dart';
import 'package:roundhound/protocol/session.dart';
import 'package:roundhound/protocol/session_repository.dart';
import 'package:roundhound/ui/guided_home.dart';
import 'package:roundhound/ui/home.dart';
import 'package:roundhound/ui/relay_group_page.dart';

class _LocalRelayHttp extends HttpOverrides {}

void main() {
  testWidgets('group shortcut separates create and join', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MaterialApp(home: RelayGroupPage()));
    await tester.pumpAndSettle();
    expect(find.text('Five-letter group code'), findsNothing);
    await tester.tap(find.text('Create Group'));
    await tester.pumpAndSettle();
    expect(find.text('Group name (optional)'), findsOneWidget);
    expect(find.text('Five-letter group code'), findsNothing);
    await tester.ensureVisible(find.text('Next'));
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Experiment Settings'), findsOneWidget);
  });

  testWidgets('the organiser sees separate lobby, planning and progress views', (tester) async {
    await tester.runAsync(() async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        var phase = 'lobby';
        final members = [
          for (final id in ['master', 'observer-b', 'observer-c'])
            {'id': id, 'tag': id, 'hasSite': true, 'received': <String>[]},
        ];
        server.listen((request) async {
          await request.drain<void>();
          if (request.uri.path.endsWith('/begin')) phase = 'planning';
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({
            'phase': phase,
            'self': {'id': 'master', 'site': {'latitude': -37, 'longitude': 145}},
            'members': members,
            'sites': [
              {'memberId': 'master', 'latitude': -37, 'longitude': 145},
            ],
            'plan': phase == 'observing' ? {
              'stars': ['Sirius', 'Rigel', 'Betelgeuse'],
              'createdUtc': '2099-12-05T00:00:00Z',
              'targetUtc': '2099-12-05T00:00:00Z',
              'excludedStations': <String>[],
              'siteCount': 3,
            } : null,
          }));
          await request.response.close();
        });
        SharedPreferences.setMockInitialValues({});
        await RelayStore.save(RelayIdentity('http://127.0.0.1:${server.port}',
          'FRAXD', 'master', 'Master', 'example-token', true));
        try {
          await tester.pumpWidget(const MaterialApp(home: RelayGroupPage(
            latitude: -37, longitude: 145,
          )));
          Future<void> waitFor(String label) async {
            for (var i = 0; i < 30 && find.text(label).evaluate().isEmpty; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 10));
              await tester.pump();
            }
            expect(find.text(label), findsOneWidget);
          }
          await waitFor('Group Lobby');
          expect(find.text('Location ready'), findsNWidgets(3));
          const geolocator = MethodChannel('flutter.baseflow.com/geolocator');
          final messenger = tester.binding.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(geolocator, (call) async {
            expect(call.method, 'isLocationServiceEnabled');
            return false;
          });
          try {
            await tester.ensureVisible(find.text('Refresh My Location'));
            await tester.tap(find.text('Refresh My Location'));
            await waitFor('Retry Location');
            expect(find.text('Turn on phone location services and try again.'),
              findsOneWidget);
          } finally {
            messenger.setMockMethodCallHandler(geolocator, null);
          }
          await tester.ensureVisible(find.text('Plan Observation'));
          await tester.tap(find.text('Plan Observation'));
          await waitFor('Observation Plan');
          expect(find.text('Find Shared Stars'), findsOneWidget);
          expect(find.text('Plan Observation'), findsNothing);
          phase = 'observing';
          await tester.ensureVisible(find.text('Refresh'));
          await tester.tap(find.text('Refresh'));
          await waitFor('Group Progress');
          expect(find.text('0 / 3 submitted'), findsOneWidget);
          expect(find.text('Find Shared Stars'), findsNothing);
          await tester.ensureVisible(find.text('My Star Plan'));
          await tester.tap(find.text('My Star Plan'));
          await tester.pump();
          expect(find.text('Participant Sky Status'), findsOneWidget);
          expect(find.byTooltip('Outside the dark window'), findsOneWidget);
          expect(find.byTooltip('Star visibility unavailable'), findsNWidgets(2));
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await server.close(force: true);
        }
      }, _LocalRelayHttp());
    });
  });

  testWidgets('group results separate the overview, flat plot and 3D view', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await RelayStore.save(const RelayIdentity('https://relay.roundhound.info',
      'FRAXD', 'member', 'Master', 'example-token', true));
    await SessionRepository.save(ExperimentSession('FRAXD', 'Test Group', [
      Observation(id: 'test', observer: 'Master', starId: 'Vega',
        method: 'Camera', notes: '', observedUtc: DateTime.utc(2026),
        latitude: -37, longitude: 145, elevationM: 0, instrumentHeightM: 1.5,
        altitudeDeg: 30, azimuthDeg: 100, angularUncertaintyDeg: 5,
        positionUncertaintyM: 2000, nakedEyeConfirmed: true),
    ]));
    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await tester.pumpAndSettle();
    expect(find.text('Group Results · FRAXD'), findsOneWidget);
    expect(find.byKey(const ValueKey('result-viewport')), findsNothing);
    await tester.tap(find.text('Flat Plot'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('result-viewport')), findsOneWidget);
    await tester.tap(find.text('3D View'));
    await tester.pumpAndSettle();
    expect(find.text('Waiting for a fitted station layout'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('crest zoom and logo crossfade hand off to app', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const RoundhoundApp());
    expect(find.text('Shape-ify'), findsNothing);
    double opacity(String key) => tester.widget<Opacity>(
        find.byKey(ValueKey(key))).opacity;
    expect(opacity('intro-crest'), closeTo(0, 1e-12));
    expect(opacity('intro-logo'), closeTo(0, 1e-12));
    await tester.pump(const Duration(seconds: 3));
    expect(opacity('intro-crest'), closeTo(1, 1e-12));
    await tester.pump(const Duration(seconds: 1));
    expect(opacity('intro-crest'), closeTo(1, 1e-12));
    await tester.pump(const Duration(milliseconds: 1700));
    expect(opacity('intro-crest'), closeTo(0.15, 0.01));
    expect(opacity('intro-logo'), closeTo(0, 1e-12));
    await tester.pump(const Duration(milliseconds: 300));
    expect(opacity('intro-crest'), closeTo(0, 1e-12));
    expect(opacity('intro-logo'), closeTo(0.15, 0.01));
    await tester.pump(const Duration(milliseconds: 1700));
    expect(opacity('intro-logo'), closeTo(1, 1e-12));
    await tester.pump(const Duration(seconds: 2));
    expect(opacity('intro-logo'), closeTo(1, 1e-12));
    await tester.pump(const Duration(seconds: 1));
    // A fresh install can choose a role before any location request.
    for (var frame = 0; frame < 20 &&
        find.text('Create Group').evaluate().isEmpty; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Measure • Construct • Conclude'), findsOneWidget);
    expect(find.text('Create Group'), findsOneWidget);
    expect(find.text('Join Group'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('How Shape-ify uses your phone'), findsNothing);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('How Shape-ify uses your phone'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('How Shape-ify uses your phone'), findsNothing);
    expect((await SharedPreferences.getInstance()).getBool('privacyNoticeSeenV1'), true);
  });

  testWidgets('Home opens separate create and join forms on a small phone', (tester) async {
    SharedPreferences.setMockInitialValues({'privacyNoticeSeenV1': true});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(const MaterialApp(home: GuidedHome()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Create Group'));
    await tester.pumpAndSettle();
    expect(find.text('Group name (optional)'), findsOneWidget);
    expect(find.text('Five-letter group code'), findsNothing);
    await tester.ensureVisible(find.text('Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Experiment Settings'), findsOneWidget);
    expect(find.text('Common-plane reference'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Join Group'));
    await tester.pumpAndSettle();
    expect(find.text('Group name (optional)'), findsNothing);
    expect(find.text('Five-letter group code'), findsOneWidget);
    expect(find.text('Join group'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

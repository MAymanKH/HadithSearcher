import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hadithsearcher/services/telemetry/posthog_replay.dart';
import 'package:hadithsearcher/services/telemetry/telemetry_service.dart';
import 'package:hadithsearcher/widgets/session_replay_view.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_backend.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('falls back to PNG and preserves taps on unchanged frames', () async {
    final uploads = <List<dynamic>>[];
    final replay = PostHogReplay(
      'phc_test',
      Uri.parse('http://127.0.0.1'),
      encodeWebp: (_) async => throw StateError('Encoder failed'),
      client: MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response('{"sessionRecording":true}', 200);
        }
        expect(request.url.path, '/s/');
        expect(request.headers['content-encoding'], 'gzip');
        final body = jsonDecode(
          utf8.decode(gzip.decode(request.bodyBytes)),
        ) as List<dynamic>;
        uploads.add(body);
        return http.Response('', 200);
      }),
    );
    addTearDown(replay.close);

    final png = Uint8List.fromList([1, 2, 3]);
    final now = DateTime.utc(2026);
    Future<void> capture({Offset? tap}) => replay.capture(
      now: now,
      distinctId: 'test-device',
      sessionId: '00000000-0000-7000-8000-000000000001',
      screen: 'search',
      captureFrame: () async => (size: const Size(360, 800), png: png),
      tap: tap,
    );
    await capture();
    await capture();
    await capture(tap: const Offset(12, 30));

    expect(uploads, hasLength(2));
    final frames =
        uploads.first.single['properties'][r'$snapshot_data'] as List;
    expect(frames.map((frame) => frame['type']), [4, 2]);
    final wireframes = frames.last['data']['wireframes'] as List;
    expect(wireframes.single['base64'], 'data:image/png;base64,AQID');
    final tapFrames =
        uploads.last.single['properties'][r'$snapshot_data'] as List;
    expect(tapFrames.single['type'], 3);
    expect(tapFrames.single['timestamp'], now.millisecondsSinceEpoch);
    expect(tapFrames.single['data']['x'], 12);
    expect(tapFrames.single['data']['y'], 30);
  });

  test('retries config fetch after 30s instead of caching a network error for 5 minutes', () async {
    var configAttempts = 0;
    var uploads = 0;
    final replay = PostHogReplay(
      'phc_test',
      Uri.parse('http://127.0.0.1'),
      client: MockClient((request) async {
        if (request.method == 'GET') {
          configAttempts++;
          if (configAttempts == 1) {
            throw const SocketException('offline');
          }
          return http.Response('{"sessionRecording":true}', 200);
        }
        uploads++;
        return http.Response('', 200);
      }),
    );
    addTearDown(replay.close);

    final png = Uint8List.fromList([1, 2, 3]);
    final t0 = DateTime.utc(2026);
    await replay.capture(
      now: t0,
      distinctId: 'test-device',
      sessionId: '00000000-0000-7000-8000-000000000001',
      screen: 'search',
      captureFrame: () async => (size: const Size(360, 800), png: png),
    );
    expect(configAttempts, 1);
    expect(uploads, 0);

    await replay.capture(
      now: t0.add(const Duration(seconds: 31)),
      distinctId: 'test-device',
      sessionId: '00000000-0000-7000-8000-000000000001',
      screen: 'search',
      captureFrame: () async => (size: const Size(360, 800), png: png),
    );
    expect(configAttempts, 2);
    expect(uploads, 1);
  });

  test('retries config fetch after 30s on HTTP 503 instead of caching for 5 minutes', () async {
    var configAttempts = 0;
    var uploads = 0;
    final replay = PostHogReplay(
      'phc_test',
      Uri.parse('http://127.0.0.1'),
      client: MockClient((request) async {
        if (request.method == 'GET') {
          configAttempts++;
          if (configAttempts == 1) {
            return http.Response('unavailable', 503);
          }
          return http.Response('{"sessionRecording":true}', 200);
        }
        uploads++;
        return http.Response('', 200);
      }),
    );
    addTearDown(replay.close);

    final png = Uint8List.fromList([1, 2, 3]);
    final t0 = DateTime.utc(2026);
    await replay.capture(
      now: t0,
      distinctId: 'test-device',
      sessionId: '00000000-0000-7000-8000-000000000001',
      screen: 'search',
      captureFrame: () async => (size: const Size(360, 800), png: png),
    );
    expect(configAttempts, 1);
    expect(uploads, 0);

    await replay.capture(
      now: t0.add(const Duration(seconds: 10)),
      distinctId: 'test-device',
      sessionId: '00000000-0000-7000-8000-000000000001',
      screen: 'search',
      captureFrame: () async => (size: const Size(360, 800), png: png),
    );
    expect(configAttempts, 1);

    await replay.capture(
      now: t0.add(const Duration(seconds: 31)),
      distinctId: 'test-device',
      sessionId: '00000000-0000-7000-8000-000000000001',
      screen: 'search',
      captureFrame: () async => (size: const Size(360, 800), png: png),
    );
    expect(configAttempts, 2);
    expect(uploads, 1);
  });

  testWidgets(
    'SessionReplayView records when lifecycleState is null and pauses in background',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final backend = _CountingReplayBackend();
      final telemetry = TelemetryService(
        preferences: preferences,
        backend: backend,
        policy: TelemetryPolicy.alwaysOn,
      );
      addTearDown(telemetry.dispose);
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );

      expect(WidgetsBinding.instance.lifecycleState, isNull);
      await tester.pumpWidget(
        MaterialApp(
          home: SessionReplayView(
            telemetry: telemetry,
            child: const SizedBox(width: 100, height: 100),
          ),
        ),
      );

      await tester.pump(const Duration(seconds: 1));
      expect(backend.captures, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 2));
      expect(backend.captures, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 1));
      expect(backend.captures, 2);
    },
  );
}

class _CountingReplayBackend extends FakeBackend
    implements TelemetryReplayBackend {
  int captures = 0;

  @override
  Future<void> captureReplay(
    CaptureReplayFrame captureFrame,
    Offset? tap,
  ) async {
    captures++;
  }
}

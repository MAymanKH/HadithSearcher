import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hadithsearcher/services/api_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class TrackedClient extends MockClient {
  TrackedClient(super.handler);
  TrackedClient.streaming(super.handler) : super.streaming();
  bool closed = false;

  @override
  void close() {
    closed = true;
    super.close();
  }
}

void main() {
  for (final operation in ['explanation', 'similar', 'alternate']) {
    testWidgets('$operation accepts a response within the server deadline', (
      tester,
    ) async {
      final response = Completer<http.Response>();
      var factoryCalls = 0;
      late TrackedClient client;
      await http.runWithClient(() async {
        final api = ApiService();
        final Future<ApiResult<dynamic>> pending = switch (operation) {
          'explanation' => api.getSharh('123'),
          'similar' => api.getSimilarHadith('abc'),
          _ => api.getAlternateHadith('abc'),
        };
        ApiResult<dynamic>? result;
        unawaited(pending.then((value) => result = value));
        await tester.pump(const Duration(seconds: 45));
        expect(result, isNull);
        expect(client.closed, isFalse);
        response.complete(
          http.Response(switch (operation) {
            'explanation' =>
              '{"data":{"sharhMetadata":{"sharh":"explanation"}}}',
            'similar' => '{"metadata":{},"data":[]}',
            _ => '{"data":{"hadithId":"abc","hadith":"text"}}',
          }, 200),
        );
        await tester.pump();
        expect((await pending).isSuccess, isTrue);
        expect(client.closed, isFalse);
        expect(factoryCalls, 1);
      }, () {
        factoryCalls++;
        return client = TrackedClient((_) => response.future);
      });
    });
  }

  test('consecutive requests in the same zone reuse one persistent client', () async {
    var factoryCalls = 0;
    var requests = 0;
    await http.runWithClient(() async {
      final first = await ApiService().getSharh('1');
      final second = await ApiService().getSharh('2');
      expect(first.data, 'explanation');
      expect(second.data, 'explanation');
    }, () {
      factoryCalls++;
      return MockClient((_) async {
        requests++;
        return http.Response(
          '{"data":{"sharhMetadata":{"sharh":"explanation"}}}',
          200,
        );
      });
    });
    expect(factoryCalls, 1);
    expect(requests, 2);
  });

  testWidgets('timeout aborts the timed-out request and a retry succeeds', (
    tester,
  ) async {
    final response = Completer<http.StreamedResponse>();
    var aborted = false;
    var requests = 0;
    late TrackedClient client;
    await http.runWithClient(() async {
      final pending = ApiService().getSharh('123');
      await tester.pump(const Duration(seconds: 66));
      expect((await pending).error, ApiError.timeout);
      expect(aborted, isTrue);
      expect(client.closed, isFalse);
      response.complete(http.StreamedResponse(const Stream.empty(), 200));
      await tester.pump();

      final retry = await ApiService().getSharh('123');
      expect(retry.data, 'explanation');
      expect(client.closed, isFalse);
    }, () {
      return client = TrackedClient.streaming((request, _) async {
        requests++;
        if (requests == 1) {
          final abortable = request as http.Abortable;
          unawaited(abortable.abortTrigger!.then((_) => aborted = true));
          return response.future;
        }
        return http.StreamedResponse(
          Stream.value(
            '{"data":{"sharhMetadata":{"sharh":"explanation"}}}'.codeUnits,
          ),
          200,
        );
      });
    });
    expect(requests, 2);
  });

  for (final status in [408, 504]) {
    test('HTTP $status is reported as a timeout', () async {
      await http.runWithClient(() async {
        expect((await ApiService().getSharh('123')).error, ApiError.timeout);
      }, () => MockClient((_) async => http.Response('', status)));
    });
  }
}

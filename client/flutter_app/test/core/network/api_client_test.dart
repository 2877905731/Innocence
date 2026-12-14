import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:innocence_flutter/core/network/api_client.dart';
import 'package:innocence_flutter/core/network/api_exception.dart';

void main() {
  test('large JSON preserves history, HTTP failures and malformed data errors',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final transport = HttpClient();
    addTearDown(() => transport.close(force: true));
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:${server.port}/',
      httpClient: transport,
      offlineOnly: false,
    );
    final dates = List.generate(
        3000,
        (i) => {
              'date': DateTime.utc(2015, 1, 1 + i)
                  .toIso8601String()
                  .substring(0, 10),
              'studyDurationMinutes': i,
              'label': '学习',
            });
    final body = jsonEncode({
      'code': 0,
      'data': {'trend': dates}
    });
    expect(body.length, greaterThan(128 * 1024));
    server.listen((request) async {
      final response = request.response;
      response.headers.contentType = ContentType.json;
      if (request.uri.path == '/denied') {
        response.statusCode = 403;
        response
            .write(jsonEncode({'code': 403, 'message': '拒绝', 'data': dates}));
      } else if (request.uri.path == '/broken') {
        response.write(body.substring(0, body.length - 1));
      } else {
        response.write(body);
      }
      await response.close();
    });
    final data = await api.get('stats/overview?days=0');
    expect(data['trend'], dates);
    await expectLater(
        api.get('denied'),
        throwsA(
            isA<ApiException>().having((e) => e.statusCode, 'status', 403)));
    await expectLater(
        api.get('broken', headers: {'X-Request-ID': 'local-test'}),
        throwsA(isA<ApiException>()
            .having((e) => e.requestId, 'id', 'local-test')));
  });
}

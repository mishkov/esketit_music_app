import 'dart:convert';

import 'http_client.dart';

Future<void> verifyEsketitServer(HttpClient httpClient) async {
  final response = await httpClient.get('/albums?page=1&pageSize=1');
  if (response.statusCode != 200) {
    throw const FormatException('Unexpected catalog status');
  }
  final body = response.response;
  final data = body is String ? jsonDecode(body) : body;
  if (data is! Map<String, dynamic> ||
      data['items'] is! List ||
      data['totalPages'] is! num) {
    throw const FormatException('Unexpected catalog response');
  }
}

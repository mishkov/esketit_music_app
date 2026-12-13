import 'dart:convert';

import 'package:esketit_music_app/esketit_rest_api/http_client.dart';
import 'package:esketit_music_app/esketit_rest_api/http_response.dart';
import 'package:esketit_music_app/esketit_rest_api/streamed_http_response.dart';
import 'package:http/http.dart' as http;

class HttpPackageHttpClient implements HttpClient {
  HttpPackageHttpClient({
    required this.baseUri,
    http.Client? client,
    this.followRedirects = true,
  }) : _client = client ?? http.Client();

  final Uri baseUri;
  final bool followRedirects;
  final http.Client _client;

  void close() => _client.close();

  @override
  Future<HttpResponse> get(String path, {Map<String, String>? headers}) =>
      _send('GET', path, headers: headers);

  @override
  Future<HttpResponse> post(
    String path, {
    Map<String, String>? headers,
    Object? body,
  }) => _send('POST', path, headers: headers, body: body);

  @override
  Future<HttpResponse> postMultipart(
    String path, {
    Map<String, String>? headers,
    required MultipartFileData file,
  }) async {
    final request = http.MultipartRequest('POST', _resolve(path))
      ..followRedirects = followRedirects
      ..headers.addAll({...?headers})
      ..files.add(
        http.MultipartFile.fromBytes(
          file.fieldName,
          file.bytes,
          filename: file.fileName,
        ),
      );

    final response = await _client.send(request);

    return HttpResponse(
      statusCode: response.statusCode,
      response: await response.stream.bytesToString(),
    );
  }

  @override
  Future<HttpResponse> put(
    String path, {
    Map<String, String>? headers,
    Object? body,
  }) => _send('PUT', path, headers: headers, body: body);

  @override
  Future<HttpResponse> delete(String path, {Map<String, String>? headers}) =>
      _send('DELETE', path, headers: headers);

  Future<HttpResponse> _send(
    String method,
    String path, {
    Map<String, String>? headers,
    Object? body,
  }) async {
    final preparedBody = _prepareBody(body);
    final request = http.Request(method, _resolve(path))
      ..followRedirects = followRedirects
      ..headers.addAll({
        if (preparedBody != null) 'Content-Type': 'application/json',
        ...?headers,
      });
    if (preparedBody != null) request.body = preparedBody;
    final response = await http.Response.fromStream(
      await _client.send(request),
    );

    return HttpResponse(
      statusCode: response.statusCode,
      response: response.body,
    );
  }

  Future<StreamedHttpResponse> open(
    Uri uri, {
    required Map<String, String> headers,
    required bool followRedirects,
    required bool head,
  }) async {
    final request = http.Request(head ? 'HEAD' : 'GET', uri)
      ..headers.addAll(headers)
      ..followRedirects = followRedirects;
    final response = await _client.send(request);

    return StreamedHttpResponse(
      statusCode: response.statusCode,
      headers: {
        for (final entry in response.headers.entries)
          entry.key.toLowerCase(): entry.value,
      },
      stream: response.stream,
    );
  }

  Uri _resolve(String path) {
    final sanitizedPath = path.replaceFirst(RegExp('^/'), '');

    return baseUri.resolve(sanitizedPath);
  }

  String? _prepareBody(Object? body) {
    if (body == null) {
      return null;
    }
    if (body is String) {
      return body;
    }

    return jsonEncode(body);
  }
}

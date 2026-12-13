import 'dart:async';
import 'dart:io';

import 'package:esketit_music_app/esketit_rest_api/privacy_policy/privacy_policy_media_client.dart';
import 'package:esketit_music_app/use_case/privacy_policy/privacy_policy_consent.dart';
import 'package:uuid/uuid.dart';

/// Keeps the native player's range requests and notification artwork on the
/// same request path as other server media, without embedding credentials in URLs.
final class NativePlaybackMediaProxy {
  NativePlaybackMediaProxy._(this._server, this._mediaClient) {
    _server.listen((request) => unawaited(_serve(request)));
  }

  static Future<NativePlaybackMediaProxy> start(
    PrivacyPolicyMediaClient client,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);

    return NativePlaybackMediaProxy._(server, client);
  }

  final HttpServer _server;
  final PrivacyPolicyMediaClient _mediaClient;
  final _sources = <String, (Uri, void Function())>{};

  Uri register(Uri uri) {
    if (uri.scheme != 'http' && uri.scheme != 'https') return uri;

    final identifier = const Uuid().v4();
    _sources[identifier] = (uri, _mediaClient.captureScope());
    final filename = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;

    return Uri(
      scheme: 'http',
      host: _server.address.address,
      port: _server.port,
      pathSegments: [identifier, filename],
    );
  }

  void clearSources() => _sources.clear();

  Future<void> close() async {
    clearSources();
    await _server.close(force: true);
  }

  Future<void> _serve(HttpRequest request) async {
    final target = _sources[request.uri.pathSegments.firstOrNull];
    final response = request.response;
    var headersSent = false;
    try {
      if (target == null || !const {'GET', 'HEAD'}.contains(request.method)) {
        response.statusCode = HttpStatus.notFound;

        return;
      }

      final (uri, ensureCurrent) = target;
      ensureCurrent();
      final upstream = await _mediaClient.open(
        uri,
        range: request.headers.value(HttpHeaders.rangeHeader),
        head: request.method == 'HEAD',
        ensureSourceCurrent: ensureCurrent,
      );
      response.statusCode = upstream.statusCode;
      for (final header in const [
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentLengthHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader,
      ]) {
        final value = upstream.headers[header];
        if (value != null) response.headers.set(header, value);
      }
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      headersSent = true;
      await response.addStream(upstream.stream);
    } catch (error) {
      if (!headersSent) {
        response.statusCode = error is PrivacyPolicyScopeChanged
            ? HttpStatus.gone
            : HttpStatus.badGateway;
      }
    } finally {
      try {
        await response.close();
      } on StateError {
        // The player can close its range request when seeking or stopping.
      } on IOException {
        // The socket may already have been closed with the player.
      }
    }
  }
}

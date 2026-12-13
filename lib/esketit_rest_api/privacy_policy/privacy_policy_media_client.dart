import 'dart:convert';
import 'dart:typed_data';

import 'package:esketit_music_app/use_case/auth/auth_repository.dart';
import 'package:esketit_music_app/use_case/privacy_policy/privacy_policy_consent.dart';
import 'package:esketit_music_app/use_case/privacy_policy/remote_media.dart';

import '../streamed_http_response.dart';
import 'esketit_rest_api_privacy_policy_repository.dart';

final class PrivacyPolicyMediaClient {
  PrivacyPolicyMediaClient({
    required Uri baseUri,
    required StreamedHttpGet get,
    required AuthSessionRefresher sessions,
    required PrivacyPolicyConsent consent,
  }) : _baseUri = Uri.base.resolveUri(baseUri),
       _get = get,
       _sessions = sessions,
       _consent = consent;

  final Uri _baseUri;
  final StreamedHttpGet _get;
  final AuthSessionRefresher _sessions;
  final PrivacyPolicyConsent _consent;

  void Function() captureScope() => _consent.captureScope();

  Uri resolve(Uri uri) => _baseUri.resolveUri(uri);

  bool isServerMedia(Uri uri) {
    final resolved = resolve(uri);

    return (resolved.scheme == 'http' || resolved.scheme == 'https') &&
        resolved.origin == _baseUri.origin;
  }

  Future<Map<String, String>> headersFor(
    Uri uri,
    PrivacyPolicyAccess access, {
    bool forceRefresh = false,
  }) async {
    if (!isServerMedia(uri)) return const {};
    final accountIdentifier = access.accountIdentifier;
    if (accountIdentifier == null) {
      return {privacyPolicyVersionHeader: access.version.toString()};
    }
    final session = await _sessions.refreshSession(forceRefresh: forceRefresh);
    access.ensureCurrent();
    if (session?.user.id != accountIdentifier) {
      throw const PrivacyPolicyScopeChanged();
    }

    return {'Authorization': 'Bearer ${session!.accessToken}'};
  }

  Future<RemoteMedia> load(
    Uri uri, {
    void Function()? ensureSourceCurrent,
  }) async {
    final response = await open(uri, ensureSourceCurrent: ensureSourceCurrent);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await _discard(response);
      throw StateError('Media request failed (${response.statusCode})');
    }

    return RemoteMedia(
      bytes: await _readBytes(response.stream),
      contentType:
          response.headers['content-type'] ?? 'application/octet-stream',
    );
  }

  Future<StreamedHttpResponse> open(
    Uri uri, {
    String? range,
    bool head = false,
    void Function()? ensureSourceCurrent,
  }) async {
    final target = resolve(uri);
    final serverMedia = isServerMedia(target);
    if (!const {'http', 'https'}.contains(target.scheme) ||
        target.userInfo.isNotEmpty) {
      throw const FormatException('Invalid media URL');
    }
    final response = await _consent.run(
      (access) async {
        Future<StreamedHttpResponse> send({bool forceRefresh = false}) async {
          final headers = await headersFor(
            target,
            access,
            forceRefresh: forceRefresh,
          );
          access.ensureCurrent();
          ensureSourceCurrent?.call();

          return _get(
            target,
            headers: {'Range': ?range, ...headers},
            followRedirects: !serverMedia,
            head: head,
          );
        }

        var response = await send();
        if (response.statusCode == 401 &&
            serverMedia &&
            access.accountIdentifier != null) {
          await _discard(response);
          response = await send(forceRefresh: true);
        }
        if (serverMedia && response.statusCode == 428) {
          if (head) {
            // HTTP HEAD omits the error body, but the selected server uses
            // this status for the privacy precondition on media.
            return (response: response, requiresAcceptance: true);
          }
          final body = await _readBytes(response.stream);

          return (
            response: response.withStream(Stream.value(body)),
            requiresAcceptance: privacyPolicyAcceptanceRequired(
              428,
              utf8.decode(body, allowMalformed: true),
            ),
          );
        }

        return (
          response: response.withStream(
            response.stream.map((bytes) {
              access.ensureCurrent();
              ensureSourceCurrent?.call();

              return bytes;
            }),
          ),
          requiresAcceptance: false,
        );
      },
      requiresAcceptance: (result) => result.requiresAcceptance,
      discard: (result) => _discard(result.response),
    );

    return response.response;
  }

  static Future<void> _discard(StreamedHttpResponse response) =>
      response.stream.listen(null).cancel();

  static Future<Uint8List> _readBytes(Stream<List<int>> stream) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      bytes.add(chunk);
    }

    return bytes.takeBytes();
  }
}

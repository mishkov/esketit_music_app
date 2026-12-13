import 'package:esketit_music_app/use_case/auth/auth_repository.dart';
import 'package:esketit_music_app/use_case/privacy_policy/privacy_policy_consent.dart';

import '../http_client.dart';
import '../http_response.dart';
import 'esketit_rest_api_privacy_policy_repository.dart';

final class PrivacyPolicyHttpClient implements HttpClient {
  const PrivacyPolicyHttpClient({
    required HttpClient client,
    required PrivacyPolicyConsent consent,
    required AuthSessionRefresher sessions,
  }) : _client = client,
       _consent = consent,
       _sessions = sessions;

  final HttpClient _client;
  final PrivacyPolicyConsent _consent;
  final AuthSessionRefresher _sessions;

  @override
  Future<HttpResponse> get(String path, {Map<String, String>? headers}) =>
      _send(headers, (headers) => _client.get(path, headers: headers));

  @override
  Future<HttpResponse> post(
    String path, {
    Map<String, String>? headers,
    Object? body,
  }) => _send(
    headers,
    (headers) => _client.post(path, headers: headers, body: body),
  );

  @override
  Future<HttpResponse> postMultipart(
    String path, {
    Map<String, String>? headers,
    required MultipartFileData file,
  }) => _send(
    headers,
    (headers) => _client.postMultipart(path, headers: headers, file: file),
  );

  @override
  Future<HttpResponse> put(
    String path, {
    Map<String, String>? headers,
    Object? body,
  }) => _send(
    headers,
    (headers) => _client.put(path, headers: headers, body: body),
  );

  @override
  Future<HttpResponse> delete(String path, {Map<String, String>? headers}) =>
      _send(headers, (headers) => _client.delete(path, headers: headers));

  Future<HttpResponse> _send(
    Map<String, String>? headers,
    Future<HttpResponse> Function(Map<String, String>) send,
  ) {
    final authenticated = headers?.containsKey('Authorization') ?? false;

    return _consent.run(
      (access) async {
        if (!authenticated) {
          return send({
            ...?headers,
            privacyPolicyVersionHeader: access.version.toString(),
          });
        }

        // A request can wait for agreement while the access token rotates.
        final session = await _sessions.refreshSession();
        access.ensureCurrent();
        if (session == null || session.user.id != access.accountIdentifier) {
          throw const PrivacyPolicyScopeChanged();
        }

        return send({
          ...?headers,
          'Authorization': 'Bearer ${session.accessToken}',
        });
      },
      requiresAcceptance: (response) => privacyPolicyAcceptanceRequired(
        response.statusCode,
        response.response,
      ),
    );
  }
}

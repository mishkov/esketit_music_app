import 'dart:convert';

import 'package:esketit_music_app/domain/auth/auth_session.dart';
import 'package:esketit_music_app/esketit_rest_api/http_client.dart';
import 'package:esketit_music_app/esketit_rest_api/http_response.dart';
import 'package:esketit_music_app/use_case/auth/auth_repository.dart';
import 'package:esketit_music_app/use_case/privacy_policy/privacy_policy.dart';
import 'package:esketit_music_app/use_case/privacy_policy/privacy_policy_consent.dart';

const privacyPolicyVersionHeader = 'X-Privacy-Policy-Version';

final class EsketitRestApiPrivacyPolicyRepository {
  const EsketitRestApiPrivacyPolicyRepository({
    required HttpClient client,
    required AuthSessionRefresher sessions,
    required Uri baseUri,
  }) : _client = client,
       _sessions = sessions,
       _baseUri = baseUri;

  final HttpClient _client;
  final AuthSessionRefresher _sessions;
  final Uri _baseUri;

  Future<PrivacyPolicy> fetch(int? accountIdentifier) async {
    final response = await _send(
      accountIdentifier,
      (headers) => _client.get('/privacy-policy', headers: headers),
    );
    if (response.statusCode != 200) {
      throw StateError('Privacy policy check failed (${response.statusCode})');
    }

    return parsePrivacyPolicy(response.response, baseUri: _baseUri);
  }

  Future<PrivacyPolicyAcceptance> accept(
    int accountIdentifier,
    int version,
  ) async {
    final response = await _send(
      accountIdentifier,
      (headers) => _client.post(
        '/privacy-policy/acceptance',
        headers: headers,
        body: {'version': version},
      ),
    );
    if (response.statusCode == 204) return PrivacyPolicyAcceptance.accepted;
    if (response.statusCode == 409 &&
        _errorCode(response.response) == 'privacy_policy_version_changed') {
      return PrivacyPolicyAcceptance.policyChanged;
    }
    throw StateError(
      'Privacy policy agreement failed (${response.statusCode})',
    );
  }

  Future<HttpResponse> _send(
    int? accountIdentifier,
    Future<HttpResponse> Function(Map<String, String>?) send,
  ) async {
    const timeout = Duration(seconds: 15);
    if (accountIdentifier == null) return send(null).timeout(timeout);
    final session = await _sessions.refreshSession();
    _ensureAccount(session, accountIdentifier);
    final response = await send(_bearer(session!)).timeout(timeout);
    if (response.statusCode != 401) return response;

    final refreshed = await _sessions.refreshSession(forceRefresh: true);
    _ensureAccount(refreshed, accountIdentifier);

    return send(_bearer(refreshed!)).timeout(timeout);
  }

  static void _ensureAccount(AuthSession? session, int accountIdentifier) {
    if (session?.user.id != accountIdentifier) {
      throw const PrivacyPolicyScopeChanged();
    }
  }

  static Map<String, String> _bearer(AuthSession session) => {
    'Authorization': 'Bearer ${session.accessToken}',
  };
}

PrivacyPolicy parsePrivacyPolicy(Object? response, {required Uri baseUri}) {
  final object = response is String ? jsonDecode(response) : response;
  if (object is! Map<String, Object?> || !object.containsKey('acceptedAt')) {
    throw const FormatException('Invalid privacy policy response');
  }
  final version = object['version'] as int;
  final publicPath = Uri.parse(object['publicUrl'] as String);
  final origin = Uri.base.resolveUri(baseUri).resolve('/');
  final publicUri = origin.resolveUri(publicPath);
  if (version < 1 || publicUri.origin != origin.origin) {
    throw const FormatException('Invalid privacy policy version or public URL');
  }
  final acceptedAt = object['acceptedAt'] as String?;
  final contactEmail = (object['contactEmail'] as String?)?.trim();

  return PrivacyPolicy(
    version: version,
    markdown: object['markdown'] as String,
    effectiveAt: DateTime.parse(object['effectiveAt'] as String),
    publicUri: publicUri,
    acceptedAt: acceptedAt == null ? null : DateTime.parse(acceptedAt),
    contactEmail: contactEmail == null || contactEmail.isEmpty
        ? null
        : contactEmail,
  );
}

bool privacyPolicyAcceptanceRequired(int? statusCode, Object? body) =>
    statusCode == 428 &&
    _errorCode(body) == 'privacy_policy_acceptance_required';

String? _errorCode(Object? body) {
  try {
    final object = body is String ? jsonDecode(body) : body;

    return object is Map<String, Object?> ? object['code'] as String? : null;
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  }
}

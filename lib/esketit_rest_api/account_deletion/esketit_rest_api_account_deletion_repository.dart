import 'dart:convert';

import 'package:esketit_music_app/esketit_rest_api/http_client.dart';
import 'package:esketit_music_app/use_case/account_deletion/account_deletion_repository.dart';

class EsketitRestApiAccountDeletionRepository
    implements AccountDeletionRepository {
  const EsketitRestApiAccountDeletionRepository({
    required HttpClient authenticated,
    required HttpClient unauthenticated,
  }) : _authenticated = authenticated,
       _unauthenticated = unauthenticated;

  final HttpClient _authenticated;
  final HttpClient _unauthenticated;

  @override
  Future<AccountDeletionStatus> request({
    required String password,
    required String receipt,
  }) async {
    final response = await _authenticated.post(
      '/auth/account-deletion',
      body: {'password': password, 'receipt': receipt},
    );

    return switch (response.statusCode) {
      200 || 202 => _parseStatus(_decode(response.response)),
      403 => throw AccountDeletionError.wrongPassword,
      409 => throw AccountDeletionError.lastAdministrator,
      _ => throw AccountDeletionError.unavailable,
    };
  }

  @override
  Future<AccountDeletionStatus?> status(String receipt) async {
    final response = await _unauthenticated.post(
      '/auth/account-deletion/status',
      body: {'receipt': receipt},
    );

    return switch (response.statusCode) {
      200 || 202 => _parseStatus(_decode(response.response)),
      404 => null,
      _ => throw AccountDeletionError.unavailable,
    };
  }

  Object? _decode(Object? value) => value is String ? jsonDecode(value) : value;

  AccountDeletionStatus _parseStatus(Object? value) {
    final json = value! as Map<String, Object?>;
    final completedAt = json['completedAt'] as String?;

    return AccountDeletionStatus(
      requestedAt: DateTime.parse(json['requestedAt']! as String),
      dueAt: DateTime.parse(json['dueAt']! as String),
      completedAt: completedAt == null ? null : DateTime.parse(completedAt),
    );
  }
}

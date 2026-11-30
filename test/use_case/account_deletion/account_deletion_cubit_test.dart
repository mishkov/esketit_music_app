import 'dart:convert';

import 'package:esketit_music_app/use_case/account_deletion/account_deletion_cubit.dart';
import 'package:esketit_music_app/use_case/account_deletion/account_deletion_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('account deletion receipts', () {
    final pending = AccountDeletionStatus(
      requestedAt: DateTime.utc(2026, 11, 1),
      dueAt: DateTime.utc(2026, 11, 8),
    );
    var repository = _DeletionRepository();
    String? storage;
    var signedOut = <int>[];

    AccountDeletionCubit createCubit() {
      final cubit = AccountDeletionCubit(
        repository: repository,
        readReceipt: () async => storage,
        writeReceipt: (value) async => storage = value,
        onAccepted: (accountId) async => signedOut.add(accountId),
      );
      addTearDown(cubit.close);

      return cubit;
    }

    setUp(() {
      repository = _DeletionRepository();
      storage = null;
      signedOut = [];
    });

    test(
      'recovers an accepted request after the HTTP response is lost',
      () async {
        final cubit = createCubit();
        repository.onRequest = (receipt) async {
          final saved = jsonDecode(storage!) as Map<String, Object?>;
          expect(saved['receipt'], receipt);
          repository.results[receipt] = pending;
          throw AccountDeletionError.unavailable;
        };

        await cubit.request(12, 'test password');

        expect(cubit.state.status, same(pending));
        expect(cubit.state.hasReceipt, isTrue);
        expect(signedOut, [12]);

        final restarted = createCubit();
        await restarted.refresh();
        expect(restarted.state.status, same(pending));
        expect(signedOut, [12]);
      },
    );

    test(
      'wrong password keeps the session and clears tentative receipt',
      () async {
        final cubit = createCubit();
        repository.onRequest = (_) async =>
            throw AccountDeletionError.wrongPassword;

        await cubit.request(12, 'wrong password');

        expect(cubit.state.error, AccountDeletionError.wrongPassword);
        expect(cubit.state.busy, isFalse);
        expect(signedOut, isEmpty);
        expect(storage, isNull);
      },
    );

    test('a saved receipt stays visible after an offline restart', () async {
      repository.onRequest = (_) async => pending;
      final cubit = createCubit();
      await cubit.request(12, 'test password');
      repository.isOffline = true;

      final restarted = createCubit();
      await restarted.refresh();

      expect(restarted.state.hasReceipt, isTrue);
      expect(restarted.state.busy, isFalse);
    });
  });
}

class _DeletionRepository implements AccountDeletionRepository {
  Future<AccountDeletionStatus> Function(String)? onRequest;
  final results = <String, AccountDeletionStatus>{};
  bool isOffline = false;

  @override
  Future<AccountDeletionStatus> request({
    required String password,
    required String receipt,
  }) => onRequest!(receipt);

  @override
  Future<AccountDeletionStatus?> status(String receipt) async {
    if (isOffline) throw AccountDeletionError.unavailable;

    return results[receipt];
  }
}

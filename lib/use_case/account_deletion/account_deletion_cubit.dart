import 'dart:convert';
import 'dart:math';

import 'package:bloc/bloc.dart';
import 'package:esketit_music_app/use_case/account_deletion/account_deletion_repository.dart';

class AccountDeletionCubit extends Cubit<AccountDeletionState> {
  AccountDeletionCubit({
    required AccountDeletionRepository repository,
    required Future<String?> Function() readReceipt,
    required Future<void> Function(String?) writeReceipt,
    required Future<void> Function(int) onAccepted,
  }) : _repository = repository,
       _readReceipt = readReceipt,
       _writeReceipt = writeReceipt,
       _onAccepted = onAccepted,
       super(const AccountDeletionState());

  final AccountDeletionRepository _repository;
  final Future<String?> Function() _readReceipt;
  final Future<void> Function(String?) _writeReceipt;
  final Future<void> Function(int) _onAccepted;

  Future<void> refresh() async {
    if (state.busy) return;
    emit(
      AccountDeletionState(
        status: state.status,
        hasReceipt: state.hasReceipt,
        busy: true,
      ),
    );
    _SavedReceipt? saved;
    try {
      saved = await _load();
      if (saved == null) {
        _emit(const AccountDeletionState());

        return;
      }
      final status = await _repository.status(saved.receipt);
      if (status == null && saved.accepted) {
        await _writeReceipt(null);
      } else if (status != null && !saved.accepted) {
        await _onAccepted(saved.accountId);
        await _save(saved, accepted: true);
      }
      _emit(
        AccountDeletionState(
          status: status,
          hasReceipt: status != null || !saved.accepted,
        ),
      );
    } catch (_) {
      _emit(
        AccountDeletionState(
          status: state.status,
          hasReceipt: saved != null || state.hasReceipt,
          error: AccountDeletionError.unavailable,
        ),
      );
    }
  }

  Future<void> request(int accountId, String password) async {
    if (state.busy) return;
    final previousState = state;
    emit(
      AccountDeletionState(
        status: state.status,
        hasReceipt: state.hasReceipt,
        busy: true,
      ),
    );
    _SavedReceipt? saved;
    _SavedReceipt? previous;
    try {
      previous = await _load();
      if (previous != null && previous.accountId == accountId) {
        saved = previous;
      } else {
        final random = Random.secure();
        final receipt = base64Url
            .encode(List<int>.generate(32, (_) => random.nextInt(256)))
            .replaceAll('=', '');
        saved = (accountId: accountId, receipt: receipt, accepted: false);
        await _save(saved, accepted: false);
      }
      final status = await _repository.request(
        password: password,
        receipt: saved.receipt,
      );
      await _accepted(saved, status);
    } on AccountDeletionError catch (error) {
      if (error == AccountDeletionError.wrongPassword ||
          error == AccountDeletionError.lastAdministrator) {
        if (saved != null && previous != saved) {
          try {
            if (previous == null) {
              await _writeReceipt(null);
            } else {
              await _save(previous, accepted: previous.accepted);
            }
          } catch (_) {
            // A failed storage write leaves the new token available to retry.
          }
        }
        _emit(
          AccountDeletionState(
            status: previousState.status,
            hasReceipt: previousState.hasReceipt,
            error: error,
          ),
        );
      } else {
        await _recover(saved);
      }
    } catch (_) {
      await _recover(saved);
    }
  }

  Future<void> _recover(_SavedReceipt? saved) async {
    try {
      if (saved != null) {
        final status = await _repository.status(saved.receipt);
        if (status != null) {
          await _accepted(saved, status);

          return;
        }
      }
    } catch (_) {
      // Keep the saved receipt available for a later status check.
    }
    _emit(
      AccountDeletionState(
        status: state.status,
        hasReceipt: saved != null || state.hasReceipt,
        error: AccountDeletionError.unavailable,
      ),
    );
  }

  Future<void> _accepted(
    _SavedReceipt saved,
    AccountDeletionStatus status,
  ) async {
    try {
      await _onAccepted(saved.accountId);
      await _save(saved, accepted: true);
    } catch (_) {
      // Keep the unconfirmed local receipt so cleanup can retry on next refresh.
    } finally {
      _emit(AccountDeletionState(status: status, hasReceipt: true));
    }
  }

  void _emit(AccountDeletionState value) {
    if (!isClosed) emit(value);
  }

  Future<_SavedReceipt?> _load() async {
    final stored = await _readReceipt();
    if (stored == null) return null;
    final json = jsonDecode(stored) as Map<String, Object?>;

    return (
      accountId: json['accountId']! as int,
      receipt: json['receipt']! as String,
      accepted: json['accepted']! as bool,
    );
  }

  Future<void> _save(_SavedReceipt value, {required bool accepted}) {
    return _writeReceipt(
      jsonEncode({
        'accountId': value.accountId,
        'receipt': value.receipt,
        'accepted': accepted,
      }),
    );
  }
}

typedef _SavedReceipt = ({int accountId, String receipt, bool accepted});

class AccountDeletionState {
  const AccountDeletionState({
    this.status,
    this.hasReceipt = false,
    this.busy = false,
    this.error,
  });

  final AccountDeletionStatus? status;
  final bool hasReceipt;
  final bool busy;
  final AccountDeletionError? error;
}

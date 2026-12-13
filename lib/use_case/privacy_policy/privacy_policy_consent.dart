import 'dart:async';
import 'dart:collection';

import 'package:bloc/bloc.dart';

import 'privacy_policy.dart';

enum PrivacyPolicyStatus { checking, checkFailed, agreementRequired, ready }

final class PrivacyPolicyState {
  const PrivacyPolicyState({
    required this.status,
    this.accountIdentifier,
    this.policy,
    this.accepting = false,
    this.acceptanceFailed = false,
  });

  final PrivacyPolicyStatus status;
  final int? accountIdentifier;
  final PrivacyPolicy? policy;
  final bool accepting;
  final bool acceptanceFailed;
}

final class PrivacyPolicyScopeChanged implements Exception {
  const PrivacyPolicyScopeChanged();
}

final class PrivacyPolicyAccess {
  const PrivacyPolicyAccess._(
    this.version,
    this.accountIdentifier,
    this.ensureCurrent,
  );

  final int version;
  final int? accountIdentifier;
  final void Function() ensureCurrent;
}

final class PrivacyPolicyConsent extends Cubit<PrivacyPolicyState> {
  PrivacyPolicyConsent({
    required Future<int?> Function() resolveAccount,
    required Future<PrivacyPolicy> Function(int? accountIdentifier) fetchPolicy,
    required Future<PrivacyPolicyAcceptance> Function(
      int accountIdentifier,
      int version,
    )
    acceptPolicy,
    required Future<int?> Function() readGuestVersion,
    required Future<void> Function(int) saveGuestVersion,
    required void Function(String) recordBreadcrumb,
    DateTime Function()? now,
    Duration checkInterval = const Duration(hours: 24),
  }) : _resolveAccount = resolveAccount,
       _fetchPolicy = fetchPolicy,
       _acceptPolicy = acceptPolicy,
       _readGuestVersion = readGuestVersion,
       _saveGuestVersion = saveGuestVersion,
       _recordBreadcrumb = recordBreadcrumb,
       _now = now ?? DateTime.now,
       _checkInterval = checkInterval,
       super(const PrivacyPolicyState(status: PrivacyPolicyStatus.checking));

  final Future<int?> Function() _resolveAccount;
  final Future<PrivacyPolicy> Function(int?) _fetchPolicy;
  final Future<PrivacyPolicyAcceptance> Function(int, int) _acceptPolicy;
  final Future<int?> Function() _readGuestVersion;
  final Future<void> Function(int) _saveGuestVersion;
  final void Function(String) _recordBreadcrumb;
  final DateTime Function() _now;
  final Duration _checkInterval;
  final _queue = Queue<_PendingRequest>();
  final _pending = <_PendingRequest>{};
  Future<void>? _check;
  Timer? _timer;
  DateTime? _lastChecked;
  bool _active = false;
  bool _accountKnown = false;
  bool _stopped = false;
  int? _drainingScope;
  int? _accountIdentifier;
  int _scope = 0;
  int _nextRequest = 0;

  void setActive(bool active) {
    if (_stopped) return;
    _active = active;
    _timer?.cancel();
    if (!active) return;

    final lastChecked = _lastChecked;
    if (lastChecked == null ||
        _now().difference(lastChecked) >= _checkInterval) {
      unawaited(check());
    } else {
      _scheduleCheck();
    }
  }

  /// Token rotation keeps the same scope. An identity change cancels all work
  /// owned by the previous account before checking the new account.
  void accountChanged(int? accountIdentifier) {
    if (_stopped ||
        (_accountKnown && accountIdentifier == _accountIdentifier)) {
      return;
    }
    _cancelScope();
    _accountKnown = true;
    _accountIdentifier = accountIdentifier;
    emit(
      PrivacyPolicyState(
        status: PrivacyPolicyStatus.checking,
        accountIdentifier: accountIdentifier,
      ),
    );
    unawaited(check());
  }

  Future<void> check() {
    if (_stopped) return Future<void>.value();
    final pendingCheck = _check;
    if (pendingCheck != null) return pendingCheck;
    if (state.accepting) return Future<void>.value();

    final scope = _scope;
    final operation = Future<void>.microtask(() => _checkPolicy(scope));
    _check = operation;
    _timer?.cancel();
    emit(
      PrivacyPolicyState(
        status: PrivacyPolicyStatus.checking,
        accountIdentifier: _accountIdentifier,
      ),
    );

    return operation;
  }

  Future<void> _checkPolicy(int scope) async {
    try {
      final accountIdentifier = await _resolveAccount();
      _ensureCurrent(scope);
      if (_accountKnown && accountIdentifier != _accountIdentifier) {
        accountChanged(accountIdentifier);

        return;
      }
      _accountKnown = true;
      _accountIdentifier = accountIdentifier;
      final policy = await _fetchPolicy(accountIdentifier);
      _ensureCurrent(scope);
      final accepted = accountIdentifier == null
          ? await _readGuestVersion() == policy.version
          : policy.acceptedAt != null;
      _ensureCurrent(scope);
      _lastChecked = _now();
      _recordBreadcrumb('Privacy policy checked');
      _showPolicy(policy, accepted: accepted);
    } catch (_) {
      if (_stopped || scope != _scope) return;
      _recordBreadcrumb('Privacy policy check failed');
      emit(
        PrivacyPolicyState(
          status: PrivacyPolicyStatus.checkFailed,
          accountIdentifier: _accountIdentifier,
        ),
      );
    } finally {
      if (!_stopped && scope == _scope) {
        _check = null;
        _scheduleCheck();
      }
    }
  }

  Future<void> agree(PrivacyPolicy shownPolicy) async {
    if (_stopped ||
        state.status != PrivacyPolicyStatus.agreementRequired ||
        state.accepting ||
        !identical(shownPolicy, state.policy)) {
      return;
    }
    final scope = _scope;
    final accountIdentifier = _accountIdentifier;
    emit(
      PrivacyPolicyState(
        status: PrivacyPolicyStatus.agreementRequired,
        accountIdentifier: accountIdentifier,
        policy: shownPolicy,
        accepting: true,
      ),
    );

    try {
      if (accountIdentifier == null) {
        await _saveGuestVersion(shownPolicy.version);
      } else {
        final result = await _acceptPolicy(
          accountIdentifier,
          shownPolicy.version,
        );
        _ensureCurrent(scope);
        if (result == PrivacyPolicyAcceptance.policyChanged) {
          _recordBreadcrumb('Privacy policy changed during agreement');
          _showPolicy(shownPolicy, accepted: false);
          await check();

          return;
        }
      }
      _ensureCurrent(scope);
      _recordBreadcrumb('Privacy policy accepted');
      _showPolicy(shownPolicy, accepted: true);
    } catch (_) {
      if (_stopped || scope != _scope) return;
      _recordBreadcrumb('Privacy policy agreement failed');
      emit(
        PrivacyPolicyState(
          status: PrivacyPolicyStatus.agreementRequired,
          accountIdentifier: accountIdentifier,
          policy: shownPolicy,
          acceptanceFailed: true,
        ),
      );
    } finally {
      if (!_stopped && scope == _scope) _scheduleCheck();
    }
  }

  /// Sends ordinary requests immediately when permitted. Unsent and rejected
  /// requests share the same queue and are drained in order after agreement.
  Future<Result> run<Result>(
    Future<Result> Function(PrivacyPolicyAccess access) send, {
    required bool Function(Result) requiresAcceptance,
    Future<void> Function(Result)? discard,
  }) {
    if (_stopped) {
      return Future<Result>.error(const PrivacyPolicyScopeChanged());
    }

    final scope = _scope;
    final result = Completer<Result>();
    final request = _PendingRequest(
      order: _nextRequest++,
      cancel: () => result.completeError(const PrivacyPolicyScopeChanged()),
      send: (version, replayed) async {
        final response = await send(
          PrivacyPolicyAccess._(
            version,
            _accountIdentifier,
            () => _ensureCurrent(scope),
          ),
        );
        if (result.isCompleted) {
          await discard?.call(response);

          return false;
        }
        if (requiresAcceptance(response)) {
          requireRecheck(version);
          if (!replayed) {
            await discard?.call(response);

            return true;
          }
        }
        result.complete(response);

        return false;
      },
      fail: (error, stackTrace) => result.completeError(error, stackTrace),
      isCompleted: () => result.isCompleted,
    );
    _pending.add(request);
    if (_canSend && _drainingScope == null && _queue.isEmpty) {
      unawaited(_send(request));
    } else {
      _queue.addLast(request);
      if (_check == null && state.status == PrivacyPolicyStatus.checking) {
        unawaited(check());
      }
    }

    return result.future;
  }

  bool get _canSend => state.status == PrivacyPolicyStatus.ready;

  Future<void> _send(_PendingRequest request) async {
    try {
      if (await request.send(state.policy!.version, request.replayed) &&
          !request.isCompleted()) {
        request.replayed = true;
        final ordered = [..._queue, request]
          ..sort((first, second) => first.order.compareTo(second.order));
        _queue
          ..clear()
          ..addAll(ordered);
      }
    } catch (error, stackTrace) {
      if (!request.isCompleted()) request.fail(error, stackTrace);
    } finally {
      if (request.isCompleted()) _pending.remove(request);
      _drain();
    }
  }

  void requireRecheck(int attemptedVersion) {
    if (!_canSend || state.policy!.version != attemptedVersion) return;
    _recordBreadcrumb('Server requested privacy policy agreement');
    unawaited(check());
  }

  void _showPolicy(PrivacyPolicy policy, {required bool accepted}) {
    emit(
      PrivacyPolicyState(
        status: accepted
            ? PrivacyPolicyStatus.ready
            : PrivacyPolicyStatus.agreementRequired,
        accountIdentifier: _accountIdentifier,
        policy: policy,
      ),
    );
    _drain();
  }

  void _drain() {
    if (!_canSend || _drainingScope != null || _queue.isEmpty) return;
    _drainingScope = _scope;
    unawaited(_drainQueue(_scope));
  }

  Future<void> _drainQueue(int scope) async {
    try {
      while (scope == _scope && _canSend && _queue.isNotEmpty) {
        await _send(_queue.removeFirst());
      }
    } finally {
      if (_drainingScope == scope) {
        _drainingScope = null;
        _drain();
      }
    }
  }

  void _scheduleCheck() {
    _timer?.cancel();
    if (!_active || _stopped || state.accepting) return;
    final lastChecked = _lastChecked;
    final remaining =
        lastChecked == null || state.status == PrivacyPolicyStatus.checkFailed
        ? _checkInterval
        : _checkInterval - _now().difference(lastChecked);
    _timer = Timer(remaining, () => unawaited(check()));
  }

  void Function() captureScope() {
    final scope = _scope;

    return () => _ensureCurrent(scope);
  }

  void _ensureCurrent(int scope) {
    if (_stopped || scope != _scope) throw const PrivacyPolicyScopeChanged();
  }

  void _cancelScope() {
    _scope++;
    _drainingScope = null;
    _check = null;
    _lastChecked = null;
    _timer?.cancel();
    for (final request in _pending) {
      if (!request.isCompleted()) request.cancel();
    }
    _pending.clear();
    _queue.clear();
  }

  void stop() {
    if (_stopped) return;
    _stopped = true;
    _cancelScope();
  }

  @override
  Future<void> close() {
    stop();

    return super.close();
  }
}

final class _PendingRequest {
  _PendingRequest({
    required this.cancel,
    required this.send,
    required this.fail,
    required this.isCompleted,
    required this.order,
  });

  final void Function() cancel;
  final Future<bool> Function(int version, bool replayed) send;
  final void Function(Object error, StackTrace stackTrace) fail;
  final bool Function() isCompleted;
  final int order;
  bool replayed = false;
}

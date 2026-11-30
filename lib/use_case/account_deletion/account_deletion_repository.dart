class AccountDeletionStatus {
  const AccountDeletionStatus({
    required this.requestedAt,
    required this.dueAt,
    this.completedAt,
  });

  final DateTime requestedAt;
  final DateTime dueAt;
  final DateTime? completedAt;
}

enum AccountDeletionError implements Exception {
  wrongPassword,
  lastAdministrator,
  unavailable,
}

abstract interface class AccountDeletionRepository {
  Future<AccountDeletionStatus> request({
    required String password,
    required String receipt,
  });

  Future<AccountDeletionStatus?> status(String receipt);
}

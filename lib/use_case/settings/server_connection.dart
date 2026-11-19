import 'settings_storage.dart';

enum ServerConnectionFailure { invalidAddress, unavailable, savingFailed }

final class ServerConnectionException implements Exception {
  const ServerConnectionException(this.failure);

  final ServerConnectionFailure failure;
}

final class ServerConnection {
  const ServerConnection({
    required SettingsStorage settingsStorage,
    required Uri Function(String) parseAddress,
    required Future<void> Function(Uri) verifyConnection,
  }) : _settingsStorage = settingsStorage,
       _parseAddress = parseAddress,
       _verifyConnection = verifyConnection;

  final SettingsStorage _settingsStorage;
  final Uri Function(String) _parseAddress;
  final Future<void> Function(Uri) _verifyConnection;

  Future<Uri?> restore() async {
    final savedUri = await _settingsStorage.getServerUri();
    if (savedUri == null) return null;

    try {
      return _parseAddress(savedUri.toString());
    } on FormatException {
      return null;
    }
  }

  Future<Uri> connect(String address, {Uri? currentServer}) async {
    final Uri server;
    try {
      server = _parseAddress(address);
    } on FormatException {
      throw const ServerConnectionException(
        ServerConnectionFailure.invalidAddress,
      );
    }
    if (server == currentServer) return server;

    try {
      await _verifyConnection(server);
    } catch (_) {
      throw const ServerConnectionException(
        ServerConnectionFailure.unavailable,
      );
    }

    try {
      await _settingsStorage.setServerUri(server);
    } catch (_) {
      throw const ServerConnectionException(
        ServerConnectionFailure.savingFailed,
      );
    }

    return server;
  }
}

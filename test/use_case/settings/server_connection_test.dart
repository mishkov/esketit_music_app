import 'package:esketit_music_app/key_value_storage/shared/key_value_storage.dart';
import 'package:esketit_music_app/unassigned_layer/base_uri_configuration.dart';
import 'package:esketit_music_app/unassigned_layer/key_value_settings_storage.dart';
import 'package:esketit_music_app/use_case/settings/server_connection.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final server = Uri.parse('https://music.example.com/api/');

  test(
    'first launch stays disconnected until the user confirms a server',
    () async {
      final settings = KeyValueSettingsStorage(
        keyValueStorage: _MemoryStorage(),
      );
      final verified = <Uri>[];
      final connection = ServerConnection(
        settingsStorage: settings,
        parseAddress: BaseUriConfiguration.parseServerAddress,
        verifyConnection: (uri) async => verified.add(uri),
      );

      expect(await connection.restore(), isNull);
      expect(verified, isEmpty);
      expect(await connection.connect('music.example.com'), server);
      expect(await connection.restore(), server);
      expect(
        await connection.connect(
          'https://music.example.com/api',
          currentServer: server,
        ),
        server,
      );
      expect(verified, [server]);
    },
  );

  test(
    'failed verification leaves the previously selected server saved',
    () async {
      final settings = KeyValueSettingsStorage(
        keyValueStorage: _MemoryStorage(),
      );
      await settings.setServerUri(server);
      final connection = ServerConnection(
        settingsStorage: settings,
        parseAddress: BaseUriConfiguration.parseServerAddress,
        verifyConnection: (_) async => throw StateError('Server not available'),
      );

      await expectLater(
        connection.connect('other.example.com', currentServer: server),
        throwsA(
          isA<ServerConnectionException>().having(
            (error) => error.failure,
            'failure',
            ServerConnectionFailure.unavailable,
          ),
        ),
      );
      expect(await connection.restore(), server);
    },
  );
}

class _MemoryStorage implements KeyValueStorage {
  final _values = <String, String>{};

  @override
  Future<String?> getString(String key) async => _values[key];

  @override
  Future<void> setString(String key, String value) async =>
      _values[key] = value;
}

import 'package:esketit_music_app/unassigned_layer/base_uri_configuration.dart';
import 'package:esketit_music_app/unassigned_layer/server_storage_identifier.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('iOS server address', () {
    test('normalizes a hostname, port, and existing API path', () {
      expect(
        BaseUriConfiguration.parseServerAddress(
          ' MUSIC.example.com:8443/library/api ',
        ),
        Uri.parse('https://music.example.com:8443/library/api/'),
      );
    });

    test('rejects invalid addresses and values with credentials', () {
      for (final value in [
        '',
        'http://music.example.com',
        '/api/',
        'https://name:password@music.example.com',
        'https://music.example.com?key=value',
        'https://music.example.com#section',
        'https://music.example.com:65536',
      ]) {
        expect(
          () => BaseUriConfiguration.parseServerAddress(value),
          throwsFormatException,
          reason: value,
        );
      }
    });

    test('uses existing storage only for the original server', () {
      String? identify(String address) => serverStorageIdentifier(
        BaseUriConfiguration.parseServerAddress(address),
      );

      expect(identify('ESKETITMUSIC.ONLINE:443/api'), isNull);
      expect(identify('esketitmusic.online:8443'), isNotNull);
      expect(identify('esketitmusic.online/separate'), isNotNull);
      expect(
        identify('new.example.com'),
        identify('https://new.example.com/api/'),
      );
      expect(identify('new.example.com'), isNot(identify('other.example.com')));
    });
  });

  test('parse appends api suffix when the value contains scheme and host', () {
    expect(
      BaseUriConfiguration.parse('http://localhost:8080'),
      Uri.parse('http://localhost:8080/api/'),
    );
  });

  test('parse keeps an existing api suffix for absolute URLs', () {
    expect(
      BaseUriConfiguration.parse('http://localhost:8080/api'),
      Uri.parse('http://localhost:8080/api/'),
    );
  });

  test('parse keeps an existing api suffix for root-relative URLs', () {
    expect(BaseUriConfiguration.parse('/api/'), Uri.parse('/api/'));
  });

  test('parse throws when the value is an ambiguous relative path', () {
    expect(
      () => BaseUriConfiguration.parse('localhost:8080'),
      throwsA(isA<FormatException>()),
    );
  });

  test('parse throws when the root-relative value contains a query', () {
    expect(
      () => BaseUriConfiguration.parse('/api/?debug=true'),
      throwsA(isA<FormatException>()),
    );
  });
}

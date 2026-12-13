import 'dart:io';

import 'package:esketit_music_app/esketit_rest_api/privacy_policy/privacy_policy_media_client.dart';

/// Supplies local files to the native player when the app cannot listen on a
/// loopback socket. Remote files are fetched only for the selected track.
final class BufferedPlaybackMedia {
  BufferedPlaybackMedia(this._client);

  final PrivacyPolicyMediaClient _client;
  Future<Directory>? _directory;

  void Function() captureScope() => _client.captureScope();

  Future<Directory> createTrackDirectory() async {
    final directory = await (_directory ??= Directory.systemTemp.createTemp(
      'esketit-playback-',
    ));

    return directory.createTemp('track-');
  }

  Future<Uri> cache(
    Uri uri,
    Directory directory, {
    required String name,
    required void Function() ensureCurrent,
  }) async {
    if (uri.scheme != 'http' && uri.scheme != 'https') return uri;

    final response = await _client.open(
      uri,
      ensureSourceCurrent: ensureCurrent,
    );
    if (response.statusCode != 200) {
      await response.stream.listen(null).cancel();
      throw StateError(
        'Unable to load playback media (${response.statusCode})',
      );
    }
    final extension =
        RegExp(r'\.[a-zA-Z0-9]{1,8}$').firstMatch(uri.path)?.group(0) ?? '';
    final file = File.fromUri(directory.uri.resolve('$name$extension'));
    final output = file.openWrite();
    try {
      await output.addStream(response.stream);
    } finally {
      await output.close();
    }
    ensureCurrent();

    return file.uri;
  }

  Future<void> delete(Directory directory) async {
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // The directory may have been removed during player disposal.
    }
  }

  Future<void> close() async {
    final directory = await _directory;
    if (directory != null) await delete(directory);
  }
}

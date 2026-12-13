import 'dart:typed_data';

final class RemoteMedia {
  const RemoteMedia({required this.bytes, required this.contentType});

  final Uint8List bytes;
  final String contentType;
}

typedef RemoteMediaLoader = Future<RemoteMedia> Function(Uri uri);

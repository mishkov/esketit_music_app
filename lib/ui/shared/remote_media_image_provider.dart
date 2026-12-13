import 'dart:ui' as ui;

import 'package:esketit_music_app/use_case/privacy_policy/remote_media.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

final class RemoteMediaImageProvider
    extends ImageProvider<RemoteMediaImageProvider> {
  const RemoteMediaImageProvider(this.uri, this.loader);

  final Uri uri;
  final RemoteMediaLoader loader;

  @override
  Future<RemoteMediaImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    RemoteMediaImageProvider key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: _decode(key, decode), scale: 1);

  static Future<ui.Codec> _decode(
    RemoteMediaImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    final media = await key.loader(key.uri);

    return decode(await ui.ImmutableBuffer.fromUint8List(media.bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is RemoteMediaImageProvider &&
      other.uri == uri &&
      other.loader == loader;

  @override
  int get hashCode => Object.hash(uri, loader);
}

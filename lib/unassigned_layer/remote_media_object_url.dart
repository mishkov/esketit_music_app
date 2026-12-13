import 'dart:js_interop';

import 'package:esketit_music_app/use_case/privacy_policy/remote_media.dart';
import 'package:web/web.dart';

String createRemoteMediaObjectUrl(RemoteMedia media) => URL.createObjectURL(
  Blob(
    <BlobPart>[media.bytes.toJS].toJS,
    BlobPropertyBag(type: media.contentType),
  ),
);

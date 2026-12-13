import 'package:esketit_music_app/unassigned_layer/remote_media_object_url.dart';
import 'package:esketit_music_app/use_case/privacy_policy/remote_media.dart';
import 'package:web/web.dart' as web;

Future<void> triggerTrackDownload(
  Uri uri,
  String fileName,
  RemoteMediaLoader loader,
) async {
  final objectUrl = createRemoteMediaObjectUrl(await loader(uri));
  try {
    final anchor = web.HTMLAnchorElement()
      ..href = objectUrl
      ..download = fileName
      ..style.display = 'none';
    web.document.body?.appendChild(anchor);
    anchor.click();
    anchor.remove();
  } finally {
    await Future<void>.delayed(const Duration(seconds: 1));
    web.URL.revokeObjectURL(objectUrl);
  }
}

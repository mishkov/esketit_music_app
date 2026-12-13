import 'package:esketit_music_app/esketit_rest_api/privacy_policy/privacy_policy_media_client.dart';
import 'package:esketit_music_app/unassigned_layer/html_audio_element_audio_player.dart';
import 'package:esketit_music_app/use_case/downloads/downloaded_library_storage.dart';
import 'package:esketit_music_app/use_case/player/audio_player.dart';

Future<AudioPlayer> createAudioPlayer({
  Uri? baseUri,
  PrivacyPolicyMediaClient? mediaClient,
  DownloadedLibraryStorage? downloadedLibraryStorage,
}) async {
  return HtmlAudioElementAudioPlayer(
    baseUri: baseUri,
    mediaClient: mediaClient,
  );
}

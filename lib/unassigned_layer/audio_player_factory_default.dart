import 'dart:io';

import 'package:esketit_music_app/esketit_rest_api/privacy_policy/privacy_policy_media_client.dart';
import 'package:esketit_music_app/unassigned_layer/buffered_playback_media.dart';
import 'package:esketit_music_app/unassigned_layer/download_aware_audio_player.dart';
import 'package:esketit_music_app/unassigned_layer/just_audio_audio_player.dart';
import 'package:esketit_music_app/unassigned_layer/native_playback_media_proxy.dart';
import 'package:esketit_music_app/use_case/downloads/downloaded_library_storage.dart';
import 'package:esketit_music_app/use_case/player/audio_player.dart';

Future<AudioPlayer> createAudioPlayer({
  Uri? baseUri,
  PrivacyPolicyMediaClient? mediaClient,
  DownloadedLibraryStorage? downloadedLibraryStorage,
}) async {
  final useBufferedMedia = mediaClient != null && Platform.isMacOS;
  final player = JustAudioAudioPlayer(
    baseUri: baseUri,
    mediaProxy: mediaClient == null || useBufferedMedia
        ? null
        : await NativePlaybackMediaProxy.start(mediaClient),
    bufferedMedia: useBufferedMedia ? BufferedPlaybackMedia(mediaClient) : null,
  );
  if (downloadedLibraryStorage == null) {
    return player;
  }

  return DownloadAwareAudioPlayer(
    delegate: player,
    downloadedLibraryStorage: downloadedLibraryStorage,
  );
}

import 'dart:async';
import 'dart:io';

import 'package:esketit_music_app/domain/track.dart';
import 'package:esketit_music_app/domain/file/local_file.dart';
import 'package:esketit_music_app/unassigned_layer/buffered_playback_media.dart';
import 'package:esketit_music_app/unassigned_layer/http_file.dart';
import 'package:esketit_music_app/unassigned_layer/native_playback_media_proxy.dart';
import 'package:esketit_music_app/use_case/player/audio_player.dart';
import 'package:esketit_music_app/use_case/player/playback_repeat_mode.dart';
import 'package:esketit_music_app/use_case/privacy_policy/privacy_policy_consent.dart';
import 'package:just_audio/just_audio.dart' as just_audio;
import 'package:just_audio_background/just_audio_background.dart';

class JustAudioAudioPlayer implements AudioPlayer {
  final just_audio.AudioPlayer _audioPlayer;
  final Uri? _baseUri;
  final NativePlaybackMediaProxy? _mediaProxy;
  final BufferedPlaybackMedia? _bufferedMedia;
  final _bufferedIndexChanges = StreamController<int?>.broadcast();
  StreamSubscription<just_audio.ProcessingState>? _completionSubscription;
  Directory? _bufferedTrackDirectory;
  void Function()? _ensureBufferedQueueCurrent;
  int? _bufferedIndex;
  int _loadRevision = 0;
  bool _loadingBufferedTrack = false;
  List<Track> _queue = const [];
  PlaybackRepeatMode _repeatMode = PlaybackRepeatMode.off;

  JustAudioAudioPlayer({
    just_audio.AudioPlayer? audioPlayer,
    Uri? baseUri,
    NativePlaybackMediaProxy? mediaProxy,
    BufferedPlaybackMedia? bufferedMedia,
  }) : _audioPlayer = audioPlayer ?? just_audio.AudioPlayer(),
       _baseUri = baseUri,
       _mediaProxy = mediaProxy,
       _bufferedMedia = bufferedMedia {
    if (bufferedMedia != null) {
      _completionSubscription = _audioPlayer.processingStateStream.listen(
        _onProcessingState,
      );
    }
  }

  @override
  Duration get currentPosition => _audioPlayer.position;

  @override
  int? get currentIndex =>
      _bufferedMedia == null ? _audioPlayer.currentIndex : _bufferedIndex;

  Stream<int?> get _bufferedIndexes => Stream.multi((controller) {
    controller.add(_bufferedIndex);
    final subscription = _bufferedIndexChanges.stream.listen(controller.add);
    controller.onCancel = subscription.cancel;
  });

  @override
  Stream<bool> get isPlayingStream => _audioPlayer.playingStream;

  @override
  Stream<Duration?> get durationStream => _audioPlayer.durationStream;

  @override
  Stream<bool> get hasNextTrackStream => _bufferedMedia != null
      ? _bufferedIndexes
            .map(
              (index) =>
                  index != null &&
                  (index < _queue.length - 1 ||
                      _repeatMode == PlaybackRepeatMode.queue),
            )
            .distinct()
      : _audioPlayer.sequenceStateStream.map((state) {
          final index = state.currentIndex;

          return index != null &&
              index >= 0 &&
              (index < state.sequence.length - 1 ||
                  state.loopMode == just_audio.LoopMode.all);
        }).distinct();

  @override
  Stream<bool> get hasPreviousTrackStream => _bufferedMedia != null
      ? _bufferedIndexes
            .map(
              (index) =>
                  index != null &&
                  (index > 0 || _repeatMode == PlaybackRepeatMode.queue),
            )
            .distinct()
      : _audioPlayer.sequenceStateStream.map((state) {
          final index = state.currentIndex;

          return index != null &&
              index >= 0 &&
              (index > 0 || state.loopMode == just_audio.LoopMode.all);
        }).distinct();

  @override
  Stream<Track?> get currentTrackStream =>
      (_bufferedMedia == null
              ? _audioPlayer.currentIndexStream
              : _bufferedIndexes)
          .map((index) {
            if (index == null || index < 0 || index >= _queue.length) {
              return null;
            }

            return _queue[index];
          })
          .distinct();

  @override
  Stream<Duration> get positionStream => _audioPlayer.positionStream;

  @override
  Future<void> beginPlayingQueue(
    List<Track> tracks, {
    required int initialIndex,
  }) async {
    if (tracks.isEmpty) {
      throw StateError('Playback queue must not be empty');
    }
    if (initialIndex < 0 || initialIndex >= tracks.length) {
      throw RangeError.index(initialIndex, tracks, 'initialIndex');
    }

    _mediaProxy?.clearSources();
    _queue = List<Track>.unmodifiable(tracks);
    final bufferedMedia = _bufferedMedia;
    if (bufferedMedia != null) {
      _ensureBufferedQueueCurrent = bufferedMedia.captureScope();
      if (await _loadBufferedTrack(initialIndex)) await _audioPlayer.play();

      return;
    }

    await _audioPlayer.setAudioSources(
      _queue.map(_buildAudioSource).toList(growable: false),
      initialIndex: initialIndex,
    );
    await _audioPlayer.play();
  }

  @override
  Future<void> appendToQueue(List<Track> tracks) async {
    if (tracks.isEmpty) {
      return;
    }

    _queue = List<Track>.unmodifiable([..._queue, ...tracks]);
    if (_bufferedMedia != null) {
      _bufferedIndexChanges.add(_bufferedIndex);

      return;
    }

    await _audioPlayer.addAudioSources(
      tracks.map(_buildAudioSource).toList(growable: false),
    );
  }

  @override
  Future<void> removeTracks(Set<int> trackIds) async {
    if (trackIds.isEmpty) {
      return;
    }
    final indexesToRemove = <int>[
      for (var index = _queue.length - 1; index >= 0; index--)
        if (trackIds.contains(_queue[index].id)) index,
    ];
    if (_bufferedMedia != null) {
      await _removeBufferedTracks(indexesToRemove);

      return;
    }
    for (final index in indexesToRemove) {
      final previousQueue = _queue;
      final updatedQueue = previousQueue.toList()..removeAt(index);
      _queue = List<Track>.unmodifiable(updatedQueue);

      try {
        await _audioPlayer.removeAudioSourceAt(index);
      } catch (_) {
        _queue = previousQueue;
        rethrow;
      }
    }
  }

  @override
  Future<void> removeUpcomingTracks(Set<int> trackIds) async {
    final safeCurrentIndex = currentIndex;
    if (safeCurrentIndex == null || trackIds.isEmpty) {
      return;
    }

    final indexesToRemove = <int>[
      for (var index = _queue.length - 1; index > safeCurrentIndex; index--)
        if (trackIds.contains(_queue[index].id)) index,
    ];
    if (_bufferedMedia != null) {
      await _removeBufferedTracks(indexesToRemove);

      return;
    }
    for (final index in indexesToRemove) {
      final previousQueue = _queue;
      final updatedQueue = previousQueue.toList()..removeAt(index);
      _queue = List<Track>.unmodifiable(updatedQueue);

      try {
        await _audioPlayer.removeAudioSourceAt(index);
      } catch (_) {
        _queue = previousQueue;
        rethrow;
      }
    }
  }

  @override
  Future<void> dispose() async {
    _loadRevision++;
    await _completionSubscription?.cancel();
    await _bufferedIndexChanges.close();
    try {
      await _audioPlayer.dispose();
    } finally {
      await _mediaProxy?.close();
      await _bufferedMedia?.close();
    }
  }

  @override
  Future<void> seekTo(Duration position) async {
    await _audioPlayer.seek(position);
  }

  @override
  Future<void> setRepeatMode(PlaybackRepeatMode repeatMode) async {
    await _audioPlayer.setLoopMode(switch (repeatMode) {
      PlaybackRepeatMode.off => just_audio.LoopMode.off,
      PlaybackRepeatMode.queue =>
        _bufferedMedia == null
            ? just_audio.LoopMode.all
            : just_audio.LoopMode.off,
      PlaybackRepeatMode.track => just_audio.LoopMode.one,
    });
    _repeatMode = repeatMode;
    if (_bufferedMedia != null) _bufferedIndexChanges.add(_bufferedIndex);
  }

  @override
  Future<void> stop() async {
    _loadRevision++;
    _loadingBufferedTrack = false;
    await _audioPlayer.stop();
  }

  @override
  Future<void> skipToNextTrack() async {
    final index = currentIndex;
    if (index == null || _queue.isEmpty) {
      return;
    }
    if (index < _queue.length - 1) {
      await _skipToIndex(index + 1);

      return;
    }
    if (_repeatMode == PlaybackRepeatMode.queue) {
      await _skipToIndex(0);
    }
  }

  @override
  Future<void> skipToPreviousTrack() async {
    final index = currentIndex;
    if (index == null || _queue.isEmpty) {
      return;
    }
    if (index > 0) {
      await _skipToIndex(index - 1);

      return;
    }
    if (_repeatMode == PlaybackRepeatMode.queue) {
      await _skipToIndex(_queue.length - 1);
    }
  }

  Uri _extractTrackUri(Track track) {
    final file = track.file;
    if (file is LocalFile) {
      if (file.path.isEmpty) {
        throw StateError('Local track file path is empty');
      }

      return Uri.file(file.path);
    }
    if (file is HttpFile) {
      final path = file.uri.toString();
      if (path.isEmpty) {
        throw StateError('Track file path is empty');
      }

      return _resolveTrackUri(path);
    }

    throw StateError('Unsupported track file type: ${file.runtimeType}');
  }

  Uri _resolveTrackUri(String path) {
    final candidate = Uri.tryParse(path);
    if (candidate != null && candidate.hasScheme) {
      return candidate;
    }

    if (_baseUri == null) {
      throw StateError('Relative track path requires baseUri: $path');
    }

    return _baseUri.resolve(path);
  }

  Uri? _extractImageUri(Track track) {
    final image = track.image;
    if (image is LocalFile) {
      return image.path.isEmpty ? null : Uri.file(image.path);
    }
    if (image is HttpFile) {
      final imagePath = image.uri.toString();
      if (imagePath.isEmpty) {
        return null;
      }

      return _resolveTrackUri(imagePath);
    }

    return null;
  }

  @override
  Future<void> togglePlay() async {
    if (_audioPlayer.playing) {
      await _audioPlayer.pause();

      return;
    }
    if (_bufferedMedia != null) {
      _ensureBufferedQueueCurrent?.call();
      if (_audioPlayer.processingState ==
          just_audio.ProcessingState.completed) {
        await _audioPlayer.seek(Duration.zero);
      }
    }
    await _audioPlayer.play();
  }

  Future<void> _skipToIndex(int index) async {
    if (_bufferedMedia == null) {
      await _audioPlayer.seek(Duration.zero, index: index);

      return;
    }
    final shouldPlay = _audioPlayer.playing;
    if (await _loadBufferedTrack(index) && shouldPlay) {
      unawaited(_audioPlayer.play());
    }
  }

  void _onProcessingState(just_audio.ProcessingState state) {
    if (state == just_audio.ProcessingState.completed &&
        _audioPlayer.playing &&
        !_loadingBufferedTrack) {
      unawaited(_advanceBufferedQueue());
    }
  }

  Future<void> _advanceBufferedQueue() async {
    try {
      final index = _bufferedIndex;
      if (index != null &&
          (index < _queue.length - 1 ||
              _repeatMode == PlaybackRepeatMode.queue)) {
        await _skipToIndex((index + 1) % _queue.length);
      } else {
        await _audioPlayer.pause();
      }
    } catch (error, stackTrace) {
      if (error is! PrivacyPolicyScopeChanged) {
        Zone.current.handleUncaughtError(error, stackTrace);
      }
    }
  }

  Future<void> _removeBufferedTracks(List<int> indexes) async {
    if (indexes.isEmpty) return;
    final previousIndex = _bufferedIndex;
    final tracks = _queue.toList();
    for (final index in indexes) {
      tracks.removeAt(index);
    }
    _queue = List.unmodifiable(tracks);
    if (previousIndex != null && indexes.contains(previousIndex)) {
      _bufferedIndex = null;
      await stop();
    } else if (previousIndex != null) {
      _bufferedIndex =
          previousIndex -
          indexes.where((index) => index < previousIndex).length;
    }
    _bufferedIndexChanges.add(_bufferedIndex);
  }

  Future<bool> _loadBufferedTrack(int index) async {
    final media = _bufferedMedia!;
    final loadingQueue = _queue;
    final track = loadingQueue[index];
    final revision = ++_loadRevision;
    final ensureQueueCurrent = _ensureBufferedQueueCurrent;
    void ensureCurrent() {
      if (revision != _loadRevision) throw const PrivacyPolicyScopeChanged();
      ensureQueueCurrent?.call();
    }

    _loadingBufferedTrack = true;
    Directory? directory;
    try {
      await _audioPlayer.pause();
      final audio = _extractTrackUri(track);
      final artwork = _extractImageUri(track);
      directory = await media.createTrackDirectory();
      final audioFile = await media.cache(
        audio,
        directory,
        name: 'audio',
        ensureCurrent: ensureCurrent,
      );
      final artworkFile = artwork == null
          ? null
          : await _cacheArtwork(media, artwork, directory, ensureCurrent);
      ensureCurrent();
      await _audioPlayer.setAudioSource(
        _buildAudioSource(
          track,
          audioUri: audioFile,
          artworkUri: artworkFile,
          useBufferedArtwork: true,
        ),
      );
      ensureCurrent();
      final loadedIndex = identical(_queue, loadingQueue)
          ? index
          : _queue.indexOf(track);
      if (loadedIndex < 0) {
        await _audioPlayer.stop();

        return false;
      }
      final previous = _bufferedTrackDirectory;
      _bufferedTrackDirectory = directory;
      _bufferedIndex = loadedIndex;
      _bufferedIndexChanges.add(_bufferedIndex);
      if (previous != null) await media.delete(previous);

      return true;
    } on PrivacyPolicyScopeChanged {
      if (revision == _loadRevision) rethrow;

      return false;
    } finally {
      if (revision == _loadRevision) _loadingBufferedTrack = false;
      if (directory != null && directory != _bufferedTrackDirectory) {
        await media.delete(directory);
      }
    }
  }

  Future<Uri?> _cacheArtwork(
    BufferedPlaybackMedia media,
    Uri artwork,
    Directory directory,
    void Function() ensureCurrent,
  ) async {
    try {
      return await media.cache(
        artwork,
        directory,
        name: 'artwork',
        ensureCurrent: ensureCurrent,
      );
    } catch (_) {
      ensureCurrent();

      return null;
    }
  }

  just_audio.AudioSource _buildAudioSource(
    Track track, {
    Uri? audioUri,
    Uri? artworkUri,
    bool useBufferedArtwork = false,
  }) {
    final uri = audioUri ?? _extractTrackUri(track);
    final imageUri = useBufferedArtwork ? artworkUri : _extractImageUri(track);

    return just_audio.AudioSource.uri(
      _mediaProxy?.register(uri) ?? uri,
      tag: MediaItem(
        id: uri.toString(),
        album: 'Esketit Music',
        title: track.name,
        artist: track.authors.map((author) => author.currentName).join(', '),
        artUri: imageUri == null
            ? null
            : _mediaProxy?.register(imageUri) ?? imageUri,
      ),
    );
  }
}

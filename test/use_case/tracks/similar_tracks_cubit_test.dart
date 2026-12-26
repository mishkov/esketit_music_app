import 'dart:async';

import 'package:esketit_music_app/domain/track.dart';
import 'package:esketit_music_app/errors/error_reporter/app_error.dart';
import 'package:esketit_music_app/errors/error_reporter/breadcrumb.dart';
import 'package:esketit_music_app/errors/error_reporter/error_reporter.dart';
import 'package:esketit_music_app/use_case/tracks/track_details/bloc/similar_tracks_cubit.dart';
import 'package:esketit_music_app/use_case/tracks/tracks_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('emits similar tracks for the displayed track', () async {
    final matches = [_FakeTrack()];
    final storage = _FakeTracksStorage((trackId) async {
      expect(trackId, 42);

      return matches;
    });
    final cubit = SimilarTracksCubit(
      tracksStorage: storage,
      errorReporter: _FakeErrorReporter(),
    );
    addTearDown(cubit.close);

    await cubit.load(42);

    expect(cubit.state, matches);
  });

  test('reports request failures and leaves matches empty', () async {
    final failure = StateError('Server unavailable');
    final reporter = _FakeErrorReporter();
    final cubit = SimilarTracksCubit(
      tracksStorage: _FakeTracksStorage((_) async => throw failure),
      errorReporter: reporter,
    );
    addTearDown(cubit.close);

    await cubit.load(42);

    expect(cubit.state, isEmpty);
    expect(reporter.errors.single.cause, failure);
  });

  test('ignores a response after the screen closes its cubit', () async {
    final requestStarted = Completer<void>();
    final response = Completer<List<Track>>();
    final reporter = _FakeErrorReporter();
    final cubit = SimilarTracksCubit(
      tracksStorage: _FakeTracksStorage((_) {
        requestStarted.complete();

        return response.future;
      }),
      errorReporter: reporter,
    );

    final load = cubit.load(42);
    await requestStarted.future;
    await cubit.close();
    response.complete([_FakeTrack()]);
    await load;

    expect(cubit.state, isEmpty);
    expect(reporter.errors, isEmpty);
  });
}

class _FakeTracksStorage extends Fake implements TracksStorage {
  _FakeTracksStorage(this.loadSimilar);

  final Future<List<Track>> Function(int) loadSimilar;

  @override
  Future<List<Track>> getSimilarTracks({required int trackId}) {
    return loadSimilar(trackId);
  }
}

class _FakeTrack extends Fake implements Track {}

class _FakeErrorReporter implements ErrorReporter {
  final errors = <AppError>[];

  @override
  Future<void> addBreadcrumb(Breadcrumb breadcrumb) async {}

  @override
  Future<void> reportError(AppError error) async {
    errors.add(error);
  }

  @override
  Future<void> setUserId(String? id) async {}
}

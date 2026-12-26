import 'package:esketit_music_app/domain/track.dart';
import 'package:esketit_music_app/errors/error_reporter/app_error.dart';
import 'package:esketit_music_app/errors/error_reporter/app_error_level.dart';
import 'package:esketit_music_app/errors/error_reporter/breadcrumb.dart';
import 'package:esketit_music_app/errors/error_reporter/category.dart';
import 'package:esketit_music_app/errors/error_reporter/error_reporter.dart';
import 'package:esketit_music_app/use_case/tracks/tracks_storage.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class SimilarTracksCubit extends Cubit<List<Track>> {
  SimilarTracksCubit({
    required TracksStorage tracksStorage,
    required ErrorReporter errorReporter,
  }) : _tracksStorage = tracksStorage,
       _errorReporter = errorReporter,
       super(const []);

  final TracksStorage _tracksStorage;
  final ErrorReporter _errorReporter;

  Future<void> load(int trackId) async {
    try {
      await _errorReporter.addBreadcrumb(
        Breadcrumb(
          message: 'Load tracks with similar genres',
          category: Category.http,
          data: {'trackId': trackId},
        ),
      );
      final tracks = await _tracksStorage.getSimilarTracks(trackId: trackId);
      if (!isClosed && tracks.isNotEmpty) {
        emit(tracks);
      }
    } catch (error, stackTrace) {
      await _errorReporter.reportError(
        AppError(
          'Failed to load tracks with similar genres for track $trackId',
          level: const AppErrorLevel.regular(),
          cause: error,
          stackTrace: stackTrace,
        ),
      );
    }
  }
}

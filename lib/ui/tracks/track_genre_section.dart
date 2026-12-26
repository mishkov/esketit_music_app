import 'package:esketit_music_app/domain/track.dart';
import 'package:esketit_music_app/errors/error_reporter/error_reporter.dart';
import 'package:esketit_music_app/l10n/app_localizations_build_context_extension.dart';
import 'package:esketit_music_app/ui/tracks/track_list_card.dart';
import 'package:esketit_music_app/use_case/tracks/track_details/bloc/similar_tracks_cubit.dart';
import 'package:esketit_music_app/use_case/tracks/tracks_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class TrackGenreSection extends StatelessWidget {
  const TrackGenreSection({required this.track, super.key});

  final Track track;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final genre in track.genres) Chip(label: Text(genre)),
            ],
          ),
          BlocProvider(
            create: (context) => SimilarTracksCubit(
              tracksStorage: context.read<TracksStorage>(),
              errorReporter: context.read<ErrorReporter>(),
            )..load(track.id),
            child: BlocBuilder<SimilarTracksCubit, List<Track>>(
              builder: (context, tracks) {
                if (tracks.isEmpty) {
                  return const SizedBox.shrink();
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 16),
                    Text(
                      context.l10n.trackScreenSimilarTracksTitle,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 12),
                    for (final similarTrack in tracks)
                      TrackListCard(
                        key: ValueKey(similarTrack.id),
                        track: similarTrack,
                        queue: tracks,
                        showImage: true,
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

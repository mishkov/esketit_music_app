import 'package:esketit_music_app/domain/track.dart';
import 'package:esketit_music_app/l10n/app_localizations_build_context_extension.dart';
import 'package:esketit_music_app/ui/auth/login_required_prompt_scope.dart';
import 'package:esketit_music_app/use_case/auth/bloc/auth_bloc.dart';
import 'package:esketit_music_app/use_case/player/autoplay_storage.dart';
import 'package:esketit_music_app/use_case/player/bloc/player_bloc.dart';
import 'package:esketit_music_app/use_case/playlists/bloc/playlists_bloc.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class TrackControlsRow extends StatelessWidget {
  const TrackControlsRow({required this.state, required this.track, super.key});

  final PlayerState state;
  final Track track;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;

    return BlocBuilder<PlaylistsBloc, PlaylistsState>(
      builder: (context, playlistsState) {
        final isCurrentTrack = state.selectedTrack?.id == track.id;
        final isPlaying = isCurrentTrack && state.isPlaying;
        final effectiveIsFavorite = playlistsState.effectiveIsFavorite(track);
        final effectiveIsDisliked = playlistsState.effectiveIsDisliked(track);
        final preferencePending = playlistsState.isTrackPreferencePending(
          track.id,
        );

        final playButton = FilledButton(
          onPressed: !track.isAvailable
              ? null
              : () => _togglePlayback(context, isCurrentTrack),
          style: FilledButton.styleFrom(
            shape: const CircleBorder(),
            minimumSize: const Size.square(60),
            fixedSize: const Size.square(60),
            padding: EdgeInsets.zero,
          ),
          child: Icon(
            isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
            size: 34,
          ),
        );

        return Row(
          children: [
            Expanded(
              child: IconButton(
                tooltip: effectiveIsDisliked
                    ? l10n.removeFromDislikesTooltip
                    : l10n.addToDislikesTooltip,
                onPressed: preferencePending
                    ? null
                    : () => _toggleDislike(
                        context,
                        shouldBeDisliked: !effectiveIsDisliked,
                        isCurrentTrack: isCurrentTrack,
                        wasPlaying: isPlaying,
                      ),
                icon: Icon(
                  effectiveIsDisliked
                      ? Icons.thumb_down_rounded
                      : Icons.thumb_down_outlined,
                ),
                iconSize: 26,
              ),
            ),
            Expanded(
              child: IconButton(
                tooltip: l10n.trackScreenPreviousTrackTooltip,
                onPressed: isCurrentTrack && state.hasPreviousTrack
                    ? () => context.read<PlayerBloc>().add(
                        const SkipToPreviousTrackRequested(),
                      )
                    : null,
                icon: const Icon(Icons.skip_previous_rounded),
                iconSize: 34,
              ),
            ),
            Tooltip(
              message: isPlaying
                  ? l10n.trackScreenPauseTooltip
                  : l10n.trackScreenPlayTooltip,
              child: playButton,
            ),
            Expanded(
              child: IconButton(
                tooltip: l10n.trackScreenNextTrackTooltip,
                onPressed: isCurrentTrack && state.hasNextTrack
                    ? () => context.read<PlayerBloc>().add(
                        const SkipToNextTrackRequested(),
                      )
                    : null,
                icon: const Icon(Icons.skip_next_rounded),
                iconSize: 34,
              ),
            ),
            Expanded(
              child: IconButton(
                tooltip: effectiveIsFavorite
                    ? l10n.removeFromFavoritesTooltip
                    : l10n.addToFavoritesTooltip,
                onPressed: preferencePending
                    ? null
                    : () => _toggleFavorite(
                        context,
                        shouldBeFavorite: !effectiveIsFavorite,
                        currentIsDisliked: effectiveIsDisliked,
                      ),
                icon: Icon(
                  effectiveIsFavorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                ),
                iconSize: 26,
              ),
            ),
          ],
        );
      },
    );
  }

  void _togglePlayback(BuildContext context, bool isCurrentTrack) {
    final playerBloc = context.read<PlayerBloc>();
    playerBloc.add(
      isCurrentTrack
          ? const TogglePlay()
          : PlayTrack(
              track,
              autoplayContext: AutoplayContext(
                sourceType: AutoplaySourceType.track,
                sourceId: track.id,
              ),
            ),
    );
  }

  void _toggleFavorite(
    BuildContext context, {
    required bool shouldBeFavorite,
    required bool currentIsDisliked,
  }) {
    if (!context.read<AuthBloc>().state.isAuthenticated) {
      LoginRequiredPromptScope.of(context).show();

      return;
    }

    context.read<PlaylistsBloc>().add(
      ToggleFavoriteRequested(
        trackId: track.id,
        shouldBeFavorite: shouldBeFavorite,
        currentIsDisliked: currentIsDisliked,
      ),
    );
  }

  void _toggleDislike(
    BuildContext context, {
    required bool shouldBeDisliked,
    required bool isCurrentTrack,
    required bool wasPlaying,
  }) {
    if (!context.read<AuthBloc>().state.isAuthenticated) {
      LoginRequiredPromptScope.of(context).show();

      return;
    }

    context.read<PlaylistsBloc>().add(
      ToggleDislikeRequested(
        trackId: track.id,
        shouldBeDisliked: shouldBeDisliked,
        sourceContext: isCurrentTrack
            ? null
            : AutoplayContext(
                sourceType: AutoplaySourceType.track,
                sourceId: track.id,
              ),
        sourceQueueIndex: isCurrentTrack ? null : 0,
        sourceWasPlaying: wasPlaying,
      ),
    );
  }
}

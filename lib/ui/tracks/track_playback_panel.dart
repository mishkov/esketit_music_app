import 'package:esketit_music_app/domain/track.dart';
import 'package:esketit_music_app/l10n/app_localizations_build_context_extension.dart';
import 'package:esketit_music_app/ui/player/playback_repeat_button.dart';
import 'package:esketit_music_app/ui/shared/single_line_overflow_marquee_text.dart';
import 'package:esketit_music_app/ui/tracks/author_picker_sheet.dart';
import 'package:esketit_music_app/ui/tracks/track_controls_row.dart';
import 'package:esketit_music_app/ui/tracks/track_glass_panel.dart';
import 'package:esketit_music_app/ui/tracks/track_progress_section.dart';
import 'package:esketit_music_app/use_case/player/bloc/player_bloc.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class TrackPlaybackPanel extends StatelessWidget {
  const TrackPlaybackPanel({required this.track, super.key});

  final Track track;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final authors = track.authors
        .map((author) => author.currentName)
        .where((name) => name.isNotEmpty)
        .join(', ');
    final trackTitle = SingleLineOverflowMarqueeText(
      text: track.name,
      style: theme.textTheme.headlineSmall?.copyWith(
        fontWeight: FontWeight.w700,
      ),
    );
    final artist = InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: track.authors.isEmpty
          ? null
          : () => openAuthorSelection(context, track.authors),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(
          authors.isEmpty ? context.l10n.bottomPlayerUnknownArtist : authors,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleMedium?.copyWith(
            color: track.authors.isEmpty
                ? theme.colorScheme.onSurfaceVariant
                : theme.colorScheme.primary,
          ),
        ),
      ),
    );

    return TrackGlassPanel(
      child: BlocBuilder<PlayerBloc, PlayerState>(
        buildWhen: (previous, current) =>
            previous.selectedTrack != current.selectedTrack ||
            previous.isPlaying != current.isPlaying ||
            previous.hasPreviousTrack != current.hasPreviousTrack ||
            previous.hasNextTrack != current.hasNextTrack ||
            previous.repeatMode != current.repeatMode ||
            previous.isAutoplayActive != current.isAutoplayActive,
        builder: (context, state) {
          final isCurrentTrack = state.selectedTrack?.id == track.id;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [trackTitle, artist],
                    ),
                  ),
                  const SizedBox(width: 8),
                  PlaybackRepeatButton(
                    playerState: state,
                    enabled: isCurrentTrack,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TrackProgressSection(enabled: isCurrentTrack),
              const SizedBox(height: 16),
              TrackControlsRow(state: state, track: track),
            ],
          );
        },
      ),
    );
  }
}

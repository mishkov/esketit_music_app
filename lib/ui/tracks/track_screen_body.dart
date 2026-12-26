import 'dart:ui' as ui;

import 'package:esketit_music_app/domain/track.dart';
import 'package:esketit_music_app/ui/shared/remote_image.dart';
import 'package:esketit_music_app/ui/tracks/track_genre_section.dart';
import 'package:esketit_music_app/ui/tracks/track_lyrics_section.dart';
import 'package:esketit_music_app/ui/tracks/track_playback_panel.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';

class TrackScreenBody extends StatelessWidget {
  const TrackScreenBody({required this.track, super.key});

  final Track track;

  static const _wideLayoutBreakpoint = 880.0;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = colorScheme.brightness == Brightness.dark;
    final artwork = RemoteImage(
      file: track.image,
      icon: Icons.music_note_rounded,
    );
    final artworkRadius = BorderRadius.circular(30);
    final framedArtwork = AspectRatio(
      aspectRatio: 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: artworkRadius,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.44 : 0.20),
              blurRadius: 32,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        child: ClipRRect(borderRadius: artworkRadius, child: artwork),
      ),
    );

    final backdrop = RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
              sigmaX: 52,
              sigmaY: 52,
              tileMode: TileMode.clamp,
            ),
            child: artwork,
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  colorScheme.surface,
                  colorScheme.surface.withValues(alpha: isDark ? 0.70 : 0.80),
                  colorScheme.surface,
                ],
                stops: const [0, 0.43, 1],
              ),
            ),
          ),
        ],
      ),
    );

    final content = SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= _wideLayoutBreakpoint;
          final trackDetails = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TrackPlaybackPanel(track: track),
              const SizedBox(height: 16),
              TrackLyricsSection(
                trackId: track.id,
                maxHeight: isWide ? 440 : 300,
              ),
              if (track.genres.isNotEmpty)
                TrackGenreSection(key: ValueKey(track.id), track: track),
            ],
          );
          final content = isWide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: framedArtwork),
                    const SizedBox(width: 36),
                    Expanded(child: trackDetails),
                  ],
                )
              : Column(
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 360),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: framedArtwork,
                      ),
                    ),
                    const SizedBox(height: 26),
                    trackDetails,
                  ],
                );

          return ListView(
            padding: isWide
                ? const EdgeInsets.fromLTRB(32, 36, 32, 48)
                : const EdgeInsets.fromLTRB(16, 20, 16, 32),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: isWide ? 1080 : 520),
                  child: LiquidGlassLayer(
                    settings: LiquidGlassSettings(
                      glassColor: colorScheme.surfaceContainerHigh.withValues(
                        alpha: isDark ? 0.40 : 0.58,
                      ),
                      thickness: 18,
                      blur: 12,
                      lightAngle: -2.3,
                      lightIntensity: 0.65,
                      ambientStrength: 0.20,
                      saturation: 1.12,
                    ),
                    child: content,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );

    return Stack(fit: StackFit.expand, children: [backdrop, content]);
  }
}

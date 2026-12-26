import 'package:equatable/equatable.dart';
import 'package:esketit_music_app/domain/author.dart';
import 'package:esketit_music_app/domain/file/abstract_file.dart';
import 'package:esketit_music_app/domain/track_info/track_info.dart';

class Track extends Equatable {
  final int id;
  final int? albumId;
  final int? trackNumber;
  final String name;
  final List<Author> authors;
  final List<String> genres;
  final AbstractFile file;
  final AbstractFile image;
  final bool isFavorite;
  final bool isDisliked;
  final bool isAvailable;
  final DateTime? createdAt;

  /// Any related info like history of track, who inspired, how it was written,
  /// link to videos, link to tik toks, link to covers etc.
  final List<TrackInfo> addionalInfo;

  const Track({
    required this.id,
    required this.name,
    required this.authors,
    required this.addionalInfo,
    required this.file,
    required this.image,
    required this.isFavorite,
    required this.isDisliked,
    required this.isAvailable,
    this.albumId,
    this.trackNumber,
    this.createdAt,
    this.genres = const [],
  });

  Track copyWith({
    int? id,
    int? albumId,
    int? trackNumber,
    String? name,
    List<Author>? authors,
    List<String>? genres,
    AbstractFile? file,
    AbstractFile? image,
    List<TrackInfo>? addionalInfo,
    bool? isFavorite,
    bool? isDisliked,
    bool? isAvailable,
    DateTime? createdAt,
  }) {
    return Track(
      id: id ?? this.id,
      albumId: albumId ?? this.albumId,
      trackNumber: trackNumber ?? this.trackNumber,
      name: name ?? this.name,
      authors: authors ?? this.authors,
      genres: genres ?? this.genres,
      addionalInfo: addionalInfo ?? this.addionalInfo,
      file: file ?? this.file,
      image: image ?? this.image,
      isFavorite: isFavorite ?? this.isFavorite,
      isDisliked: isDisliked ?? this.isDisliked,
      isAvailable: isAvailable ?? this.isAvailable,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  List<Object?> get props => [
    id,
    albumId,
    trackNumber,
    name,
    authors,
    genres,
    file,
    addionalInfo,
    image,
    isFavorite,
    isDisliked,
    isAvailable,
    createdAt,
  ];
}

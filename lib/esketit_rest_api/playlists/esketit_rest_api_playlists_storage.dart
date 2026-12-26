import 'dart:convert';

import 'package:esketit_music_app/domain/author.dart';
import 'package:esketit_music_app/domain/playlist.dart';
import 'package:esketit_music_app/domain/track.dart';
import 'package:esketit_music_app/domain/track_info/text_track_info.dart';
import 'package:esketit_music_app/domain/track_info/track_info.dart';
import 'package:esketit_music_app/errors/http_app_error.dart';
import 'package:esketit_music_app/esketit_rest_api/esketit_rest_api_url_resolver.dart';
import 'package:esketit_music_app/esketit_rest_api/http_client.dart';
import 'package:esketit_music_app/esketit_rest_api/http_response.dart';
import 'package:esketit_music_app/esketit_rest_api/tracks/track_genres_parser.dart';
import 'package:esketit_music_app/unassigned_layer/http_file.dart';
import 'package:esketit_music_app/use_case/playlists/playlists_storage.dart';

class EsketitRestApiPlaylistsStorage
    implements PlaylistsStorage, ShareablePlaylistsStorage {
  const EsketitRestApiPlaylistsStorage({
    required HttpClient httpClient,
    required Uri baseUri,
  }) : _httpClient = httpClient,
       _baseUri = baseUri;

  final HttpClient _httpClient;
  final Uri _baseUri;

  @override
  Future<List<Playlist>> getPlaylists() async {
    final playlists = <Playlist>[];
    var page = 1;
    var totalPages = 1;

    do {
      final response = await _httpClient.get(
        Uri(
          path: '/playlists',
          queryParameters: {'page': '$page', 'pageSize': '100'},
        ).toString(),
      );
      _throwIfNotSuccess(response, '/playlists');

      final body = _decodeJsonMap(response.response, path: '/playlists');
      playlists.addAll(
        ((body['items'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(_parsePlaylist),
      );
      totalPages = _asInt(body['totalPages']) ?? 1;
      page += 1;
    } while (page <= totalPages);

    return playlists;
  }

  @override
  Future<Playlist> getPlaylist({required int playlistId}) async {
    final path = '/playlists/$playlistId';
    final response = await _httpClient.get(path);
    _throwIfNotSuccess(response, path);

    return _parsePlaylist(_decodeJsonMap(response.response, path: path));
  }

  @override
  Future<Playlist> createPlaylist(PlaylistUpsertInput input) async {
    final response = await _httpClient.post(
      '/playlists',
      body: _serializeUpsertInput(input),
    );
    _throwIfNotSuccess(response, '/playlists');

    return _parsePlaylist(
      _decodeJsonMap(response.response, path: '/playlists'),
    );
  }

  @override
  Future<Playlist> updatePlaylist({
    required int playlistId,
    required PlaylistUpsertInput input,
  }) async {
    final path = '/playlists/$playlistId';
    final response = await _httpClient.put(
      path,
      body: _serializeUpsertInput(input),
    );
    _throwIfNotSuccess(response, path);

    return _parsePlaylist(_decodeJsonMap(response.response, path: path));
  }

  @override
  Future<Playlist> uploadPlaylistCover({
    required int playlistId,
    required PlaylistCoverUploadInput input,
  }) async {
    final path = '/playlists/$playlistId/cover';
    final response = await _httpClient.postMultipart(
      path,
      file: MultipartFileData(
        fieldName: 'file',
        fileName: input.fileName,
        bytes: input.bytes,
      ),
    );
    _throwIfNotSuccess(response, path);

    return _parsePlaylist(_decodeJsonMap(response.response, path: path));
  }

  @override
  Future<void> deletePlaylist({required int playlistId}) async {
    final path = '/playlists/$playlistId';
    final response = await _httpClient.delete(path);
    _throwIfNotSuccess(response, path);
  }

  @override
  Future<List<Track>> getPlaylistTracks({required int playlistId}) async {
    return _getPlaylistTracksFromPath('/playlists/$playlistId/tracks');
  }

  @override
  Future<PlaylistDetailsSnapshot> getPublicPlaylistDetails({
    required int playlistId,
  }) async {
    final playlistPath = '/public/playlists/$playlistId';
    final playlist = await _getPlaylistFromPath(playlistPath);
    final tracks = await _getPlaylistTracksFromPath('$playlistPath/tracks');

    return PlaylistDetailsSnapshot(playlist: playlist, tracks: tracks);
  }

  @override
  Future<PlaylistDetailsSnapshot> getSharedPlaylistDetails({
    required String shareToken,
  }) async {
    final encodedToken = Uri.encodeComponent(shareToken);
    final playlistPath = '/shared/playlists/$encodedToken';
    final playlist = await _getPlaylistFromPath(playlistPath);
    final tracks = await _getPlaylistTracksFromPath('$playlistPath/tracks');

    return PlaylistDetailsSnapshot(playlist: playlist, tracks: tracks);
  }

  Future<Playlist> _getPlaylistFromPath(String path) async {
    final response = await _httpClient.get(path);
    _throwIfNotSuccess(response, path);

    return _parsePlaylist(_decodeJsonMap(response.response, path: path));
  }

  Future<List<Track>> _getPlaylistTracksFromPath(
    String playlistTracksPath,
  ) async {
    final authorsResponse = await _httpClient.get('/authors');
    _throwIfNotSuccess(authorsResponse, '/authors');
    final authorsById = _parseAuthorsById(authorsResponse.response);

    final tracks = <Track>[];
    var page = 1;
    var totalPages = 1;

    do {
      final path = Uri.parse(playlistTracksPath)
          .replace(queryParameters: {'page': '$page', 'pageSize': '100'})
          .toString();
      final response = await _httpClient.get(path);
      _throwIfNotSuccess(response, playlistTracksPath);

      final body = _decodeJsonMap(response.response, path: path);
      tracks.addAll(
        ((body['items'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map((item) => _parseTrack(item, authorsById: authorsById)),
      );
      totalPages = _asInt(body['totalPages']) ?? 1;
      page += 1;
    } while (page <= totalPages);

    return tracks;
  }

  @override
  Future<void> reorderPlaylistTracks({
    required int playlistId,
    required List<int> trackIds,
  }) async {
    final path = '/playlists/$playlistId/tracks/order';
    final response = await _httpClient.put(path, body: {'trackIds': trackIds});
    _throwIfNotSuccess(response, path);
  }

  @override
  Future<void> addTrackToPlaylists({
    required int trackId,
    required List<int> playlistIds,
  }) async {
    final path = '/tracks/$trackId/playlists';
    final response = await _httpClient.post(
      path,
      body: {'playlistIds': playlistIds},
    );
    _throwIfNotSuccess(response, path);
  }

  @override
  Future<void> removeTrackFromPlaylist({
    required int trackId,
    required int playlistId,
  }) async {
    final path = '/tracks/$trackId/playlists/$playlistId';
    final response = await _httpClient.delete(path);
    _throwIfNotSuccess(response, path);
  }

  @override
  Future<void> addTrackToFavorites({required int trackId}) async {
    final path = '/tracks/$trackId/favorite';
    final response = await _httpClient.put(path);
    _throwIfNotSuccess(response, path);
  }

  @override
  Future<void> removeTrackFromFavorites({required int trackId}) async {
    final path = '/tracks/$trackId/favorite';
    final response = await _httpClient.delete(path);
    _throwIfNotSuccess(response, path);
  }

  @override
  Future<void> addTrackToDislikes({required int trackId}) async {
    final path = '/tracks/$trackId/dislike';
    final response = await _httpClient.put(path);
    _throwIfNotSuccess(response, path);
  }

  @override
  Future<void> removeTrackFromDislikes({required int trackId}) async {
    final path = '/tracks/$trackId/dislike';
    final response = await _httpClient.delete(path);
    _throwIfNotSuccess(response, path);
  }

  Playlist _parsePlaylist(Map<String, dynamic> item) {
    return Playlist(
      id: _asInt(item['id']) ?? 0,
      userId: _asInt(item['userId']) ?? 0,
      name: (item['name'] as String?) ?? '',
      description: (item['description'] as String?) ?? '',
      coverImagePath: _resolveImagePath(
        (item['coverImagePath'] as String?) ?? '',
      ),
      visibility: _parseVisibility(item['visibility'] as String?),
      trackCount: _asInt(item['trackCount']) ?? 0,
      system: (item['system'] as bool?) ?? false,
      kind: _parsePlaylistKind(
        item['kind'] as String?,
        legacyIsFavorites: (item['isFavorites'] as bool?) ?? false,
      ),
      shareToken: item['shareToken'] as String?,
    );
  }

  Track _parseTrack(
    Map<String, dynamic> item, {
    required Map<int, Author> authorsById,
  }) {
    final authorIds = ((item['authorIds'] as List?) ?? const [])
        .map(_asInt)
        .whereType<int>();

    return Track(
      trackNumber: _asInt(item['trackNumber']),
      id: _asInt(item['id']) ?? 0,
      albumId:
          _asInt(item['albumId']) ??
          (item['album'] is Map<String, dynamic>
              ? _asInt((item['album'] as Map<String, dynamic>)['id'])
              : null),
      name: (item['name'] as String?) ?? '',
      authors: authorIds
          .map(
            (authorId) =>
                authorsById[authorId] ??
                Author(
                  id: authorId,
                  currentName: 'Author #$authorId',
                  photos: const [],
                ),
          )
          .toList(growable: false),
      addionalInfo: _parseAdditionalInfo(item['additionalInfo']),
      genres: parseTrackGenres(item['genres']),
      file: HttpFile(
        uri: _resolveSongUri((item['audioFilePath'] as String?) ?? ''),
      ),
      image: HttpFile(
        uri: _resolveAlbumCoverUri((item['coverImagePath'] as String?) ?? ''),
      ),
      isFavorite: (item['isFavorite'] as bool?) ?? false,
      isDisliked: (item['isDisliked'] as bool?) ?? false,
      isAvailable: (item['isAvailable'] as bool?) ?? true,
      createdAt: DateTime.tryParse((item['createdAt'] as String?) ?? ''),
    );
  }

  List<TrackInfo> _parseAdditionalInfo(Object? value) {
    final items = value is List ? value : const [];

    return items
        .whereType<Map<String, dynamic>>()
        .where((item) => item['type'] == 'text')
        .map(
          (item) => TextTrackInfo(
            title: (item['title'] as String?) ?? '',
            text: (item['text'] as String?) ?? '',
          ),
        )
        .toList(growable: false);
  }

  Map<String, Object?> _serializeUpsertInput(PlaylistUpsertInput input) {
    return {
      'name': input.name,
      if (input.description.trim().isNotEmpty) 'description': input.description,
      'coverImagePath': input.coverImagePath,
      'visibility': input.visibility.name,
    };
  }

  PlaylistVisibility _parseVisibility(String? value) {
    return PlaylistVisibility.values.firstWhere(
      (visibility) => visibility.name == value,
      orElse: () => PlaylistVisibility.private,
    );
  }

  PlaylistKind _parsePlaylistKind(
    String? value, {
    required bool legacyIsFavorites,
  }) {
    return switch (value) {
      'custom' => PlaylistKind.custom,
      'favorites' => PlaylistKind.favorites,
      'dislikes' => PlaylistKind.dislikes,
      _ when legacyIsFavorites => PlaylistKind.favorites,
      _ => PlaylistKind.custom,
    };
  }

  String _resolveImagePath(String value) {
    return resolveEsketitRestApiUrlString(_baseUri, value);
  }

  String _resolveAuthorPhotoUrl(String value) {
    return resolveEsketitRestApiUrlString(
      _baseUri,
      value,
      fallbackDirectory: 'author-photos',
    );
  }

  Uri _resolveSongUri(String audioFilePath) {
    return resolveEsketitRestApiUrl(
      _baseUri,
      audioFilePath,
      fallbackDirectory: 'songs',
    );
  }

  Uri _resolveAlbumCoverUri(String coverImagePath) {
    return resolveEsketitRestApiUrl(
      _baseUri,
      coverImagePath,
      fallbackDirectory: 'album-covers',
    );
  }

  static void _throwIfNotSuccess(HttpResponse response, String path) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return;
    }

    if (response.statusCode == 401) {
      throw UnauthorizedAppError(path: path, responseBody: response.response);
    }
    if (response.statusCode == 403) {
      throw ForbiddenAppError(path: path, responseBody: response.response);
    }

    throw HttpAppError(
      message: 'Request failed',
      path: path,
      statusCode: response.statusCode,
      responseBody: response.response,
    );
  }

  static Map<String, dynamic> _decodeJsonMap(
    Object? body, {
    required String path,
  }) {
    final decoded = _coerceJson(body);
    if (decoded is! Map<String, dynamic>) {
      throw FormatException('Expected JSON object response for $path');
    }

    return decoded;
  }

  static Object? _coerceJson(Object? body) {
    if (body is String) {
      return jsonDecode(body);
    }

    return body;
  }

  Map<int, Author> _parseAuthorsById(Object? responseBody) {
    final body = _coerceJson(responseBody);
    if (body is! List) {
      throw const FormatException(
        'Expected /authors response to be a JSON list',
      );
    }

    final result = <int, Author>{};
    for (final item in body.whereType<Map<String, dynamic>>()) {
      final id = _asInt(item['id']);
      if (id == null) {
        continue;
      }

      result[id] = Author(
        id: id,
        currentName: (item['currentName'] as String?) ?? '',
        photos: ((item['photos'] as List?) ?? const [])
            .whereType<String>()
            .map(_resolveAuthorPhotoUrl)
            .toList(growable: false),
      );
    }

    return result;
  }

  static int? _asInt(Object? value) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    if (value is String) {
      return int.tryParse(value);
    }

    return null;
  }
}

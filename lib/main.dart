import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'errors/error_reporter/app_error.dart';
import 'errors/error_reporter/app_errors_bloc_observer.dart';
import 'errors/error_reporter/breadcrumb.dart';
import 'errors/error_reporter/encrypter_stub.dart';
import 'errors/error_reporter/error_reporter.dart';
import 'errors/error_reporter/error_reporter_console_logger_proxy.dart';
import 'errors/error_reporter/sentry_error_reporter.dart';
import 'esketit_rest_api/account_deletion/esketit_rest_api_account_deletion_repository.dart';
import 'esketit_rest_api/agent/esketit_rest_api_agent_repository.dart';
import 'esketit_rest_api/analytics/server_analytics_collector.dart';
import 'esketit_rest_api/auth/authenticated_http_client_proxy.dart';
import 'esketit_rest_api/auth/esketit_rest_api_auth_repository.dart';
import 'esketit_rest_api/auth/optionally_authenticated_http_client_proxy.dart';
import 'esketit_rest_api/catalog/esketit_rest_api_catalog_storage.dart';
import 'esketit_rest_api/esketit_server_connection_check.dart';
import 'esketit_rest_api/player/esketit_rest_api_autoplay_storage.dart';
import 'esketit_rest_api/privacy_policy/esketit_rest_api_privacy_policy_repository.dart';
import 'esketit_rest_api/privacy_policy/privacy_policy_http_client.dart';
import 'esketit_rest_api/privacy_policy/privacy_policy_media_client.dart';
import 'esketit_rest_api/playlists/esketit_rest_api_playlists_storage.dart';
import 'esketit_rest_api/tracks/esketit_rest_api_lyrics_storage.dart';
import 'esketit_rest_api/tracks/esketit_rest_api_tracks_storage.dart';
import 'l10n/app_localizations.dart';
import 'ui/agent/agent_session_host.dart';
import 'ui/esketit_app.dart';
import 'ui/settings/ios_server_app.dart';
import 'unassigned_layer/agent/firebase_agent_notifications.dart';
import 'unassigned_layer/audio_player_factory.dart';
import 'unassigned_layer/base_uri_configuration.dart';
import 'unassigned_layer/downloads/downloads_runtime.dart';
import 'unassigned_layer/downloads/downloads_runtime_factory.dart';
import 'unassigned_layer/downloads/http_download_source_resolver.dart';
import 'unassigned_layer/flutter_secure_auth_session_storage.dart';
import 'unassigned_layer/http_package_http_client.dart';
import 'unassigned_layer/key_value_recent_search_queries_storage.dart';
import 'unassigned_layer/key_value_recent_search_results_storage.dart';
import 'unassigned_layer/key_value_settings_storage.dart';
import 'unassigned_layer/server_storage_identifier.dart';
import 'unassigned_layer/shared_preferences_key_value_storage.dart';
import 'unassigned_layer/url_strategy.dart';
import 'use_case/account_deletion/account_deletion_cubit.dart';
import 'use_case/agent/bloc/agent_conversation_bloc.dart';
import 'use_case/agent/bloc/agent_inbox_bloc.dart';
import 'use_case/analytics/analytics_collecting.dart';
import 'use_case/analytics/analytics_queue_storage.dart';
import 'use_case/auth/auth_repository.dart';
import 'use_case/auth/bloc/auth_bloc.dart';
import 'use_case/catalog/bloc/catalog_bloc.dart';
import 'use_case/catalog/catalog_storage.dart';
import 'use_case/downloads/bloc/downloads_bloc.dart';
import 'use_case/downloads/download_transfer.dart';
import 'use_case/lyrics/bloc/lyrics_bloc.dart';
import 'use_case/lyrics/cache_first_lyrics_storage.dart';
import 'use_case/player/bloc/player_bloc.dart';
import 'use_case/privacy_policy/privacy_policy_consent.dart';
import 'use_case/privacy_policy/remote_media.dart';
import 'use_case/playlists/bloc/playlists_bloc.dart';
import 'use_case/playlists/playlists_storage.dart';
import 'use_case/settings/app_locale.dart';
import 'use_case/settings/app_theme_mode.dart';
import 'use_case/settings/author_albums_display_mode.dart';
import 'use_case/settings/bloc/settings_bloc.dart';
import 'use_case/settings/fullscreen_player_inactive_controls.dart';
import 'use_case/settings/server_connection.dart';
import 'use_case/tracks/tracks_storage.dart';

Future<void> main() async {
  final errorReporter = SentryErrorReporter(encrypter: EncrypterStub());
  await errorReporter.init(
    dsn:
        'https://0a6197a22adaf0913a6a7b0ddd853210@o4504197551554560.ingest.us.sentry.io/4511020270419968',
    appRunner: () async => await _runEsketitApp(
      ErrorReporterConsoleLoggerProxy(delegate: errorReporter),
    ),
  );
}

Future<void> _runEsketitApp(ErrorReporter errorReporter) async {
  WidgetsFlutterBinding.ensureInitialized();
  configureUrlStrategy();
  if (!kIsWeb) {
    await JustAudioBackground.init(
      androidNotificationChannelId: 'com.mishkov.esketitMusicApp.channel.audio',
      androidNotificationChannelName: 'Audio playback',
      androidNotificationOngoing: true,
    );
  }

  Bloc.observer = AppErrorsBlocObserver(reporter: errorReporter);

  final keyValueStorage = SharedPreferencesKeyValueStorage();
  final settingsStorage = KeyValueSettingsStorage(
    keyValueStorage: keyValueStorage,
  );
  final isIos = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  final allowsServerSelection =
      isIos && !BaseUriConfiguration.hasEnvironmentOverride;

  Future<ConnectedApp> openApp(Uri baseUri) => _openEsketitApp(
    baseUri: baseUri,
    keyValueStorage: keyValueStorage,
    settingsStorage: settingsStorage,
    errorReporter: errorReporter,
    serverIdentifier: isIos ? serverStorageIdentifier(baseUri) : null,
    usesSelectedServer: allowsServerSelection,
  );

  if (!allowsServerSelection) {
    final app = await openApp(BaseUriConfiguration.fromEnvironment());
    runApp(app.content);

    return;
  }

  final connection = ServerConnection(
    settingsStorage: settingsStorage,
    parseAddress: BaseUriConfiguration.parseServerAddress,
    verifyConnection: _verifyServerConnection,
  );
  final locale = await settingsStorage.getLocale();
  final themeMode = await settingsStorage.getThemeMode() ?? AppThemeMode.auto;
  runApp(
    IosServerApp(
      initialServer: await connection.restore(),
      previewServerAddress: BaseUriConfiguration.previewServerAddress.trim(),
      selectServer: (address, currentServer) async {
        try {
          final server = await connection.connect(
            address,
            currentServer: currentServer,
          );
          if (server != currentServer) {
            unawaited(
              errorReporter.addBreadcrumb(
                Breadcrumb(message: 'Music server selected'),
              ),
            );
          }

          return server;
        } on ServerConnectionException catch (error) {
          unawaited(
            errorReporter.addBreadcrumb(
              Breadcrumb(
                message: 'Music server selection failed',
                data: {'reason': error.failure.name},
              ),
            ),
          );
          rethrow;
        }
      },
      openApp: openApp,
      locale: locale == null ? null : Locale(locale.languageCode),
      themeMode: switch (themeMode) {
        AppThemeMode.auto => ThemeMode.system,
        AppThemeMode.light => ThemeMode.light,
        AppThemeMode.dark => ThemeMode.dark,
      },
      reportStartupError: (error, stackTrace) => errorReporter.reportError(
        AppError(
          'Failed to open the selected music server',
          cause: error,
          stackTrace: stackTrace,
        ),
      ),
    ),
  );
}

Future<void> _verifyServerConnection(Uri server) async {
  final client = HttpPackageHttpClient(baseUri: server, followRedirects: false);
  try {
    await verifyEsketitServer(
      client,
      server,
    ).timeout(const Duration(seconds: 10));
  } finally {
    client.close();
  }
}

Future<ConnectedApp> _openEsketitApp({
  required Uri baseUri,
  required SharedPreferencesKeyValueStorage keyValueStorage,
  required KeyValueSettingsStorage settingsStorage,
  required ErrorReporter errorReporter,
  required String? serverIdentifier,
  required bool usesSelectedServer,
}) async {
  final serverKeyValueStorage = serverIdentifier == null
      ? keyValueStorage
      : SharedPreferencesKeyValueStorage(
          keyPrefix: 'servers.$serverIdentifier.',
        );
  final recentSearchQueriesStorage = KeyValueRecentSearchQueriesStorage(
    keyValueStorage: serverKeyValueStorage,
  );
  final recentSearchResultsStorage = KeyValueRecentSearchResultsStorage(
    keyValueStorage: serverKeyValueStorage,
  );
  final selectedLocale = await settingsStorage.getLocale();
  final selectedThemeMode =
      await settingsStorage.getThemeMode() ?? AppThemeMode.auto;
  final useTrackAlbumCoverColorSchemeSeed =
      await settingsStorage.getUseTrackAlbumCoverColorSchemeSeed() ?? true;
  final selectedAuthorAlbumsDisplayMode =
      await settingsStorage.getAuthorAlbumsDisplayMode() ??
      AuthorAlbumsDisplayMode.expanded;
  final fullscreenPlayerInactiveControls =
      await settingsStorage.getFullscreenPlayerInactiveControls() ??
      FullscreenPlayerInactiveControls.defaults;
  final packageInfo = await PackageInfo.fromPlatform();
  final unauthenticatedHttpClient = HttpPackageHttpClient(
    baseUri: baseUri,
    followRedirects: !usesSelectedServer,
  );
  final sessionRefresher = DelegatingAuthSessionRefresher();
  final policyRepository = EsketitRestApiPrivacyPolicyRepository(
    client: unauthenticatedHttpClient,
    sessions: sessionRefresher,
    baseUri: baseUri,
  );
  final guestPrivacyPolicyKey =
      'privacy_policy_version.${Uri.base.resolveUri(baseUri)}';
  final privacyPolicyConsent = PrivacyPolicyConsent(
    resolveAccount: () async =>
        (await sessionRefresher.refreshSession().timeout(
          const Duration(seconds: 15),
        ))?.user.id,
    fetchPolicy: (account) =>
        policyRepository.fetch(account).timeout(const Duration(seconds: 30)),
    acceptPolicy: (account, version) => policyRepository
        .accept(account, version)
        .timeout(const Duration(seconds: 30)),
    readGuestVersion: () async => int.tryParse(
      await keyValueStorage.getString(guestPrivacyPolicyKey) ?? '',
    ),
    saveGuestVersion: (version) =>
        keyValueStorage.setString(guestPrivacyPolicyKey, version.toString()),
    recordBreadcrumb: (message) =>
        unawaited(errorReporter.addBreadcrumb(Breadcrumb(message: message))),
  );
  final ordinaryHttpClient = PrivacyPolicyHttpClient(
    client: unauthenticatedHttpClient,
    consent: privacyPolicyConsent,
    sessions: sessionRefresher,
  );
  final authRepository = EsketitRestApiAuthRepository(
    unauthenticatedHttpClient: unauthenticatedHttpClient,
    registrationHttpClient: ordinaryHttpClient,
    authenticatedHttpClient: AuthenticatedHttpClientProxy(
      httpClient: ordinaryHttpClient,
      sessionRefresher: sessionRefresher,
    ),
    sessionStorage: FlutterSecureAuthSessionStorage(
      serverIdentifier: serverIdentifier,
    ),
    errorReporter: errorReporter,
  );
  sessionRefresher.setDelegate(authRepository);
  final accountChanges = authRepository.accountChanges.listen(
    privacyPolicyConsent.accountChanged,
  );
  final mediaClient = PrivacyPolicyMediaClient(
    baseUri: baseUri,
    get: unauthenticatedHttpClient.open,
    sessions: authRepository,
    consent: privacyPolicyConsent,
  );

  DownloadsRuntime? downloadsRuntime;
  try {
    downloadsRuntime = await createDownloadsRuntime(
      errorReporter: errorReporter,
      serverIdentifier: serverIdentifier,
      consent: privacyPolicyConsent,
      mediaClient: mediaClient,
    );
  } catch (error, stackTrace) {
    await errorReporter.reportError(
      AppError(
        'Failed to open offline downloads storage',
        cause: error,
        stackTrace: stackTrace,
      ),
    );
  }

  final authenticatedHttpClient = AuthenticatedHttpClientProxy(
    httpClient: ordinaryHttpClient,
    sessionRefresher: authRepository,
  );
  final accountDeletionRepository = EsketitRestApiAccountDeletionRepository(
    authenticated: AuthenticatedHttpClientProxy(
      httpClient: unauthenticatedHttpClient,
      sessionRefresher: authRepository,
      throwOnForbidden: false,
    ),
    unauthenticated: unauthenticatedHttpClient,
  );
  const receiptStorage = FlutterSecureStorage();
  final deletionReceiptKey = 'account_deletion_receipt_v1_$baseUri';
  final agentRepository = EsketitRestApiAgentRepository(
    httpClient: authenticatedHttpClient,
  );
  final agentNotifications = FirebaseAgentNotifications(
    enabled: !usesSelectedServer || serverIdentifier == null,
  );
  final optionallyAuthenticatedHttpClient =
      OptionallyAuthenticatedHttpClientProxy(
        httpClient: ordinaryHttpClient,
        sessionRefresher: authRepository,
        fallbackToGuest: false,
      );
  final catalogStorage = EsketitRestApiCatalogStorage(
    httpClient: optionallyAuthenticatedHttpClient,
    baseUri: baseUri,
  );
  final playlistsStorage = EsketitRestApiPlaylistsStorage(
    httpClient: authenticatedHttpClient,
    baseUri: baseUri,
  );
  final shareablePlaylistsStorage = EsketitRestApiPlaylistsStorage(
    httpClient: optionallyAuthenticatedHttpClient,
    baseUri: baseUri,
  );
  final remoteLyricsStorage = EsketitRestApiLyricsStorage(
    httpClient: optionallyAuthenticatedHttpClient,
  );
  final lyricsStorage = downloadsRuntime == null
      ? remoteLyricsStorage
      : CacheFirstLyricsStorage(
          downloadsStorage: downloadsRuntime.storage,
          remoteStorage: remoteLyricsStorage,
        );
  final tracksStorage = EsketitRestApiTracksStorage(
    httpClient: optionallyAuthenticatedHttpClient,
    baseUri: baseUri,
  );
  final autoplayStorage = EsketitRestApiAutoplayStorage(
    httpClient: authenticatedHttpClient,
    baseUri: baseUri,
  );
  final analyticsCollector = ServerAnalyticsCollector(
    httpClient: optionallyAuthenticatedHttpClient,
    queueStorage: KeyValueAnalyticsQueueStorage(
      keyValueStorage: serverKeyValueStorage,
    ),
    keyValueStorage: serverKeyValueStorage,
    errorReporter: errorReporter,
    platform: _analyticsPlatform(),
    appVersion: _appVersion(packageInfo),
    flushInterval: _analyticsFlushInterval(),
    flushImmediatelyAfterCollect: const bool.fromEnvironment(
      'ANALYTICS_FLUSH_IMMEDIATELY',
    ),
  )..start();

  final player = await createAudioPlayer(
    baseUri: baseUri,
    mediaClient: mediaClient,
    downloadedLibraryStorage: downloadsRuntime?.storage,
  );
  final playerBloc = PlayerBloc(
    initialState: PlayerState(selectedTrack: null, isPlaying: false),
    player: player,
    autoplayStorage: autoplayStorage,
    errorReporter: errorReporter,
    analytics: analyticsCollector,
  );
  DownloadsBloc createDownloadsBloc() {
    final runtime = downloadsRuntime;
    if (runtime == null) {
      return DownloadsBloc.unsupported();
    }
    final localizations = _downloadLocalizations(selectedLocale);

    return DownloadsBloc(
      storage: runtime.storage,
      transfer: runtime.transfer,
      alertNotifications: runtime.alertNotifications,
      sourceResolver: const HttpDownloadSourceResolver(),
      lyricsStorage: remoteLyricsStorage,
      catalogStorage: catalogStorage,
      errorReporter: errorReporter,
      transferMessages: DownloadTransferNotificationMessages(
        runningTitle: localizations.downloadNotificationRunningTitle,
        runningBody: localizations.downloadNotificationRunningBody,
        failedTitle: localizations.downloadNotificationFailedTitle,
        failedBody: localizations.downloadNotificationFailedBody,
        cancelActionLabel: localizations.downloadNotificationCancelAction,
      ),
      alertMessages: DownloadAlertNotificationMessages(
        channelName: localizations.downloadNotificationChannelName,
        channelDescription:
            localizations.downloadNotificationChannelDescription,
        failedTitle: localizations.downloadNotificationFailedTitle,
        failedBody: localizations.downloadNotificationFailedBody,
        lowStorageTitle: localizations.downloadLowStorageNotificationTitle,
        lowStorageBody: localizations.downloadLowStorageNotificationBody,
      ),
      preparePlaybackForTrackRemoval:
          playerBloc.prepareForDownloadedTrackRemoval,
      storageDisposer: runtime.closeStorage,
    )..add(const DownloadsStarted());
  }

  final downloadsBloc = createDownloadsBloc();
  final content = MultiRepositoryProvider(
    providers: [
      RepositoryProvider<AgentConversationBlocFactory>.value(
        value: ({identifier, attachment}) => AgentConversationBloc(
          repository: agentRepository,
          errorReporter: errorReporter,
          identifier: identifier,
          attachment: attachment,
        ),
      ),
      RepositoryProvider<AuthRepository>.value(value: authRepository),
      RepositoryProvider<RemoteMediaLoader>.value(value: mediaClient.load),
      RepositoryProvider<ErrorReporter>.value(value: errorReporter),
      RepositoryProvider<CatalogStorage>.value(value: catalogStorage),
      RepositoryProvider<TracksStorage>.value(value: tracksStorage),
      RepositoryProvider<AnalyticsCollecting>.value(value: analyticsCollector),
      RepositoryProvider<ShareablePlaylistsStorage>.value(
        value: shareablePlaylistsStorage,
      ),
    ],
    child: MultiBlocProvider(
      providers: [
        BlocProvider<PrivacyPolicyConsent>.value(value: privacyPolicyConsent),
        BlocProvider(
          create: (context) => AgentInboxBloc(
            repository: agentRepository,
            notifications: agentNotifications,
            errorReporter: errorReporter,
          ),
        ),
        BlocProvider(
          create: (context) => AccountDeletionCubit(
            repository: accountDeletionRepository,
            readReceipt: () => receiptStorage.read(key: deletionReceiptKey),
            writeReceipt: (receipt) => receipt == null
                ? receiptStorage.delete(key: deletionReceiptKey)
                : receiptStorage.write(key: deletionReceiptKey, value: receipt),
            onAccepted: (accountId) async {
              await authRepository.clearDeletedAccount(accountId);
              await downloadsRuntime?.eraseAccountPlaylists(accountId);
            },
          )..refresh(),
        ),
        BlocProvider(
          create: (context) => AuthBloc(
            authRepository: authRepository,
            errorReporter: errorReporter,
          )..add(const AuthSessionRestoreRequested()),
        ),
        BlocProvider(
          create: (context) =>
              CatalogBloc(
                  initialState: const CatalogState(
                    authors: [],
                    isLoadingAuthors: false,
                    authorsErrorMessage: null,
                    albumsByAuthorId: {},
                    loadingAuthorIds: {},
                    authorAlbumsErrorMessages: {},
                    tracksByAlbumId: {},
                    loadingAlbumIds: {},
                    albumTracksErrorMessages: {},
                    searchQuery: '',
                    recentSearchQueries: [],
                    recentSearchResults: [],
                    searchPage: 1,
                    searchPageSize: CatalogBloc.searchPageSize,
                    searchResults: null,
                    isLoadingSearch: false,
                    searchErrorMessage: null,
                  ),
                  errorReporter: errorReporter,
                  catalogStorage: catalogStorage,
                  recentSearchQueriesStorage: recentSearchQueriesStorage,
                  recentSearchResultsStorage: recentSearchResultsStorage,
                  analytics: analyticsCollector,
                )
                ..add(LoadRecentSearchQueries())
                ..add(LoadRecentSearchResults()),
        ),
        BlocProvider(
          create: (context) => LyricsBloc(lyricsStorage: lyricsStorage),
        ),
        BlocProvider<PlayerBloc>.value(value: playerBloc),
        BlocProvider<DownloadsBloc>.value(value: downloadsBloc),
        BlocProvider(
          create: (context) => PlaylistsBloc(
            playlistsStorage: playlistsStorage,
            errorReporter: errorReporter,
          ),
        ),
        BlocProvider(
          create: (context) => SettingsBloc(
            initialState: SettingsState(
              serverUri: baseUri,
              locale: selectedLocale,
              themeMode: selectedThemeMode,
              useTrackAlbumCoverColorSchemeSeed:
                  useTrackAlbumCoverColorSchemeSeed,
              authorAlbumsDisplayMode: selectedAuthorAlbumsDisplayMode,
              fullscreenPlayerInactiveControls:
                  fullscreenPlayerInactiveControls,
            ),
            settingsStorage: settingsStorage,
            errorReporter: errorReporter,
          ),
        ),
      ],
      child: const AgentSessionHost(child: EsketitApp()),
    ),
  );

  return (
    content: content,
    stopRequests: privacyPolicyConsent.stop,
    close: () async {
      privacyPolicyConsent.stop();
      try {
        await accountChanges.cancel();
        await privacyPolicyConsent.close();
        await player.stop();
        await playerBloc.close();
        await player.dispose();
        await downloadsRuntime?.transfer.cancelAll();
        await downloadsBloc.close();
        await analyticsCollector.dispose();
        await authRepository.close();
        await errorReporter.setUserId(null);
        try {
          await agentNotifications.reset();
        } catch (_) {
          unawaited(
            errorReporter.addBreadcrumb(
              Breadcrumb(message: 'Could not reset agent push registration'),
            ),
          );
        }
      } finally {
        unauthenticatedHttpClient.close();
      }
    },
  );
}

AppLocalizations _downloadLocalizations(AppLocale? selectedLocale) {
  final languageCode =
      selectedLocale?.languageCode ??
      WidgetsBinding.instance.platformDispatcher.locale.languageCode;
  final locale =
      AppLocalizations.supportedLocales.any(
        (supportedLocale) => supportedLocale.languageCode == languageCode,
      )
      ? Locale(languageCode)
      : const Locale('en');

  return lookupAppLocalizations(locale);
}

Duration _analyticsFlushInterval() {
  const minutes = int.fromEnvironment(
    'ANALYTICS_FLUSH_INTERVAL_MINUTES',
    defaultValue: 10,
  );

  return Duration(minutes: minutes <= 0 ? 10 : minutes);
}

String _appVersion(PackageInfo packageInfo) {
  final buildNumber = packageInfo.buildNumber;
  if (buildNumber.isEmpty) {
    return packageInfo.version;
  }

  return '${packageInfo.version}+$buildNumber';
}

String _analyticsPlatform() {
  if (kIsWeb) {
    return 'web';
  }

  return switch (defaultTargetPlatform) {
    TargetPlatform.android => 'android',
    TargetPlatform.iOS => 'ios',
    TargetPlatform.macOS => 'macos',
    TargetPlatform.windows => 'windows',
    TargetPlatform.linux => 'linux',
    TargetPlatform.fuchsia => 'fuchsia',
  };
}

// class Song {
//   Song({
//     required this.name,
//     required this.sizeBytes,
//     required this.lastModified,
//     required this.url,
//   });

//   final String name;
//   final int sizeBytes;
//   final DateTime? lastModified;
//   final String url;

//   factory Song.fromJson(Map<String, dynamic> json) {
//     return Song(
//       name: json['name'] as String? ?? 'Unknown',
//       sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
//       lastModified: DateTime.tryParse(json['lastModified'] as String? ?? ''),
//       url: json['url'] as String? ?? '',
//     );
//   }
// }

// class MusicApi {
//   MusicApi(this.baseUrl);

//   final String baseUrl;

//   Uri _uri(String path) {
//     final cleanedBase = baseUrl.trim().replaceAll(RegExp(r'/$'), '');
//     return Uri.parse('$cleanedBase$path');
//   }

//   Future<List<Song>> fetchSongs() async {
//     final response = await http.get(_uri('/songs'));
//     if (response.statusCode != 200) {
//       throw Exception('Failed to load songs: ${response.statusCode}');
//     }

//     final decoded = jsonDecode(response.body) as List<dynamic>;
//     return decoded
//         .whereType<Map<String, dynamic>>()
//         .map(Song.fromJson)
//         .toList(growable: false);
//   }

//   String toSongUrl(Song song) {
//     final songUri = Uri.parse(song.url);
//     if (songUri.hasScheme) {
//       return song.url;
//     }
//     return _uri(song.url).toString();
//   }
// }

// class MusicPlayerPage extends StatefulWidget {
//   const MusicPlayerPage({super.key});

//   @override
//   State<MusicPlayerPage> createState() => _MusicPlayerPageState();
// }

// class _MusicPlayerPageState extends State<MusicPlayerPage> {
//   final TextEditingController _baseUrlController = TextEditingController(
//     text: 'http://192.168.1.5:8080',
//   );
//   final AudioPlayer _audioPlayer = AudioPlayer();

//   List<Song> _songs = const [];
//   Song? _selectedSong;
//   String? _errorMessage;
//   bool _isLoading = false;
//   bool _isStartingPlayback = false;

//   @override
//   void initState() {
//     super.initState();
//     _loadSongs();
//   }

//   @override
//   void dispose() {
//     _baseUrlController.dispose();
//     _audioPlayer.dispose();
//     super.dispose();
//   }

//   Future<void> _loadSongs() async {
//     setState(() {
//       _isLoading = true;
//       _errorMessage = null;
//     });

//     try {
//       final api = MusicApi(_baseUrlController.text);
//       final songs = await api.fetchSongs();
//       setState(() {
//         _songs = songs;
//         if (_selectedSong != null &&
//             !songs.any((song) => song.name == _selectedSong!.name)) {
//           _selectedSong = null;
//         }
//       });
//     } catch (e) {
//       setState(() {
//         _errorMessage = e.toString();
//         _songs = const [];
//         _selectedSong = null;
//       });
//     } finally {
//       setState(() {
//         _isLoading = false;
//       });
//     }
//   }

//   Future<void> _playSong(Song song) async {
//     setState(() {
//       _isStartingPlayback = true;
//       _errorMessage = null;
//     });

//     try {
//       final api = MusicApi(_baseUrlController.text);
//       await _audioPlayer.setUrl(api.toSongUrl(song));
//       await _audioPlayer.play();
//       setState(() {
//         _selectedSong = song;
//       });
//     } catch (e) {
//       setState(() {
//         _errorMessage = 'Playback failed: $e';
//       });
//     } finally {
//       setState(() {
//         _isStartingPlayback = false;
//       });
//     }
//   }

//   Future<void> _stopSong() async {
//     await _audioPlayer.stop();
//     setState(() {
//       _selectedSong = null;
//     });
//   }

//   String _formatBytes(int bytes) {
//     if (bytes < 1024) {
//       return '$bytes B';
//     }
//     final kb = bytes / 1024;
//     if (kb < 1024) {
//       return '${kb.toStringAsFixed(1)} KB';
//     }
//     final mb = kb / 1024;
//     return '${mb.toStringAsFixed(1)} MB';
//   }

//   @override
//   Widget build(BuildContext context) {
//     return Scaffold(
//       appBar: AppBar(
//         title: const Text('Esketit Music Player'),
//         actions: [
//           IconButton(
//             onPressed: _isLoading ? null : _loadSongs,
//             icon: const Icon(Icons.refresh),
//           ),
//         ],
//       ),
//       body: Padding(
//         padding: const EdgeInsets.all(16),
//         child: Column(
//           children: [
//             Row(
//               children: [
//                 Expanded(
//                   child: TextField(
//                     controller: _baseUrlController,
//                     decoration: const InputDecoration(
//                       labelText: 'Server URL',
//                       hintText: 'http://10.0.2.2:8080',
//                       border: OutlineInputBorder(),
//                     ),
//                     onSubmitted: (_) => _loadSongs(),
//                   ),
//                 ),
//                 const SizedBox(width: 12),
//                 FilledButton(
//                   onPressed: _isLoading ? null : () => _loadSongs(),
//                   child: const Text('Load'),
//                 ),
//               ],
//             ),
//             const SizedBox(height: 12),
//             if (_errorMessage != null)
//               Align(
//                 alignment: Alignment.centerLeft,
//                 child: Text(
//                   _errorMessage!,
//                   style: TextStyle(color: Theme.of(context).colorScheme.error),
//                 ),
//               ),
//             const SizedBox(height: 8),
//             Row(
//               children: [
//                 Expanded(
//                   child: Text(
//                     _selectedSong == null
//                         ? 'No song selected'
//                         : 'Now playing: ${_selectedSong!.name}',
//                   ),
//                 ),
//                 StreamBuilder<bool>(
//                   stream: _audioPlayer.playingStream,
//                   builder: (context, snapshot) {
//                     final isPlaying = snapshot.data ?? false;
//                     return IconButton(
//                       onPressed: _selectedSong == null
//                           ? null
//                           : () async {
//                               if (isPlaying) {
//                                 await _audioPlayer.pause();
//                               } else {
//                                 await _audioPlayer.play();
//                               }
//                             },
//                       icon: Icon(isPlaying ? Icons.pause : Icons.play_arrow),
//                     );
//                   },
//                 ),
//                 IconButton(
//                   onPressed: _selectedSong == null ? null : _stopSong,
//                   icon: const Icon(Icons.stop),
//                 ),
//               ],
//             ),
//             const SizedBox(height: 8),
//             Expanded(
//               child: _isLoading
//                   ? const Center(child: CircularProgressIndicator())
//                   : _songs.isEmpty
//                   ? const Center(child: Text('No songs found'))
//                   : ListView.separated(
//                       itemCount: _songs.length,
//                       separatorBuilder: (_, _) => const Divider(height: 1),
//                       itemBuilder: (context, index) {
//                         final song = _songs[index];
//                         final isCurrent = _selectedSong?.name == song.name;
//                         return ListTile(
//                           title: Text(song.name),
//                           subtitle: Text(
//                             '${_formatBytes(song.sizeBytes)}'
//                             '${song.lastModified != null ? ' • ${song.lastModified}' : ''}',
//                           ),
//                           trailing: _isStartingPlayback && isCurrent
//                               ? const SizedBox(
//                                   width: 20,
//                                   height: 20,
//                                   child: CircularProgressIndicator(
//                                     strokeWidth: 2,
//                                   ),
//                                 )
//                               : Icon(
//                                   isCurrent
//                                       ? Icons.equalizer
//                                       : Icons.play_arrow,
//                                 ),
//                           onTap: () => _playSong(song),
//                         );
//                       },
//                     ),
//             ),
//           ],
//         ),
//       ),
//     );
//   }
// }

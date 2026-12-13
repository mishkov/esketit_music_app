import 'package:esketit_music_app/esketit_rest_api/privacy_policy/privacy_policy_media_client.dart';
import 'package:esketit_music_app/use_case/privacy_policy/privacy_policy_consent.dart';
import 'dart:io';

import 'package:esketit_music_app/errors/error_reporter/error_reporter.dart';
import 'package:esketit_music_app/unassigned_layer/downloads/background_download_transfer.dart';
import 'package:esketit_music_app/unassigned_layer/downloads/downloads_runtime.dart';
import 'package:esketit_music_app/unassigned_layer/downloads/flutter_local_download_alert_notifications.dart';
import 'package:esketit_music_app/unassigned_layer/downloads/sqflite_downloads_storage.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

Future<DownloadsRuntime?> createDownloadsRuntime({
  required ErrorReporter errorReporter,
  String? serverIdentifier,
  PrivacyPolicyConsent? consent,
  PrivacyPolicyMediaClient? mediaClient,
}) async {
  if (!Platform.isAndroid && !Platform.isIOS) {
    return null;
  }

  final applicationSupportDirectory = await getApplicationSupportDirectory();
  final storageDirectory = serverIdentifier == null
      ? applicationSupportDirectory
      : await Directory(
          path.join(
            applicationSupportDirectory.path,
            'servers',
            serverIdentifier,
          ),
        ).create(recursive: true);
  final storage = await SqfliteDownloadsStorage.open(
    databasePath: path.join(storageDirectory.path, 'offline_downloads.sqlite'),
    localPathResolver: (relativePath) =>
        path.join(storageDirectory.path, path.normalize(relativePath)),
  );

  return DownloadsRuntime(
    storage: storage,
    transfer: BackgroundDownloadTransfer(
      errorReporter: errorReporter,
      serverIdentifier: serverIdentifier,
      consent: consent,
      mediaClient: mediaClient,
    ),
    alertNotifications: FlutterLocalDownloadAlertNotifications(
      errorReporter: errorReporter,
    ),
    closeStorage: storage.close,
    eraseAccountPlaylists: storage.eraseAccountPlaylists,
  );
}

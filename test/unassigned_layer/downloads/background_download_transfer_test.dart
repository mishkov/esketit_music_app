import 'dart:async';
import 'dart:convert';

import 'package:background_downloader/background_downloader.dart';
import 'package:esketit_music_app/errors/error_reporter/app_error.dart';
import 'package:esketit_music_app/errors/error_reporter/breadcrumb.dart';
import 'package:esketit_music_app/errors/error_reporter/error_reporter.dart';
import 'package:esketit_music_app/esketit_rest_api/privacy_policy/esketit_rest_api_privacy_policy_repository.dart';
import 'package:esketit_music_app/esketit_rest_api/privacy_policy/privacy_policy_media_client.dart';
import 'package:esketit_music_app/use_case/auth/auth_repository.dart';
import 'package:esketit_music_app/use_case/privacy_policy/privacy_policy.dart';
import 'package:esketit_music_app/use_case/privacy_policy/privacy_policy_consent.dart';
import 'package:esketit_music_app/unassigned_layer/downloads/background_download_transfer.dart';
import 'package:esketit_music_app/use_case/downloads/download_transfer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BackgroundDownloadTransfer', () {
    test(
      'listens before configuring and starting persistent tracking',
      () async {
        final (:client, :transfer, :errorReporter) = _createTransfer();

        await transfer.start(_notificationMessages);

        expect(client.operations, [
          'listen',
          'configure',
          'configureNotifications',
          'start',
        ]);
        expect(client.messages, _notificationMessages);
      },
    );

    test('rejects a downloader configuration warning', () async {
      final (:client, :transfer, :errorReporter) = _createTransfer();
      client.configurationResults = [(Config.holdingQueue, 'not implemented')];

      await expectLater(
        transfer.start(_notificationMessages),
        throwsA(
          isA<DownloadTransferException>().having(
            (error) => error.description,
            'description',
            contains('not implemented'),
          ),
        ),
      );

      expect(client.operations, ['listen', 'configure']);
      expect(
        errorReporter.breadcrumbs.map((breadcrumb) => breadcrumb.message),
        contains('Download transfer configuration failed'),
      );
    });

    test('enqueues a stable serial task with retry and no pause', () async {
      final (:client, :transfer, errorReporter: _) = _createTransfer();
      final creationTime = DateTime.utc(2026, 8, 10, 12);
      final task = DownloadTransferTask(
        id: 'track-audio-42',
        purpose: DownloadTransferPurpose.audio,
        correlationId: '42',
        remoteUri: Uri.parse('https://example.test/audio/42.mp3'),
        destination: const DownloadTransferDestination(
          relativeDirectory: 'offline/audio',
          filename: '42.mp3',
        ),
        displayName: 'Track name',
        creationTime: creationTime,
        headers: const {'Authorization': 'Bearer token'},
        metadata: const {'albumId': '7'},
      );

      expect(await transfer.enqueue(task), isTrue);

      final pluginTask = client.enqueuedTasks.single;
      expect(pluginTask.taskId, task.id);
      expect(pluginTask.url, task.remoteUri.toString());
      expect(pluginTask.filename, '42.mp3');
      expect(pluginTask.directory, 'offline/audio');
      expect(pluginTask.baseDirectory, BaseDirectory.applicationSupport);
      expect(pluginTask.group, BackgroundDownloadTransfer.transferGroup);
      expect(pluginTask.updates, Updates.statusAndProgress);
      expect(pluginTask.requiresWiFi, isFalse);
      expect(pluginTask.retries, 3);
      expect(pluginTask.allowPause, isFalse);
      expect(pluginTask.priority, 5);
      expect(pluginTask.creationTime, creationTime);
      expect(pluginTask.headers, task.headers);
      expect(jsonDecode(pluginTask.metaData), {
        'purpose': 'audio',
        'correlationId': '42',
        'metadata': {'albumId': '7'},
      });
    });

    test(
      'background media waits for acceptance and requeues a 428 with new headers',
      () async {
        var version = 1;
        int? acceptedVersion;
        final server = Uri.parse('https://example.test/api/');
        final consent = PrivacyPolicyConsent(
          resolveAccount: () async => null,
          fetchPolicy: (_) async => PrivacyPolicy(
            version: version,
            markdown: 'Policy',
            effectiveAt: DateTime.utc(2026),
            publicUri: server.resolve('/privacy-policy/$version'),
            acceptedAt: null,
          ),
          acceptPolicy: (_, _) async => fail('Guest consent is local'),
          readGuestVersion: () async => acceptedVersion,
          saveGuestVersion: (version) async => acceptedVersion = version,
          recordBreadcrumb: (_) {},
        );
        addTearDown(consent.close);
        final media = PrivacyPolicyMediaClient(
          baseUri: server,
          get:
              (
                _, {
                required headers,
                required followRedirects,
                required head,
              }) async => fail('The native downloader owns the transfer'),
          sessions: DelegatingAuthSessionRefresher(),
          consent: consent,
        );
        final (:client, :transfer, errorReporter: _) = _createTransfer(
          consent: consent,
          mediaClient: media,
        );
        await transfer.start(_notificationMessages);
        final enqueue = transfer.enqueue(
          DownloadTransferTask(
            id: 'song-1',
            purpose: DownloadTransferPurpose.audio,
            correlationId: '1',
            remoteUri: server.resolve('songs/track.mp3'),
            destination: const DownloadTransferDestination(
              relativeDirectory: 'offline/audio',
              filename: 'track.mp3',
            ),
            displayName: 'Track',
            creationTime: DateTime.utc(2026),
          ),
        );
        await consent.check();
        expect(client.enqueuedTasks, isEmpty);
        await consent.agree(consent.state.policy!);
        expect(await enqueue, isTrue);
        final original = client.enqueuedTasks.single;
        expect(original.headers[privacyPolicyVersionHeader], '1');

        version = 2;
        final nextAgreement = consent.stream.firstWhere(
          (state) => state.status == PrivacyPolicyStatus.agreementRequired,
        );
        client.addUpdate(
          TaskStatusUpdate(
            original,
            TaskStatus.failed,
            null,
            '{"code":"privacy_policy_acceptance_required"}',
            null,
            428,
          ),
        );
        await nextAgreement;
        expect(client.enqueuedTasks, hasLength(1));
        await consent.agree(consent.state.policy!);
        await Future<void>.delayed(Duration.zero);
        expect(
          client.enqueuedTasks.map(
            (task) => task.headers[privacyPolicyVersionHeader],
          ),
          ['1', '2'],
        );
        expect(client.enqueuedTasks.last.taskId, original.taskId);
      },
    );

    test('maps file-system failure without exposing plugin types', () async {
      final (:client, :transfer, errorReporter: _) = _createTransfer();
      await transfer.start(_notificationMessages);
      final updateFuture = transfer.updates
          .where((update) => update is DownloadTransferStatusUpdate)
          .cast<DownloadTransferStatusUpdate>()
          .first;

      client.addUpdate(
        TaskStatusUpdate(
          _pluginTask(),
          TaskStatus.failed,
          TaskFileSystemException('Insufficient space'),
        ),
      );

      final update = await updateFuture;
      expect(update.status, DownloadTransferStatus.failed);
      expect(update.exception?.kind, DownloadTransferExceptionKind.fileSystem);
      expect(update.task.purpose, DownloadTransferPurpose.artwork);
      expect(update.task.correlationId, 'album-7');
    });

    test(
      'isolates a server’s transfer group, native task ID and file path',
      () async {
        final (:client, :transfer, errorReporter: _) = _createTransfer(
          serverIdentifier: 'music-server',
        );
        final task = DownloadTransferTask(
          id: 'offline-audio-1',
          purpose: DownloadTransferPurpose.audio,
          correlationId: '1',
          remoteUri: Uri.parse('https://music.example.com/1.mp3'),
          destination: const DownloadTransferDestination(
            relativeDirectory: 'downloads/audio',
            filename: '1.mp3',
          ),
          displayName: 'Track',
          creationTime: DateTime.utc(2026, 8, 10),
        );

        await transfer.enqueue(task);
        final pluginTask = client.enqueuedTasks.single;
        expect(pluginTask.group, 'offlineDownloads-music-server');
        expect(pluginTask.taskId, 'music-server-offline-audio-1');
        expect(pluginTask.directory, 'servers/music-server/downloads/audio');

        client.records = [TaskRecord(pluginTask, TaskStatus.complete, 1.0, 3)];
        final record = (await transfer.getRecords()).single;
        expect(record.task.id, task.id);
        expect(
          record.task.destination.relativeDirectory,
          task.destination.relativeDirectory,
        );
      },
    );

    test('ignores negative plugin progress sentinels', () async {
      final (:client, :transfer, errorReporter: _) = _createTransfer();
      await transfer.start(_notificationMessages);
      final updateFuture = transfer.updates
          .where((update) => update is DownloadTransferProgressUpdate)
          .cast<DownloadTransferProgressUpdate>()
          .first;
      final task = _pluginTask();

      client.addUpdate(TaskProgressUpdate(task, progressWaitingToRetry));
      client.addUpdate(TaskProgressUpdate(task, 0.25, 400, 1.5));

      final update = await updateFuture;
      expect(update.progress, 0.25);
      expect(update.expectedFileSize, 400);
      expect(update.networkSpeedMegabytesPerSecond, 1.5);
    });

    test('maps persistent records for startup reconciliation', () async {
      final (:client, :transfer, errorReporter: _) = _createTransfer();
      client.records = [
        TaskRecord(
          _pluginTask(),
          TaskStatus.waitingToRetry,
          progressWaitingToRetry,
          -1,
          TaskConnectionException('offline'),
        ),
      ];

      final record = (await transfer.getRecords()).single;

      expect(record.status, DownloadTransferStatus.waitingToRetry);
      expect(record.progress, isNull);
      expect(record.expectedFileSize, isNull);
      expect(record.exception?.kind, DownloadTransferExceptionKind.connection);
    });

    test('requires startup before rescheduling missing native tasks', () async {
      final (:transfer, client: _, errorReporter: _) = _createTransfer();

      await expectLater(transfer.rescheduleMissingTasks(), throwsStateError);
    });

    test('maps the missing-task recovery result', () async {
      final (:client, :transfer, errorReporter: _) = _createTransfer();
      client.rescheduledTasks = [_pluginTask()];
      client.failedToRescheduleTasks = [
        _pluginTask().copyWith(taskId: 'artwork-album-8'),
      ];
      await transfer.start(_notificationMessages);

      final result = await transfer.rescheduleMissingTasks();

      expect(result.rescheduledTasks.single.id, 'artwork-album-7');
      expect(result.failedToRescheduleTasks.single.id, 'artwork-album-8');
      expect(client.operations.last, 'rescheduleMissingTasks');
    });

    test('delegates contextual notification permission operations', () async {
      final (:client, :transfer, errorReporter: _) = _createTransfer();
      client.permissionStatus = PermissionStatus.undetermined;
      expect(
        await transfer.getNotificationPermissionStatus(),
        DownloadNotificationPermissionStatus.undetermined,
      );

      client.showRationale = true;
      expect(
        await transfer.shouldShowNotificationPermissionRationale(),
        isTrue,
      );

      client.permissionStatus = PermissionStatus.granted;
      expect(
        await transfer.requestNotificationPermission(),
        DownloadNotificationPermissionStatus.granted,
      );
    });
  });
}

({
  _FakeBackgroundDownloadClient client,
  _FakeErrorReporter errorReporter,
  BackgroundDownloadTransfer transfer,
})
_createTransfer({
  String? serverIdentifier,
  PrivacyPolicyConsent? consent,
  PrivacyPolicyMediaClient? mediaClient,
}) {
  final client = _FakeBackgroundDownloadClient();
  final errorReporter = _FakeErrorReporter();
  final transfer = BackgroundDownloadTransfer(
    errorReporter: errorReporter,
    client: client,
    serverIdentifier: serverIdentifier,
    missingTaskRecoveryDelay: Duration.zero,
    consent: consent,
    mediaClient: mediaClient,
  );
  addTearDown(() async {
    await transfer.dispose();
    await client.dispose();
  });

  return (client: client, errorReporter: errorReporter, transfer: transfer);
}

const _notificationMessages = DownloadTransferNotificationMessages(
  runningTitle: 'Downloading',
  runningBody: 'Download progress',
  failedTitle: 'Download failed',
  failedBody: 'Failed to download some tracks',
  cancelActionLabel: 'Cancel',
);

DownloadTask _pluginTask() {
  return DownloadTask(
    taskId: 'artwork-album-7',
    url: 'https://example.test/artwork/7.jpg',
    filename: '7.jpg',
    directory: 'offline/artwork',
    baseDirectory: BaseDirectory.applicationSupport,
    group: BackgroundDownloadTransfer.transferGroup,
    updates: Updates.statusAndProgress,
    retries: 3,
    metaData: jsonEncode({
      'purpose': 'artwork',
      'correlationId': 'album-7',
      'metadata': {'ownerType': 'album'},
    }),
    displayName: 'Album artwork',
    creationTime: DateTime.utc(2026, 8, 10),
  );
}

class _FakeBackgroundDownloadClient implements BackgroundDownloadClient {
  final StreamController<TaskUpdate> _updatesController =
      StreamController<TaskUpdate>.broadcast();
  final List<String> operations = [];
  final List<DownloadTask> enqueuedTasks = [];

  List<(String, String)> configurationResults = [];
  List<TaskRecord> records = [];
  List<Task> rescheduledTasks = [];
  List<Task> failedToRescheduleTasks = [];
  PermissionStatus permissionStatus = PermissionStatus.granted;
  bool showRationale = false;
  DownloadTransferNotificationMessages? messages;

  @override
  Stream<TaskUpdate> get updates {
    operations.add('listen');

    return _updatesController.stream;
  }

  void addUpdate(TaskUpdate update) => _updatesController.add(update);

  Future<void> dispose() => _updatesController.close();

  @override
  Future<List<(String, String)>> configure(
    DownloadTransferNotificationMessages messages,
  ) async {
    operations.add('configure');
    this.messages = messages;

    return configurationResults;
  }

  @override
  void configureNotifications(DownloadTransferNotificationMessages messages) {
    operations.add('configureNotifications');
    this.messages = messages;
  }

  @override
  Future<void> start() async {
    operations.add('start');
  }

  @override
  Future<PermissionStatus> getNotificationPermissionStatus() async {
    return permissionStatus;
  }

  @override
  Future<bool> shouldShowNotificationPermissionRationale() async {
    return showRationale;
  }

  @override
  Future<PermissionStatus> requestNotificationPermission() async {
    return permissionStatus;
  }

  @override
  Future<bool> enqueue(DownloadTask task) async {
    enqueuedTasks.add(task);

    return true;
  }

  @override
  Future<bool> cancel(String taskId) async => true;

  @override
  Future<bool> cancelAll() async => true;

  @override
  Future<bool> tasksFinished({String? ignoringTaskId}) async => true;

  @override
  Future<List<Task>> getActiveTasks() async => const [];

  @override
  Future<List<TaskRecord>> getRecords() async => records;

  @override
  Future<TaskRecord?> getRecord(String taskId) async {
    for (final record in records) {
      if (record.taskId == taskId) {
        return record;
      }
    }

    return null;
  }

  @override
  Future<void> deleteRecord(String taskId) async {}

  @override
  Future<(List<Task>, List<Task>)> rescheduleMissingTasks() async {
    operations.add('rescheduleMissingTasks');

    return (rescheduledTasks, failedToRescheduleTasks);
  }
}

class _FakeErrorReporter implements ErrorReporter {
  final List<Breadcrumb> breadcrumbs = [];

  @override
  Future<void> addBreadcrumb(Breadcrumb breadcrumb) async {
    breadcrumbs.add(breadcrumb);
  }

  @override
  Future<void> reportError(AppError error) async {}

  @override
  Future<void> setUserId(String? id) async {}
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:esketit_music_app/errors/error_reporter/breadcrumb.dart';
import 'package:esketit_music_app/errors/error_reporter/error_reporter.dart';
import 'package:esketit_music_app/esketit_rest_api/privacy_policy/esketit_rest_api_privacy_policy_repository.dart';
import 'package:esketit_music_app/esketit_rest_api/privacy_policy/privacy_policy_media_client.dart';
import 'package:esketit_music_app/use_case/downloads/download_transfer.dart';
import 'package:esketit_music_app/use_case/privacy_policy/privacy_policy_consent.dart';
import 'package:path/path.dart' as path;

class BackgroundDownloadTransfer implements DownloadTransfer {
  BackgroundDownloadTransfer({
    required ErrorReporter errorReporter,
    BackgroundDownloadClient? client,
    String? serverIdentifier,
    PrivacyPolicyConsent? consent,
    PrivacyPolicyMediaClient? mediaClient,
    Duration missingTaskRecoveryDelay = const Duration(seconds: 5),
  }) : _errorReporter = errorReporter,
       _consent = consent,
       _mediaClient = mediaClient,
       _client =
           client ??
           BackgroundDownloadClientDefault(group: _groupFor(serverIdentifier)),
       _group = _groupFor(serverIdentifier),
       _directoryPrefix = serverIdentifier == null
           ? ''
           : 'servers/$serverIdentifier/',
       _taskPrefix = serverIdentifier == null ? '' : '$serverIdentifier-',
       _missingTaskRecoveryDelay = missingTaskRecoveryDelay;

  static const _ownerKey = 'privacyPolicyDownloadOwner';
  static const _versionKey = 'privacyPolicyDownloadVersion';
  static const _retriedKey = 'privacyPolicyDownloadRetried';

  static const String transferGroup = 'offlineDownloads';
  static const String notificationGroup = 'offlineDownloadsNotification';

  static String _groupFor(String? identifier) =>
      identifier == null ? transferGroup : '$transferGroup-$identifier';

  final PrivacyPolicyConsent? _consent;
  final PrivacyPolicyMediaClient? _mediaClient;
  StreamSubscription<PrivacyPolicyState>? _consentSubscription;
  String? _checkedOwner;

  final String _group;
  final String _directoryPrefix;
  final String _taskPrefix;
  final ErrorReporter _errorReporter;
  final BackgroundDownloadClient _client;
  final Duration _missingTaskRecoveryDelay;
  final StreamController<DownloadTransferUpdate> _updatesController =
      StreamController<DownloadTransferUpdate>.broadcast();

  StreamSubscription<TaskUpdate>? _pluginUpdatesSubscription;
  Future<void>? _startOperation;
  bool _started = false;
  bool _disposed = false;
  DateTime? _backgroundResumeCompletedAt;

  @override
  Stream<DownloadTransferUpdate> get updates => _updatesController.stream;

  @override
  Future<void> start(DownloadTransferNotificationMessages messages) async {
    if (_disposed) {
      throw StateError('A disposed download transfer cannot be started');
    }
    if (_started) {
      return;
    }

    final existingOperation = _startOperation;
    if (existingOperation != null) {
      return existingOperation;
    }

    final operation = _start(messages);
    _startOperation = operation;
    try {
      await operation;
      _started = true;
    } finally {
      _startOperation = null;
    }
  }

  Future<void> _start(DownloadTransferNotificationMessages messages) async {
    _pluginUpdatesSubscription ??= _client.updates.listen(
      _handlePluginUpdate,
      onError: _handlePluginStreamError,
    );

    try {
      final configurationResults = await _client.configure(messages);
      final configurationProblems = configurationResults
          .where((result) => result.$2.isNotEmpty)
          .toList(growable: false);
      if (configurationProblems.isNotEmpty) {
        final description = configurationProblems
            .map((result) => '${result.$1}: ${result.$2}')
            .join(', ');
        await _addBreadcrumb(
          'Download transfer configuration failed',
          data: {'problems': description},
        );
        throw DownloadTransferException(
          kind: DownloadTransferExceptionKind.general,
          description: description,
        );
      }

      _client.configureNotifications(messages);
      await _client.start();
      final consent = _consent;
      if (consent != null) {
        _consentSubscription = consent.stream.listen(_onConsentChange);
        _onConsentChange(consent.state);
      }
      _backgroundResumeCompletedAt = DateTime.now();
      await _addBreadcrumb('Download transfer started');
    } catch (_) {
      await _pluginUpdatesSubscription?.cancel();
      _pluginUpdatesSubscription = null;
      rethrow;
    }
  }

  @override
  Future<DownloadNotificationPermissionStatus>
  getNotificationPermissionStatus() async {
    return _mapPermissionStatus(
      await _client.getNotificationPermissionStatus(),
    );
  }

  @override
  Future<bool> shouldShowNotificationPermissionRationale() {
    return _client.shouldShowNotificationPermissionRationale();
  }

  @override
  Future<DownloadNotificationPermissionStatus>
  requestNotificationPermission() async {
    final status = _mapPermissionStatus(
      await _client.requestNotificationPermission(),
    );
    await _addBreadcrumb(
      'Download notification permission requested',
      data: {'status': status.name},
    );

    return status;
  }

  @override
  Future<bool> enqueue(DownloadTransferTask task) async {
    final enqueued = await _enqueueWithConsent(task);
    await _addBreadcrumb(
      enqueued
          ? 'Download transfer enqueued'
          : 'Download transfer enqueue failed',
      data: {
        'taskId': task.id,
        'purpose': task.purpose.name,
        'correlationId': task.correlationId,
      },
    );

    return enqueued;
  }

  Future<bool> _enqueueWithConsent(
    DownloadTransferTask task, {
    bool retry = false,
    bool refreshSession = false,
  }) async {
    final consent = _consent;
    final mediaClient = _mediaClient;
    final pluginTask = _toPluginTask(task);
    if (consent == null || mediaClient == null) {
      return _client.enqueue(pluginTask);
    }

    try {
      return await consent.run((access) async {
        final owner = _owner(access.accountIdentifier);
        final previousOwner = task.metadata[_ownerKey];
        if (previousOwner != null && previousOwner != owner) return false;
        final headers = await mediaClient.headersFor(
          task.remoteUri,
          access,
          forceRefresh: refreshSession,
        );
        access.ensureCurrent();
        if (_disposed) return false;

        final usesPolicy = mediaClient.isServerMedia(task.remoteUri);
        final enqueued = await _client.enqueue(
          pluginTask.copyWith(
            headers: {..._withoutPolicyHeaders(task.headers), ...headers},
            retries: usesPolicy ? 0 : null,
            retriesRemaining: usesPolicy ? 0 : null,
            metaData: _encodeTaskMetadata(task, {
              _ownerKey: owner,
              _versionKey: access.version.toString(),
              if (retry) _retriedKey: 'true',
            }),
          ),
        );
        try {
          access.ensureCurrent();
        } on PrivacyPolicyScopeChanged {
          if (enqueued) await _client.cancel(pluginTask.taskId);
          rethrow;
        }

        return enqueued;
      }, requiresAcceptance: (_) => false);
    } on PrivacyPolicyScopeChanged {
      return false;
    }
  }

  static String _owner(int? accountIdentifier) =>
      accountIdentifier?.toString() ?? 'guest';

  static Map<String, String> _withoutPolicyHeaders(
    Map<String, String> headers,
  ) => {
    for (final entry in headers.entries)
      if (!{
        'authorization',
        privacyPolicyVersionHeader.toLowerCase(),
      }.contains(entry.key.toLowerCase()))
        entry.key: entry.value,
  };

  void _onConsentChange(PrivacyPolicyState state) {
    final owner = _owner(state.accountIdentifier);
    if (_checkedOwner == owner ||
        (_checkedOwner == null &&
            state.status == PrivacyPolicyStatus.checking)) {
      return;
    }
    _checkedOwner = owner;
    unawaited(_cancelPreviousOwnerTasks(owner));
  }

  Future<void> _cancelPreviousOwnerTasks(String owner) async {
    try {
      for (final task in await _client.getActiveTasks()) {
        if (_disposed || _checkedOwner != owner) return;
        final taskOwner = _fromPluginTask(task).metadata[_ownerKey];
        if (taskOwner != null && taskOwner != owner) {
          await _client.cancel(task.taskId);
        }
      }
    } catch (_) {
      await _addBreadcrumb(
        'Could not cancel downloads from the previous session',
      );
    }
  }

  @override
  Future<bool> cancel(String taskId) async {
    final canceled = await _client.cancel('$_taskPrefix$taskId');
    await _addBreadcrumb(
      canceled
          ? 'Download transfer canceled'
          : 'Download transfer cancel failed',
      data: {'taskId': taskId},
    );

    return canceled;
  }

  @override
  Future<bool> cancelAll() async {
    final canceled = await _client.cancelAll();
    await _addBreadcrumb(
      canceled
          ? 'All download transfers canceled'
          : 'Canceling all download transfers failed',
    );

    return canceled;
  }

  @override
  Future<bool> tasksFinished({String? ignoringTaskId}) {
    return _client.tasksFinished(
      ignoringTaskId: ignoringTaskId == null
          ? null
          : '$_taskPrefix$ignoringTaskId',
    );
  }

  @override
  Future<List<DownloadTransferTask>> getActiveTasks() async {
    final tasks = await _client.getActiveTasks();

    return tasks.map(_fromPluginTask).toList(growable: false);
  }

  @override
  Future<List<DownloadTransferRecord>> getRecords() async {
    final records = await _client.getRecords();

    return records.map(_fromPluginRecord).toList(growable: false);
  }

  @override
  Future<DownloadTransferRecord?> getRecord(String taskId) async {
    final record = await _client.getRecord('$_taskPrefix$taskId');

    return record == null ? null : _fromPluginRecord(record);
  }

  @override
  Future<void> deleteRecord(String taskId) {
    return _client.deleteRecord('$_taskPrefix$taskId');
  }

  @override
  Future<DownloadTransferRecoveryResult> rescheduleMissingTasks() async {
    final backgroundResumeCompletedAt = _backgroundResumeCompletedAt;
    if (!_started || backgroundResumeCompletedAt == null) {
      throw StateError(
        'Download transfer must be started before recovering tasks',
      );
    }
    final elapsed = DateTime.now().difference(backgroundResumeCompletedAt);
    final remainingDelay = _missingTaskRecoveryDelay - elapsed;
    if (remainingDelay > Duration.zero) {
      await Future<void>.delayed(remainingDelay);
    }
    final result = _consent == null
        ? await _client.rescheduleMissingTasks()
        : await _rescheduleWithConsent();
    final rescheduledTasks = result.$1
        .map(_fromPluginTask)
        .toList(growable: false);
    final failedToRescheduleTasks = result.$2
        .map(_fromPluginTask)
        .toList(growable: false);
    await _addBreadcrumb(
      'Missing download transfers reconciled',
      data: {
        'rescheduledCount': rescheduledTasks.length,
        'failedCount': failedToRescheduleTasks.length,
      },
    );

    return DownloadTransferRecoveryResult(
      rescheduledTasks: rescheduledTasks,
      failedToRescheduleTasks: failedToRescheduleTasks,
    );
  }

  Future<(List<Task>, List<Task>)> _rescheduleWithConsent() async {
    final activeIdentifiers = (await _client.getActiveTasks())
        .map((task) => task.taskId)
        .toSet();
    final recovered = <Task>[];
    final failed = <Task>[];
    for (final record in await _client.getRecords()) {
      if (_mapStatus(record.status).isFinal ||
          record.status == TaskStatus.paused ||
          activeIdentifiers.contains(record.taskId)) {
        continue;
      }
      final scheduled = await _enqueueWithConsent(_fromPluginTask(record.task));
      (scheduled ? recovered : failed).add(record.task);
    }

    return (recovered, failed);
  }

  @override
  Future<String> resolveFilePath(
    DownloadTransferDestination destination,
  ) async {
    _validateDestination(destination);
    final baseDirectory = await Task.baseDirectoryPath(
      BaseDirectory.applicationSupport,
    );
    final resolvedPath = path.normalize(
      path.join(
        baseDirectory,
        '$_directoryPrefix${destination.relativeDirectory}',
        destination.filename,
      ),
    );
    if (!path.isWithin(baseDirectory, resolvedPath)) {
      throw ArgumentError.value(
        destination.relativeDirectory,
        'destination.relativeDirectory',
        'The destination must remain inside application support storage',
      );
    }

    return resolvedPath;
  }

  @override
  Future<bool> fileExists(DownloadTransferDestination destination) async {
    return File(await resolveFilePath(destination)).exists();
  }

  @override
  Future<int?> fileSize(DownloadTransferDestination destination) async {
    final file = File(await resolveFilePath(destination));
    if (!await file.exists()) {
      return null;
    }

    return file.length();
  }

  @override
  Future<bool> removeFile(DownloadTransferDestination destination) async {
    final file = File(await resolveFilePath(destination));
    if (!await file.exists()) {
      return false;
    }
    await file.delete();
    await _addBreadcrumb(
      'Downloaded file removed',
      data: {'relativeDirectory': destination.relativeDirectory},
    );

    return true;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await _consentSubscription?.cancel();
    await _pluginUpdatesSubscription?.cancel();
    _pluginUpdatesSubscription = null;
    await _updatesController.close();
  }

  void _handlePluginUpdate(TaskUpdate update) {
    if (_disposed || update.task.group != _group) {
      return;
    }
    try {
      switch (update) {
        case TaskStatusUpdate():
          final task = _fromPluginTask(update.task);
          if (!_handleRejectedDownload(update, task)) _emitStatus(update, task);
        case TaskProgressUpdate() when update.progress >= 0:
          _updatesController.add(
            DownloadTransferProgressUpdate(
              task: _fromPluginTask(update.task),
              progress: update.progress.clamp(0, 1),
              expectedFileSize: update.hasExpectedFileSize
                  ? update.expectedFileSize
                  : null,
              networkSpeedMegabytesPerSecond: update.hasNetworkSpeed
                  ? update.networkSpeed
                  : null,
              timeRemaining: update.hasTimeRemaining
                  ? update.timeRemaining
                  : null,
            ),
          );
        case TaskProgressUpdate():
          // Negative progress values duplicate status updates in the plugin.
          break;
      }
    } catch (error) {
      unawaited(
        _addBreadcrumb(
          'Download transfer update could not be decoded',
          data: {'error': error.toString()},
        ),
      );
    }
  }

  bool _handleRejectedDownload(
    TaskStatusUpdate update,
    DownloadTransferTask task,
  ) {
    final consent = _consent;
    if (consent == null ||
        update.status != TaskStatus.failed ||
        _mediaClient?.isServerMedia(task.remoteUri) != true) {
      return false;
    }
    final version = int.tryParse(task.metadata[_versionKey] ?? '');
    if (version == null) return false;
    final statusCode =
        update.responseStatusCode ??
        _mapException(update.exception)?.httpResponseStatusCode;
    final requiresPolicy = privacyPolicyAcceptanceRequired(
      statusCode,
      update.responseBody,
    );
    final owner = task.metadata[_ownerKey];
    if (owner != _owner(consent.state.accountIdentifier)) return false;
    final expiredSession = statusCode == 401 && owner != 'guest';
    if (requiresPolicy) consent.requireRecheck(version);
    if ((!requiresPolicy && !expiredSession) ||
        task.metadata[_retriedKey] == 'true') {
      return false;
    }

    unawaited(
      _retryRejectedDownload(update, task, refreshSession: expiredSession),
    );

    return true;
  }

  Future<void> _retryRejectedDownload(
    TaskStatusUpdate update,
    DownloadTransferTask task, {
    required bool refreshSession,
  }) async {
    try {
      if (await _enqueueWithConsent(
        task,
        retry: true,
        refreshSession: refreshSession,
      )) {
        return;
      }
    } catch (_) {
      await _addBreadcrumb('Download could not be replayed');
    }
    if (!_disposed) _emitStatus(update, task);
  }

  void _emitStatus(TaskStatusUpdate update, DownloadTransferTask task) {
    _updatesController.add(
      DownloadTransferStatusUpdate(
        task: task,
        status: _mapStatus(update.status),
        exception: _mapException(update.exception),
        responseStatusCode: update.responseStatusCode,
        mimeType: update.mimeType,
      ),
    );
  }

  void _handlePluginStreamError(Object error, StackTrace stackTrace) {
    if (_disposed) {
      return;
    }
    _updatesController.addError(error, stackTrace);
    unawaited(
      _addBreadcrumb(
        'Download transfer update stream failed',
        data: {'error': error.toString()},
      ),
    );
  }

  DownloadTask _toPluginTask(DownloadTransferTask task) {
    _validateDestination(task.destination);

    return DownloadTask(
      taskId: '$_taskPrefix${task.id}',
      url: task.remoteUri.toString(),
      filename: task.destination.filename,
      headers: task.headers,
      directory: '$_directoryPrefix${task.destination.relativeDirectory}',
      baseDirectory: BaseDirectory.applicationSupport,
      group: _group,
      updates: Updates.statusAndProgress,
      requiresWiFi: false,
      retries: 3,
      allowPause: false,
      priority: 5,
      metaData: _encodeTaskMetadata(task, const {}),
      displayName: task.displayName,
      creationTime: task.creationTime,
    );
  }

  String _encodeTaskMetadata(
    DownloadTransferTask task,
    Map<String, String> metadata,
  ) => jsonEncode({
    'purpose': task.purpose.name,
    'correlationId': task.correlationId,
    'metadata': {...task.metadata, ...metadata},
  });

  DownloadTransferTask _fromPluginTask(Task task) {
    if (task is! DownloadTask ||
        task.baseDirectory != BaseDirectory.applicationSupport ||
        !task.taskId.startsWith(_taskPrefix) ||
        !task.directory.startsWith(_directoryPrefix)) {
      throw StateError('Unexpected task in the offline download group');
    }

    final decodedMetadata = _decodeMetadata(task.metaData);
    final taskId = task.taskId.replaceFirst(_taskPrefix, '');

    return DownloadTransferTask(
      id: taskId,
      purpose: decodedMetadata.purpose,
      correlationId: decodedMetadata.correlationId.isEmpty
          ? taskId
          : decodedMetadata.correlationId,
      remoteUri: Uri.parse(task.url),
      destination: DownloadTransferDestination(
        relativeDirectory: task.directory.replaceFirst(_directoryPrefix, ''),
        filename: task.filename,
      ),
      displayName: task.displayName,
      creationTime: task.creationTime,
      headers: Map.unmodifiable(
        _consent == null ? task.headers : _withoutPolicyHeaders(task.headers),
      ),
      metadata: Map.unmodifiable(decodedMetadata.metadata),
    );
  }

  DownloadTransferRecord _fromPluginRecord(TaskRecord record) {
    return DownloadTransferRecord(
      task: _fromPluginTask(record.task),
      status: _mapStatus(record.status),
      progress: record.progress >= 0 ? record.progress.clamp(0, 1) : null,
      expectedFileSize: record.expectedFileSize >= 0
          ? record.expectedFileSize
          : null,
      exception: _mapException(record.exception),
    );
  }

  ({
    DownloadTransferPurpose purpose,
    String correlationId,
    Map<String, String> metadata,
  })
  _decodeMetadata(String encodedMetadata) {
    if (encodedMetadata.isEmpty) {
      return (
        purpose: DownloadTransferPurpose.audio,
        correlationId: '',
        metadata: const {},
      );
    }

    final decoded = jsonDecode(encodedMetadata);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Download transfer metadata is not a map');
    }
    final purposeName = decoded['purpose'] as String?;
    final purpose = DownloadTransferPurpose.values.firstWhere(
      (value) => value.name == purposeName,
      orElse: () => DownloadTransferPurpose.audio,
    );
    final rawMetadata = decoded['metadata'];
    final metadata = rawMetadata is Map
        ? rawMetadata.map(
            (key, value) => MapEntry(key.toString(), value.toString()),
          )
        : <String, String>{};

    return (
      purpose: purpose,
      correlationId: decoded['correlationId'] as String? ?? '',
      metadata: metadata,
    );
  }

  void _validateDestination(DownloadTransferDestination destination) {
    if (destination.filename.isEmpty ||
        destination.filename.contains('/') ||
        destination.filename.contains(r'\') ||
        path.basename(destination.filename) != destination.filename) {
      throw ArgumentError.value(
        destination.filename,
        'destination.filename',
        'A non-empty filename without path separators is required',
      );
    }
    final directoryParts = destination.relativeDirectory.split(
      RegExp(r'[/\\]+'),
    );
    if (path.posix.isAbsolute(destination.relativeDirectory) ||
        path.windows.isAbsolute(destination.relativeDirectory) ||
        directoryParts.contains('..')) {
      throw ArgumentError.value(
        destination.relativeDirectory,
        'destination.relativeDirectory',
        'An application-support-relative directory is required',
      );
    }
  }

  Future<void> _addBreadcrumb(
    String message, {
    Map<String, Object?> data = const {},
  }) async {
    try {
      await _errorReporter.addBreadcrumb(
        Breadcrumb(message: message, data: data),
      );
    } catch (_) {
      // Reporting must never change download behavior.
    }
  }
}

abstract interface class BackgroundDownloadClient {
  Stream<TaskUpdate> get updates;

  Future<List<(String, String)>> configure(
    DownloadTransferNotificationMessages messages,
  );

  void configureNotifications(DownloadTransferNotificationMessages messages);

  Future<void> start();

  Future<PermissionStatus> getNotificationPermissionStatus();

  Future<bool> shouldShowNotificationPermissionRationale();

  Future<PermissionStatus> requestNotificationPermission();

  Future<bool> enqueue(DownloadTask task);

  Future<bool> cancel(String taskId);

  Future<bool> cancelAll();

  Future<bool> tasksFinished({String? ignoringTaskId});

  Future<List<Task>> getActiveTasks();

  Future<List<TaskRecord>> getRecords();

  Future<TaskRecord?> getRecord(String taskId);

  Future<void> deleteRecord(String taskId);

  Future<(List<Task>, List<Task>)> rescheduleMissingTasks();
}

class BackgroundDownloadClientDefault implements BackgroundDownloadClient {
  BackgroundDownloadClientDefault({
    FileDownloader? downloader,
    String group = BackgroundDownloadTransfer.transferGroup,
  }) : _group = group,
       _downloader = downloader ?? FileDownloader();

  final FileDownloader _downloader;
  final String _group;

  @override
  Stream<TaskUpdate> get updates => _downloader.updates;

  @override
  Future<List<(String, String)>> configure(
    DownloadTransferNotificationMessages messages,
  ) {
    return _downloader.configure(
      globalConfig: const [
        (Config.holdingQueue, (1, 1, 1)),
        (Config.checkAvailableSpace, 128),
        (Config.skipExistingFiles, Config.never),
      ],
      androidConfig: const [
        (Config.runInForeground, Config.always),
        (Config.useCacheDir, Config.whenAble),
      ],
      iOSConfig: [
        const (Config.excludeFromCloudBackup, Config.always),
        (Config.localize, {'Cancel': messages.cancelActionLabel}),
      ],
    );
  }

  @override
  void configureNotifications(DownloadTransferNotificationMessages messages) {
    _downloader.configureNotificationForGroup(
      _group,
      running: TaskNotification(messages.runningTitle, messages.runningBody),
      error: TaskNotification(messages.failedTitle, messages.failedBody),
      progressBar: true,
      groupNotificationId: _group == BackgroundDownloadTransfer.transferGroup
          ? BackgroundDownloadTransfer.notificationGroup
          : _group,
    );
  }

  @override
  Future<void> start() async {
    await _downloader.trackTasksInGroup(_group, markDownloadedComplete: true);
    await _downloader.resumeFromBackground();
  }

  @override
  Future<PermissionStatus> getNotificationPermissionStatus() {
    return _downloader.permissions.status(PermissionType.notifications);
  }

  @override
  Future<bool> shouldShowNotificationPermissionRationale() {
    return _downloader.permissions.shouldShowRationale(
      PermissionType.notifications,
    );
  }

  @override
  Future<PermissionStatus> requestNotificationPermission() {
    return _downloader.permissions.request(PermissionType.notifications);
  }

  @override
  Future<bool> enqueue(DownloadTask task) => _downloader.enqueue(task);

  @override
  Future<bool> cancel(String taskId) => _downloader.cancelTaskWithId(taskId);

  @override
  Future<bool> cancelAll() {
    return _downloader.cancelAll(group: _group);
  }

  @override
  Future<bool> tasksFinished({String? ignoringTaskId}) {
    return _downloader.tasksFinished(
      group: _group,
      ignoreTaskId: ignoringTaskId,
    );
  }

  @override
  Future<List<Task>> getActiveTasks() {
    return _downloader.allTasks(group: _group);
  }

  @override
  Future<List<TaskRecord>> getRecords() {
    return _downloader.database.allRecords(group: _group);
  }

  @override
  Future<TaskRecord?> getRecord(String taskId) async {
    final record = await _downloader.database.recordForId(taskId);

    return record?.group == _group ? record : null;
  }

  @override
  Future<void> deleteRecord(String taskId) {
    return _downloader.database.deleteRecordWithId(taskId);
  }

  @override
  Future<(List<Task>, List<Task>)> rescheduleMissingTasks() async {
    final result = await _downloader.rescheduleKilledTasks();

    return (
      result.$1.where((task) => task.group == _group).toList(growable: false),
      result.$2.where((task) => task.group == _group).toList(growable: false),
    );
  }
}

DownloadTransferStatus _mapStatus(TaskStatus status) => switch (status) {
  TaskStatus.enqueued => DownloadTransferStatus.enqueued,
  TaskStatus.running => DownloadTransferStatus.running,
  TaskStatus.complete => DownloadTransferStatus.complete,
  TaskStatus.notFound => DownloadTransferStatus.notFound,
  TaskStatus.failed => DownloadTransferStatus.failed,
  TaskStatus.canceled => DownloadTransferStatus.canceled,
  TaskStatus.waitingToRetry => DownloadTransferStatus.waitingToRetry,
  TaskStatus.paused => DownloadTransferStatus.paused,
};

DownloadNotificationPermissionStatus _mapPermissionStatus(
  PermissionStatus status,
) => switch (status) {
  PermissionStatus.undetermined =>
    DownloadNotificationPermissionStatus.undetermined,
  PermissionStatus.denied => DownloadNotificationPermissionStatus.denied,
  PermissionStatus.granted => DownloadNotificationPermissionStatus.granted,
  PermissionStatus.partial => DownloadNotificationPermissionStatus.partial,
  PermissionStatus.requestError =>
    DownloadNotificationPermissionStatus.requestError,
};

DownloadTransferException? _mapException(TaskException? exception) {
  if (exception == null) {
    return null;
  }
  final kind = switch (exception) {
    TaskFileSystemException() => DownloadTransferExceptionKind.fileSystem,
    TaskUrlException() => DownloadTransferExceptionKind.invalidUrl,
    TaskConnectionException() => DownloadTransferExceptionKind.connection,
    TaskResumeException() => DownloadTransferExceptionKind.resume,
    TaskHttpException() => DownloadTransferExceptionKind.httpResponse,
    TaskException() => DownloadTransferExceptionKind.general,
  };

  return DownloadTransferException(
    kind: kind,
    description: exception.description,
    httpResponseStatusCode: exception is TaskHttpException
        ? exception.httpResponseCode
        : null,
  );
}

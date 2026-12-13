import 'package:esketit_music_app/esketit_rest_api/privacy_policy/privacy_policy_media_client.dart';
import 'package:esketit_music_app/use_case/privacy_policy/privacy_policy_consent.dart';
import 'package:esketit_music_app/errors/error_reporter/error_reporter.dart';
import 'package:esketit_music_app/unassigned_layer/downloads/downloads_runtime.dart';

Future<DownloadsRuntime?> createDownloadsRuntime({
  required ErrorReporter errorReporter,
  String? serverIdentifier,
  PrivacyPolicyConsent? consent,
  PrivacyPolicyMediaClient? mediaClient,
}) async => null;

import 'package:esketit_music_app/l10n/app_localizations_build_context_extension.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

Future<void> openPrivacyPolicyLink(
  BuildContext context,
  Uri uri, {
  bool useCurrentBrowserTab = false,
}) async {
  try {
    final opened = await launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
      webOnlyWindowName: useCurrentBrowserTab ? '_self' : null,
    );
    if (opened) return;
  } catch (_) {
    // Surface the same feedback when the platform cannot handle the link.
  }
  if (!context.mounted) return;
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(context.l10n.requestFailedMessage)));
}

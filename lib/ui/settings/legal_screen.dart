import 'package:esketit_music_app/l10n/app_localizations_build_context_extension.dart';
import 'package:esketit_music_app/ui/privacy_policy/privacy_policy_links.dart';
import 'package:esketit_music_app/ui/shared/screen_skeleton.dart';
import 'package:esketit_music_app/use_case/privacy_policy/privacy_policy_consent.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class LegalScreen extends StatelessWidget {
  const LegalScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ScreenSkeleton(
      appBar: AppBar(title: Text(context.l10n.legalTitle)),
      enableBottomPlayer: false,
      body: ListView(
        children: [
          BlocSelector<PrivacyPolicyConsent, PrivacyPolicyState, bool>(
            selector: (state) => state.status == PrivacyPolicyStatus.checking,
            builder: (context, checking) => ListTile(
              leading: const Icon(Icons.privacy_tip_outlined),
              title: Text(context.l10n.privacyPolicyTitle),
              trailing: checking
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.open_in_new),
              onTap: checking ? null : () => _openPolicy(context),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openPolicy(BuildContext context) async {
    final consent = context.read<PrivacyPolicyConsent>();
    final ensureCurrent = consent.captureScope();
    await consent.check();
    if (!context.mounted) return;
    try {
      ensureCurrent();
    } on PrivacyPolicyScopeChanged {
      return;
    }
    final policy = consent.state.policy;
    if (policy != null) {
      await openPrivacyPolicyLink(
        context,
        policy.publicUri,
        useCurrentBrowserTab: true,
      );
    }
  }
}

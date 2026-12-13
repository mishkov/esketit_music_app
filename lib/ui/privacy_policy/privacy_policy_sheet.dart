import 'dart:async';

import 'package:esketit_music_app/l10n/app_localizations_build_context_extension.dart';
import 'package:esketit_music_app/ui/settings/account_deletion_settings.dart';
import 'package:esketit_music_app/use_case/account_deletion/account_deletion_cubit.dart';
import 'package:esketit_music_app/use_case/privacy_policy/privacy_policy_consent.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import 'privacy_policy_links.dart';

enum _PolicyAction { deleteAccount, contact }

class PrivacyPolicySheet extends StatelessWidget {
  const PrivacyPolicySheet({super.key});

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: SafeArea(
        top: false,
        child: FractionallySizedBox(
          heightFactor: 0.8,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
            child: BlocBuilder<PrivacyPolicyConsent, PrivacyPolicyState>(
              builder: _buildContent,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContent(BuildContext context, PrivacyPolicyState state) {
    final consent = context.read<PrivacyPolicyConsent>();
    final policy = state.policy;
    final accountIdentifier = state.accountIdentifier;
    final deletion = context.watch<AccountDeletionCubit>().state;
    final contactEmail = policy?.contactEmail;
    final localizations = context.l10n;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                localizations.privacyPolicyTitle,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            if (accountIdentifier != null || contactEmail != null)
              PopupMenuButton<_PolicyAction>(
                onSelected: (action) =>
                    _onActionSelected(context, state, action),
                itemBuilder: (_) => [
                  if (accountIdentifier != null)
                    PopupMenuItem(
                      value: _PolicyAction.deleteAccount,
                      enabled: !deletion.busy && !state.accepting,
                      child: Text(localizations.deleteAccountButton),
                    ),
                  if (contactEmail != null)
                    PopupMenuItem(
                      value: _PolicyAction.contact,
                      child: Text(localizations.privacyPolicyContact),
                    ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: switch (state.status) {
            PrivacyPolicyStatus.checkFailed => Center(
              child: Text(localizations.privacyPolicyCheckFailed),
            ),
            _ when policy != null => Markdown(
              key: ValueKey(policy.version),
              padding: EdgeInsets.zero,
              data: policy.markdown,
              selectable: true,
              imageBuilder: (uri, title, alternateText) =>
                  Text(alternateText ?? ''),
              onTapLink: (_, destination, _) =>
                  _openMarkdownLink(context, policy.publicUri, destination),
            ),
            _ => const Center(child: CircularProgressIndicator()),
          },
        ),
        const AccountDeletionSettings(showDeleteAction: false),
        if (state.acceptanceFailed)
          Text(
            localizations.privacyPolicyAgreementFailed,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (state.status == PrivacyPolicyStatus.checkFailed)
          FilledButton(
            onPressed: consent.check,
            child: Text(localizations.privacyPolicyRetry),
          ),
        if (policy != null &&
            state.status == PrivacyPolicyStatus.agreementRequired)
          FilledButton(
            onPressed: state.accepting || deletion.busy
                ? null
                : () => consent.agree(policy),
            child: state.accepting
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(localizations.privacyPolicyAgree),
          ),
      ],
    );
  }

  void _onActionSelected(
    BuildContext context,
    PrivacyPolicyState state,
    _PolicyAction action,
  ) {
    switch (action) {
      case _PolicyAction.deleteAccount:
        final accountIdentifier = state.accountIdentifier;
        if (accountIdentifier == null) return;
        final consent = context.read<PrivacyPolicyConsent>();
        unawaited(
          confirmAccountDeletion(
            context,
            accountIdentifier: accountIdentifier,
            isCurrentAccount: () =>
                consent.state.accountIdentifier == accountIdentifier,
          ),
        );
      case _PolicyAction.contact:
        final address = state.policy?.contactEmail;
        if (address != null) {
          unawaited(
            openPrivacyPolicyLink(
              context,
              Uri(scheme: 'mailto', path: address),
            ),
          );
        }
    }
  }

  void _openMarkdownLink(
    BuildContext context,
    Uri policyUri,
    String? destination,
  ) {
    final link = destination == null ? null : Uri.tryParse(destination);
    if (link == null) return;
    final uri = policyUri.resolveUri(link);
    if (const {'https', 'http', 'mailto'}.contains(uri.scheme) &&
        uri.userInfo.isEmpty) {
      unawaited(openPrivacyPolicyLink(context, uri));
    }
  }
}

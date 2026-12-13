import 'package:esketit_music_app/l10n/app_localizations_build_context_extension.dart';
import 'package:esketit_music_app/ui/settings/account_deletion_dialog.dart';
import 'package:esketit_music_app/use_case/account_deletion/account_deletion_cubit.dart';
import 'package:esketit_music_app/use_case/account_deletion/account_deletion_repository.dart';
import 'package:esketit_music_app/use_case/auth/bloc/auth_bloc.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class AccountDeletionSettings extends StatelessWidget {
  const AccountDeletionSettings({this.showDeleteAction = true, super.key});

  final bool showDeleteAction;

  @override
  Widget build(BuildContext context) {
    final user = showDeleteAction
        ? context.select((AuthBloc bloc) => bloc.state.session?.user)
        : null;
    final state = context.watch<AccountDeletionCubit>().state;
    final localizations = context.l10n;
    final status = state.status;
    final error = state.error;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (user != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.person_remove_outlined),
            title: Text(localizations.deleteAccountButton),
            textColor: Theme.of(context).colorScheme.error,
            iconColor: Theme.of(context).colorScheme.error,
            enabled: !state.busy,
            onTap: () => confirmAccountDeletion(
              context,
              accountIdentifier: user.id,
              isCurrentAccount: () =>
                  context.read<AuthBloc>().state.session?.user.id == user.id,
            ),
          ),
        if (state.hasReceipt)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.receipt_long_outlined),
            title: Text(
              status == null
                  ? localizations.accountDeletionStatusLabel
                  : status.completedAt != null
                  ? localizations.accountDeletionComplete
                  : localizations.accountDeletionPending,
            ),
            subtitle: status == null || status.completedAt != null
                ? null
                : Text(
                    localizations.accountDeletionDue(
                      MaterialLocalizations.of(
                        context,
                      ).formatMediumDate(status.dueAt.toLocal()),
                    ),
                  ),
            trailing: IconButton(
              onPressed: state.busy
                  ? null
                  : context.read<AccountDeletionCubit>().refresh,
              tooltip: localizations.accountDeletionRefresh,
              icon: const Icon(Icons.refresh),
            ),
          ),
        if (state.busy) const LinearProgressIndicator(),
        if (error != null)
          Text(switch (error) {
            AccountDeletionError.wrongPassword =>
              localizations.accountDeletionWrongPassword,
            AccountDeletionError.lastAdministrator =>
              localizations.accountDeletionLastAdministrator,
            _ => localizations.accountDeletionUnavailable,
          }, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ],
    );
  }
}

Future<void> confirmAccountDeletion(
  BuildContext context, {
  required int accountIdentifier,
  required bool Function() isCurrentAccount,
}) async {
  final cubit = context.read<AccountDeletionCubit>();
  final password = await showDialog<String>(
    context: context,
    builder: (_) => const AccountDeletionDialog(),
  );
  if (context.mounted && password != null && isCurrentAccount()) {
    await cubit.request(accountIdentifier, password);
  }
}

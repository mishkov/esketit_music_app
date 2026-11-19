import 'package:esketit_music_app/l10n/app_localizations_build_context_extension.dart';
import 'package:esketit_music_app/use_case/settings/server_connection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

typedef ConnectToServer = Future<void> Function(String address);

class ServerConnectionScreen extends StatefulWidget {
  const ServerConnectionScreen({
    required this.connect,
    this.initialAddress,
    this.startupFailed = false,
    super.key,
  });

  final ConnectToServer connect;
  final String? initialAddress;
  final bool startupFailed;

  @override
  State<ServerConnectionScreen> createState() => _ServerConnectionScreenState();
}

class _ServerConnectionScreenState extends State<ServerConnectionScreen> {
  static final _serverRepository = Uri.https(
    'github.com',
    '/mishkov/esketit_music_server',
  );

  final _address = TextEditingController();
  ServerConnectionFailure? _failure;
  bool _connecting = false;

  @override
  void initState() {
    super.initState();
    _address.text = widget.initialAddress ?? '';
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final localizations = context.l10n;
    final error = switch (_failure) {
      ServerConnectionFailure.invalidAddress =>
        localizations.serverInvalidAddress,
      ServerConnectionFailure.unavailable => localizations.serverUnavailable,
      ServerConnectionFailure.savingFailed => localizations.serverSavingFailed,
      null => null,
    };

    return PopScope(
      canPop: !_connecting,
      child: Scaffold(
        appBar: AppBar(title: Text(localizations.connectToServerTitle)),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      widget.startupFailed
                          ? localizations.serverStartupFailed
                          : localizations.connectToServerInstructions,
                    ),
                    const SizedBox(height: 24),
                    TextField(
                      controller: _address,
                      enabled: !_connecting,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.go,
                      autocorrect: false,
                      enableSuggestions: false,
                      onSubmitted: (_) => _connect(),
                      onChanged: _clearFailure,
                      decoration: InputDecoration(
                        labelText: localizations.serverAddressLabel,
                        hintText: localizations.serverAddressHint,
                        errorText: error,
                        errorMaxLines: 3,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _connecting ? null : _connect,
                      child: Text(
                        _connecting
                            ? localizations.serverConnecting
                            : localizations.connectToServerButton,
                      ),
                    ),
                    const SizedBox(height: 28),
                    Text(localizations.serverRepositoryDescription),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _openServerRepository,
                      icon: const Icon(Icons.open_in_new),
                      label: Text(localizations.serverRepositoryButton),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _clearFailure(String _) {
    if (_failure != null) setState(() => _failure = null);
  }

  Future<void> _openServerRepository() async {
    try {
      final opened = await launchUrl(
        _serverRepository,
        mode: LaunchMode.externalApplication,
      );
      if (opened) return;
    } on PlatformException {
      // Show the same message when the platform fails to launch the URL.
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.l10n.serverRepositoryOpenFailed)),
    );
  }

  Future<void> _connect() async {
    if (_connecting) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _connecting = true;
      _failure = null;
    });
    try {
      await widget.connect(_address.text);
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    } on ServerConnectionException catch (error) {
      if (mounted) setState(() => _failure = error.failure);
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }
}

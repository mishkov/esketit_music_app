import 'dart:async';

import 'package:esketit_music_app/l10n/app_localizations.dart';
import 'package:esketit_music_app/l10n/app_localizations_build_context_extension.dart';
import 'package:esketit_music_app/ui/settings/server_connection_screen.dart';
import 'package:esketit_music_app/ui/theme/album_cover_color_scheme_seed_builder.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

typedef ConnectedApp = ({
  Widget content,
  VoidCallback stopRequests,
  Future<void> Function() close,
});

class ConnectedServer {
  const ConnectedServer({required this.apiUri, required this.connect});

  final Uri apiUri;
  final ConnectToServer connect;

  Uri get webUri => apiUri.resolve('..');

  Uri shareUri(String routePath) =>
      webUri.resolve(routePath.replaceFirst(RegExp('^/'), ''));
}

class IosServerApp extends StatefulWidget {
  const IosServerApp({
    required this.initialServer,
    required this.previewServerAddress,
    required this.selectServer,
    required this.openApp,
    required this.locale,
    required this.themeMode,
    required this.reportStartupError,
    super.key,
  });

  final Uri? initialServer;
  final String previewServerAddress;
  final Future<Uri> Function(String, Uri?) selectServer;
  final Future<ConnectedApp> Function(Uri) openApp;
  final Locale? locale;
  final ThemeMode themeMode;
  final Future<void> Function(Object, StackTrace) reportStartupError;

  @override
  State<IosServerApp> createState() => _IosServerAppState();
}

class _IosServerAppState extends State<IosServerApp> {
  ConnectedApp? _app;
  Uri? _server;
  bool _opening = false;
  bool _startupFailed = false;

  @override
  void initState() {
    super.initState();
    final initialServer = widget.initialServer;
    if (initialServer != null) unawaited(_open(initialServer));
  }

  Future<void> _connect(String address) async {
    final server = await widget.selectServer(address, _server);
    if (mounted && (server != _server || _app == null)) await _open(server);
  }

  Future<void> _open(Uri server) async {
    final previousApp = _app;
    previousApp?.stopRequests();
    setState(() {
      _app = null;
      _opening = true;
      _startupFailed = false;
      _server = server;
    });

    try {
      if (previousApp != null) {
        await WidgetsBinding.instance.endOfFrame;
        await previousApp.close();
      }
      final app = await widget.openApp(server);
      if (!mounted) {
        await app.close();

        return;
      }
      setState(() => _app = app);
    } catch (error, stackTrace) {
      if (mounted) setState(() => _startupFailed = true);
      await widget.reportStartupError(error, stackTrace);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = _app;
    if (app != null) {
      return RepositoryProvider<ConnectedServer>.value(
        value: ConnectedServer(apiUri: _server!, connect: _connect),
        child: app.content,
      );
    }

    return MaterialApp(
      locale: widget.locale,
      onGenerateTitle: (context) => context.l10n.appTitle,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData(
        colorSchemeSeed: AlbumCoverColorSchemeSeedBuilder.fallbackSeedColor,
      ),
      darkTheme: ThemeData(
        colorSchemeSeed: AlbumCoverColorSchemeSeedBuilder.fallbackSeedColor,
        brightness: Brightness.dark,
      ),
      themeMode: widget.themeMode,
      home: _opening
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : ServerConnectionScreen(
              connect: _connect,
              previewServerAddress: widget.previewServerAddress,
              initialAddress: _startupFailed ? _server?.toString() : null,
              startupFailed: _startupFailed,
            ),
    );
  }
}

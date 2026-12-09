import 'package:esketit_music_app/l10n/app_localizations.dart';
import 'package:esketit_music_app/ui/settings/server_connection_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('preview connects to its configured server address', (
    tester,
  ) async {
    const previewAddress = 'https://preview.example.com';
    const manualAddress = 'https://my-server.example.com';
    final selectedAddresses = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ServerConnectionScreen(
          connect: (address) async => selectedAddresses.add(address),
          previewServerAddress: previewAddress,
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), manualAddress);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Preview mode'));
    await tester.pump();

    expect(selectedAddresses, [previewAddress]);
    expect(find.text(manualAddress), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
    await tester.pump();

    expect(selectedAddresses, [previewAddress, manualAddress]);
  });

  testWidgets('preview is disabled when its server address is unset', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ServerConnectionScreen(
          connect: (_) async => fail('Preview must be disabled'),
          previewServerAddress: '',
        ),
      ),
    );

    final button = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Preview mode'),
    );
    expect(button.onPressed, isNull);
  });
}

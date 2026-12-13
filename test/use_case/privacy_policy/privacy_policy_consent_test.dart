import 'dart:async';

import 'package:esketit_music_app/use_case/privacy_policy/privacy_policy.dart';
import 'package:esketit_music_app/use_case/privacy_policy/privacy_policy_consent.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'startup deduplicates checks and keeps ordered work queued after failure',
    () async {
      final fixture = _ConsentFixture();
      addTearDown(fixture.consent.close);
      final firstCheck = Completer<PrivacyPolicy>();
      fixture.fetch = (_) => firstCheck.future;
      final sent = <String>[];
      Future<String> enqueue(String label) =>
          fixture.consent.run((access) async {
            sent.add('$label:${access.version}');

            return label;
          }, requiresAcceptance: (_) => false);
      final first = enqueue('first');
      final second = enqueue('second');
      final check = fixture.consent.check();
      expect(fixture.consent.check(), same(check));
      await Future<void>.delayed(Duration.zero);
      expect(fixture.checks, 1);
      expect(sent, isEmpty);

      firstCheck.completeError(StateError('offline'));
      await check;
      expect(fixture.consent.state.status, PrivacyPolicyStatus.checkFailed);
      expect(sent, isEmpty);

      fixture.fetch = (_) async => _policy();
      await fixture.consent.check();
      expect(
        fixture.consent.state.status,
        PrivacyPolicyStatus.agreementRequired,
      );
      await fixture.consent.agree(fixture.consent.state.policy!);
      expect(await Future.wait([first, second]), ['first', 'second']);
      expect(sent, ['first:1', 'second:1']);
      expect(fixture.guestVersion, 1);
    },
  );

  test(
    'the timer checks every 24 active hours and resume checks elapsed time',
    () async {
      final clock = _TestClock();
      await runZoned(
        () async {
          final fixture = _ConsentFixture(now: () => clock.now)
            ..guestVersion = 1;
          final consent = fixture.consent;
          try {
            consent.setActive(true);
            await consent.check();
            expect(fixture.checks, 1);
            clock.advance(const Duration(hours: 23, minutes: 59));
            expect(fixture.checks, 1);
            clock.advance(const Duration(minutes: 1));
            expect(consent.state.status, PrivacyPolicyStatus.checking);
            await consent.check();
            expect(fixture.checks, 2);

            consent.setActive(false);
            clock.advance(const Duration(hours: 23));
            consent.setActive(true);
            expect(fixture.checks, 2);
            consent.setActive(false);
            clock.advance(const Duration(hours: 2));
            expect(fixture.checks, 2);
            consent.setActive(true);
            expect(consent.state.status, PrivacyPolicyStatus.checking);
            await consent.check();
            expect(fixture.checks, 3);

            clock.advance(const Duration(hours: 24));
            expect(consent.state.status, PrivacyPolicyStatus.checking);
            await consent.check();
            expect(fixture.checks, 4);
          } finally {
            await consent.close();
          }
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (_, _, _, delay, callback) =>
              clock.schedule(delay, callback),
        ),
      );
    },
  );

  test(
    'concurrent 428 responses join one recheck and replay in request order',
    () async {
      final fixture = _ConsentFixture()..guestVersion = 1;
      addTearDown(fixture.consent.close);
      await fixture.consent.check();
      final responses = [Completer<bool>(), Completer<bool>()];
      final attempts = <(int, int)>[];
      Future<bool> request(int index) => fixture.consent.run((access) async {
        attempts.add((index, access.version));
        if (access.version == 1) return responses[index].future;

        return false;
      }, requiresAcceptance: (rejected) => rejected);

      final first = request(0);
      final second = request(1);
      final updatedPolicy = Completer<PrivacyPolicy>();
      fixture.fetch = (_) => updatedPolicy.future;
      responses[1].complete(true);
      await Future<void>.delayed(Duration.zero);
      final third = fixture.consent.run((access) async {
        attempts.add((2, access.version));

        return false;
      }, requiresAcceptance: (rejected) => rejected);
      responses.first.complete(true);
      await Future<void>.delayed(Duration.zero);
      expect(fixture.checks, 2);
      expect(attempts, [(0, 1), (1, 1)]);
      updatedPolicy.complete(_policy(version: 2));
      await fixture.consent.check();
      await fixture.consent.agree(fixture.consent.state.policy!);
      expect(await Future.wait([first, second, third]), [false, false, false]);
      expect(attempts, [(0, 1), (1, 1), (0, 2), (1, 2), (2, 2)]);
    },
  );

  test(
    'a second 428 rechecks policy and finishes the bounded replay',
    () async {
      final fixture = _ConsentFixture()..guestVersion = 1;
      addTearDown(fixture.consent.close);
      await fixture.consent.check();
      fixture.fetch = (_) async => _policy(version: 2);
      var attempts = 0;
      final request = fixture.consent.run((_) async {
        attempts++;

        return true;
      }, requiresAcceptance: (rejected) => rejected);
      await Future<void>.delayed(Duration.zero);
      fixture.fetch = (_) async => _policy(version: 3);
      await fixture.consent.agree(fixture.consent.state.policy!);
      expect(await request, isTrue);
      await fixture.consent.check();
      expect(fixture.consent.state.policy?.version, 3);
      expect(attempts, 2);
    },
  );

  test('account and server changes cancel queued and in-flight work', () async {
    final fixture = _ConsentFixture()..guestVersion = 1;
    addTearDown(fixture.consent.close);
    await fixture.consent.check();
    final response = Completer<String>();
    final sent = fixture.consent.run(
      (_) => response.future,
      requiresAcceptance: (_) => false,
    );
    final sentCancelled = expectLater(
      sent,
      throwsA(isA<PrivacyPolicyScopeChanged>()),
    );
    fixture.fetch = (_) async => _policy(version: 2);
    await fixture.consent.check();
    final queued = fixture.consent.run(
      (_) async => fail('The guest request must not execute for an account'),
      requiresAcceptance: (_) => false,
    );
    final queuedCancelled = expectLater(
      queued,
      throwsA(isA<PrivacyPolicyScopeChanged>()),
    );
    fixture.accountIdentifier = 9;
    fixture.consent.accountChanged(9);
    await Future.wait([sentCancelled, queuedCancelled]);
    response.complete('old response');
    await fixture.consent.check();
    expect(fixture.consent.state.accountIdentifier, 9);
    final secondServer = _ConsentFixture();
    addTearDown(secondServer.consent.close);
    await secondServer.consent.check();
    expect(
      secondServer.consent.state.status,
      PrivacyPolicyStatus.agreementRequired,
    );
    final otherAccount = fixture.consent.run(
      (_) async => fail('The old server request must be cancelled'),
      requiresAcceptance: (_) => false,
    );
    final serverCancelled = expectLater(
      otherAccount,
      throwsA(isA<PrivacyPolicyScopeChanged>()),
    );
    fixture.consent.stop();
    await serverCancelled;
    await secondServer.consent.agree(secondServer.consent.state.policy!);
    expect(secondServer.guestVersion, 1);
    expect(fixture.guestVersion, 1);
  });

  test(
    'a version change requires agreement to the freshly displayed text',
    () async {
      final fixture = _ConsentFixture()..accountIdentifier = 9;
      addTearDown(fixture.consent.close);
      fixture.accept = (account, version) async {
        expect(account, 9);
        if (version == 1) {
          fixture.fetch = (_) async => _policy(version: 2);

          return PrivacyPolicyAcceptance.policyChanged;
        }

        return PrivacyPolicyAcceptance.accepted;
      };

      await fixture.consent.check();
      final oldPolicy = fixture.consent.state.policy!;
      final request = fixture.consent.run(
        (access) async => access.version,
        requiresAcceptance: (_) => false,
      );
      await fixture.consent.agree(oldPolicy);
      expect(
        fixture.consent.state.status,
        PrivacyPolicyStatus.agreementRequired,
      );
      expect(fixture.consent.state.policy?.version, 2);
      await fixture.consent.agree(oldPolicy);
      expect(fixture.acceptedVersions, [1]);
      await fixture.consent.agree(fixture.consent.state.policy!);
      expect(await request, 2);
      expect(fixture.acceptedVersions, [1, 2]);
      expect(fixture.guestVersion, isNull);
    },
  );
}

PrivacyPolicy _policy({int version = 1}) => PrivacyPolicy(
  version: version,
  markdown: 'Version $version',
  effectiveAt: DateTime.utc(2026),
  publicUri: Uri.parse('https://music.example.test/privacy-policy/$version'),
  acceptedAt: null,
);

final class _ConsentFixture {
  _ConsentFixture({this.now});

  final DateTime Function()? now;

  PrivacyPolicyConsent get consent => _consent ??= PrivacyPolicyConsent(
    resolveAccount: () async => accountIdentifier,
    fetchPolicy: (account) {
      checks++;

      return fetch(account);
    },
    acceptPolicy: (account, version) {
      acceptedVersions.add(version);

      return accept(account, version);
    },
    readGuestVersion: () async => guestVersion,
    saveGuestVersion: (version) async => guestVersion = version,
    recordBreadcrumb: (_) {},
    now: now,
  );

  PrivacyPolicyConsent? _consent;
  int? accountIdentifier;
  int? guestVersion;
  int checks = 0;
  final acceptedVersions = <int>[];
  Future<PrivacyPolicy> Function(int?) fetch = (_) async => _policy();
  Future<PrivacyPolicyAcceptance> Function(int, int) accept = (_, _) async =>
      PrivacyPolicyAcceptance.accepted;
}

final class _TestClock {
  DateTime now = DateTime.utc(2026);
  final _timers = <_TestTimer>[];

  Timer schedule(Duration delay, void Function() callback) {
    final timer = _TestTimer(now.add(delay), callback);
    _timers.add(timer);

    return timer;
  }

  void advance(Duration elapsed) {
    now = now.add(elapsed);
    for (final timer in _timers.toList()) {
      if (timer.isActive && !timer.due.isAfter(now)) timer.fire();
    }
  }
}

final class _TestTimer implements Timer {
  _TestTimer(this.due, this.callback);

  final DateTime due;
  final void Function() callback;
  @override
  bool isActive = true;
  @override
  int tick = 0;

  @override
  void cancel() => isActive = false;

  void fire() {
    cancel();
    tick++;
    callback();
  }
}

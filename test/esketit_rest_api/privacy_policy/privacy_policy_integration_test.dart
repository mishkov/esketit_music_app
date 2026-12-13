import 'dart:async';
import 'dart:convert';

import 'package:esketit_music_app/esketit_rest_api/account_deletion/esketit_rest_api_account_deletion_repository.dart';
import 'package:esketit_music_app/esketit_rest_api/auth/authenticated_http_client_proxy.dart';
import 'package:esketit_music_app/esketit_rest_api/auth/esketit_rest_api_auth_repository.dart';
import 'package:esketit_music_app/esketit_rest_api/esketit_server_connection_check.dart';
import 'package:esketit_music_app/esketit_rest_api/privacy_policy/esketit_rest_api_privacy_policy_repository.dart';
import 'package:esketit_music_app/esketit_rest_api/privacy_policy/privacy_policy_http_client.dart';
import 'package:esketit_music_app/esketit_rest_api/privacy_policy/privacy_policy_media_client.dart';
import 'package:esketit_music_app/unassigned_layer/http_package_http_client.dart';
import 'package:esketit_music_app/unassigned_layer/native_playback_media_proxy.dart';
import 'package:esketit_music_app/use_case/account_deletion/account_deletion_cubit.dart';
import 'package:esketit_music_app/use_case/account_deletion/account_deletion_repository.dart';
import 'package:esketit_music_app/use_case/auth/auth_repository.dart';
import 'package:esketit_music_app/use_case/privacy_policy/privacy_policy_consent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/auth_test_support.dart';

void main() {
  test(
    'a migrated server is selectable and legal URL resolves against its origin',
    () async {
      final fixture = _Fixture((request) async {
        expect(request.url.path, '/server/api/privacy-policy');

        return _policy();
      }, baseUri: Uri.parse('https://music.example.test/server/api/'));
      addTearDown(fixture.close);

      await verifyEsketitServer(fixture.raw, fixture.raw.baseUri);
      await fixture.consent.check();
      final policy = fixture.consent.state.policy!;
      expect(policy.contactEmail, isNull);
      expect(
        policy.publicUri,
        Uri.parse('https://music.example.test/privacy-policy/1'),
      );
      expect(policy.markdown, '## A policy');
      expect(policy.effectiveAt, DateTime.utc(2026, 12, 1));
    },
  );

  test(
    'first registration waits for guest consent and verifies the new account',
    () async {
      final paths = <String>[];
      final fixture = _Fixture((request) async {
        final path = request.url.path;
        paths.add(path);
        switch (path) {
          case '/api/privacy-policy':
            final signedIn = request.headers['authorization'] != null;

            return _policy(accepted: signedIn);
          case '/api/auth/register':
            expect(
              request.headers[privacyPolicyVersionHeader.toLowerCase()],
              '1',
            );
            expect(request.headers['authorization'], isNull);

            return _json(201, testAuthResponse());
          default:
            fail('Unexpected registration request: $path');
        }
      });
      addTearDown(fixture.close);

      final registration = fixture.auth.signUp(
        email: 'listener@example.test',
        password: 'example',
      );
      await fixture.consent.check();
      expect(paths, ['/api/privacy-policy']);
      await fixture.consent.agree(fixture.consent.state.policy!);
      expect((await registration).user.id, 1);
      await fixture.consent.check();
      expect(fixture.consent.state.accountIdentifier, 1);
      expect(fixture.consent.state.status, PrivacyPolicyStatus.ready);
      expect(paths, [
        '/api/privacy-policy',
        '/api/auth/register',
        '/api/privacy-policy',
      ]);
    },
  );

  test(
    'policy check recovers an expired session and handles 409 before agreement',
    () async {
      final paths = <String>[];
      var version = 1;
      var accepted = false;
      final fixture = _Fixture((request) async {
        final path = request.url.path;
        paths.add(path);
        final authorization = request.headers['authorization'];
        switch (path) {
          case '/api/auth/refresh':
            expect(
              request.headers[privacyPolicyVersionHeader.toLowerCase()],
              isNull,
            );
            expect(jsonDecode(request.body), {
              'refreshToken': 'secret-old-refresh',
            });

            return _json(200, testAuthResponse());
          case '/api/privacy-policy':
            if (authorization == 'Bearer secret-old-access') {
              return http.Response('', 401);
            }
            expect(authorization, 'Bearer secret-new-access');

            return _policy(version: version, accepted: accepted);
          case '/api/privacy-policy/acceptance':
            expect(authorization, 'Bearer secret-new-access');
            expect(jsonDecode(request.body), {'version': version});
            if (version == 1) {
              version = 2;

              return _json(409, {
                'code': 'privacy_policy_version_changed',
                'policyVersion': 2,
              });
            }
            accepted = true;

            return http.Response('', 204);
          case '/api/auth/me':
            expect(authorization, 'Bearer secret-new-access');
            expect(accepted, isTrue);

            return _json(200, testUserResponse());
          default:
            fail('Unexpected request: $path');
        }
      }, storage: MemoryAuthSessionStorage(testAuthSession()));
      addTearDown(fixture.close);

      final restoration = fixture.auth.restoreSession();
      await fixture.consent.check();
      expect(paths, [
        '/api/privacy-policy',
        '/api/auth/refresh',
        '/api/privacy-policy',
      ]);
      await fixture.consent.agree(fixture.consent.state.policy!);
      expect(fixture.consent.state.policy?.version, 2);
      expect(paths, isNot(contains('/api/auth/me')));
      await fixture.consent.agree(fixture.consent.state.policy!);
      expect((await restoration)?.accessToken, 'secret-new-access');
      expect(fixture.guestVersion, isNull);
      expect(paths.last, '/api/auth/me');
    },
  );

  test('guest range requests share 428 replay with catalog requests', () async {
    var version = 1;
    final songRequests = <(String?, String?)>[];
    final catalogRequests = <String?>[];
    final fixture = _Fixture((request) async {
      final header = request.headers[privacyPolicyVersionHeader.toLowerCase()];
      if (request.url.host != 'music.example.test') {
        expect(header, isNull);
        expect(request.headers['authorization'], isNull);

        return http.Response('external', 200);
      }
      switch (request.url.path) {
        case '/api/privacy-policy':
          return _policy(version: version);
        case '/api/songs/track.mp3':
          songRequests.add((header, request.headers['range']));
          if (header != '$version') {
            return _json(428, {
              'code': 'privacy_policy_acceptance_required',
              'policyVersion': version,
            });
          }

          return http.Response(
            'song',
            206,
            headers: {
              'Content-Range': 'bytes 4-7/8',
              'Content-Type': 'audio/mpeg',
            },
          );
        case '/api/albums':
          catalogRequests.add(header);

          return _json(200, {'items': []});
        default:
          fail('Unexpected media request: ${request.url.path}');
      }
    })..guestVersion = 1;
    addTearDown(fixture.close);

    await fixture.consent.check();
    version = 2;
    final agreementRequired = fixture.consent.stream.firstWhere(
      (state) => state.status == PrivacyPolicyStatus.agreementRequired,
    );
    final media = fixture.media.open(
      Uri.parse('/api/songs/track.mp3'),
      range: 'bytes=4-7',
    );
    final pending = await agreementRequired;
    final catalog = fixture.ordinary.get('/albums');
    expect(catalogRequests, isEmpty);
    await fixture.consent.agree(pending.policy!);
    final response = await media;
    expect(response.statusCode, 206);
    expect(response.headers['content-range'], 'bytes 4-7/8');
    expect(await utf8.decoder.bind(response.stream).join(), 'song');
    await catalog;
    expect(songRequests, [('1', 'bytes=4-7'), ('2', 'bytes=4-7')]);
    expect(catalogRequests, ['2']);
    await fixture.media.load(Uri.parse('https://cdn.example.test/artwork'));
  });

  test(
    'native playback forwards range requests and rejects stale source URLs',
    () async {
      final fixture = _Fixture((request) async {
        if (request.url.path == '/api/privacy-policy') return _policy();
        expect(request.url.path, '/api/songs/track.mp3');
        expect(request.headers[privacyPolicyVersionHeader.toLowerCase()], '1');
        expect(request.headers['range'], 'bytes=4-7');

        return http.Response(
          'song',
          206,
          headers: {
            'Content-Range': 'bytes 4-7/8',
            'Content-Type': 'audio/mpeg',
          },
        );
      })..guestVersion = 1;
      addTearDown(fixture.close);
      await fixture.consent.check();
      final proxy = await NativePlaybackMediaProxy.start(fixture.media);
      addTearDown(proxy.close);
      final source = proxy.register(
        Uri.parse('https://music.example.test/api/songs/track.mp3'),
      );
      final response = await http.get(source, headers: {'Range': 'bytes=4-7'});
      expect(response.statusCode, 206);
      expect(response.headers['content-range'], 'bytes 4-7/8');
      expect(response.body, 'song');

      fixture.consent.stop();
      expect((await http.get(source)).statusCode, 410);
    },
  );

  test(
    'a signed-in media request uses the session and no guest header',
    () async {
      final fixture = _Fixture((request) async {
        expect(request.headers['authorization'], 'Bearer secret-old-access');
        expect(
          request.headers[privacyPolicyVersionHeader.toLowerCase()],
          isNull,
        );
        if (request.url.path == '/api/privacy-policy') {
          return _policy(accepted: true);
        }

        return http.Response(
          'image',
          200,
          headers: {'Content-Type': 'image/png'},
        );
      }, storage: MemoryAuthSessionStorage(testAuthSession()));
      addTearDown(fixture.close);

      final image = await fixture.media.load(
        Uri.parse('/api/album-covers/cover.png'),
      );
      expect(image.contentType, 'image/png');
      expect(utf8.decode(image.bytes), 'image');
    },
  );

  test(
    'password checks and deletion receipt recovery work while consent is pending',
    () async {
      String? acceptedReceipt;
      var receiptLookups = 0;
      final storage = MemoryAuthSessionStorage(testAuthSession());
      final fixture = _Fixture((request) async {
        switch (request.url.path) {
          case '/api/privacy-policy':
            return _policy();
          case '/api/auth/account-deletion':
            expect(
              request.headers['authorization'],
              'Bearer secret-old-access',
            );
            final body = jsonDecode(request.body) as Map<String, Object?>;
            if (body['password'] != 'correct') return http.Response('', 403);
            acceptedReceipt = body['receipt'] as String;
            throw http.ClientException('Connection lost after request');
          case '/api/auth/account-deletion/status':
            expect(request.headers['authorization'], isNull);
            expect(jsonDecode(request.body), {'receipt': acceptedReceipt});
            receiptLookups++;

            return _json(202, {
              'requestedAt': '2026-12-01T00:00:00Z',
              'dueAt': '2026-12-08T00:00:00Z',
            });
          default:
            fail('Unexpected request during deletion: ${request.url.path}');
        }
      }, storage: storage);
      addTearDown(fixture.close);

      String? savedReceipt;
      final deletion = AccountDeletionCubit(
        repository: EsketitRestApiAccountDeletionRepository(
          authenticated: AuthenticatedHttpClientProxy(
            httpClient: fixture.raw,
            sessionRefresher: fixture.auth,
            throwOnForbidden: false,
          ),
          unauthenticated: fixture.raw,
        ),
        readReceipt: () async => savedReceipt,
        writeReceipt: (receipt) async => savedReceipt = receipt,
        onAccepted: fixture.auth.clearDeletedAccount,
      );
      addTearDown(deletion.close);

      await fixture.consent.check();
      final queued = expectLater(
        fixture.ordinary.get(
          '/albums',
          headers: {'Authorization': 'Bearer secret-old-access'},
        ),
        throwsA(isA<PrivacyPolicyScopeChanged>()),
      );
      await deletion.request(1, 'wrong');
      expect(deletion.state.error, AccountDeletionError.wrongPassword);
      expect(fixture.consent.state.accountIdentifier, 1);
      await deletion.request(1, 'correct');
      await queued;
      await fixture.consent.check();

      expect(storage.session, isNull);
      expect(fixture.consent.state.accountIdentifier, isNull);
      expect(
        fixture.consent.state.status,
        PrivacyPolicyStatus.agreementRequired,
      );
      expect(deletion.state.hasReceipt, isTrue);
      await deletion.refresh();
      expect(receiptLookups, 2);
    },
  );
}

http.Response _json(int status, Object body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'Content-Type': 'application/json; charset=utf-8'},
);

http.Response _policy({int version = 1, bool accepted = false}) => _json(200, {
  'version': version,
  'markdown': '## A policy',
  'effectiveAt': '2026-12-01T00:00:00Z',
  'publicUrl': 'privacy-policy/$version',
  'acceptedAt': accepted ? '2026-12-01T00:01:00Z' : null,
});

final class _Fixture {
  factory _Fixture(
    Future<http.Response> Function(http.Request) handler, {
    Uri? baseUri,
    MemoryAuthSessionStorage? storage,
  }) {
    final raw = HttpPackageHttpClient(
      baseUri: baseUri ?? Uri.parse('https://music.example.test/api/'),
      client: MockClient(handler),
    );
    final sessions = DelegatingAuthSessionRefresher();
    final policies = EsketitRestApiPrivacyPolicyRepository(
      client: raw,
      sessions: sessions,
      baseUri: raw.baseUri,
    );
    final guestConsent = _GuestConsent();
    final consent = PrivacyPolicyConsent(
      resolveAccount: () async => (await sessions.refreshSession())?.user.id,
      fetchPolicy: policies.fetch,
      acceptPolicy: policies.accept,
      readGuestVersion: () async => guestConsent.version,
      saveGuestVersion: (version) async => guestConsent.version = version,
      recordBreadcrumb: (_) {},
    );
    final ordinary = PrivacyPolicyHttpClient(
      client: raw,
      consent: consent,
      sessions: sessions,
    );
    final auth = EsketitRestApiAuthRepository(
      unauthenticatedHttpClient: raw,
      authenticatedHttpClient: AuthenticatedHttpClientProxy(
        httpClient: ordinary,
        sessionRefresher: sessions,
      ),
      registrationHttpClient: ordinary,
      sessionStorage: storage ?? MemoryAuthSessionStorage(null),
      errorReporter: RecordingAuthErrorReporter(),
    );
    sessions.setDelegate(auth);
    final accountChanges = auth.accountChanges.listen(consent.accountChanged);
    final media = PrivacyPolicyMediaClient(
      baseUri: raw.baseUri,
      get: raw.open,
      sessions: sessions,
      consent: consent,
    );

    return _Fixture._(
      raw,
      consent,
      ordinary,
      auth,
      media,
      accountChanges,
      guestConsent,
    );
  }

  _Fixture._(
    this.raw,
    this.consent,
    this.ordinary,
    this.auth,
    this.media,
    this._accountChanges,
    this._guestConsent,
  );

  final HttpPackageHttpClient raw;
  final PrivacyPolicyConsent consent;
  final PrivacyPolicyHttpClient ordinary;
  final EsketitRestApiAuthRepository auth;
  final PrivacyPolicyMediaClient media;
  final StreamSubscription<int?> _accountChanges;
  final _GuestConsent _guestConsent;

  int? get guestVersion => _guestConsent.version;
  set guestVersion(int? version) => _guestConsent.version = version;

  Future<void> close() async {
    await _accountChanges.cancel();
    await consent.close();
    await auth.close();
    raw.close();
  }
}

final class _GuestConsent {
  int? version;
}

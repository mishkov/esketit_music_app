import 'http_client.dart';
import 'privacy_policy/esketit_rest_api_privacy_policy_repository.dart';

Future<void> verifyEsketitServer(HttpClient httpClient, Uri server) async {
  final response = await httpClient.get('/privacy-policy');
  final body = response.response;
  if (response.statusCode == 503 &&
      body is String &&
      body.trim() == 'no active privacy policy is available') {
    // The consent gate handles retry when a verified server has no policy.
    return;
  }
  if (response.statusCode != 200) {
    throw const FormatException('Unexpected privacy policy status');
  }
  parsePrivacyPolicy(body, baseUri: server);
}

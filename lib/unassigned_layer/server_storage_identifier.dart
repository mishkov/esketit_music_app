import 'package:esketit_music_app/unassigned_layer/base_uri_configuration.dart';
import 'package:uuid/uuid.dart';

String? serverStorageIdentifier(Uri serverUri) {
  // Earlier production iOS builds kept all data for this server unprefixed.
  if (serverUri.toString() == BaseUriConfiguration.defaultBaseUrl) {
    return null;
  }

  return const Uuid().v5(Namespace.url.value, serverUri.toString());
}

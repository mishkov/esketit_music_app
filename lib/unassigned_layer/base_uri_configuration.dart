final class BaseUriConfiguration {
  static const String baseUrlEnvironmentKey = 'BASE_URL';
  static const String defaultBaseUrl = 'https://esketitmusic.online/api/';
  static const String previewServerAddress = String.fromEnvironment(
    'PREVIEW_SERVER_URL',
  );

  const BaseUriConfiguration._();

  static const hasEnvironmentOverride = bool.hasEnvironment(
    baseUrlEnvironmentKey,
  );

  static Uri fromEnvironment() => parse(
    const String.fromEnvironment(
      baseUrlEnvironmentKey,
      defaultValue: defaultBaseUrl,
    ),
  );

  static Uri parseServerAddress(String input) {
    final address = input.trim();
    final uri = Uri.tryParse(
      address.contains('://') ? address : 'https://$address',
    );
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.port < 1 ||
        uri.port > 65535 ||
        RegExp(r'[\s\\]').hasMatch(address)) {
      throw const FormatException('Expected an HTTPS server address');
    }

    return _withApiSuffix(uri.normalizePath());
  }

  static Uri parse(String configuredBaseUrl) {
    final uri = Uri.parse(configuredBaseUrl);
    final isAbsoluteHttpUri =
        (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty;
    final isRootRelativeUri =
        !uri.hasScheme &&
        uri.host.isEmpty &&
        uri.path.startsWith('/') &&
        !uri.hasQuery &&
        !uri.hasFragment;

    if (!isAbsoluteHttpUri && !isRootRelativeUri) {
      throw FormatException(
        'BASE_URL must be an absolute http(s) URL or root-relative path: '
        '$configuredBaseUrl',
      );
    }

    return _withApiSuffix(uri);
  }

  static Uri _withApiSuffix(Uri uri) {
    final path = uri.path;
    final directoryPath = path.endsWith('/') ? path : '$path/';
    final apiPath = directoryPath.endsWith('/api/')
        ? directoryPath
        : '${directoryPath}api/';

    return uri.replace(path: apiPath);
  }
}

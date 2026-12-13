final class StreamedHttpResponse {
  const StreamedHttpResponse({
    required this.statusCode,
    required this.headers,
    required this.stream,
  });

  final int statusCode;
  final Map<String, String> headers;
  final Stream<List<int>> stream;

  StreamedHttpResponse withStream(Stream<List<int>> replacement) =>
      StreamedHttpResponse(
        statusCode: statusCode,
        headers: headers,
        stream: replacement,
      );
}

typedef StreamedHttpGet =
    Future<StreamedHttpResponse> Function(
      Uri uri, {
      required Map<String, String> headers,
      required bool followRedirects,
      required bool head,
    });

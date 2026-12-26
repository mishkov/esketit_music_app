List<String> parseTrackGenres(Object? value) {
  if (value is! List) {
    return const [];
  }

  return List.unmodifiable(
    value
        .whereType<Map<String, dynamic>>()
        .map((genre) => genre['label'])
        .whereType<String>()
        .map((label) => label.trim().replaceAll('---', ' / '))
        .where((label) => label.isNotEmpty),
  );
}

DateTime? parseLocalDateTime(Object? raw) {
  if (raw == null) return null;
  if (raw is DateTime) {
    return raw.isUtc ? raw.toLocal() : raw;
  }

  final text = raw.toString().trim();
  if (text.isEmpty) return null;

  final parsed = DateTime.tryParse(text);
  if (parsed == null) return null;
  return parsed.isUtc ? parsed.toLocal() : parsed;
}

DateTime toLocalWallClock(DateTime value) {
  return value.isUtc ? value.toLocal() : value;
}

// Idempotence (spec §6.3): names containing normalize, sanitize, canonical,
// trim, dedupe or sort, when the shape allows applying it twice.

/// Lower-cases and trims an email address.
String normalizeEmail(String email) => email.trim().toLowerCase();

/// Drops repeated numbers, keeping the first of each.
List<int> dedupe(List<int> numbers) => numbers.toSet().toList();

/// A sorted copy.
List<T> sortedCopy<T>(List<T> items, int Function(T, T) compare) =>
    [...items]..sort(compare);

/// The name says sort, but the shape doesn't fit: an int from a string.
int sortKey(String name) => name.length;

/// A tag that can be put in canonical form.
class Tag {
  const Tag(this.value);

  final String value;

  /// The canonical form of this tag.
  Tag canonical() => Tag(value.trim().toLowerCase());
}

/// A playlist that sorts itself in place.
class Playlist {
  final List<String> songs = [];

  /// Sorts [songs] in place.
  void sortSongs() => songs.sort();
}

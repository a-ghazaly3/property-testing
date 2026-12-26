/// The failure database on platforms without files, such as the web: it
/// holds nothing (spec §3.7). `database_io.dart` replaces it on the VM,
/// through a conditional import.
library;

/// The reproduce strings saved under [key], oldest first.
List<String> loadFailures(String key, String? dir) => const [];

/// Saves [reproduce] under [key].
void saveFailure(String key, String? dir, String reproduce) {}

/// Removes [reproduce] from [key].
void removeFailure(String key, String? dir, String reproduce) {}

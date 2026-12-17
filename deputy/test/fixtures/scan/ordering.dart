// Ordering (spec §6.3): implements Comparable, or has compareTo. A
// comparator function `(T, T) → int` named compare… counts too.

/// A version number.
class Version implements Comparable<Version> {
  const Version(this.major, this.minor);

  final int major;
  final int minor;

  @override
  int compareTo(Version other) =>
      major != other.major ? major - other.major : minor - other.minor;
}

/// Has compareTo without implementing Comparable.
class Priority {
  const Priority(this.level);

  final int level;

  int compareTo(Priority other) => level - other.level;
}

/// Orders strings by length.
int compareByLength(String a, String b) => a.length - b.length;

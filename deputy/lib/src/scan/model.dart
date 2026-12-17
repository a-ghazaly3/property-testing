/// What `deputy scan` finds: declarations and the candidate properties for
/// them (spec §6.3). The JSON form is `deputy.scan/1`, described by
/// `doc/schema/scan-1.schema.json`.
library;

/// What kind of declaration scan found.
enum DeclarationKind {
  function('function'),
  class_('class'),
  enum_('enum'),
  method('method'),
  getter('getter'),
  operator('operator'),

  /// A named constructor. Listed only when a pattern uses it, e.g.
  /// `Cart.fromJson` in a round-trip pair.
  constructor('constructor');

  const DeclarationKind(this.json);

  /// The name in `scan.json`.
  final String json;

  /// Whether declarations of this kind have a body scan checks for purity.
  bool get isExecutable => this != class_ && this != enum_;
}

/// Whether a body looks pure, by spec §6.3's rules.
enum Purity {
  /// None of the signs of an effect were found.
  likely('likely'),

  /// At least one sign was found. [Declaration.impurities] lists them.
  unlikely('unlikely');

  const Purity(this.json);

  final String json;
}

/// The property patterns scan proposes (spec §6.3).
enum Pattern {
  roundTrip('round-trip'),
  idempotence('idempotence'),
  ordering('ordering'),
  equality('equality'),
  commutativity('commutativity'),
  modelBased('model-based'),
  invariant('invariant');

  const Pattern(this.json);

  /// The name in `scan.json` and the text summary.
  final String json;
}

/// The strongest verdict a candidate could reach (design §7.1, spec §6.3).
enum Reach {
  /// Every input can be enumerated within bounds.
  exhaustiveReady('exhaustive-ready'),

  /// Pure, synchronous, and every type is in design §8.5's subset.
  provable('provable'),

  /// Random cases only.
  testedOnly('tested-only');

  const Reach(this.json);

  final String json;
}

/// A public declaration scan found.
class Declaration {
  Declaration({
    required this.name,
    required this.kind,
    required this.line,
    required this.signature,
    this.purity,
    this.impurities = const [],
  });

  /// The name, qualified by its class for members, e.g. `Cart.add`.
  final String name;

  final DeclarationKind kind;

  /// The 1-based line of the name.
  final int line;

  /// The declaration as Dart would print it, e.g. `void add(Item item)`.
  final String signature;

  /// For functions, methods, getters, operators and constructors.
  final Purity? purity;

  /// The evidence against purity, e.g. "calls `print` (line 12)". Empty when
  /// [purity] is likely.
  final List<String> impurities;

  Map<String, Object?> toJson() => {
    'name': name,
    'kind': kind.json,
    'line': line,
    'signature': signature,
    if (kind.isExecutable) ...{
      'purity': purity!.json,
      'impurities': impurities,
    },
  };
}

/// A property scan proposes.
class Candidate {
  Candidate({
    required this.pattern,
    required this.declarations,
    required this.reach,
    required this.provable,
    required this.why,
  });

  final Pattern pattern;

  /// The declarations the property is about, by [Declaration.name]. A
  /// round-trip pair lists the forward function first (`encode`, `toJson`,
  /// `serialize`, `format`, `compress`, `encrypt`).
  final List<String> declarations;

  final Reach reach;

  /// Whether the candidate meets the provable rule, even when [reach] is
  /// exhaustive-ready.
  final bool provable;

  /// A short reason that names the evidence for the pattern and the reach.
  final String why;

  Map<String, Object?> toJson() => {
    'pattern': pattern.json,
    'declarations': declarations,
    'reach': reach.json,
    'provable': provable,
    'why': why,
  };
}

/// What scan found in one file.
class FileScan {
  FileScan({
    required this.path,
    required this.analysisErrors,
    required this.declarations,
    required this.candidates,
  });

  /// Relative to the package root, with `/` separators.
  final String path;

  /// How many errors, other than syntax errors, the analyzer reported. Types
  /// it couldn't resolve make the results less reliable.
  final int analysisErrors;

  final List<Declaration> declarations;
  final List<Candidate> candidates;

  Map<String, Object?> toJson() => {
    'path': path,
    'analysisErrors': analysisErrors,
    'declarations': [for (final d in declarations) d.toJson()],
    'candidates': [for (final c in candidates) c.toJson()],
  };
}

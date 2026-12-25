import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'errors.dart';

/// Where apps get sheriff until it's on pub.dev (D24).
abstract final class SheriffSource {
  static const url = 'https://github.com/a-ghazaly3/sheriff.git';
  static const path = 'sheriff';

  /// The ref `deputy init` pins by default.
  ///
  /// The ref of the sheriff this deputy was built with, so a deputy and the
  /// sheriff it adds match (spec §6.1): `main` between releases, and the
  /// release's tag in a release commit.
  static const defaultRef = 'main';

  /// The argument that makes `pub add` add sheriff at [ref] to
  /// `dev_dependencies`. (`--dev` can't be combined with a descriptor.)
  static String pubAddArgument(String ref) =>
      'dev:sheriff:{"git":{"url":"$url","path":"$path","ref":"$ref"}}';
}

/// A Dart or Flutter package, read from its `pubspec.yaml`.
class DartPackage {
  DartPackage._(this.root, this.name, this.isFlutter, this.sheriff);

  /// Reads the package whose root is [root].
  ///
  /// Throws `package.not_found` when there's no `pubspec.yaml` there, and
  /// `package.invalid_pubspec` when it can't be read.
  factory DartPackage.read(String root) {
    final file = File(p.join(root, 'pubspec.yaml'));
    if (!file.existsSync()) {
      throw DeputyException(
        ErrorCode.packageNotFound,
        'There is no pubspec.yaml in $root.',
        hint:
            'Run deputy from the root of a Dart or Flutter package, e.g. '
            '`cd my_app && deputy init`.',
      );
    }
    Object? yaml;
    try {
      yaml = loadYaml(file.readAsStringSync(), sourceUrl: file.uri);
    } on YamlException catch (e) {
      throw _invalid('it is not valid YAML: ${e.message}');
    }
    if (yaml is! YamlMap) throw _invalid('it is not a map');
    final YamlMap pubspec = yaml;
    final name = pubspec['name'];
    if (name is! String) throw _invalid('it has no `name`');

    final flutter = _sections.any((section) {
      final deps = pubspec[section];
      if (deps is! YamlMap) return false;
      return deps.values.any(
        (spec) => spec is YamlMap && spec['sdk'] == 'flutter',
      );
    });

    SheriffDependency? sheriff;
    for (final section in _sections) {
      final deps = pubspec[section];
      if (deps is YamlMap && deps.containsKey('sheriff')) {
        sheriff = SheriffDependency._parse(section, deps['sheriff']);
        break;
      }
    }
    return DartPackage._(p.normalize(root), name, flutter, sheriff);
  }

  static const _sections = ['dependencies', 'dev_dependencies'];

  static DeputyException _invalid(String why) => DeputyException(
    ErrorCode.packageInvalidPubspec,
    'pubspec.yaml can\'t be read as a package\'s pubspec: $why.',
    hint:
        'Fix pubspec.yaml until `dart pub get` accepts it, then run deputy '
        'again.',
  );

  /// The package root: the directory holding `pubspec.yaml`.
  final String root;

  /// The package's name.
  final String name;

  /// Whether the pubspec depends on the `flutter` SDK. deputy then runs
  /// `flutter pub` and `flutter test` in place of the `dart` commands
  /// (spec §6.1).
  final bool isFlutter;

  /// The package's dependency on sheriff, or null when it has none.
  final SheriffDependency? sheriff;

  /// The tool that runs `pub` and `test` for this package.
  String get tool => isFlutter ? 'flutter' : 'dart';
}

/// How a package depends on sheriff.
class SheriffDependency {
  SheriffDependency._({
    required this.section,
    required this.source,
    this.url,
    this.path,
    this.ref,
    this.version,
  });

  factory SheriffDependency._parse(String section, Object? spec) {
    if (spec == null || spec is String) {
      return SheriffDependency._(
        section: section,
        source: 'hosted',
        version: spec as String? ?? 'any',
      );
    }
    if (spec is YamlMap) {
      final git = spec['git'];
      if (git is String) {
        return SheriffDependency._(section: section, source: 'git', url: git);
      }
      if (git is YamlMap) {
        return SheriffDependency._(
          section: section,
          source: 'git',
          url: git['url'] as String?,
          path: git['path'] as String?,
          ref: git['ref']?.toString(),
        );
      }
      final path = spec['path'];
      if (path is String) {
        return SheriffDependency._(
          section: section,
          source: 'path',
          path: path,
        );
      }
      if (spec.containsKey('sdk')) {
        return SheriffDependency._(section: section, source: 'sdk');
      }
      return SheriffDependency._(
        section: section,
        source: 'hosted',
        version: spec['version']?.toString() ?? 'any',
      );
    }
    return SheriffDependency._(section: section, source: 'unknown');
  }

  /// `dependencies` or `dev_dependencies`.
  final String section;

  /// `git`, `path`, `hosted`, `sdk` or `unknown`.
  final String source;

  /// The git URL, for a git dependency.
  final String? url;

  /// The path inside the repository for a git dependency, or the directory
  /// for a path dependency.
  final String? path;

  /// The git ref, for a git dependency that pins one.
  final String? ref;

  /// The version constraint, for a hosted dependency.
  final String? version;

  /// Whether this is sheriff's own repository at [wantedRef].
  bool isGitAt(String wantedRef) =>
      source == 'git' &&
      _sameRepo(url, SheriffSource.url) &&
      path == SheriffSource.path &&
      ref == wantedRef;

  static bool _sameRepo(String? a, String b) {
    String strip(String url) =>
        url.endsWith('.git') ? url.substring(0, url.length - 4) : url;
    return a != null && strip(a) == strip(b);
  }

  /// A short description, e.g. `git ref main, in dev_dependencies`.
  String describe() {
    final what = switch (source) {
      'git' => 'git${ref == null ? '' : ' ref $ref'}',
      'path' => 'path $path',
      'hosted' => 'version $version',
      _ => source,
    };
    return '$what, in $section';
  }

  Map<String, Object?> toJson() => {
    'section': section,
    'source': source,
    'url': url,
    'path': path,
    'ref': ref,
    'version': version,
  };
}

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// sheriff's agent skills (spec §10.3): where `skills get` installs them, and
/// whether the copies on disk match the sheriff the package resolved.
///
/// Only files on disk count. `skills get` exits 0 even when it installs
/// nothing, so its exit code says nothing about the skills.

/// An agent `skills get --agent` installs for, and where its skills go.
enum SkillsAgent {
  /// Claude Code.
  claude('claude', '.claude/skills'),

  /// Codex, and the other agents that read `.agents/skills/`.
  codex('codex', '.agents/skills');

  const SkillsAgent(this.cliName, this.directory);

  /// The value of `skills get --agent`.
  final String cliName;

  /// Where the skills go, relative to the package root, with `/`.
  final String directory;
}

/// The skills sheriff ships (`sheriff/skills/`), for when the resolved
/// sheriff can't be found.
const sheriffSkillNames = ['sheriff-use-deputy', 'sheriff-write-properties'];

/// How the skills in one agent's directory compare with sheriff's.
enum SkillsStatus {
  /// Every skill is there, and matches the resolved sheriff's copy file for
  /// file (or, when sheriff can't be found, has its `SKILL.md`).
  current,

  /// Every skill has its `SKILL.md`, but some file is missing or differs
  /// from the resolved sheriff's: an older sheriff's skills, or local edits.
  differs,

  /// At least one skill has no `SKILL.md`.
  missing,
}

/// What [checkSkills] found in one agent's directory.
class SkillsCheck {
  const SkillsCheck({
    required this.agent,
    required this.status,
    required this.skills,
    required this.missing,
    required this.differing,
    required this.source,
  });

  final SkillsAgent agent;
  final SkillsStatus status;

  /// The skills that should be there, by name.
  final List<String> skills;

  /// The skills with no `SKILL.md`.
  final List<String> missing;

  /// The skills with a `SKILL.md` and a file that's missing or differs from
  /// [source]'s copy.
  final List<String> differing;

  /// The resolved sheriff's `skills/` directory the check compared against,
  /// or null when it couldn't be found and only `SKILL.md`s were checked.
  final String? source;

  bool get isCurrent => status == SkillsStatus.current;
}

/// The `skills/` directory of the sheriff [packageRoot] resolved, as an
/// absolute path, or null when there's none: sheriff isn't resolved (no
/// `.dart_tool/package_config.json`, here or in a workspace above), or the
/// resolved sheriff ships no skills.
String? resolvedSheriffSkills(String packageRoot) {
  final config = _packageConfig(packageRoot);
  if (config == null) return null;
  final Object? document;
  try {
    document = jsonDecode(config.readAsStringSync());
  } on FormatException {
    return null;
  } on FileSystemException {
    return null;
  }
  if (document case {'packages': final List<Object?> packages}) {
    for (final entry in packages) {
      if (entry case {'name': 'sheriff', 'rootUri': final String rootUri}) {
        final Uri root;
        try {
          root = Uri.directory(config.parent.path).resolve(rootUri);
        } on FormatException {
          return null;
        }
        if (root.scheme != 'file') return null;
        final skills = p.join(p.fromUri(root), 'skills');
        return Directory(skills).existsSync() ? p.normalize(skills) : null;
      }
    }
  }
  return null;
}

/// The `package_config.json` that resolves [packageRoot]: its own, or a pub
/// workspace's above it.
File? _packageConfig(String packageRoot) {
  var directory = p.normalize(p.absolute(packageRoot));
  while (true) {
    final file = File(p.join(directory, '.dart_tool', 'package_config.json'));
    if (file.existsSync()) return file;
    final parent = p.dirname(directory);
    if (parent == directory) return null;
    directory = parent;
  }
}

/// The skills in [source] (a sheriff `skills/` directory): each directory
/// with a `SKILL.md`, sorted.
List<String> _skillsIn(String source) {
  final names = <String>[
    for (final entity in Directory(source).listSync())
      if (entity is Directory &&
          File(p.join(entity.path, 'SKILL.md')).existsSync())
        p.basename(entity.path),
  ]..sort();
  return names;
}

/// Checks the skills in [agent]'s directory under [packageRoot] against
/// [source], the resolved sheriff's `skills/` directory
/// ([resolvedSheriffSkills]).
///
/// With a [source], every file of every skill in it must be in the agent's
/// directory with the same bytes. Files only the installed copy has don't
/// count. Without one, each of [sheriffSkillNames] must have a `SKILL.md`.
SkillsCheck checkSkills(
  String packageRoot,
  SkillsAgent agent, {
  required String? source,
}) {
  final fromSource = source == null ? const <String>[] : _skillsIn(source);
  final compare = fromSource.isNotEmpty;
  final skills = compare ? fromSource : sheriffSkillNames;
  final installed = p.join(packageRoot, p.joinAll(agent.directory.split('/')));
  final missing = <String>[];
  final differing = <String>[];
  for (final skill in skills) {
    final target = p.join(installed, skill);
    if (!File(p.join(target, 'SKILL.md')).existsSync()) {
      missing.add(skill);
    } else if (compare && !_sameFiles(p.join(source!, skill), target)) {
      differing.add(skill);
    }
  }
  return SkillsCheck(
    agent: agent,
    status: missing.isNotEmpty
        ? SkillsStatus.missing
        : differing.isNotEmpty
        ? SkillsStatus.differs
        : SkillsStatus.current,
    skills: skills,
    missing: missing,
    differing: differing,
    source: compare ? source : null,
  );
}

/// Whether every file under [from] is under [to] too, with the same bytes.
bool _sameFiles(String from, String to) {
  for (final entity in Directory(from).listSync(recursive: true)) {
    if (entity is! File) continue;
    final copy = File(p.join(to, p.relative(entity.path, from: from)));
    if (!copy.existsSync()) return false;
    final a = entity.readAsBytesSync();
    final b = copy.readAsBytesSync();
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
  }
  return true;
}

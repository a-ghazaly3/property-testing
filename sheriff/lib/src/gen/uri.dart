import '../core/case.dart';
import '../core/test_case.dart';
import 'generator.dart';
import 'misuse.dart';

/// A generator of hierarchical `Uri`s with a host, such as
/// `https://a1.example:8080/x/y%20z?q=1#top`.
///
/// Each has a scheme from [schemes], a host of one to three labels
/// (lowercase letters and digits, one to eight each), and optionally a port,
/// up to three path segments, up to two query parameters and a fragment.
/// Path, query and fragment text includes characters that need
/// percent-encoding, such as a space, `/`, `?`, `#`, `%` and `é`, which the
/// `Uri` constructor encodes. `file:`, `mailto:` and `data:` URIs aren't
/// drawn.
///
/// - **Shrinks toward** `http://a`: the first scheme, host `a`, and nothing
///   else.
/// - **Bounds** read like `uris http, https`.
///
/// ```dart
/// final link = t.draw(uris(), label: 'link');
/// ```
///
/// Throws an [ArgumentError] when [schemes] is empty or holds something
/// that isn't a scheme.
Generator<Uri> uris({List<String> schemes = const ['http', 'https']}) {
  if (schemes.isEmpty) {
    misuse('uris(schemes: []): schemes is empty.', "uris(schemes: ['https'])");
  }
  for (final scheme in schemes) {
    if (!_scheme.hasMatch(scheme)) {
      misuse(
        "uris(schemes: [..., '$scheme', ...]): '$scheme' isn't a scheme, "
            'which starts with a letter and holds only letters, digits, '
            '`+`, `-` and `.`.',
        "uris(schemes: ['https'])",
      );
    }
  }
  return _Uris(List.unmodifiable(schemes));
}

final _scheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]*$');

/// Letters first, so a label shrinks toward `a`.
const _hostCharacters = 'abcdefghijklmnopqrstuvwxyz0123456789';

/// Letters first, then characters that need percent-encoding somewhere.
const _textCharacters = 'abcdefghijklmnopqrstuvwxyz0123456789-._~ /?#&=+%é';

final class _Uris extends Generator<Uri> {
  _Uris(this._schemes);

  final List<String> _schemes;

  @override
  Uri generate(TestCase t) {
    final c = ConcreteTestCase.of(t);
    final scheme = _schemes[c.drawInteger(min: 0, max: _schemes.length - 1)];
    final labels = [
      for (var i = c.drawInteger(min: 1, max: 3); i > 0; i--)
        _text(c, _hostCharacters, 1, 8),
    ];
    final port = c.drawBoolean() ? c.drawInteger(min: 1, max: 65535) : null;
    final segments = [
      for (var i = c.drawInteger(min: 0, max: 3); i > 0; i--)
        _text(c, _textCharacters, 1, 6),
    ];
    final query = <String, String>{
      for (var i = c.drawInteger(min: 0, max: 2); i > 0; i--)
        _text(c, _textCharacters, 1, 6): _text(c, _textCharacters, 0, 6),
    };
    final fragment = c.drawBoolean() ? _text(c, _textCharacters, 0, 6) : null;
    return Uri(
      scheme: scheme,
      host: labels.join('.'),
      port: port,
      pathSegments: segments.isEmpty ? null : segments,
      queryParameters: query.isEmpty ? null : query,
      fragment: fragment,
    );
  }

  static String _text(
    ConcreteTestCase c,
    String characters,
    int minLength,
    int maxLength,
  ) {
    final length = c.drawInteger(min: minLength, max: maxLength);
    final buffer = StringBuffer();
    for (var i = 0; i < length; i++) {
      buffer
          .write(characters[c.drawInteger(min: 0, max: characters.length - 1)]);
    }
    return buffer.toString();
  }

  @override
  String get bounds => 'uris ${_schemes.join(', ')}';
}

import '../core/test_case.dart';
import 'generator.dart';

/// A generator of pairs, as records: the first part drawn from [a], the
/// second from [b].
///
/// Each part shrinks on its own. It's exhaustible when every part is.
/// `tuples3` to `tuples8` work the same way for more parts.
///
/// ```dart
/// final (x, y) = t.draw(tuples2(integers(), booleans()), label: 'pair');
/// ```
Generator<(A, B)> tuples2<A, B>(Generator<A> a, Generator<B> b) =>
    _Tuples2(a, b);

/// A generator of three-part records, each part drawn from the matching
/// generator: [a], [b] and [c].
///
/// Each part shrinks on its own. It's exhaustible when every part is.
/// See [tuples2].
Generator<(A, B, C)> tuples3<A, B, C>(
  Generator<A> a,
  Generator<B> b,
  Generator<C> c,
) =>
    _Tuples3(a, b, c);

/// A generator of four-part records, each part drawn from the matching
/// generator: [a], [b], [c] and [d].
///
/// Each part shrinks on its own. It's exhaustible when every part is.
/// See [tuples2].
Generator<(A, B, C, D)> tuples4<A, B, C, D>(
  Generator<A> a,
  Generator<B> b,
  Generator<C> c,
  Generator<D> d,
) =>
    _Tuples4(a, b, c, d);

/// A generator of five-part records, each part drawn from the matching
/// generator: [a], [b], [c], [d] and [e].
///
/// Each part shrinks on its own. It's exhaustible when every part is.
/// See [tuples2].
Generator<(A, B, C, D, E)> tuples5<A, B, C, D, E>(
  Generator<A> a,
  Generator<B> b,
  Generator<C> c,
  Generator<D> d,
  Generator<E> e,
) =>
    _Tuples5(a, b, c, d, e);

/// A generator of six-part records, each part drawn from the matching
/// generator: [a], [b], [c], [d], [e] and [f].
///
/// Each part shrinks on its own. It's exhaustible when every part is.
/// See [tuples2].
Generator<(A, B, C, D, E, F)> tuples6<A, B, C, D, E, F>(
  Generator<A> a,
  Generator<B> b,
  Generator<C> c,
  Generator<D> d,
  Generator<E> e,
  Generator<F> f,
) =>
    _Tuples6(a, b, c, d, e, f);

/// A generator of seven-part records, each part drawn from the matching
/// generator: [a], [b], [c], [d], [e], [f] and [g].
///
/// Each part shrinks on its own. It's exhaustible when every part is.
/// See [tuples2].
Generator<(A, B, C, D, E, F, G)> tuples7<A, B, C, D, E, F, G>(
  Generator<A> a,
  Generator<B> b,
  Generator<C> c,
  Generator<D> d,
  Generator<E> e,
  Generator<F> f,
  Generator<G> g,
) =>
    _Tuples7(a, b, c, d, e, f, g);

/// A generator of eight-part records, each part drawn from the matching
/// generator: [a], [b], [c], [d], [e], [f], [g] and [h].
///
/// Each part shrinks on its own. It's exhaustible when every part is.
/// See [tuples2].
Generator<(A, B, C, D, E, F, G, H)> tuples8<A, B, C, D, E, F, G, H>(
  Generator<A> a,
  Generator<B> b,
  Generator<C> c,
  Generator<D> d,
  Generator<E> e,
  Generator<F> f,
  Generator<G> g,
  Generator<H> h,
) =>
    _Tuples8(a, b, c, d, e, f, g, h);

String _joined(List<String> bounds) => '(${bounds.join(', ')})';

final class _Tuples2<A, B> extends Generator<(A, B)> {
  _Tuples2(this._a, this._b);

  final Generator<A> _a;
  final Generator<B> _b;

  @override
  (A, B) generate(TestCase t) => (t.draw(_a), t.draw(_b));

  @override
  String get bounds => _joined([_a.bounds, _b.bounds]);
}

final class _Tuples3<A, B, C> extends Generator<(A, B, C)> {
  _Tuples3(this._a, this._b, this._c);

  final Generator<A> _a;
  final Generator<B> _b;
  final Generator<C> _c;

  @override
  (A, B, C) generate(TestCase t) => (t.draw(_a), t.draw(_b), t.draw(_c));

  @override
  String get bounds => _joined([_a.bounds, _b.bounds, _c.bounds]);
}

final class _Tuples4<A, B, C, D> extends Generator<(A, B, C, D)> {
  _Tuples4(this._a, this._b, this._c, this._d);

  final Generator<A> _a;
  final Generator<B> _b;
  final Generator<C> _c;
  final Generator<D> _d;

  @override
  (A, B, C, D) generate(TestCase t) =>
      (t.draw(_a), t.draw(_b), t.draw(_c), t.draw(_d));

  @override
  String get bounds => _joined([_a.bounds, _b.bounds, _c.bounds, _d.bounds]);
}

final class _Tuples5<A, B, C, D, E> extends Generator<(A, B, C, D, E)> {
  _Tuples5(this._a, this._b, this._c, this._d, this._e);

  final Generator<A> _a;
  final Generator<B> _b;
  final Generator<C> _c;
  final Generator<D> _d;
  final Generator<E> _e;

  @override
  (A, B, C, D, E) generate(TestCase t) =>
      (t.draw(_a), t.draw(_b), t.draw(_c), t.draw(_d), t.draw(_e));

  @override
  String get bounds =>
      _joined([_a.bounds, _b.bounds, _c.bounds, _d.bounds, _e.bounds]);
}

final class _Tuples6<A, B, C, D, E, F> extends Generator<(A, B, C, D, E, F)> {
  _Tuples6(this._a, this._b, this._c, this._d, this._e, this._f);

  final Generator<A> _a;
  final Generator<B> _b;
  final Generator<C> _c;
  final Generator<D> _d;
  final Generator<E> _e;
  final Generator<F> _f;

  @override
  (A, B, C, D, E, F) generate(TestCase t) =>
      (t.draw(_a), t.draw(_b), t.draw(_c), t.draw(_d), t.draw(_e), t.draw(_f));

  @override
  String get bounds => _joined([
        _a.bounds,
        _b.bounds,
        _c.bounds,
        _d.bounds,
        _e.bounds,
        _f.bounds,
      ]);
}

final class _Tuples7<A, B, C, D, E, F, G>
    extends Generator<(A, B, C, D, E, F, G)> {
  _Tuples7(this._a, this._b, this._c, this._d, this._e, this._f, this._g);

  final Generator<A> _a;
  final Generator<B> _b;
  final Generator<C> _c;
  final Generator<D> _d;
  final Generator<E> _e;
  final Generator<F> _f;
  final Generator<G> _g;

  @override
  (A, B, C, D, E, F, G) generate(TestCase t) => (
        t.draw(_a),
        t.draw(_b),
        t.draw(_c),
        t.draw(_d),
        t.draw(_e),
        t.draw(_f),
        t.draw(_g),
      );

  @override
  String get bounds => _joined([
        _a.bounds,
        _b.bounds,
        _c.bounds,
        _d.bounds,
        _e.bounds,
        _f.bounds,
        _g.bounds,
      ]);
}

final class _Tuples8<A, B, C, D, E, F, G, H>
    extends Generator<(A, B, C, D, E, F, G, H)> {
  _Tuples8(
    this._a,
    this._b,
    this._c,
    this._d,
    this._e,
    this._f,
    this._g,
    this._h,
  );

  final Generator<A> _a;
  final Generator<B> _b;
  final Generator<C> _c;
  final Generator<D> _d;
  final Generator<E> _e;
  final Generator<F> _f;
  final Generator<G> _g;
  final Generator<H> _h;

  @override
  (A, B, C, D, E, F, G, H) generate(TestCase t) => (
        t.draw(_a),
        t.draw(_b),
        t.draw(_c),
        t.draw(_d),
        t.draw(_e),
        t.draw(_f),
        t.draw(_g),
        t.draw(_h),
      );

  @override
  String get bounds => _joined([
        _a.bounds,
        _b.bounds,
        _c.bounds,
        _d.bounds,
        _e.bounds,
        _f.bounds,
        _g.bounds,
        _h.bounds,
      ]);
}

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
    throw UnimplementedError('tuples2');

/// A generator of three-part records, each part drawn from the matching
/// generator: [a], [b] and [c].
///
/// Each part shrinks on its own. It's exhaustible when every part is.
/// See [tuples2].
Generator<(A, B, C)> tuples3<A, B, C>(
        Generator<A> a, Generator<B> b, Generator<C> c) =>
    throw UnimplementedError('tuples3');

/// A generator of four-part records, each part drawn from the matching
/// generator: [a], [b], [c] and [d].
///
/// Each part shrinks on its own. It's exhaustible when every part is.
/// See [tuples2].
Generator<(A, B, C, D)> tuples4<A, B, C, D>(
        Generator<A> a, Generator<B> b, Generator<C> c, Generator<D> d) =>
    throw UnimplementedError('tuples4');

/// A generator of five-part records, each part drawn from the matching
/// generator: [a], [b], [c], [d] and [e].
///
/// Each part shrinks on its own. It's exhaustible when every part is.
/// See [tuples2].
Generator<(A, B, C, D, E)> tuples5<A, B, C, D, E>(Generator<A> a,
        Generator<B> b, Generator<C> c, Generator<D> d, Generator<E> e) =>
    throw UnimplementedError('tuples5');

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
        Generator<F> f) =>
    throw UnimplementedError('tuples6');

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
        Generator<G> g) =>
    throw UnimplementedError('tuples7');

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
        Generator<H> h) =>
    throw UnimplementedError('tuples8');

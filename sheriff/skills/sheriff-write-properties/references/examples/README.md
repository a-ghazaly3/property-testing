# Examples

One complete, runnable test file per pattern. Each starts with when to use the pattern and what
it catches, then defines a small piece of code under test, then the properties. In a real
package the code lives in `lib/` and the test imports it. Copy the shape, not the domain.

These are copies of the files in sheriff's `example/` directory. sheriff's CI runs them and
checks that the copies match, so they compile and pass against the version of sheriff you have.
Start with [patterns.md](../patterns.md) to pick a pattern, then open its example here.

| Pattern | File | Use it when | It catches |
|---|---|---|---|
| Start here | [sheriff_example.dart](sheriff_example.dart) | you want the smallest property and the `forAll` shorthand | nothing in particular: it shows the shape |
| Round trip | [round_trip.dart](round_trip.dart) | two functions undo each other: encode/decode, toJson/fromJson, format/parse | information the pair loses; a narrower second property shows which part broke |
| Invariant | [invariant.dart](invariant.dart) | the result always has a checkable shape: parts add up to the total, the output is sorted | items lost or counted twice, results outside what the docs allow |
| Monotonicity | [monotonic.dart](monotonic.dart) | more of one input should never mean less of the output | wrong results you can't spot alone but can by comparing two calls |
| Error contract | [error_contract.dart](error_contract.dart) | the docs say which exception bad input throws | bad input that slips through, and the wrong kind of error |
| Whole type and range | [whole_type_and_range.dart](whole_type_and_range.dart) | an `int` meets arithmetic | overflow at the extremes, and mistakes inside the documented range |
| Stateful model | [stateful_model.dart](stateful_model.dart) | a class whose methods change its state | bugs that need a particular order of calls, shrunk to the shortest steps |
| Insight | [insight.dart](insight.dart) | any property: did the cases include the ones the law needs? | a property that passes because its interesting cases never came up |

Every file follows the same rules, and your tests should too:

- One `group` per function or class under test, and a property name that states the law.
- A `label:` on every `t.draw`, and `labels:` on every `forAll`.
- Each bound comes from a documented contract, with a comment quoting the doc line. Where an
  `int` meets arithmetic, one property over all of `integers()` as well.
- The law is a model, an inverse, an invariant, a relation between two calls, or a documented
  example. Never the implementation's formula worked out again: each file's `// Not this:`
  comment shows that mistake and why it proves nothing.

## What a failure looks like, and what to do next

To show a real report, `decodeRuns` in [round_trip.dart](round_trip.dart) was broken on purpose:
its pattern `(\d+)(\D)` became `(\d)(\D)`, which reads only the last digit of a run's length.
`dart test example/round_trip.dart` then printed:

```text
00:00 +1 -1: encodeRuns and decodeRuns decoding one encoded run gives the run back [E]
  Expected: 'aaaaaaaaaa'
    Actual: ''
     Which: is different. Both strings start the same, but the actual value is missing the following trailing characters: aaaaaaaaaa ...
  Falsified after 1 case, shrunk 9 times.
    letter = a
    length = 10
  Reproduce: add reproduce: 'sheriff1:AAAAFA' to property('decoding one encoded run gives the run back')
```

- The error comes first, for the **shrunk** case. Below it, each `<label> = <value>` line is
  the simplest input sheriff found that still fails: one run of ten `a`s. The labels are the
  ones the draws gave, which is why every draw needs one.
- The broad round trip passed on that run: random texts seldom hold ten equal characters in a
  row. The narrower property drew run lengths up to 1000, failed, and its counterexample points
  straight at two-digit lengths.
- To replay that one case while you look into it, add the `reproduce:` argument the report
  gives. Only that case runs, so remove it again afterwards:

  ```text
  property('decoding one encoded run gives the run back', (t) {
    ...
  }, reproduce: 'sheriff1:AAAAFA');
  ```

- Then report it, as the skill's [Reporting a failure](../../SKILL.md#reporting-a-failure)
  says: the property, the counterexample, the error and the reproduce string. Don't change the
  property or the code under test to make it pass: the failing property is the finding.

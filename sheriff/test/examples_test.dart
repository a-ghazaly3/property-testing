// Runs every file in example/ (spec §10.1), so the examples that dartdoc and
// the skills show always pass. Each file's tests run in a group named after
// it. test/skills/example_copies_test.dart checks that every file in
// example/ is listed here.
import '../example/error_contract.dart' as error_contract;
import '../example/insight.dart' as insight;
import '../example/invariant.dart' as invariant;
import '../example/monotonic.dart' as monotonic;
import '../example/round_trip.dart' as round_trip;
import '../example/sheriff_example.dart' as sheriff_example;
import '../example/stateful_model.dart' as stateful_model;
import '../example/whole_type_and_range.dart' as whole_type_and_range;
import 'package:test/test.dart';

void main() {
  group('example/error_contract.dart', error_contract.main);
  group('example/insight.dart', insight.main);
  group('example/invariant.dart', invariant.main);
  group('example/monotonic.dart', monotonic.main);
  group('example/round_trip.dart', round_trip.main);
  group('example/sheriff_example.dart', sheriff_example.main);
  group('example/stateful_model.dart', stateful_model.main);
  group('example/whole_type_and_range.dart', whole_type_and_range.main);
}

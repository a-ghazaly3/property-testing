# deputy example

deputy is a command-line tool, so its example is a session. Run it from the root of a Dart or
Flutter package. The [walkthrough](../README.md#walkthrough) in the README shows every step with
real output.

```sh
# Once: install deputy, and the skills CLI that `init --skills` uses on Dart 3.11.
dart pub global activate --source git https://github.com/a-ghazaly3/property-testing.git --git-path deputy
dart pub global activate skills

# In the package: add sheriff and deputy.yaml, and install the agent skills.
deputy init --skills

# Check the setup. Each warn or fail comes with a hint.
deputy doctor

# Let an agent write property tests for a file, then verify them.
deputy generate lib/my_file.dart --agent claude

# Or, with an agent already in a session: hand it the brief, and verify its tests.
deputy brief lib/my_file.dart
deputy verify --json

# The report lists each failed property with its counterexample and reproduce string.
cat .dart_tool/deputy/report.md
```

deputy exits 0 when every test passed, 1 when a property found a counterexample, 2 when the
tests don't compile or load, 3 when the guard or the property lock stops it, 4 for a blocking
problem in the setup, and 64 for a usage error. The README lists every exit code and error code.

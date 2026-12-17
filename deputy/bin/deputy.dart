import 'dart:io';

import 'package:deputy/src/cli.dart';
import 'package:deputy/src/host.dart';

Future<void> main(List<String> arguments) async {
  exitCode = await runDeputy(arguments, Host.io());
}

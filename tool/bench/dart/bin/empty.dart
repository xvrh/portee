import 'dart:io';

void main(List<String> args) {
  stdout.writeln(File(args.first).readAsStringSync().length);
}

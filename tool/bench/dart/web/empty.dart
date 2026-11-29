import 'dart:js_interop';

@JS('benchStarted')
external void _started();

@JS('benchReport')
external void _report(String json);

void main() {
  _started();
  _report('{}');
}

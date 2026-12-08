import 'dart:ffi';
import 'dart:io';

import 'package:flutter_js/extensions/xhr.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// A widget test fails when a timer is still pending at its end: a runtime with
// xhr enabled must not leave one behind once nothing is left to send.
void main() {
  setUpAll(() {
    // the plugin's build puts the library next to the app; a test loads it
    // from the package
    if (Platform.isWindows)
      DynamicLibrary.open('windows/shared/quickjs_c_bridge.dll');
  });

  testWidgets('xhr enabled, no request: no timer left', (tester) async {
    final runtime = getJavascriptRuntime(xhr: true);
    runtime.dispose();
  });

  testWidgets('a request is sent, then no timer left', (tester) async {
    final requested = <String>[];
    xhrSetHttpClient(MockClient((request) async {
      requested.add(request.url.toString());
      return http.Response('{"ok": true}', 200);
    }));
    final runtime = getJavascriptRuntime(xhr: true);
    // XMLHttpRequest is there at once (fetch's polyfill loads asynchronously)
    runtime.evaluate('var xhr = new XMLHttpRequest(); '
        'xhr.open("GET", "http://localhost/data"); xhr.send();');
    expect(runtime.getPendingXhrCalls(), hasLength(1));

    // the timer sends the pending request, then finds nothing left and stops
    await tester.pump(const Duration(milliseconds: 40));
    expect(requested, ['http://localhost/data']);
    await tester.pump(const Duration(milliseconds: 40));
    runtime.dispose();
  });
}

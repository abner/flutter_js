import 'dart:async';
import 'dart:io';

import 'package:flutter_js/flutter_js.dart';
import 'package:flutter_js/quickjs/ffi.dart' show runtimeOpaques;
import 'package:flutter_test/flutter_test.dart';

void main() {
  if (!Platform.isLinux && !Platform.isWindows) return;
  TestWidgetsFlutterBinding.ensureInitialized();

  const budget = Duration(milliseconds: 100);
  const bindings = '[typeof console, typeof setTimeout, typeof sendMessage]';

  if (Platform.isWindows &&
      !QuickJsRuntime2.supportsRuntimeControls &&
      !Platform.environment.containsKey('LIBQUICKJSC_TEST_PATH')) {
    test('an unavailable execution limit is never silently ignored', () {
      expect(() => QuickJsRuntime2(executionTimeout: budget),
          throwsUnsupportedError);
    });
    return;
  }

  test('rejects a non-positive execution timeout', () {
    expect(() => QuickJsRuntime2(executionTimeout: Duration.zero),
        throwsArgumentError);
  });

  test('disposing one engine leaves another engine usable', () {
    final first = QuickJsRuntime2(executionTimeout: budget);
    final second = QuickJsRuntime2(executionTimeout: budget);
    addTearDown(second.dispose);
    final addOne = second.evaluate('n => n + 1').rawResult as JSInvokable;
    addTearDown(addOne.free);
    first.dispose();
    expect(JavascriptRuntime.channelFunctionsRegistered,
        isNot(contains(first.getEngineInstanceId())));
    expect(addOne.invoke([41]), 42);
  });

  test('default bindings are local to the runtime that registered them', () {
    final normal = QuickJsRuntime2();
    addTearDown(normal.dispose);
    final bare = QuickJsRuntime2(enableDefaultBindings: false);
    addTearDown(bare.dispose);

    expect(bare.evaluate(bindings).rawResult,
        ['undefined', 'undefined', 'undefined']);
    expect(normal.evaluate(bindings).rawResult,
        ['object', 'function', 'function']);
  });

  test('disabled module and rejection handlers cannot be called from JS', () {
    final requests = <String>[];
    final rejections = <dynamic>[];
    final runtime = QuickJsRuntime2(
      enableModuleLoader: false,
      moduleHandler: (name) {
        requests.add(name);
        return 'export const answer = 42;';
      },
      enablePromiseRejectionTracker: false,
      hostPromiseRejectionHandler: rejections.add,
    );
    addTearDown(runtime.dispose);

    final imported =
        runtime.evaluate('import "dependency";', evalFlags: JSEvalFlag.MODULE);
    expect(imported.isError, isTrue);
    expect(requests, isEmpty);
    expect(
        runtime.evaluate('void Promise.reject(new Error())').isError, isFalse);
    expect(rejections, isEmpty);
  });

  test('one step runs exactly one pending job and reports an empty queue', () {
    final runtime = QuickJsRuntime2();
    addTearDown(runtime.dispose);
    runtime.evaluate('''
      let count = 0;
      void Promise.resolve().then(() => ++count).then(() => ++count);
    ''');
    expect(runtime.executePendingJobOnce(), isTrue);
    expect(runtime.evaluate('count').rawResult, 1);
    expect(runtime.executePendingJobOnce(), isTrue);
    expect(runtime.evaluate('count').rawResult, 2);
    expect(runtime.executePendingJobOnce(), isFalse);
  });

  test('a failed job can discard the thrown object without reading it', () {
    final runtime = QuickJsRuntime2(
      enableDefaultBindings: false,
      enablePromiseRejectionTracker: false,
    );
    addTearDown(runtime.dispose);
    final setup = runtime.evaluate('''
      let reads = 0;
      const failure = { get value() { return ++reads; } };
      const task = Promise.resolve();
      task.constructor = {
        [Symbol.species]: function(executor) {
          executor(() => { throw failure; }, () => {});
        }
      };
      void task.then(() => 1);
    ''');
    expect(setup.isError, isFalse);
    expect(() => runtime.executePendingJobOnce(includeErrorDetails: false),
        throwsA(isA<JSError>()));
    expect(runtime.evaluate('reads').rawResult, 0);
    expect(runtime.executePendingJobOnce(), isFalse);
  });

  testWidgets('dispose cancels scheduled JS timers', (tester) async {
    final before = runtimeOpaques.keys.toList();
    final runtime = QuickJsRuntime2();
    runtime.evaluate('setTimeout(() => {}, 1)');
    runtime.dispose();
    await tester.pump(const Duration(milliseconds: 2));
    expect(runtimeOpaques.keys, orderedEquals(before));
  });

  test('the memory limit rejects an oversized allocation', () {
    final runtime = QuickJsRuntime2(memoryLimit: 2 * 1024 * 1024);
    addTearDown(runtime.dispose);
    expect(
        runtime.evaluate('new ArrayBuffer(4096).byteLength').rawResult, 4096);
    expect(
        runtime.evaluate('new ArrayBuffer(8 * 1024 * 1024)').isError, isTrue);
  });

  QuickJsRuntime2 timedRuntime() {
    expect(QuickJsRuntime2.supportsRuntimeControls, isTrue);
    final runtime = QuickJsRuntime2(
      enableDefaultBindings: false,
      enablePromiseRejectionTracker: false,
      executionTimeout: budget,
    );
    addTearDown(runtime.dispose);
    return runtime;
  }

  // Bound the loop even if the native interrupt handler regresses.
  String spin(int ms) =>
      'const end = Date.now() + $ms; while (Date.now() < end) {}';
  final timesOut = throwsA(isA<TimeoutException>());

  test('close releases an exhausted budget and the previous JS context', () {
    final runtime = timedRuntime();
    expect(() => runtime.evaluate(spin(1000)), timesOut);
    expect(() => runtime.evaluate('1'), timesOut);
    runtime.close();
    expect(runtime.evaluate('typeof end').rawResult, 'undefined');
  });

  test('invoke interrupts JS before it can call back into Dart', () {
    final runtime = timedRuntime();
    final callback = runtime
        .evaluate('done => { ${spin(1000)} done(); }')
        .rawResult as JSInvokable;
    addTearDown(callback.free);
    var finished = false;
    expect(() => callback.invoke([() => finished = true]), timesOut);
    expect(finished, isFalse);
  });

  test('converting a JS function to text also enforces the budget', () {
    final runtime = timedRuntime();
    final fn =
        runtime.evaluate('globalThis.fn = () => 1').rawResult as JSInvokable;
    addTearDown(fn.free);
    runtime.evaluate('void (fn.toString = () => { ${spin(1000)} })');
    expect(fn.toString, timesOut);
  });

  test('handlePromise forwards job timeouts to its caller', () async {
    final runtime = timedRuntime();
    final promise =
        runtime.evaluate('Promise.resolve().then(() => { ${spin(1000)} })');
    await expectLater(runtime.handlePromise(promise), timesOut);
  });

  test('handlePromise reports a rejection without a reason', () async {
    final runtime = timedRuntime();
    final result = runtime.handlePromise(runtime.evaluate('Promise.reject()'));
    await expectLater(result, throwsA(isA<JSError>()));
  });

  test('closing the engine ends pending Promise waits', () async {
    final runtime = timedRuntime();
    final result =
        runtime.handlePromise(runtime.evaluate('new Promise(() => {})'));
    runtime.close();
    await expectLater(result, throwsStateError);
  });

  test('a timeout in a Promise job reaches the caller', () {
    final runtime = timedRuntime();
    runtime.evaluate('void Promise.resolve().then(() => { ${spin(1000)} });');
    expect(runtime.executePendingJobOnce, timesOut);
  });

  test('evaluate, invoke and jobs share a budget that excludes idle time',
      () async {
    final runtime = timedRuntime();
    final work =
        runtime.evaluate('() => { ${spin(40)} }').rawResult as JSInvokable;
    addTearDown(work.free);
    await Future<void>.delayed(budget * 2);
    expect(runtime.evaluate('1 + 1').rawResult, 2);
    expect(() {
      runtime.evaluate(
          '${spin(40)} void Promise.resolve().then(() => { ${spin(40)} });');
      work.invoke([]);
      runtime.executePendingJobOnce();
    }, timesOut);
  });
}

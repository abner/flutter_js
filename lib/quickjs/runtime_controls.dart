part of 'ffi.dart';

/// Older desktop bridges expose only the Dart wrappers. Check the same
/// library used to create the runtime, before running any JavaScript.
bool get jsSupportsRuntimeControls {
  try {
    return const [
      'JS_SetMemoryLimit',
      'JS_SetInterruptHandler',
      'JS_UpdateStackTop',
      'JS_SetModuleLoaderFunc',
      'JS_SetHostPromiseRejectionTracker',
    ].every(_qjsLib.providesSymbol);
  } on ArgumentError {
    return false;
  }
}

typedef _Interrupt = Int32 Function(Pointer<JSRuntime>, Pointer<Void>);
typedef _SetInterrupt = Void Function(
    Pointer<JSRuntime>, Pointer<NativeFunction<_Interrupt>>, Pointer<Void>);

final _setInterrupt = _qjsLib.lookupFunction<
    _SetInterrupt,
    void Function(Pointer<JSRuntime>, Pointer<NativeFunction<_Interrupt>>,
        Pointer<Void>)>('JS_SetInterruptHandler');
final _updateStackTop = _qjsLib.lookupFunction<
    Void Function(Pointer<JSRuntime>),
    void Function(Pointer<JSRuntime>)>('JS_UpdateStackTop');

int _interrupt(Pointer<JSRuntime> rt, Pointer<Void> opaque) =>
    runtimeOpaques[rt]!._budget!.expired ? 1 : 0;

void jsConfigureRuntime(
  Pointer<JSRuntime> rt, {
  required Duration? executionTimeout,
  required bool enableModuleLoader,
  required bool enablePromiseRejectionTracker,
}) {
  if (executionTimeout != null) {
    runtimeOpaques[rt]!._budget = _ExecutionBudget(executionTimeout);
    _setInterrupt(rt, Pointer.fromFunction<_Interrupt>(_interrupt, 1), nullptr);
  }
  if (!enableModuleLoader) {
    _qjsLib.lookupFunction<
        Void Function(
            Pointer<JSRuntime>, Pointer<Void>, Pointer<Void>, Pointer<Void>),
        void Function(
            Pointer<JSRuntime>, Pointer<Void>, Pointer<Void>, Pointer<Void>)>(
      'JS_SetModuleLoaderFunc',
    )(rt, nullptr, nullptr, nullptr);
  }
  if (!enablePromiseRejectionTracker) {
    _qjsLib.lookupFunction<
        Void Function(Pointer<JSRuntime>, Pointer<Void>, Pointer<Void>),
        void Function(Pointer<JSRuntime>, Pointer<Void>, Pointer<Void>)>(
      'JS_SetHostPromiseRejectionTracker',
    )(rt, nullptr, nullptr);
  }
}

class _ExecutionBudget {
  final Duration limit;
  final clock = Stopwatch();

  _ExecutionBudget(this.limit);

  bool get expired => clock.elapsed >= limit;

  void check() {
    if (expired) throw TimeoutException('QuickJS execution timed out', limit);
  }
}

/// Count only time spent executing synchronously. Nested Dart callbacks may
/// re-enter JavaScript and must not stop or reset the outer call's clock.
T jsWithExecutionBudget<T>(Pointer<JSRuntime> rt, T Function() run) {
  final budget = runtimeOpaques[rt]?._budget;
  if (budget == null) return run();
  budget.check();
  if (budget.clock.isRunning) return run();
  // An isolate can resume on a different native thread after an await.
  _updateStackTop(rt);
  budget.clock.start();
  final T result;
  try {
    result = run();
  } catch (_) {
    // An interrupt can surface as an engine exception or be caught by JS.
    budget.check();
    rethrow;
  } finally {
    budget.clock.stop();
  }
  budget.check();
  return result;
}

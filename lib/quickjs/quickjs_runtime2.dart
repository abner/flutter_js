/* START PARTS IMPORT QJS ENGINE */
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter_js/flutter_js.dart';

import 'ffi.dart';

export 'ffi.dart' show JSEvalFlag, JSRef;

part './isolate.dart';
part './object.dart';
part './wrapper.dart';

/// Handler function to manage js module.
typedef _JsModuleHandler = String Function(String name);

/// Handler to manage unhandled promise rejection.
typedef _JsHostPromiseRejectionHandler = void Function(dynamic reason);

/// Quickjs engine for flutter.
class QuickJsRuntime2 extends JavascriptRuntime {
  Pointer<JSRuntime>? _rt;
  Pointer<JSContext>? _ctx;

  /// Maximum stack size in bytes.
  int stackSize;

  /// Legacy timeout passed to the native bridge.
  final int? timeout;

  /// Cumulative synchronous execution time, excluding idle time between calls.
  /// Evaluation, function calls and pending jobs throw [TimeoutException] when
  /// the budget is exhausted. [close] releases the engine and its budget.
  final Duration? executionTimeout;

  /// Install sendMessage, console and setTimeout during initialization.
  /// When disabled, no automatic event port notifications are queued.
  final bool enableDefaultBindings;

  /// Allow the native bridge to call [moduleHandler] for imports.
  final bool enableModuleLoader;

  /// Forward unhandled rejections to Dart for handling or logging.
  final bool enablePromiseRejectionTracker;

  /// Whether this bridge provides the native hooks needed for all controls.
  static bool get supportsRuntimeControls => jsSupportsRuntimeControls;

  /// Heap limit in bytes, applied after native context creation and before
  /// the first evaluation. It includes allocations made during initialization.
  final int? memoryLimit;

  /// Message Port for event loop. Close it to stop dispatching event loop.
  ReceivePort port = ReceivePort();

  /// Handler function to manage js module.
  final _JsModuleHandler? moduleHandler;

  /// Handler function to manage js module.
  final _JsHostPromiseRejectionHandler? hostPromiseRejectionHandler;

  QuickJsRuntime2({
    this.moduleHandler,
    this.stackSize = 1024 * 1024,
    this.timeout,
    this.memoryLimit,
    this.hostPromiseRejectionHandler,
    this.executionTimeout,
    this.enableDefaultBindings = true,
    this.enableModuleLoader = true,
    this.enablePromiseRejectionTracker = true,
  }) {
    try {
      if (executionTimeout != null && executionTimeout! <= Duration.zero) {
        throw ArgumentError.value(executionTimeout, 'executionTimeout');
      }
      if ((executionTimeout != null ||
              !enableModuleLoader ||
              !enablePromiseRejectionTracker) &&
          !supportsRuntimeControls) {
        throw UnsupportedError('QuickJS runtime controls are unavailable');
      }
      if (enableDefaultBindings) init();
    } catch (_) {
      dispose();
      rethrow;
    }
  }

  _ensureEngine() {
    if (_rt != null) return;
    final rt = jsNewRuntime((ctx, type, ptr) {
      try {
        switch (type) {
          case JSChannelType.METHON:
            final pdata = ptr.cast<Pointer<JSValue>>();
            final argc = pdata[1].cast<Int32>().value;
            final pargs = [];
            for (var i = 0; i < argc; ++i) {
              pargs.add(_jsToDart(
                ctx,
                Pointer.fromAddress(
                  pdata[2].address + sizeOfJSValue * i,
                ),
              ));
            }
            final JSInvokable func = _jsToDart(
              ctx,
              pdata[3],
            );
            return _dartToJs(
                ctx,
                func.invoke(
                  pargs,
                  _jsToDart(ctx, pdata[0]),
                ));
          case JSChannelType.MODULE:
            if (moduleHandler == null) throw JSError('No ModuleHandler');
            final ret = moduleHandler!(
              ptr.cast<Utf8>().toDartString(),
            ).toNativeUtf8();
            Future.microtask(() {
              malloc.free(ret);
            });
            return ret.cast();
          case JSChannelType.PROMISE_TRACK:
            final err = _parseJSException(ctx, ptr);
            if (hostPromiseRejectionHandler != null) {
              hostPromiseRejectionHandler!(err);
            } else {
              print('unhandled promise rejection: $err');
            }
            return nullptr;
          case JSChannelType.FREE_OBJECT:
            final rt = ctx.cast<JSRuntime>();
            _DartObject.fromAddress(rt, ptr.address)?.free();
            return nullptr;
        }
        throw JSError('call channel with wrong type');
      } catch (e) {
        if (type == JSChannelType.FREE_OBJECT) {
          print('DartObject release error: $e');
          return nullptr;
        }
        if (type == JSChannelType.MODULE) {
          print('host Promise Rejection Handler error: $e');
          return nullptr;
        }
        final throwObj = _dartToJs(ctx, e);
        final err = jsThrow(ctx, throwObj);
        jsFreeValue(ctx, throwObj);
        if (type == JSChannelType.MODULE) {
          jsFreeValue(ctx, err);
          return nullptr;
        }
        return err;
      }
    }, timeout ?? 0, enableDefaultBindings ? port : null);
    try {
      if (stackSize > 0) jsSetMaxStackSize(rt, stackSize);
      jsConfigureRuntime(rt,
          executionTimeout: executionTimeout,
          enableModuleLoader: enableModuleLoader,
          enablePromiseRejectionTracker: enablePromiseRejectionTracker);
      // Native intrinsic initialization needs to finish even for small limits.
      _ctx = jsNewContext(rt);
      final limit = memoryLimit ?? 0;
      if (limit > 0) jsSetMemoryLimit(rt, limit);
      _rt = rt;
    } catch (_) {
      jsFreeRuntime(rt, context: _ctx);
      _ctx = null;
      rethrow;
    }
  }

  /// Release the engine and cancel pending work. Evaluation can recreate it.
  close() {
    JavascriptRuntime.cancelPendingTimers(this);
    final rt = _rt;
    final ctx = _ctx;
    _rt = null;
    _ctx = null;
    if (rt == null) return;
    try {
      for (final obj in localContext.values) {
        JSRef.freeRecursive(obj);
      }
      localContext.clear();
      jsFreeRuntime(rt, context: ctx);
    } on String catch (e) {
      throw JSError(e);
    }
  }

  /// Run one queued job. Returns false when there was no work.
  /// Set [includeErrorDetails] to false to discard a failed job's exception
  /// without reading its properties or copying it to Dart.
  bool executePendingJobOnce({bool includeErrorDetails = true}) {
    final rt = _rt;
    final ctx = _ctx;
    if (rt == null || ctx == null) return false;
    return jsWithExecutionBudget(rt, () {
      final result = jsExecutePendingJob(rt);
      if (result < 0) {
        if (includeErrorDetails) throw JSError(_parseJSException(ctx));
        jsFreeValue(ctx, jsGetException(ctx));
        throw JSError('QuickJS job failed');
      }
      return result > 0;
    });
  }

  void _executePendingJob() {
    try {
      while (executePendingJobOnce()) {}
    } on JSError catch (error) {
      print(error);
    }
  }

  /// Dispatch JavaScript Event loop.
  Future<void> dispatch() async {
    _executePendingJob();
  }

  @override
  void setInspectable(bool inspectable) {
    // Nothing to do.
  }

  /// Evaluate js script.
  JsEvalResult evaluate(
    String command, {
    String? name,
    int? evalFlags,
    String? sourceUrl,
  }) {
    _ensureEngine();
    return jsWithExecutionBudget(
        _rt!, () => _evaluate(command, name, evalFlags));
  }

  JsEvalResult _evaluate(String command, String? name, int? evalFlags) {
    final ctx = _ctx!;
    final jsval = jsEval(
      ctx,
      command,
      name ?? '<eval>',
      evalFlags ?? JSEvalFlag.GLOBAL,
    );

    if (jsIsException(jsval) != 0) {
      jsFreeValue(ctx, jsval);
      JSError exception = _parseJSException(ctx);
      return JsEvalResult(exception.toString(), exception, isError: true);
    }
    final result = _jsToDart(ctx, jsval);
    jsFreeValue(ctx, jsval);
    return JsEvalResult(result?.toString() ?? "null", result);
  }

  @override
  JsEvalResult callFunction(Pointer<NativeType> fn, Pointer<NativeType> obj) {
    throw UnimplementedError();
  }

  @override
  T? convertValue<T>(JsEvalResult jsValue) {
    return true as T;
  }

  @override
  void dispose() {
    try {
      JavascriptRuntime.channelFunctionsRegistered
          .remove(getEngineInstanceId());
      port.close(); // stop dispatch loop
      close(); // close engine
    } on JSError catch (e) {
      print(e); // catch reference leak exception
    }
  }

  @override
  Future<JsEvalResult> evaluateAsync(String code, {String? sourceUrl}) {
    return Future.value(evaluate(code, sourceUrl: sourceUrl));
  }

  @override
  int executePendingJob() {
    _executePendingJob();
    return 0;
  }

  @override
  String getEngineInstanceId() {
    return this.hashCode.toString();
  }

  @override
  void initChannelFunctions() {
    JavascriptRuntime.channelFunctionsRegistered[getEngineInstanceId()] = {};
    final setToGlobalObject =
        evaluate("(key, val) => { this[key] = val; }").rawResult;
    localContext['setToGlobalObject'] = setToGlobalObject;
    (setToGlobalObject as JSInvokable).invoke([
      'sendMessage',
      (String channelName, String message) {
        final channelFunctions = JavascriptRuntime
            .channelFunctionsRegistered[getEngineInstanceId()]!;

        if (channelFunctions.containsKey(channelName)) {
          return channelFunctions[channelName]!.call(jsonDecode(message));
        } else {
          print('No channel $channelName registered');
        }
        if (JavascriptRuntime.debugEnabled) {
          print('CHANNEL: $channelName - Message: $message');
        }
      }
    ]);
  }

  @override
  String jsonStringify(JsEvalResult jsValue) {
    throw UnimplementedError();
  }

  @override
  bool setupBridge(String channelName, void Function(dynamic args) fn) {
    final channelFunctionCallbacks =
        JavascriptRuntime.channelFunctionsRegistered[getEngineInstanceId()]!;

    if (channelFunctionCallbacks.keys.contains(channelName)) return false;

    channelFunctionCallbacks[channelName] = fn;

    return true;
  }
}

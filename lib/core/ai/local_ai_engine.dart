import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'ai_config.dart';
import 'ai_exceptions.dart';

class LocalAiEngine {
  Isolate? _worker;
  ReceivePort? _responses;
  ReceivePort? _workerErrors;
  SendPort? _commands;
  Future<void>? _workerStart;
  Future<void>? _initialization;
  final Map<int, Completer<Map<String, Object?>>> _pending = {};
  int _nextRequestId = 0;
  bool _disposed = false;

  void cancel() {
    if (_disposed) return;
    final library = DynamicLibrary.open(AiConfig.locateLibrary().absolute.path);
    library.lookupFunction<_CancelNative, _CancelDart>('memo_ai_cancel')();
  }

  Future<void> initialize() async {
    if (_disposed) {
      throw const AiEngineException('The local AI engine has been disposed.');
    }
    if (_initialization != null) return _initialization!;

    final attempt = _startAndInitialize();
    _initialization = attempt;
    try {
      await attempt;
    } catch (_) {
      _initialization = null;
      rethrow;
    }
  }

  Future<String> generate(String prompt) async {
    await initialize();
    final result = await _request({
      'type': 'generate',
      'prompt': prompt,
      'maxTokens': AiConfig.maxGeneratedTokens,
    });
    final text = result['text'] as String?;
    if (text == null || text.trim().isEmpty) {
      throw const AiEngineException('The local model returned an empty answer.');
    }
    return text.trim();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final commands = _commands;
    if (commands != null) {
      final result = await _request({'type': 'dispose'});
      if (result['ok'] != true) {
        throw AiEngineException(
          result['error'] as String? ?? 'Could not dispose the local model.',
        );
      }
    }
    _worker?.kill(priority: Isolate.immediate);
    _responses?.close();
    _workerErrors?.close();
    _worker = null;
    _commands = null;
  }

  Future<void> _startAndInitialize() async {
    await _ensureWorker();
    final modelPath = AiConfig.locateModel().absolute.path;
    final libraryPath = AiConfig.locateLibrary().absolute.path;
    final result = await _request({
      'type': 'initialize',
      'modelPath': modelPath,
      'libraryPath': libraryPath,
    });
    if (result['ok'] != true) {
      throw AiEngineException(
        result['error'] as String? ?? 'Could not initialize the local model.',
      );
    }
  }

  Future<void> _ensureWorker() {
    return _workerStart ??= _spawnWorker();
  }

  Future<void> _spawnWorker() async {
    _responses = ReceivePort();
    _workerErrors = ReceivePort();
    final startup = Completer<void>();
    _responses!.listen((message) {
      if (message is SendPort) {
        _commands = message;
        if (!startup.isCompleted) startup.complete();
      } else {
        _handleResponse(message);
      }
    });
    _workerErrors!.listen((message) {
      final detail = message is List && message.length > 1
          ? message[1].toString()
          : 'The local AI worker stopped unexpectedly.';
      _failPending(AiEngineException(detail));
    });
    _worker = await Isolate.spawn(
      _aiWorkerMain,
      _responses!.sendPort,
      onError: _workerErrors!.sendPort,
      onExit: _workerErrors!.sendPort,
      errorsAreFatal: false,
    );
    await startup.future;
  }

  Future<Map<String, Object?>> _request(Map<String, Object?> request) {
    final commands = _commands;
    if (commands == null) {
      return Future.error(
        const AiEngineException('The local AI worker is not available.'),
      );
    }
    final id = ++_nextRequestId;
    final completer = Completer<Map<String, Object?>>();
    _pending[id] = completer;
    commands.send({...request, 'id': id});
    return completer.future.then((result) {
      final error = result['error'];
      if (error is String) {
        if (result['errorType'] == 'cancelled') {
          throw const AiCancelledException();
        }
        throw AiEngineException(error);
      }
      return result;
    });
  }

  void _handleResponse(dynamic message) {
    if (message is! Map) return;
    final id = message['id'];
    if (id is! int) return;
    final completer = _pending.remove(id);
    if (completer == null || completer.isCompleted) return;
    completer.complete(Map<String, Object?>.from(message));
  }

  void _failPending(Object error) {
    for (final completer in _pending.values) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    _pending.clear();
  }
}

void _aiWorkerMain(SendPort parentPort) {
  final incoming = ReceivePort();
  parentPort.send(incoming.sendPort);
  LocalAiNative? native;

  incoming.listen((dynamic message) {
    if (message is! Map) return;
    final request = Map<String, Object?>.from(message);
    final id = request['id'];
    if (id is! int) return;
    try {
      switch (request['type']) {
        case 'initialize':
          native ??= LocalAiNative.open(
            request['libraryPath']! as String,
            request['modelPath']! as String,
          );
          parentPort.send({'id': id, 'ok': true});
          break;
        case 'generate':
          final engine = native;
          if (engine == null) {
            throw const AiEngineException('The local model is not initialized.');
          }
          final text = engine.generate(
            request['prompt']! as String,
            request['maxTokens']! as int,
          );
          parentPort.send({'id': id, 'text': text});
          break;
        case 'dispose':
          native?.dispose();
          native = null;
          parentPort.send({'id': id, 'ok': true});
          incoming.close();
          break;
        default:
          throw const AiEngineException('Unknown local AI worker command.');
      }
    } catch (error) {
      parentPort.send({
        'id': id,
        'error': error.toString(),
        'errorType': error is AiCancelledException ? 'cancelled' : 'error',
      });
    }
  });
}

class LocalAiNative {
  LocalAiNative._(this._library, this._handle);

  final DynamicLibrary _library;
  final Pointer<Void> _handle;

  late final _AllocateDart _allocate = _library
      .lookupFunction<_AllocateNative, _AllocateDart>('memo_ai_allocate');
  late final _ReleaseDart _release = _library
      .lookupFunction<_ReleaseNative, _ReleaseDart>('memo_ai_release');
  late final _GenerateDart _generate = _library
      .lookupFunction<_GenerateNative, _GenerateDart>('memo_ai_generate');
  late final _DestroyDart _destroy = _library
      .lookupFunction<_DestroyNative, _DestroyDart>('memo_ai_destroy');

  static LocalAiNative open(String libraryPath, String modelPath) {
    final library = DynamicLibrary.open(libraryPath);
    final allocate = library
        .lookupFunction<_AllocateNative, _AllocateDart>('memo_ai_allocate');
    final release = library
        .lookupFunction<_ReleaseNative, _ReleaseDart>('memo_ai_release');
    final create = library.lookupFunction<_CreateNative, _CreateDart>(
      'memo_ai_create',
    );
    final error = allocate(2048);
    final path = _allocateCString(allocate, modelPath);
    try {
      error.asTypedList(2048).fillRange(0, 2048, 0);
      final handle = create(path, error, 2048);
      if (handle == nullptr) {
        throw AiEngineException(_readCString(error, 2048));
      }
      return LocalAiNative._(library, handle);
    } finally {
      release(path.cast());
      release(error.cast());
    }
  }

  String generate(String prompt, int maxTokens) {
    const outputCapacity = 48 * 1024;
    const errorCapacity = 2048;
    final output = _allocate(outputCapacity);
    final error = _allocate(errorCapacity);
    final promptPointer = _allocateCString(_allocate, prompt);
    try {
      output.asTypedList(outputCapacity).fillRange(0, outputCapacity, 0);
      error.asTypedList(errorCapacity).fillRange(0, errorCapacity, 0);
      final result = _generate(
        _handle,
        promptPointer,
        maxTokens,
        output,
        outputCapacity,
        error,
        errorCapacity,
      );
      if (result == 2) throw const AiCancelledException();
      if (result != 0) {
        throw AiEngineException(_readCString(error, errorCapacity));
      }
      return _readCString(output, outputCapacity);
    } finally {
      _release(promptPointer.cast());
      _release(output.cast());
      _release(error.cast());
    }
  }

  void dispose() => _destroy(_handle);
}

Pointer<Uint8> _allocateCString(_AllocateDart allocate, String value) {
  final encoded = utf8.encode(value);
  final pointer = allocate(encoded.length + 1);
  pointer.asTypedList(encoded.length + 1)
    ..setRange(0, encoded.length, encoded)
    ..[encoded.length] = 0;
  return pointer;
}

String _readCString(Pointer<Uint8> pointer, int capacity) {
  final bytes = pointer.asTypedList(capacity);
  var end = 0;
  while (end < capacity && bytes[end] != 0) {
    end++;
  }
  return utf8.decode(bytes.sublist(0, end), allowMalformed: true);
}

typedef _AllocateNative = Pointer<Uint8> Function(Uint64);
typedef _AllocateDart = Pointer<Uint8> Function(int);
typedef _ReleaseNative = Void Function(Pointer<Void>);
typedef _ReleaseDart = void Function(Pointer<Void>);
typedef _CreateNative =
    Pointer<Void> Function(Pointer<Uint8>, Pointer<Uint8>, Int32);
typedef _CreateDart = Pointer<Void> Function(
  Pointer<Uint8>,
  Pointer<Uint8>,
  int,
);
typedef _GenerateNative =
    Int32 Function(
      Pointer<Void>,
      Pointer<Uint8>,
      Int32,
      Pointer<Uint8>,
      Int32,
      Pointer<Uint8>,
      Int32,
    );
typedef _GenerateDart =
    int Function(
      Pointer<Void>,
      Pointer<Uint8>,
      int,
      Pointer<Uint8>,
      int,
      Pointer<Uint8>,
      int,
    );
typedef _DestroyNative = Void Function(Pointer<Void>);
typedef _DestroyDart = void Function(Pointer<Void>);
typedef _CancelNative = Void Function();
typedef _CancelDart = void Function();

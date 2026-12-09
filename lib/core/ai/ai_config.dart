import 'dart:io';

import 'ai_exceptions.dart';

class AiConfig {
  const AiConfig._();

  static const modelFilename = 'qwen2.5-3b-instruct-q4_k_m.gguf';
  static const libraryFilename = 'memo_ai.dll';
  static const contextSize = 4096;
  static const maxGeneratedTokens = 384;
  static const maxRetrievedRecords = 6;
  static const maxSummaryRetrievedRecords = 12;

  static File locateModel() {
    final executableDirectory = File(Platform.resolvedExecutable).parent;
    final currentDirectory = Directory.current;
    final candidates = [
      File('${executableDirectory.path}${Platform.pathSeparator}$modelFilename'),
      File(
        '${currentDirectory.path}${Platform.pathSeparator}model'
        '${Platform.pathSeparator}$modelFilename',
      ),
      File(
        '${currentDirectory.path}${Platform.pathSeparator}models'
        '${Platform.pathSeparator}$modelFilename',
      ),
    ];

    for (final candidate in candidates) {
      if (candidate.existsSync()) return candidate;
    }

    throw AiModelNotFoundException(
      'The local model "$modelFilename" was not found. Place it beside the '
      'application or in the project model folder.',
    );
  }

  static File locateLibrary() {
    final executableDirectory = File(Platform.resolvedExecutable).parent;
    final library = File(
      '${executableDirectory.path}${Platform.pathSeparator}$libraryFilename',
    );
    if (!library.existsSync()) {
      throw AiEngineException(
        'The local inference library "$libraryFilename" is missing.',
      );
    }
    return library;
  }
}

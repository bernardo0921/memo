class AiEngineException implements Exception {
  const AiEngineException(this.message);

  final String message;

  @override
  String toString() => message;
}

class AiModelNotFoundException extends AiEngineException {
  const AiModelNotFoundException(super.message);
}

class AiCancelledException extends AiEngineException {
  const AiCancelledException() : super('The local response was cancelled.');
}

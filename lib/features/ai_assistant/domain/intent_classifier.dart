enum AssistantIntent {
  greeting,
  journalLookup,
  conversationRecall,
  deviceDateTime,
  generalConversation,
}

/// Classifies a message locally before any diary retrieval or model call.
class IntentClassifier {
  const IntentClassifier();

  AssistantIntent classify(String message) {
    final text = message.trim().toLowerCase();
    final normalized = text
        .replaceAll(RegExp(r'[^a-z0-9\s\x27]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    if (RegExp(
      r'^(hi|hello|hey|hiya|howdy|good morning|good afternoon|good evening)( there)?( memo)?$',
    ).hasMatch(normalized)) {
      return AssistantIntent.greeting;
    }
    if (RegExp(
      r"\b(what(?:'s| is)\s+(?:today's\s+date|the\s+date|the\s+time|today)|what\s+day\s+is\s+(?:it|today)|current\s+(?:date|time))\b",
    ).hasMatch(text)) {
      return AssistantIntent.deviceDateTime;
    }
    if (RegExp(
      r'\b(this chat|this conversation|our chat|our conversation|just said|just discussed|what did we talk about)\b',
    ).hasMatch(text)) {
      return AssistantIntent.conversationRecall;
    }

    final explicitlyPersonal = RegExp(
      r'\b(my journal|my diary|my entries|my notes|my email|my friend|my colleague|my manager|my nickname|journal entry|diary entry|what did i|when did i|where did i|who did i|what have i|what was i|what were we|what did we|when did we|remember when|last time i|recently i|yesterday i|last week i)\b',
    ).hasMatch(text);
    final firstPersonFactQuestion =
        RegExp(r'\b(i|me|my|mine|we|us|our|ours)\b').hasMatch(text) &&
        RegExp(
          r'\b(what|who|where|when|which|how|day|date|did|have|was|were|happen|happened|meet|met|visit|visited|work|worked|attend|attended|do)\b',
        ).hasMatch(text);
    if (explicitlyPersonal || firstPersonFactQuestion) {
      return AssistantIntent.journalLookup;
    }
    return AssistantIntent.generalConversation;
  }
}

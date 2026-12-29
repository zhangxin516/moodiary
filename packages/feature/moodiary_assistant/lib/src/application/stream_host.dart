import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/assistant.dart';

/// Keeps an in-flight answer alive after the user leaves the chat page.
///
/// The stream used to live inside the page's State, so `dispose()` cancelled it
/// and a half-written answer died the moment you switched tabs. The host is a
/// plain process-wide singleton: it owns the subscription, buffers every event
/// it has seen, and lets a freshly built page replay that buffer, so returning
/// to the conversation shows the answer continuing (or already finished) instead
/// of a stub.
///
/// It is deliberately *not* a provider: nothing here depends on widget state,
/// and the log can be read by any page that attaches.
class AssistantStreamHost extends ChangeNotifier {
  AssistantStreamHost._();

  static final AssistantStreamHost instance = AssistantStreamHost._();

  StreamSubscription<AssistantStreamEvent>? _sub;

  final List<AssistantStreamEvent> _events = [];

  bool _done = false;
  Object? _error;
  String _sessionKey = '';

  /// Every event this run has produced, in order. A page keeps its own cursor
  /// and applies whatever it has not seen yet.
  List<AssistantStreamEvent> get events => List.unmodifiable(_events);

  /// True while an answer is still being produced (or waiting to be replayed).
  bool get busy => !_done;

  bool get finished => _done;

  /// The error that ended the run, if any.
  Object? get error => _error;

  /// Which conversation this run belongs to, so a page showing another session
  /// does not adopt it.
  String get sessionKey => _sessionKey;

  /// Starts a run. Returns false when one is already in flight — two answers at
  /// once would fight over the same conversation.
  bool start({
    required String sessionKey,
    required Stream<AssistantStreamEvent> stream,
  }) {
    if (!_done) return false;
    _sessionKey = sessionKey;
    _events.clear();
    _error = null;
    _done = false;
    _sub = stream.listen(
      (event) {
        _events.add(event);
        notifyListeners();
      },
      onError: (Object e) {
        _error = e;
        _done = true;
        _sub = null;
        notifyListeners();
      },
      onDone: () {
        _done = true;
        _sub = null;
        notifyListeners();
      },
      cancelOnError: true,
    );
    return true;
  }

  /// Drops the finished run so the next one can start clean.
  void reset() {
    if (!_done) return;
    _sessionKey = '';
    _events.clear();
    _error = null;
    notifyListeners();
  }

  /// Stops the run for good (used when the conversation is deleted).
  Future<void> cancel() async {
    final sub = _sub;
    _sub = null;
    _done = true;
    await sub?.cancel();
    notifyListeners();
  }
}

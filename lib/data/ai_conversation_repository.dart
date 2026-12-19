import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ai/ai_conversation.dart';
import '../app/nauterm_log.dart';
import 'nauterm_data_store.dart';

/// Owns AI conversation persistence timing and database operations.
class AiConversationRepository {
  AiConversationRepository({required this._dataStore});

  static const Duration _saveDebounce = Duration(milliseconds: 400);

  final NautermDataStore? Function() _dataStore;
  final Map<AiConversationController, VoidCallback> _listeners = {};
  final Map<AiConversationController, Timer> _saveTimers = {};

  Set<AiConversationController> get watchedConversations =>
      _listeners.keys.toSet();

  // Ownership follows the live controllers, so switching history, clearing a
  // chat or closing its workspace releases it without a separate lock table.
  AiConversationController? ownerOf(String? uuid) => uuid == null
      ? null
      : _listeners.keys.where((chat) => chat.persistenceId == uuid).firstOrNull;

  void watch(AiConversationController conversation) {
    if (_listeners.containsKey(conversation)) return;
    void listener() => scheduleSave(conversation);
    _listeners[conversation] = listener;
    conversation.addListener(listener);
  }

  void scheduleSave(AiConversationController conversation) {
    _saveTimers.remove(conversation)?.cancel();
    if (!_canSave(conversation)) return;
    _saveTimers[conversation] = Timer(_saveDebounce, () {
      _saveTimers.remove(conversation);
      saveNow(conversation);
    });
  }

  bool saveNow(AiConversationController conversation) {
    _saveTimers.remove(conversation)?.cancel();
    if (!_listeners.containsKey(conversation)) return false;
    if (conversation.sending || conversation.hasRunningTerminalCommand) {
      return false;
    }
    if (conversation.hasSaveConflict) return false;
    if (!conversation.hasUnsavedContent) return true;
    final store = _dataStore();
    if (store == null) return false;
    try {
      conversation.saveTo(store, scope: 'workspace');
      return true;
    } on Object catch (error, stackTrace) {
      NautermLog.warning(
        'ai',
        'Unable to save AI conversation.',
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  void release(AiConversationController conversation) {
    conversation.prepareForClose();
    saveNow(conversation);
    final listener = _listeners.remove(conversation);
    if (listener != null) conversation.removeListener(listener);
  }

  Future<List<AiConversationEntry>> loadHistory(
    AiConversationController conversation,
  ) async {
    _saveTimers.remove(conversation)?.cancel();
    if (!saveNow(conversation)) {
      throw StateError('Unable to save the current AI conversation.');
    }
    final store = _dataStore();
    if (store == null) return const [];
    // Include terminal conversations saved before the workspace-wide assistant.
    return store.listAiConversations(limit: 100);
  }

  Future<bool> openHistory(
    AiConversationController conversation,
    AiConversationEntry entry,
  ) async {
    final uuid = entry.uuid;
    if (uuid == null) return false;
    final owner = ownerOf(uuid);
    if (owner != null) return identical(owner, conversation);
    if (!saveNow(conversation)) return false;
    final stored = _dataStore()?.getAiConversation(uuid);
    return stored != null && conversation.load(stored);
  }

  bool deleteHistory(
    AiConversationController conversation,
    AiConversationEntry entry,
  ) {
    final uuid = entry.uuid;
    final store = _dataStore();
    final expected = entry.fingerprint;
    final owner = ownerOf(uuid);
    if (uuid == null ||
        expected == null ||
        store == null ||
        (owner != null && !identical(owner, conversation)) ||
        (owner != null &&
            (owner.hasUnsavedContent ||
                owner.sending ||
                owner.hasRunningTerminalCommand))) {
      return false;
    }
    final deleted = store.deleteAiConversation(uuid, expected);
    if (deleted && conversation.persistenceId == uuid) conversation.clear();
    return deleted;
  }

  void dispose() {
    for (final timer in _saveTimers.values) {
      timer.cancel();
    }
    _saveTimers.clear();
    for (final entry in _listeners.entries.toList(growable: false)) {
      entry.key.removeListener(entry.value);
    }
    _listeners.clear();
  }

  bool _canSave(AiConversationController conversation) {
    return !conversation.sending &&
        !conversation.hasRunningTerminalCommand &&
        !conversation.hasSaveConflict &&
        conversation.hasUnsavedContent;
  }
}

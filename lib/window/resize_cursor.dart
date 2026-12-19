import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

MouseCursor cornerResizeCursor(Alignment corner) {
  final descending = corner.x == corner.y;
  // Flutter's macOS embedder maps both diagonal resize cursors to the arrow.
  if (defaultTargetPlatform == TargetPlatform.macOS) {
    return descending
        ? const _MacResizeCursor(SystemMouseCursors.resizeUpLeftDownRight)
        : const _MacResizeCursor(SystemMouseCursors.resizeUpRightDownLeft);
  }
  return descending
      ? SystemMouseCursors.resizeUpLeftDownRight
      : SystemMouseCursors.resizeUpRightDownLeft;
}

class _MacResizeCursor extends MouseCursor {
  const _MacResizeCursor(this.systemCursor);

  final SystemMouseCursor systemCursor;

  @override
  String get debugDescription => systemCursor.kind;

  @override
  MouseCursorSession createSession(int device) =>
      _MacResizeCursorSession(this, device, systemCursor.kind);
}

class _MacResizeCursorSession extends MouseCursorSession {
  _MacResizeCursorSession(super.cursor, super.device, this.kind);

  static const _channel = MethodChannel('com.korvect.nauterm/mouse_cursor');
  final String kind;

  @override
  Future<void> activate() =>
      _channel.invokeMethod<void>('activateResizeCursor', kind);

  @override
  void dispose() {
    // Flutter activates the next cursor as the pointer leaves the grip.
  }
}

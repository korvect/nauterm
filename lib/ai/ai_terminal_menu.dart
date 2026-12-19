import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/nauterm_context_menu.dart';
import 'ai_capabilities.dart';
import 'ai_conversation.dart';

enum AiTerminalAction { connect, disconnect, includeOutput, excludeOutput }

/// All entry points act on the target that opened the menu, even if focus moves.
class AiTerminalMenu {
  const AiTerminalMenu(
    this.chat,
    this.target, {
    this.reveal,
    this.initialRecentOutput,
  });
  final AiConversationController chat;
  final AiTerminalBinding target;
  final VoidCallback? reveal;
  final bool Function()? initialRecentOutput;

  bool get linked => chat.attachedTerminals.any((item) => item.id == target.id);
  bool get locked => chat.sending || chat.hasUnresolvedTerminalCommands;

  List<NautermContextMenuEntry<AiTerminalAction>> get entries {
    final selected = linked;
    final available = target.controller != null;
    final output = chat.includesRecentOutput(target.id);
    return [
      NautermContextMenuAction(
        value: selected
            ? AiTerminalAction.disconnect
            : AiTerminalAction.connect,
        label: 'ai.action.connectTerminal',
        icon: LucideIcons.link,
        selected: selected,
        enabled: !locked && (selected || available),
      ),
      NautermContextMenuAction(
        value: output
            ? AiTerminalAction.excludeOutput
            : AiTerminalAction.includeOutput,
        label: 'ai.label.recentOutput',
        icon: LucideIcons.paperclip,
        selected: output,
        enabled: !locked && selected && (output || available),
      ),
    ];
  }

  void apply(AiTerminalAction action) {
    if (locked) return;
    if (action == AiTerminalAction.includeOutput ||
        action == AiTerminalAction.excludeOutput) {
      final enabled = action == AiTerminalAction.includeOutput;
      if (!linked || (enabled && target.controller == null)) return;
      chat.setRecentOutput(target.id, enabled);
    } else {
      if (linked != (action == AiTerminalAction.disconnect)) return;
      if (!linked && target.controller == null) return;
      chat.toggleTerminal(
        target,
        initialRecentOutput: initialRecentOutput?.call() ?? false,
      );
    }
    if (action == AiTerminalAction.connect) reveal?.call();
  }

  Future<void> show(
    BuildContext context,
    Offset position, {
    NautermContextMenuStyle? style,
  }) async {
    final action = await showNautermContextMenu<AiTerminalAction>(
      context: context,
      position: position,
      style: style,
      entries: entries,
      width: 228,
    );
    if (context.mounted && action != null) apply(action);
  }
}

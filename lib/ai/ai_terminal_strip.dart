import 'dart:math' as math;

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../app/nauterm_localizations.dart';
import '../ui/nauterm_context_menu.dart';
import '../ui/nauterm_typography.dart';
import '../ui/terminal_orb.dart';
import 'ai_terminal_menu.dart';
import 'ai_capabilities.dart';

const _slot = 26.0;
const _row = 30.0;
const _dividerWidth = 13.0;
const _motion = Duration(milliseconds: 180);

class AiTerminalBar extends StatelessWidget {
  const AiTerminalBar({
    super.key,
    required this.pickerKey,
    required this.color,
    required this.onSelect,
    required this.strip,
  });

  final GlobalKey pickerKey;
  final Color color;
  final VoidCallback? onSelect;
  final AiTerminalStrip? strip;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 4, 8, 4),
    child: Stack(
      children: [
        strip ??
            SizedBox(
              width: double.infinity,
              height: _row,
              child: Padding(
                padding: const EdgeInsets.only(left: 6, right: _slot + 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    context.tr('ai.action.selectTerminals'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: color, fontSize: 12),
                  ),
                ),
              ),
            ),
        Positioned(
          right: 0,
          top: 0,
          child: _TerminalBarButton(
            key: pickerKey,
            width: _slot,
            tooltip: context.tr('ai.action.selectTerminals'),
            color: color,
            onPressed: onSelect,
            child: const Icon(LucideIcons.squareTerminal, size: 16),
          ),
        ),
      ],
    ),
  );
}

class _TerminalBarButton extends StatelessWidget {
  const _TerminalBarButton({
    super.key,
    required this.width,
    required this.tooltip,
    required this.color,
    required this.onPressed,
    required this.child,
    this.ink = true,
  });

  final double width;
  final String tooltip;
  final Color color;
  final VoidCallback? onPressed;
  final Widget child;
  final bool ink;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: _row,
    width: width,
    child: Center(
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        color: color,
        disabledColor: color.withValues(alpha: .38),
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tightFor(width: width, height: _slot),
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.standard,
          hoverColor: ink ? color.withValues(alpha: .12) : Colors.transparent,
          highlightColor: ink
              ? color.withValues(alpha: .16)
              : Colors.transparent,
          splashFactory: ink ? null : NoSplash.splashFactory,
          focusColor: color.withValues(alpha: .16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
        icon: child,
      ),
    ),
  );
}

class AiTerminalStrip extends StatefulWidget {
  const AiTerminalStrip({
    super.key,
    required this.terminals,
    required this.foreground,
    required this.muted,
    required this.onRemove,
    required this.menuFor,
    this.menuStyle,
  });

  final List<AiTerminalBinding> terminals;
  final Color foreground;
  final Color muted;
  final ValueChanged<AiTerminalBinding>? onRemove;
  final AiTerminalMenu Function(AiTerminalBinding) menuFor;
  final NautermContextMenuStyle? menuStyle;

  @override
  State<AiTerminalStrip> createState() => _AiTerminalStripState();
}

class _AiTerminalStripState extends State<AiTerminalStrip> {
  String? _open;
  String? _hover;
  ({int columns, int rest, int slot})? _anchor;
  bool _expanded = false;
  final _scroll = ScrollController(keepScrollOffset: false);
  (String?, int)? _lastPill;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  // A resize or expanding the strip can reveal a previously hidden row.
  void _revealPill(int row, Duration duration) {
    final pill = (_open, row);
    if (_lastPill == pill) return;
    _lastPill = pill;
    if (_open == null || row == 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _lastPill != pill) return;
      final position = _scroll.position;
      final offset = position.pixels.clamp(
        row * _row - position.viewportDimension,
        (row - 1) * _row,
      );
      if (offset == position.pixels) return;
      if (duration == Duration.zero) {
        _scroll.jumpTo(offset);
      } else {
        _scroll.animateTo(
          offset,
          duration: duration,
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  @override
  void didUpdateWidget(AiTerminalStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.terminals.any((t) => t.id == _open)) _open = null;
    if (_open == null ||
        oldWidget.terminals.length != widget.terminals.length) {
      _anchor = null;
    }
    if (!widget.terminals.any((t) => t.id == _hover)) _hover = null;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.terminals.isEmpty) return const SizedBox.shrink();
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : _motion;
    return LayoutBuilder(
      builder: (context, constraints) =>
          _layout(context, constraints.maxWidth, duration),
    );
  }

  Widget _layout(BuildContext context, double width, Duration duration) {
    final terminals = widget.terminals;
    final active = terminals.indexWhere((t) => t.id == _open);
    final hovered = terminals.indexWhere((t) => t.id == _hover);
    // The picker stays at the right of the first row. Keep the same
    // first-row capacity when the count disappears on expansion.
    int slots(double available) => math.max(1, (available / _slot).floor());
    final capacity = slots(width - _slot - 4);
    final span = active < 0 ? 1 : math.min(6, capacity);
    final overflow = terminals.length + span - 1 > capacity;
    final expanded = overflow && _expanded;
    final hasCountSpace = width >= 4 * _slot + _dividerWidth;
    final toggleWidth = hasCountSpace ? 2 * _slot : _slot;
    final columns = overflow
        ? slots(width - _slot - _dividerWidth - toggleWidth)
        : capacity;
    final rest = slots(width);
    int row(int slot) => slot < columns ? 0 : 1 + (slot - columns) ~/ rest;
    int column(int slot) => slot < columns ? slot : (slot - columns) % rest;

    // The previous pill may have moved this dot to a later row.
    final anchor =
        expanded && _anchor?.columns == columns && _anchor?.rest == rest
        ? _anchor!.slot
        : active;
    final clickedRow = expanded ? row(anchor) : 0;
    final extra = math.min(span, clickedRow == 0 ? columns : rest) - 1;
    final first = expanded ? 0 : math.max(0, active + extra + 1 - columns);
    final end = expanded
        ? terminals.length
        : math.min(terminals.length, first + columns - extra);
    final pill = expanded
        ? math.min(anchor, columns + clickedRow * rest - extra - 1)
        : active - first;
    int slot(int index) {
      if (active < 0) return index - first;
      if (index == active) return pill;
      final dot = index - first - (index > active ? 1 : 0);
      return dot < pill ? dot : dot + 1 + extra;
    }

    final hoveredSlot = hovered >= first && hovered < end ? slot(hovered) : -1;
    bool neighbor(int position) =>
        hoveredSlot >= 0 &&
        row(hoveredSlot) == row(position) &&
        (position == hoveredSlot - 1 ||
            position == hoveredSlot + 1 + (hovered == active ? extra : 0));
    final rows = row(math.max(end - first, pill + 1) + extra - 1) + 1;
    _revealPill(row(pill), duration);
    final firstRow = <Widget>[];
    final otherRows = <Widget>[];
    for (final i in [
      for (var i = first; i < end; i++)
        if (i != active) i,
      if (active >= 0) active,
    ]) {
      final position = slot(i);
      final line = row(position);
      (line == 0 ? firstRow : otherRows).add(
        AnimatedPositioned(
          key: ValueKey('ai-attached-${terminals[i].id}'),
          duration: duration,
          curve: Curves.easeOutCubic,
          top: line == 0 ? 0 : (line - 1) * _row,
          left: column(position) * _slot,
          width: i == active ? _slot * (1 + extra) : _slot,
          height: _row,
          child: _item(
            context,
            terminals[i],
            duration,
            open: i == active,
            neighbor: neighbor(position),
            onTap: () => setState(() {
              _open = i == active ? null : terminals[i].id;
              _anchor = expanded && i != active
                  ? (columns: columns, rest: rest, slot: position)
                  : null;
            }),
          ),
        ),
      );
    }
    final showCount = !expanded && hasCountSpace;
    return AnimatedSize(
      duration: duration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topLeft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: _slot),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: _row,
                    child: Stack(children: firstRow),
                  ),
                ),
                if (overflow) ...[
                  _toggle(
                    context,
                    duration,
                    expanded: expanded,
                    showCount: showCount,
                    hidden: terminals.length - (end - first),
                  ),
                  SizedBox(
                    height: 14,
                    child: VerticalDivider(
                      width: _dividerWidth,
                      thickness: 1,
                      color: widget.muted.withValues(alpha: .28),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (rows > 1)
            SizedBox(
              height: math.min(2, rows - 1) * _row,
              child: SingleChildScrollView(
                controller: _scroll,
                child: SizedBox(
                  height: (rows - 1) * _row,
                  child: Stack(children: otherRows),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _toggle(
    BuildContext context,
    Duration duration, {
    required bool expanded,
    required bool showCount,
    required int hidden,
  }) => _TerminalBarButton(
    ink: false,
    key: const ValueKey('ai-attached-toggle'),
    width: showCount ? 2 * _slot : _slot,
    tooltip: context.tr(
      expanded ? 'common.action.collapse' : 'common.action.expand',
    ),
    color: widget.muted,
    onPressed: () => setState(() {
      _expanded = !expanded;
      _anchor = null;
      _hover = null;
    }),
    child: Row(
      children: [
        Expanded(
          child: !showCount
              ? const SizedBox.shrink()
              : FittedBox(
                  alignment: Alignment.centerRight,
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '+$hidden',
                    style: TextStyle(color: widget.muted, fontSize: 12),
                  ),
                ),
        ),
        SizedBox(
          width: _slot,
          child: AnimatedRotation(
            turns: expanded ? .5 : 0,
            duration: duration,
            curve: Curves.easeOutCubic,
            child: const Icon(LucideIcons.chevronDown, size: 14),
          ),
        ),
      ],
    ),
  );

  Widget _item(
    BuildContext context,
    AiTerminalBinding terminal,
    Duration duration, {
    required bool open,
    required bool neighbor,
    required VoidCallback onTap,
  }) {
    final id = terminal.id;
    final hovered = _hover == id;
    final controller = terminal.controller;
    final color = controller == null ? widget.muted : terminalOrbColor(id);
    final ssh = controller?.sshProfile;
    final telnet = controller?.telnetProfile;
    final tooltip = [
      terminal.displayName,
      if (ssh != null) '${ssh.username}@${ssh.host}:${ssh.port}',
      if (telnet != null) '${telnet.host}:${telnet.port}',
      context.tr(
        controller == null
            ? 'ai.label.requestUnavailable'
            : 'common.label.connected',
      ),
    ].join('\n');
    final diameter = open
        ? 14.0
        : hovered
        ? 20.0
        : neighbor
        ? 17.0
        : 14.0;
    final dot = SizedBox.square(
      dimension: _slot,
      child: Center(
        child: AnimatedContainer(
          key: ValueKey('ai-dot-$id'),
          duration: duration,
          curve: Curves.easeOutCubic,
          width: diameter,
          height: diameter,
          decoration: terminalOrbDecoration(color, online: controller != null),
        ),
      ),
    );
    final toggle = Tooltip(
      message: tooltip,
      child: InkWell(
        hoverColor: Colors.transparent,
        borderRadius: BorderRadius.circular(_slot / 2),
        onTap: onTap,
        child: Row(
          children: [
            dot,
            if (open)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: _slot),
                  child: Text(
                    terminal.label.isEmpty ? id : terminal.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: widget.foreground,
                      fontSize: NautermFontSizes.labelMedium,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = id),
      onExit: (_) {
        if (_hover == id) setState(() => _hover = null);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapUp: (details) => widget
            .menuFor(terminal)
            .show(context, details.globalPosition, style: widget.menuStyle),
        child: Center(
          child: SizedBox(
            height: _slot,
            child: Stack(
              fit: StackFit.expand,
              children: [
                AnimatedContainer(
                  duration: duration,
                  decoration: terminalPillDecoration(color, open: open),
                ),
                toggle,
                if (open)
                  Positioned.fill(
                    left: _slot,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: SizedBox.square(
                        dimension: _slot,
                        child: IconButton(
                          key: ValueKey('ai-detach-$id'),
                          tooltip: context.tr('ai.action.removeTerminal'),
                          padding: EdgeInsets.zero,
                          icon: const Icon(LucideIcons.x, size: 13),
                          color: widget.foreground,
                          onPressed: widget.onRemove == null
                              ? null
                              : () => widget.onRemove!(terminal),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

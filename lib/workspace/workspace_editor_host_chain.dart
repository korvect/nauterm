part of 'nauterm_workspace.dart';

Map<String, HostEntry> _sshChainHosts(List<HostEntry> hosts) => {
  for (final host in hosts)
    if (host.uuid != null &&
        host.type == NautermHostType.remote &&
        host.sshEnabled)
      host.uuid!: host,
};

class _HostChainField extends StatelessWidget {
  const _HostChainField({
    required this.hosts,
    required this.hops,
    required this.onTap,
  });

  final List<HostEntry> hosts;
  final List<String> hops;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final size =
        _WorkspaceControlSizeScope.maybeOf(context) ??
        _WorkspaceControlSize.medium;
    final entries = _sshChainHosts(hosts);
    final title = context.tr('workspace.host.chaining');
    final summary = hops.isEmpty
        ? title
        : hops
              .map(
                (id) =>
                    entries[id]?.name ??
                    context.tr('workspace.host.jumpUnavailable'),
              )
              .join(' → ');
    return _WorkspaceFieldFrame(
      key: const ValueKey('host-chain-field'),
      label: '',
      size: size,
      focused: false,
      floatingLabel: false,
      hasContent: true,
      height: size.inputHeight,
      onTap: onTap,
      child: Tooltip(
        message: hops.isEmpty ? title : '$title · $summary',
        child: Text(
          summary,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: hops.isEmpty ? _mutedText : _text,
            fontSize: size.inputFontSize,
            fontWeight: NautermFontWeights.regular,
          ),
        ),
      ),
    );
  }
}

class _HostChainEditor extends StatefulWidget {
  const _HostChainEditor({
    super.key,
    required this.request,
    required this.hosts,
    required this.buildHostSelector,
    required this.onBack,
  });
  final _HostChainEditorRequest request;
  final List<HostEntry> hosts;
  final _BuildDrawerHostSelector buildHostSelector;
  final VoidCallback onBack;

  @override
  State<_HostChainEditor> createState() => _HostChainEditorState();
}

class _HostChainEditorState extends State<_HostChainEditor> {
  late final _hops = [...widget.request.hops];
  final _search = TextEditingController();
  bool _picking = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _move(int from, int? to) => setState(() {
    final id = _hops.removeAt(from);
    if (to != null) _hops.insert(to, id);
  });

  Widget _node(HostEntry? host, int index) {
    final name = host?.name ?? context.tr('workspace.host.jumpUnavailable');
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          if (host != null)
            _hostEntryIcon(host)
          else
            _BrandIcon(icon: LucideIcons.server, color: _orange),
          const SizedBox(width: 10),
          Expanded(
            child: Tooltip(
              message: host?.host == null
                  ? name
                  : '$name · ${host!.host}:${host.port ?? 22}',
              child: Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: host == null ? const Color(0xffe5453d) : _text,
                  fontSize: 13,
                ),
              ),
            ),
          ),
          if (index < _hops.length)
            for (final (icon, tip, to) in [
              if (index > 0)
                (Icons.keyboard_arrow_up, 'workspace.host.moveUp', index - 1),
              if (index + 1 < _hops.length)
                (
                  Icons.keyboard_arrow_down,
                  'workspace.host.moveDown',
                  index + 1,
                ),
              (Icons.close, 'workspace.host.removeJumpHost', null),
            ])
              _WorkspaceDrawerHeaderButton(
                icon: icon,
                tooltip: context.tr(tip),
                onPressed: () => _move(index, to),
              ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final target = widget.request.destination;
    final hosts = _sshChainHosts(widget.hosts)..remove(target.uuid);
    final candidates = {
      for (final host in hosts.values)
        if (host.id != null &&
            host.id != target.id &&
            !_hops.contains(host.uuid))
          host.id!: host.uuid!,
    };
    if (_picking) {
      return widget.buildHostSelector(
        _search,
        () => setState(() => _picking = false),
        (id) {
          final uuid = candidates[id];
          if (uuid == null) return;
          setState(() {
            _hops.insert(0, uuid);
            _picking = false;
          });
        },
        allowed: candidates.keys.toSet(),
      );
    }
    final first = _hops.isEmpty ? target : hosts[_hops.first];
    final canSave =
        !listEquals(_hops, widget.request.hops) &&
        _hops.every(hosts.containsKey);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: _workspaceDrawerHeaderHeight,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _card,
            border: Border(bottom: BorderSide(color: _sidebarDivider)),
          ),
          child: Row(
            children: [
              _WorkspaceDrawerHeaderButton(
                icon: LucideIcons.arrowLeft,
                tooltip: context.tr('common.action.back'),
                onPressed: widget.onBack,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _WorkspaceDrawerHeaderTitle(
                  title: context.tr('workspace.host.editChain'),
                ),
              ),
              TextButton(
                onPressed: !canSave
                    ? null
                    : () {
                        widget.request.onApply(List.unmodifiable(_hops));
                        widget.onBack();
                      },
                child: Text(context.tr('common.action.save')),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _WorkspaceFormSection(
                children: [
                  Text(
                    context.tr(
                      'workspace.host.chainHint',
                      args: {
                        'host':
                            first?.name ??
                            context.tr('workspace.host.jumpUnavailable'),
                      },
                    ),
                    style: TextStyle(color: _text, fontSize: 13, height: 1.5),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: candidates.isEmpty
                          ? null
                          : () {
                              _search.clear();
                              setState(() => _picking = true);
                            },
                      child: Text(context.tr('workspace.label.addHost')),
                    ),
                  ),
                ],
              ),
              for (int i = 0; i <= _hops.length; i++) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  child: Icon(
                    LucideIcons.arrowDown,
                    color: _mutedText,
                    size: 16,
                  ),
                ),
                _node(i == _hops.length ? target : hosts[_hops[i]], i),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xffe5453d),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: _hops.isEmpty ? null : () => setState(_hops.clear),
            child: Text(context.tr('common.action.clear')),
          ),
        ),
      ],
    );
  }
}

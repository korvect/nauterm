part of 'nauterm_workspace.dart';

const _workspacePanelTransitionDuration = Duration(milliseconds: 180);
const _workspacePanelTransitionCurve = Curves.easeInOutCubic;

@visibleForTesting
bool shouldUseTerminalChrome({
  required bool terminalPageVisible,
  required TerminalConnectionPhase phase,
  required bool hasConnectedOnce,
}) {
  return terminalPageVisible &&
      (phase == TerminalConnectionPhase.connected || hasConnectedOnce);
}

extension _NautermWorkspaceRendering on _NautermWorkspaceState {
  void _handleTerminalBell(_TerminalTab tab) {
    if (!terminalBellConfig.tabIndicator || tab.bellIndicator) return;
    _setWorkspaceState(() => tab.bellIndicator = true);
  }

  Widget _buildTopBar(_TerminalTab? selectedTerminalTab) {
    Widget buildTopBar() {
      final aiAssistantAvailable = _aiAssistantAvailable(selectedTerminalTab);
      final terminalToolsAvailable =
          aiAssistantAvailable && !_workspaceAssistantScope;
      final assistantOpen = _selectedWorkspace.aiAssistantOpen;
      return _TopBar(
        selectedTab: _tab,
        currentWorkspace: _selectedWorkspace,
        terminalTabs: _terminalTabs,
        selectedTerminalId: _selectedTerminalId,
        selectedTerminalViewId: _selectedTerminalViewId,
        workspacePageActive:
            _tab == _WorkspaceTab.sessions && _workspaceOverviewActive,
        workspacePageEnabled: workspacePageEnabled,
        sftpTabEnabled: sftpTabEnabled,
        terminalTheme: selectedTerminalTab?.theme ?? defaultTerminalTheme,
        terminalChrome: _usesTerminalChrome(selectedTerminalTab),
        connectionPageChrome: _usesConnectionPageChrome(selectedTerminalTab),
        onTabSelected: _selectWorkspaceTab,
        onTerminalTabSelected: _selectTerminalTab,
        onTerminalTabClosed: _closeTerminalTab,
        onWorkspaceSelected: _showSelectedWorkspaceSessions,
        onQuickConnect: _openQuickConnectDialog,
        updateNotice: _updateNotice,
        onUpdateDetails: _showUpdateDetails,
        aiConversation: _selectedWorkspace.aiConversation,
        aiToolbarAnchor: _aiToolbarAnchor,
        aiAssistantAvailable: aiAssistantAvailable,
        aiAssistantOpen: assistantOpen,
        onAiAssistant: () => _toggleAiAssistant(selectedTerminalTab),
        terminalToolsAvailable: terminalToolsAvailable,
        terminalToolsOpen:
            terminalToolsAvailable &&
            (_assistantDocked || selectedTerminalTab!.toolsOpen),
        onTerminalTools: () => _toggleTerminalTools(selectedTerminalTab),
        onStartWindowDrag: widget.onStartWindowDrag,
        onToggleWindowMaximized: widget.onToggleWindowMaximized,
        isFullscreen: isMainWindowFullscreen(),
      );
    }

    final titleListenable = _terminalTitleListenable();
    if (titleListenable == null) {
      return AnimatedBuilder(
        animation: Listenable.merge([
          sftpTabEnabledListenable,
          workspacePageEnabledListenable,
        ]),
        builder: (context, _) => buildTopBar(),
      );
    }

    return AnimatedBuilder(
      animation: Listenable.merge([
        titleListenable,
        sftpTabEnabledListenable,
        workspacePageEnabledListenable,
      ]),
      builder: (context, _) => buildTopBar(),
    );
  }

  Listenable? _terminalTitleListenable() {
    final controllers = [for (final tab in _terminalTabs) ...tab.controllers];
    if (controllers.isEmpty) {
      return null;
    }
    return Listenable.merge(controllers);
  }

  bool _usesTerminalChrome(_TerminalTab? selectedTerminalTab) {
    final controller = selectedTerminalTab?.controller;
    if (controller == null) {
      return false;
    }
    return shouldUseTerminalChrome(
      terminalPageVisible:
          selectedTerminalTab!.pageMode == _TerminalTabPageMode.ssh,
      phase: controller.connectionStatus.phase,
      hasConnectedOnce: controller.hasConnectedOnce,
    );
  }

  bool _usesConnectionPageChrome(_TerminalTab? selectedTerminalTab) {
    if (selectedTerminalTab?.pageMode == _TerminalTabPageMode.sftp) {
      return false;
    }
    final view = selectedTerminalTab?.primaryView.activeTab;
    if (view?.pendingConnection != null) return true;
    if (view?.connectionPageVisible == true) return true;
    final controller = view?.controller;
    if (controller == null) return false;
    return _shouldShowConnectionPage(
      controller,
      controller.connectionStatus,
      controller.sshProfile,
      controller.serialProfile,
      controller.telnetProfile,
    );
  }

  Widget _buildWorkspaceBody(_TerminalTab? selectedTerminalTab) {
    final vaultWorkspace = _WorkspaceItemSelectionScope(
      key: ValueKey('workspace-item-selection:${_section.name}'),
      controller: _itemSelectionControllers[_section]!,
      child: _VaultWorkspace(
        hostsSearchController: _hostsSearchController,
        selectedSection: _section,
        sidebarCollapsed: _workspaceModel.sidebarCollapsed,
        onSidebarCollapsedChanged: (value) =>
            _setWorkspaceState(() => _workspaceModel.sidebarCollapsed = value),
        groups: _groups,
        hosts: _hosts,
        tags: _tagEntries,
        keys: _keys,
        identities: _identities,
        portForwards: _portForwards,
        proxies: _proxies,
        snippetPackages: _snippetPackages,
        snippets: _snippets,
        terminalLogs: _visibleTerminalLogs(),
        terminalLogsHasMore: _terminalLogsHasMore,
        terminalLogsLoading: _terminalLogsLoading,
        terminalLogsLoadError: _terminalLogsLoadError,
        terminalCaptureDiskUsage: _terminalCaptureDiskUsage,
        shellHistory: _shellHistory,
        selectedLogId: _selectedLogId,
        knownHostsText: _knownHostsText,
        loadingData: _loadingData,
        onSectionSelected: (section) {
          _setWorkspaceState(() {
            _section = section;
          });
        },
        onCreateGroup: (parentId) => _createGroup(parentId),
        onCreateHost: (groupId) => _createHost(groupId),
        onImportHosts: _importHosts,
        onExportHosts: _exportHosts,
        onCreateKey: _createKey,
        onCreateCertificate: _createCertificate,
        onCreateFido2Key: _createFido2Key,
        onGenerateKey: _generateKey,
        onCreateIdentity: _createIdentity,
        onCreateSnippet: (packageId) => _createSnippet(packageId),
        onCreateSnippetPackage: _createSnippetPackage,
        onCreatePortForward: _createPortForward,
        onPortForwardEdit: _editPortForward,
        onPortForwardToggle: _togglePortForward,
        onPortForwardDelete: _deleteSelectedPortForwards,
        onCreateProxy: _createProxy,
        onProxyEdit: _editProxy,
        onProxyContextAction: _handleProxyContextAction,
        onProxyContextActions: _handleProxyContextActions,
        onGroupContextAction: _handleGroupContextAction,
        onGroupContextActions: _handleGroupContextActions,
        onHostContextAction: _handleHostContextAction,
        onHostContextActions: _handleHostContextActions,
        onHostConnected: _connectHost,
        onHostQueryConnected: _connectHostQuery,
        onSaveTag: _saveTag,
        onDeleteTag: _deleteTag,
        onSnippetPackageContextAction: _handleSnippetPackageContextAction,
        onSnippetPackageContextActions: _handleSnippetPackageContextActions,
        onSnippetContextAction: _handleSnippetContextAction,
        onSnippetContextActions: _handleSnippetContextActions,
        onSnippetRun: _runSnippet,
        onShowShellHistory: _showShellHistory,
        onLogReplay: _replayTerminalLog,
        onLogSelected: _selectTerminalLog,
        onLogDelete: _deleteTerminalLog,
        onLogExport: _exportTerminalLog,
        onClearLogs: _clearTerminalLogs,
        onLoadMoreLogs: _loadMoreTerminalLogs,
        onRetryLogs: _retryTerminalLogs,
        onImportKnownHosts: _importKnownHosts,
        onKnownHostContextAction: _handleKnownHostContextAction,
        onKnownHostContextActions: _handleKnownHostContextActions,
        onKeyContextAction: _handleKeyContextAction,
        onKeyContextActions: _handleKeyContextActions,
        onIdentityContextAction: _handleIdentityContextAction,
        onIdentityContextActions: _handleIdentityContextActions,
        onOpenSettings: widget.onOpenSettings,
        onOpenLocalTerminal: _openLocalTerminalTab,
        onOpenSerialTerminal: _openSerialConnectionPage,
        currentWorkspaceName: _activeSessionWorkspace.name,
        dataStore: _dataStore,
      ),
    );
    final selectedTerminalPageActive =
        _tab == _WorkspaceTab.sessions &&
        !_workspaceOverviewActive &&
        selectedTerminalTab != null;
    final sftpActive =
        sftpTabEnabled &&
        _tab == _WorkspaceTab.sftp &&
        !selectedTerminalPageActive;
    final terminalToolSftpActive =
        selectedTerminalPageActive &&
        selectedTerminalTab.pageMode == _TerminalTabPageMode.ssh &&
        !_assistantDocked &&
        selectedTerminalTab.toolsOpen &&
        selectedTerminalTab.toolPanelMode == _TerminalToolPanelMode.sftp &&
        _aiTerminalController(selectedTerminalTab)?.sshProfile != null;
    final sftpPane = (_sftpPaneMounted || sftpActive)
        ? _SftpPane(
            key: GlobalObjectKey<_SftpPaneState>(this),
            sessionId: 'workspace:${_activeSessionWorkspace.id}:sftp',
            active: sftpActive,
            groups: _groups,
            hosts: _hosts,
            tags: _tagEntries,
            dataStore: _dataStore,
            connectRequest: _sftpConnectRequest,
            onHostSelected: _connectSftpHostInSftpPage,
            onRemoteConnected: _handleSftpRemoteConnected,
            manageFileDrop: false,
          )
        : null;
    _syncSftpFileDropEnabled(
      sftpActive ||
          terminalToolSftpActive ||
          (_tab == _WorkspaceTab.sessions &&
              !_workspaceOverviewActive &&
              selectedTerminalTab?.pageMode == _TerminalTabPageMode.sftp &&
              selectedTerminalTab?.id == _selectedTerminalId),
    );
    final content = selectedTerminalPageActive
        ? _buildTerminalTabContent(selectedTerminalTab)
        : switch (_tab == _WorkspaceTab.sftp && !sftpTabEnabled
              ? _WorkspaceTab.sessions
              : _tab) {
            _WorkspaceTab.vaults => vaultWorkspace,
            _WorkspaceTab.sftp => const SizedBox.shrink(),
            _WorkspaceTab.sessions => _WorkspaceSessionsScaffold(
              workspaces: _workspaces,
              selectedWorkspaceId: _selectedWorkspaceId,
              onWorkspaceSelected: _selectRuntimeWorkspace,
              onWorkspaceClosed: (workspaceId) =>
                  unawaited(_confirmAndCloseRuntimeWorkspace(workspaceId)),
              onWorkspaceRenamed: (workspaceId) =>
                  unawaited(_renameRuntimeWorkspace(workspaceId)),
              onCreateWorkspace: _createRuntimeWorkspace,
              child: _WorkspaceSessionsPane(
                workspace: _selectedWorkspace,
                selectedTerminalId: _selectedTerminalId,
                onNewTerminal: _openWorkspaceQuickConnectDialog,
                onSessionSelected: _focusWorkspaceSession,
                onSessionOpened: _selectTerminalTab,
                menuFor: (session) => session.replay
                    ? null
                    : _terminalAiMenu(session.primaryView.activeTab),
                sessionBuilder: (session) => _buildTerminalViewLayout(
                  session,
                  session.rootLayout,
                  activateOnPointerDown: false,
                  sftpPageAvailable: false,
                ),
              ),
            ),
          };
    final preserveSelectedTerminalSftp =
        sftpActive &&
        selectedTerminalTab != null &&
        selectedTerminalTab.pageMode == _TerminalTabPageMode.sftp &&
        selectedTerminalTab.sftpPaneMounted;
    final pageKey = preserveSelectedTerminalSftp
        ? 'terminal:${selectedTerminalTab.id}'
        : _workspacePageKey(selectedTerminalTab);
    final pageContent = preserveSelectedTerminalSftp
        ? _buildTerminalTabContent(selectedTerminalTab)
        : content;
    final keepPageContent = !sftpActive || preserveSelectedTerminalSftp;

    return LayoutBuilder(
      builder: (context, _) {
        final editorOpen = _editorStack.isNotEmpty;

        return Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            AnimatedPositioned(
              duration: const Duration(milliseconds: 170),
              curve: Curves.easeOutCubic,
              left: 0,
              top: 0,
              bottom: 0,
              right: editorOpen ? _workspaceEditorDrawerWidth : 0,
              child: ExcludeFocus(
                excluding: editorOpen,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (sftpPane != null)
                      Offstage(
                        offstage: !sftpActive,
                        child: TickerMode(enabled: sftpActive, child: sftpPane),
                      ),
                    if (keepPageContent)
                      Offstage(
                        offstage: sftpActive,
                        child: TickerMode(
                          enabled: !sftpActive,
                          child: KeyedSubtree(
                            key: ValueKey('workspace-top-page:$pageKey'),
                            child: RepaintBoundary(child: pageContent),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            AnimatedPositioned(
              key: const ValueKey('workspace-editor-drawer-position'),
              duration: const Duration(milliseconds: 170),
              curve: Curves.easeOutCubic,
              top: 0,
              bottom: 0,
              right: editorOpen ? 0 : -_workspaceEditorDrawerWidth,
              width: _workspaceEditorDrawerWidth,
              child: ExcludeSemantics(
                excluding: !editorOpen,
                child: IgnorePointer(
                  ignoring: !editorOpen,
                  child: Stack(
                    key: const ValueKey('workspace-editor-drawer-panel'),
                    fit: StackFit.expand,
                    children: [
                      for (final section in _SidebarSection.values)
                        for (
                          var index = 0;
                          index < _editorStackFor(section).length;
                          index++
                        )
                          Offstage(
                            key: ObjectKey(_editorStackFor(section)[index]),
                            offstage:
                                section != _section ||
                                index != _editorStackFor(section).length - 1,
                            child: TickerMode(
                              enabled:
                                  section == _section &&
                                  index == _editorStackFor(section).length - 1,
                              child: FocusScope(
                                onKeyEvent: (_, event) {
                                  if (event is KeyDownEvent &&
                                      event.logicalKey ==
                                          LogicalKeyboardKey.escape &&
                                      section == _section &&
                                      index ==
                                          _editorStackFor(section).length - 1) {
                                    _closeEditor();
                                    return KeyEventResult.handled;
                                  }
                                  return KeyEventResult.ignored;
                                },
                                key: ValueKey(
                                  'workspace-editor-focus-region:${section.name}:$index',
                                ),
                                child: _WorkspaceEditorDrawer(
                                  draft: _editorStackFor(section)[index].draft,
                                  onDiscard: _discardEditor,
                                  request: _editorStackFor(
                                    section,
                                  )[index].request,
                                  groups: _groupEntries,
                                  hosts: _hostEntries,
                                  keys: _keyEntries,
                                  identities: _identityEntries,
                                  tags: _tagEntries,
                                  proxies: _proxyEntries,
                                  snippetPackages: _snippetPackages,
                                  snippets: _snippets,
                                  shellHistory: _shellHistory,
                                  terminalThemeCatalog: _terminalThemeCatalog,
                                  onClose: _closeEditor,
                                  onCreateGroup: _createGroupForEditor,
                                  onCreateGroupFromProtocol:
                                      _createGroupFromProtocol,
                                  onCreateCredential:
                                      _createCredentialForEditor,
                                  onCreateIdentity: _createIdentityForEditor,
                                  onCreateProxy: _createProxyForEditor,
                                  onCreateTag: _createTag,
                                  onCreateSnippet: _createSnippetForEditor,
                                  onCreateSnippetPackage:
                                      _createSnippetPackageForEditor,
                                  onEditChain: _pushEditor,
                                  onEditHostEnvironment:
                                      _editHostEnvironmentForEditor,
                                  onSaveGeneratedKey: _saveGeneratedKey,
                                  onExportKey: _exportKeyToHost,
                                  createKeyExportConnection:
                                      _createKeyExportConnection,
                                  buildKeyExportConnectionPage:
                                      _buildKeyExportConnectionPage,
                                  buildHostSelector:
                                      (search, onBack, onSelected, {allowed}) =>
                                          _SftpHostSelectorPane(
                                            groups: _groups,
                                            hosts: _hosts
                                                .where(
                                                  (host) =>
                                                      host.type == 'remote' &&
                                                      (allowed == null ||
                                                          allowed.contains(
                                                            host.id,
                                                          )),
                                                )
                                                .toList(),
                                            tags: _tagEntries,
                                            searchController: search,
                                            onBack: onBack,
                                            onHostSelected: (host) =>
                                                onSelected(host.id),
                                          ),
                                  onShowNotification: _showWorkspaceMessage,
                                  onSaveGroup: _saveGroup,
                                  onDuplicateGroup: (group) {
                                    _handleGroupContextAction(
                                      _mapGroups([group], _hostEntries).first,
                                      _ContextMenuActionId.duplicate,
                                    );
                                  },
                                  onDeleteGroup: (group) {
                                    () async {
                                      final item = _mapGroups([
                                        group,
                                      ], _hostEntries).first;
                                      await _deleteGroup(item);
                                      if (mounted &&
                                          !_groupEntries.any(
                                            (entry) => entry.id == group.id,
                                          )) {
                                        _closeEditor();
                                      }
                                    }();
                                  },
                                  onSaveHost: _saveHost,
                                  onConnectHost: (host) =>
                                      unawaited(_connectHostEntry(host)),
                                  onDuplicateHost: (host) {
                                    _handleHostContextAction(
                                      _mapHost(
                                        host,
                                        _identityEntries,
                                        _tagNamesByUuid(_tagEntries),
                                      ),
                                      _ContextMenuActionId.duplicate,
                                    );
                                  },
                                  onDeleteHost: (host) {
                                    () async {
                                      final item = _mapHost(
                                        host,
                                        _identityEntries,
                                        _tagNamesByUuid(_tagEntries),
                                      );
                                      await _deleteHost(item);
                                      if (mounted &&
                                          !_hostEntries.any(
                                            (entry) => entry.id == host.id,
                                          )) {
                                        _closeEditor();
                                      }
                                    }();
                                  },
                                  onSaveHostEnvironment:
                                      _saveHostEnvironmentForEditor,
                                  onSaveKey: _saveKey,
                                  onDuplicateKey: (key) {
                                    _handleKeyContextAction(
                                      _mapKey(key),
                                      _ContextMenuActionId.duplicate,
                                    );
                                  },
                                  onExportKeyToHost: (key) {
                                    _exportKey(_mapKey(key));
                                  },
                                  onExportKeyToFile: (key) {
                                    unawaited(_exportKeyToFile(key));
                                  },
                                  onDeleteKey: (key) {
                                    () async {
                                      await _deleteKey(_mapKey(key));
                                      if (mounted &&
                                          !_keyEntries.any(
                                            (entry) => entry.id == key.id,
                                          )) {
                                        _closeEditor();
                                      }
                                    }();
                                  },
                                  onSaveIdentity: _saveIdentity,
                                  onDuplicateIdentity: (identity) {
                                    _handleIdentityContextAction(
                                      _mapIdentity(identity),
                                      _ContextMenuActionId.duplicate,
                                    );
                                  },
                                  onDeleteIdentity: (identity) {
                                    () async {
                                      await _deleteIdentity(
                                        _mapIdentity(identity),
                                      );
                                      if (mounted &&
                                          !_identityEntries.any(
                                            (entry) => entry.id == identity.id,
                                          )) {
                                        _closeEditor();
                                      }
                                    }();
                                  },
                                  onSavePortForward: _savePortForward,
                                  onDeletePortForward: _deletePortForward,
                                  onSaveProxy: _saveProxy,
                                  onDuplicateProxy: (proxy) {
                                    final item = _mapProxy(
                                      proxy,
                                      _identityEntries,
                                    );
                                    _handleProxyContextAction(
                                      item,
                                      _ContextMenuActionId.duplicate,
                                    );
                                  },
                                  onDeleteProxy: (proxy) {
                                    () async {
                                      await _confirmAndDeleteProxy(
                                        proxy.id,
                                        proxy.name,
                                      );
                                      if (mounted &&
                                          !_proxyEntries.any(
                                            (entry) => entry.id == proxy.id,
                                          )) {
                                        _closeEditor();
                                      }
                                    }();
                                  },
                                  onSaveSnippetPackage: _saveSnippetPackage,
                                  onDeleteSnippetPackage: (package) {
                                    () async {
                                      await _confirmAndDeleteSnippetPackage(
                                        package,
                                      );
                                      if (mounted &&
                                          !_snippetPackageEntries.any(
                                            (entry) => entry.id == package.id,
                                          )) {
                                        _closeEditor();
                                      }
                                    }();
                                  },
                                  onSaveSnippet: _saveSnippet,
                                  onDuplicateSnippet: _duplicateSnippet,
                                  onDeleteSnippet: _deleteSnippet,
                                  onCreateSnippetFromShellHistory:
                                      _createSnippetFromShellHistory,
                                  onClearShellHistory: _clearShellHistory,
                                  onReloadShellHistory: _reloadShellHistory,
                                ),
                              ),
                            ),
                          ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  String _workspacePageKey(_TerminalTab? selectedTerminalTab) {
    final selectedTerminalPageActive =
        _tab == _WorkspaceTab.sessions &&
        !_workspaceOverviewActive &&
        selectedTerminalTab != null;
    if (selectedTerminalPageActive) {
      return 'terminal:${selectedTerminalTab.id}';
    }

    return switch (_tab) {
      _WorkspaceTab.vaults => 'vaults',
      _WorkspaceTab.sftp => 'sftp',
      _WorkspaceTab.sessions => 'sessions',
    };
  }

  Widget _buildTerminalTabContent(
    _TerminalTab tab, {
    bool activateTerminalOnPointerDown = true,
  }) {
    final terminalVisible = tab.pageMode == _TerminalTabPageMode.ssh;
    final sftpVisible = tab.pageMode == _TerminalTabPageMode.sftp;
    final sftpPage = (tab.sftpPaneMounted || sftpVisible)
        ? _buildTerminalTabSftpPage(tab, active: _terminalTabSftpActive(tab))
        : null;

    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: !terminalVisible,
          child: TickerMode(
            enabled: terminalVisible,
            child: _buildTerminalViewLayout(
              tab,
              tab.rootLayout,
              activateOnPointerDown: activateTerminalOnPointerDown,
            ),
          ),
        ),
        if (sftpPage != null)
          Offstage(
            offstage: !sftpVisible,
            child: TickerMode(enabled: sftpVisible, child: sftpPage),
          ),
      ],
    );
  }

  bool _terminalTabSftpActive(_TerminalTab tab) {
    return _tab == _WorkspaceTab.sessions &&
        _selectedTerminalId == tab.id &&
        tab.pageMode == _TerminalTabPageMode.sftp;
  }

  Widget _buildTerminalTabSftpPage(_TerminalTab tab, {required bool active}) {
    final sshView = _terminalViewForSftp(tab, _selectedTerminalViewId);
    return _SftpPane(
      key: GlobalObjectKey<_SftpPaneState>(tab),
      sessionId: 'terminal:${tab.id}:sftp-page',
      active: active,
      groups: _groups,
      hosts: _hosts,
      tags: _tagEntries,
      dataStore: _dataStore,
      connectRequest: tab.sftpConnectRequest,
      onHostSelected: (host) => _connectTerminalTabSftpHost(tab.id, host),
      onRemoteConnected: _handleSftpRemoteConnected,
      manageFileDrop: false,
      remoteOnly: true,
      sshEditorController: sshView?.controller,
      sshWorkingDirectoryResolver: () {
        if (sshView == null || sshView.controller.sshProfile == null) {
          return null;
        }
        return sshView.controller.workingDirectory ??
            _sshWorkingDirectories[sshView.id];
      },
      onSshEditorOpened: () => _showTerminalTabSsh(tab.id),
      onSshSelected: () => _showTerminalTabSsh(tab.id),
    );
  }

  Widget _buildTerminalViewLayout(
    _TerminalTab tab,
    _TerminalViewLayout layout, {
    required bool activateOnPointerDown,
    bool sftpPageAvailable = true,
  }) {
    return switch (layout) {
      _TerminalViewLeaf(:final view) => _buildTerminalView(
        tab,
        view,
        activateOnPointerDown: activateOnPointerDown,
        sftpPageAvailable: sftpPageAvailable,
      ),
      _TerminalSplitLayout(
        :final id,
        :final axis,
        :final children,
        :final fractions,
        :final theme,
      ) =>
        _TerminalSplitPaneView(
          key: ValueKey('split:${tab.id}:$id'),
          axis: axis,
          theme: theme,
          initialFractions: fractions,
          onFractionsChanged: (value) {
            layout.fractions = value;
            _scheduleWorkspaceStateSave();
          },
          children: [
            for (final child in children)
              _buildTerminalViewLayout(
                tab,
                child,
                activateOnPointerDown: activateOnPointerDown,
                sftpPageAvailable: sftpPageAvailable,
              ),
          ],
        ),
    };
  }

  AiTerminalMenu _terminalAiMenu(_TerminalViewTabEntry item) {
    final chat = _selectedWorkspace.aiConversation;
    return AiTerminalMenu(
      chat,
      item.aiBinding,
      initialRecentOutput: _workspaceAssistantScope
          ? null
          : () => aiAssistantConfig.includeRecentTerminalOutput,
      reveal: () {
        if (mounted &&
            identical(chat, _selectedWorkspace.aiConversation) &&
            !_selectedWorkspace.aiAssistantOpen) {
          _toggleAiAssistant(_selectedTerminalTab);
        }
      },
    );
  }

  TerminalViewTabToolbar? _terminalViewTabToolbar(
    _TerminalTab tab,
    _TerminalViewEntry view, {
    bool sftpPageAvailable = true,
  }) {
    final selectedViewId = _selectedTerminalViewId;
    final selected =
        _selectedTerminalId == tab.id &&
        (selectedViewId == view.id ||
            (selectedViewId == null && tab.primaryView.id == view.id));

    return TerminalViewTabToolbar(
      activeIndex: view.tabs.indexOf(view.activeTab),
      sessionTitle: () => _terminalViewSessionTitle(view.activeTab),
      sessionTitleListenable: view.activeTab.controller,
      sftpAvailable:
          sftpPageAvailable &&
          (view.controller.sshProfile != null || tab.sftpPaneMounted),
      onSftpRequested: sftpPageAvailable
          ? () => _showTerminalTabSftp(tab.id, terminalViewId: view.id)
          : null,
      tabs: [
        for (final terminalTab in view.tabs)
          TerminalViewTabToolbarTab(
            title: _terminalViewTabDisplayTitle(terminalTab),
            aiMenu: _terminalAiMenu(terminalTab),
            selected: selected && terminalTab.id == view.activeTab.id,
            onSelected: () {
              _setWorkspaceState(() {
                _tab = _WorkspaceTab.sessions;
                _selectedTerminalId = tab.id;
                _selectedTerminalViewId = view.id;
                view.selectedTabId = terminalTab.id;
                _editorRequest = null;
              });
            },
            onClose: () => _confirmAndClose(
              () => _closeTerminalViewTab(tab.id, view.id, terminalTab.id),
              controller: terminalTab.controller,
            ),
          ),
      ],
    );
  }

  Widget _buildTerminalView(
    _TerminalTab tab,
    _TerminalViewEntry view, {
    required bool activateOnPointerDown,
    bool sftpPageAvailable = true,
  }) {
    final pendingConnection = view.activeTab.pendingConnection;
    if (pendingConnection != null) {
      if (pendingConnection.host.type == NautermHostType.serial) {
        return _SerialConnectionPage(
          key: ValueKey('serial-connection-${tab.id}'),
          allowSave: _dataStore != null,
          onCloseRequested: () => _closeTerminalTab(tab.id),
          onConnect: (draft) => _startPendingSerialConnection(tab.id, draft),
        );
      }
      return _PendingHostConnectionPage(
        key: ValueKey('pending-connection-${tab.id}'),
        pending: pendingConnection,
        onCloseRequested: () => _closeTerminalTab(tab.id),
        onConnect: (selection) =>
            _startPendingHostConnection(tab.id, selection),
      );
    }
    final connectionViewTab = view.activeTab;
    final selectedViewId = _selectedTerminalViewId;
    final selected =
        _selectedTerminalId == tab.id &&
        (selectedViewId == view.id ||
            (selectedViewId == null && tab.primaryView.id == view.id));
    final composerHistory = _composerHistoryForController(view.controller);
    final composerSuggestions = [
      ...composerHistory,
      ..._snippetComposerSuggestionsForController(view.controller),
    ];
    final terminalConfig =
        (tab.replay
                ? currentTerminalConfig().copyWith(
                    cursor: const TerminalCursorConfig(visible: false),
                    composer: const TerminalComposerConfig(enabled: false),
                  )
                : currentTerminalConfig())
            .copyWith(font: tab.font);
    Widget buildView() {
      return Listener(
        onPointerDown: (_) {
          if (!activateOnPointerDown) {
            return;
          }
          if (_selectedTerminalId == tab.id &&
              _selectedTerminalViewId == view.id) {
            return;
          }
          _setWorkspaceState(() {
            _selectedTerminalId = tab.id;
            _selectedTerminalViewId = view.id;
          });
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            _TerminalSessionView(
              key: ValueKey('${tab.id}:${view.id}'),
              controller: view.controller,
              theme: view.theme,
              config: terminalConfig,
              connectionKeys: _terminalConnectionKeys,
              connectionIdentities: _terminalConnectionIdentities,
              composerHistory: tab.replay ? const [] : composerHistory,
              composerSuggestions: tab.replay ? const [] : composerSuggestions,
              autofocusTerminal: selected,
              readOnly: tab.replay,
              bellEnabled: !tab.replay,
              onBell: tab.replay ? null : () => _handleTerminalBell(tab),
              composerSuggestionResolver: (input, limit) =>
                  _composerDirectorySuggestions(view, input, limit),
              composerVisible: tab.replay ? false : view.composerVisible,
              onComposerVisibilityChanged: tab.replay
                  ? null
                  : (visible) {
                      if (view.composerVisible == visible) {
                        return;
                      }
                      _setWorkspaceState(() => view.composerVisible = visible);
                    },
              tabToolbar: tab.replay
                  ? null
                  : _terminalViewTabToolbar(
                      tab,
                      view,
                      sftpPageAvailable: sftpPageAvailable,
                    ),
              onConnectionAuthSaved: tab.replay ? null : _saveTerminalAuth,
              onAddKeyRequested: tab.replay ? null : _createKey,
              connectionPageVisible: connectionViewTab.connectionPageVisible,
              onConnectionPageVisibilityChanged: tab.replay
                  ? null
                  : (visible) {
                      if (connectionViewTab.connectionPageVisible == visible) {
                        return;
                      }
                      _setWorkspaceState(
                        () => connectionViewTab.connectionPageVisible = visible,
                      );
                    },
              onEditHostRequested: tab.replay
                  ? null
                  : () {
                      final hostId =
                          view.controller.sshProfile?.hostId ??
                          view.controller.telnetProfile?.hostId ??
                          view.controller.serialProfile?.hostId;
                      final host = hostId == null
                          ? null
                          : _hosts
                                .where((entry) => entry.id == hostId)
                                .firstOrNull;
                      if (host != null) _editHost(host);
                    },
              onReloadConnection: tab.replay
                  ? null
                  : () =>
                        _reloadTerminalConnection(view.controller, view.theme),
              onSplitRequested: tab.replay
                  ? null
                  : (direction) {
                      _selectedTerminalId = tab.id;
                      _selectedTerminalViewId = view.id;
                      _splitSelectedTerminalTab(direction);
                    },
              onNewTabRequested: tab.replay
                  ? null
                  : () => _openLocalTerminalViewTab(tab.id, view.id),
              onSettingsRequested: tab.replay
                  ? null
                  : widget.onOpenTerminalSettings,
              onCloseRequested: tab.replay
                  ? null
                  : () => _confirmAndClose(
                      () => _closeTerminalViewTab(
                        tab.id,
                        view.id,
                        view.activeTab.id,
                      ),
                      controller: view.activeTab.controller,
                    ),
              dataStore: _dataStore,
            ),
            if (tab.replayLoading)
              _TerminalReplayLoadingOverlay(theme: view.theme),
          ],
        ),
      );
    }

    return AnimatedBuilder(
      animation: Listenable.merge(view.controllers.toList(growable: false)),
      builder: (context, _) => buildView(),
    );
  }

  List<String> _composerHistoryForController(TerminalController controller) {
    return [
      for (final entry in ShellHistoryReader.newestFirst(
        _shellHistoryForController(controller),
      ))
        if (entry.command.trim().isNotEmpty) entry.command.trim(),
    ];
  }

  List<ShellHistoryEntry> _shellHistoryForController(
    TerminalController controller,
  ) {
    _refreshShellHistoryIfNeeded(controller);
    final recording = controller.sessionRecording;
    final live = recording?.shellHistory ?? const [];
    final profile = controller.sshProfile;
    return [
      ...?_shellHistoryByController[controller],
      for (final entry in live)
        ShellHistoryEntry(
          sourceId: entry.id,
          command: entry.command,
          sessionId: entry.sessionId,
          title: entry.title,
          host: profile?.host,
          port: profile?.port,
          username: profile?.username,
          shellPath: profile == null
              ? _resolvedLocalShellPath(controller.shellPath)
              : null,
          createdAt: entry.timestamp,
        ),
    ];
  }

  void _refreshShellHistoryIfNeeded(
    TerminalController controller, {
    bool force = false,
  }) {
    if (controller.isDisposed) return;
    final profile = controller.sshProfile;
    if (profile != null) {
      _refreshRemoteShellHistoryIfNeeded(controller, profile, force: force);
      return;
    }
    final shellPath = _resolvedLocalShellPath(controller.shellPath);
    if (shellPath == null ||
        ShellHistoryReader.formatForShell(shellPath) == null) {
      return;
    }
    final now = DateTime.now();
    final lastRead = _shellHistoryLastRead[controller];
    if (_shellHistoryLoading.contains(controller) ||
        (!force &&
            lastRead != null &&
            now.difference(lastRead) < const Duration(seconds: 2))) {
      return;
    }
    _shellHistoryLoading.add(controller);
    _shellHistoryLastRead[controller] = now;
    unawaited(() async {
      try {
        final entries = await ShellHistoryReader.readLocal(
          shellPath: shellPath,
        );
        if (mounted && !controller.isDisposed) {
          _applyControllerShellHistory(controller, entries);
        }
      } finally {
        _shellHistoryLoading.remove(controller);
      }
    }());
  }

  void _refreshRemoteShellHistoryIfNeeded(
    TerminalController controller,
    SshConnectionProfile profile, {
    bool force = false,
  }) {
    if (controller.connectionStatus.phase !=
        TerminalConnectionPhase.connected) {
      return;
    }
    final now = DateTime.now();
    final lastRead = _shellHistoryLastRead[controller];
    if (_shellHistoryLoading.contains(controller) ||
        (!force &&
            lastRead != null &&
            now.difference(lastRead) < const Duration(seconds: 5))) {
      return;
    }
    _shellHistoryLoading.add(controller);
    _shellHistoryLastRead[controller] = now;
    unawaited(() async {
      try {
        final sessionId = controller.nativeSessionId;
        if (sessionId == null || sessionId == 0) return;
        final result =
            await FfiRemoteShellHistoryReader.readSessionInBackground(
              sessionId,
            );
        if (result.error != null) {
          NautermLog.warning(
            'shell_history',
            'Unable to read remote shell history.',
          );
          return;
        }
        final shellPath = (profile.shellPath ?? result.shell)?.trim();
        final format = ShellHistoryReader.formatForShell(shellPath);
        if (format == null) {
          NautermLog.warning(
            'shell_history',
            'Remote shell history format is unsupported.',
          );
          return;
        }
        final rawEntries = ShellHistoryReader.parse(
          result.content,
          format: format,
          readAt: DateTime.now(),
          shellPath: shellPath,
        );
        final entries = [
          for (final entry in rawEntries)
            ShellHistoryEntry(
              command: entry.command,
              host: profile.host,
              port: profile.port,
              username: profile.username,
              shellPath: shellPath,
              createdAt: entry.createdAt,
            ),
        ];
        if (mounted && !controller.isDisposed) {
          _applyControllerShellHistory(controller, entries);
        }
      } finally {
        _shellHistoryLoading.remove(controller);
      }
    }());
  }

  void _applyControllerShellHistory(
    TerminalController controller,
    List<ShellHistoryEntry> entries,
  ) {
    final current = _shellHistoryByController[controller];
    if (_sameShellHistoryEntries(current, entries)) return;
    _setWorkspaceState(() => _shellHistoryByController[controller] = entries);
    _shellHistoryPersistence = _shellHistoryPersistence.then((_) async {
      try {
        final merged = await ShellHistoryFileStore(
          NautermPaths.resolve().shellHistoryFile,
        ).merge(entries);
        if (mounted) {
          _setWorkspaceState(() => _shellHistory = merged);
        }
      } on Object catch (error, stackTrace) {
        NautermLog.warning(
          'shell_history',
          'Unable to merge shell history.',
          error: error,
          stackTrace: stackTrace,
        );
      }
    });
  }

  bool _sameShellHistoryEntries(
    List<ShellHistoryEntry>? left,
    List<ShellHistoryEntry> right,
  ) {
    if (left == null || left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index].command != right[index].command) {
        return false;
      }
    }
    return true;
  }

  List<ShellHistoryEntry> _shellHistoryForDisplay(
    TerminalController controller,
  ) {
    return ShellHistoryReader.newestFirst(
      _shellHistoryForController(controller),
    );
  }

  void _syncSftpFileDropEnabled(bool enabled) {
    if (_sftpFileDropEnabled == enabled) {
      return;
    }
    _sftpFileDropEnabled = enabled;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _sftpFileDropEnabled != enabled) {
        return;
      }
      unawaited(NautermFileDropChannel.instance.setEnabled(enabled));
    });
  }

  Widget _buildWorkspaceContent(_TerminalTab? selectedTerminalTab) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final aiAssistantOpen = _selectedWorkspace.aiAssistantOpen;
        final aiAssistantColors = _aiAssistantColors(selectedTerminalTab);
        final aiConversation = _selectedWorkspace.aiConversation;
        _aiConversationRepository.watch(aiConversation);
        final terminalPageActive =
            _tab == _WorkspaceTab.sessions &&
            !_workspaceAssistantScope &&
            selectedTerminalTab != null;
        final drawerWidth = _editorStack.isEmpty
            ? 0.0
            : _workspaceEditorDrawerWidth;
        final availableWidth = math.max(
          0.0,
          constraints.maxWidth - drawerWidth,
        );
        final narrow = availableWidth < 900;
        final floating = _aiPlacement.floating;
        final dockedAi = _assistantDocked;
        final toolsOpen = terminalPageActive && selectedTerminalTab.toolsOpen;
        final dockOpen = dockedAi || toolsOpen;
        final area = Size(availableWidth, constraints.maxHeight);
        final bounds = _aiPlacement.bounds(area);
        final maximumPanelWidth = terminalPageActive
            ? math.min(640.0, math.max(240.0, constraints.maxWidth - 480))
            : narrow
            ? math.min(640.0, math.max(240.0, availableWidth - 24))
            : math.min(640.0, math.max(280.0, availableWidth - 360));
        final minimumPanelWidth = math.min(280.0, maximumPanelWidth);
        final toolTab = !dockedAi && terminalPageActive
            ? selectedTerminalTab
            : null;
        final assistantWidth = _selectedWorkspace.aiAssistantWidth
            .clamp(minimumPanelWidth, maximumPanelWidth)
            .toDouble();
        final panelWidth = (toolTab?.toolPanelWidth ?? assistantWidth)
            .clamp(minimumPanelWidth, maximumPanelWidth)
            .toDouble();
        void resizePanel(double delta) {
          _setWorkspaceState(() {
            final width = (panelWidth - delta)
                .clamp(minimumPanelWidth, maximumPanelWidth)
                .toDouble();
            if (toolTab != null) {
              toolTab.toolPanelWidth = width;
            } else {
              _selectedWorkspace.aiAssistantWidth = width;
            }
          });
        }

        void setPanelResizing(bool resizing) {
          if (_aiAssistantResizing == resizing) {
            return;
          }
          if (resizing) {
            _aiAssistantResizing = true;
          } else {
            // Paint the final pointer update without interpolation before
            // restoring the open/close transition for subsequent changes.
            _setWorkspaceState(() {});
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _aiAssistantResizing) {
                _setWorkspaceState(() => _aiAssistantResizing = false);
              }
            });
          }
        }

        void savePlacement() {
          _aiPlacement.save(_dataStore);
          setPanelResizing(false);
        }

        Widget assistantPanel({
          required bool terminalTools,
          bool isChat = false,
        }) {
          final isFloating = floating && isChat;
          final terminalController = terminalPageActive
              ? _aiTerminalController(selectedTerminalTab)
              : null;
          final sshProfile = terminalController?.sshProfile;
          return _AiAssistantResizablePanel(
            colors: aiAssistantColors,
            floating: isFloating,
            onResize: resizePanel,
            onResizeStart: () => setPanelResizing(true),
            onResizeEnd: () => setPanelResizing(false),
            persistentBorder: _workspaceAssistantScope,
            child: _AiAssistantPanel(
              key: isChat ? _aiChatPanelKey : null,
              colors: aiAssistantColors,
              conversation: aiConversation,
              floating: isFloating,
              hideAssistantTool: floating,
              onDrag: (delta) {
                setPanelResizing(true);
                _setWorkspaceState(() => _aiPlacement.move(area, delta));
              },
              onDragEnd: savePlacement,
              onToggleFloat: () {
                _setWorkspaceState(() {
                  _aiPlacement.floating = !floating;
                });
                _aiPlacement.save(_dataStore);
              },
              onMinimize: () => _toggleAiAssistant(selectedTerminalTab),
              workspaceScope: _workspaceAssistantScope,
              appActions: _workspaceAiActions(aiConversation),
              terminalTools: terminalTools,
              terminalToolMode: !isChat
                  ? selectedTerminalTab!.toolPanelMode
                  : _TerminalToolPanelMode.ai,
              onTerminalToolModeChanged:
                  terminalTools && selectedTerminalTab != null
                  ? (mode) => _selectTerminalTool(selectedTerminalTab, mode)
                  : null,
              terminalControllerResolver: () => terminalPageActive
                  ? _aiTerminalController(selectedTerminalTab)
                  : null,
              availableTerminals: () => [
                for (final tab in _terminalTabs)
                  if (!tab.replay)
                    for (final view in tab.rootLayout.views)
                      for (final item in view.tabs) item.aiBinding,
              ],
              snippets: terminalTools ? _snippets : const [],
              snippetPackages: terminalTools ? _snippetPackages : const [],
              shellHistory: terminalTools && terminalController != null
                  ? _shellHistoryForDisplay(terminalController)
                  : const [],
              sftpPanel: terminalTools
                  ? _TerminalSftpPanel(
                      sessionId: 'terminal:${selectedTerminalTab?.id}',
                      colors: aiAssistantColors,
                      groups: _groups,
                      hosts: _hosts,
                      tags: _tagEntries,
                      dataStore: _dataStore,
                      profile: sshProfile,
                      profileHost: sshProfile == null
                          ? null
                          : _sftpHostItemForProfile(sshProfile),
                      terminalController: terminalController,
                      sshWorkingDirectoryResolver: () {
                        final paneId = _selectedTerminalViewId;
                        if (paneId == null ||
                            terminalController?.sshProfile == null) {
                          return null;
                        }
                        return terminalController!.workingDirectory ??
                            _sshWorkingDirectories[paneId];
                      },
                      createHostRequest: _sftpConnectRequestForHostItem,
                      onRemoteConnected: _handleSftpRemoteConnected,
                    )
                  : null,
              systemTarget: sshProfile?.host,
              loadSystemInfo: terminalTools && sshProfile != null
                  ? () async =>
                        (await _loadTerminalSystemInfo(sshProfile))
                            .withLatency(terminalController?.sshLatencyMs)
                  : null,
              onRunSnippet: terminalTools && selectedTerminalTab != null
                  ? (snippet) =>
                        _runTextInTerminal(selectedTerminalTab, snippet.script)
                  : null,
              onCopySnippet: terminalTools && selectedTerminalTab != null
                  ? (snippet) => _copyTextToTerminalPrompt(
                      selectedTerminalTab,
                      snippet.script,
                    )
                  : null,
              snippetTargetHostId: sshProfile?.hostId,
              snippetTargetLabel: sshProfile == null
                  ? null
                  : _emptyToNull(sshProfile.label) ??
                        '${sshProfile.username}@${sshProfile.host}',
              onSaveSnippet: terminalTools && _dataStore != null
                  ? _saveTerminalSnippet
                  : null,
              onCreateSnippetPackage: terminalTools && _dataStore != null
                  ? _createSnippetPackageForEditor
                  : null,
              onCreateSnippetUnavailable: terminalTools
                  ? () => _showWorkspaceMessage('Database is not ready.')
                  : null,
              onRunHistory: terminalTools && selectedTerminalTab != null
                  ? (entry) =>
                        _runTextInTerminal(selectedTerminalTab, entry.command)
                  : null,
              onCopyHistory: terminalTools && selectedTerminalTab != null
                  ? (entry) => _copyTextToTerminalPrompt(
                      selectedTerminalTab,
                      entry.command,
                    )
                  : null,
              loadTerminalThemes: terminalTools
                  ? () =>
                        _terminalThemeCatalog?.loadThemes() ??
                        Future.value(builtInTerminalThemes)
                  : null,
              currentTerminalTheme: terminalTools && selectedTerminalTab != null
                  ? () => _activeTerminalThemeFor(selectedTerminalTab)
                  : null,
              currentTerminalFont: terminalTools && selectedTerminalTab != null
                  ? () => selectedTerminalTab.font
                  : null,
              onTerminalThemeSelected:
                  terminalTools && selectedTerminalTab != null
                  ? (entry) => unawaited(
                      _setCurrentTerminalTheme(selectedTerminalTab, entry),
                    )
                  : null,
              onTerminalFontChanged:
                  terminalTools && selectedTerminalTab != null
                  ? (font) => unawaited(
                      _setCurrentTerminalFont(selectedTerminalTab, font),
                    )
                  : null,
              attachmentPicker: () => _pickAiAttachments(
                AiAttachment.maximumCount -
                    aiConversation.pendingAttachments.length,
              ),
              onClear: () async {
                final discard =
                    aiConversation.hasSaveConflict &&
                    await _confirmDelete(
                      title: 'workspace.action.discardChanges',
                      message: 'ai.history.discardConflict',
                      confirmLabel: 'workspace.action.discardChanges',
                      colors: aiAssistantColors,
                    );
                if (!mounted ||
                    !context.mounted ||
                    !identical(
                      aiConversation,
                      _selectedWorkspace.aiConversation,
                    )) {
                  return;
                }
                if (aiConversation.hasSaveConflict && !discard) return;
                if (discard || _saveAiConversationNow(aiConversation)) {
                  aiConversation.clear();
                  _initializeAiTerminal(selectedTerminalTab);
                } else {
                  _showWorkspaceMessage(
                    context.tr('ai.error.saveConversation'),
                  );
                }
              },
              historyOwner: (uuid) =>
                  _otherAiWorkspace(aiConversation, uuid)?.name,
              loadHistory: () => _loadAiConversationHistory(aiConversation),
              openHistory: (entry) =>
                  _openAiConversationHistory(aiConversation, entry),
              deleteHistory: (entry) =>
                  _deleteAiConversationHistory(aiConversation, entry),
            ),
          );
        }

        final workspaceBody = KeyedSubtree(
          key: const ValueKey('nauterm-workspace-body'),
          child: _buildWorkspaceBody(selectedTerminalTab),
        );
        final separatePanel = terminalPageActive || !narrow;
        final bodyRightInset = dockOpen && separatePanel ? panelWidth : 0.0;
        final slideDuration =
            _aiAssistantResizing || MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : _workspacePanelTransitionDuration;
        return ColoredBox(
          color: terminalPageActive
              ? aiAssistantColors.canvasBackground
              : context.nautermPalette.background,
          child: Stack(
            fit: StackFit.expand,
            // The flight ends above this workspace, inside the title bar.
            clipBehavior: Clip.none,
            children: [
              AnimatedPositioned(
                duration: slideDuration,
                curve: _workspacePanelTransitionCurve,
                top: 0,
                left: 0,
                right: bodyRightInset,
                bottom: 0,
                child: workspaceBody,
              ),
              if (terminalPageActive && !dockedAi)
                AnimatedPositioned(
                  duration: slideDuration,
                  curve: _workspacePanelTransitionCurve,
                  top: 0,
                  right: toolsOpen ? 0 : -panelWidth,
                  bottom: 0,
                  width: panelWidth,
                  child: AnimatedSwitcher(
                    duration: slideDuration,
                    transitionBuilder: (child, animation) => child,
                    child: toolsOpen
                        ? Padding(
                            key: const ValueKey('terminal-tools-region'),
                            padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
                            child: assistantPanel(terminalTools: true),
                          )
                        : const SizedBox.expand(),
                  ),
                ),
              _AiPanelLayer(
                key: ObjectKey(aiConversation),
                anchor: _aiToolbarAnchor,
                open: aiAssistantOpen,
                floating: floating,
                terminal: terminalPageActive,
                toolsOpen: toolsOpen,
                dock: Rect.fromLTWH(
                  (separatePanel ? constraints.maxWidth : availableWidth) -
                      assistantWidth,
                  0,
                  assistantWidth,
                  constraints.maxHeight,
                ),
                bounds: bounds,
                colors: aiAssistantColors,
                onResize: (start, corner, delta) {
                  setPanelResizing(true);
                  _setWorkspaceState(
                    () => _aiPlacement.resize(area, start, corner, delta),
                  );
                },
                onResizeEnd: savePlacement,
                child: assistantPanel(
                  terminalTools: terminalPageActive && !floating,
                  isChat: true,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _setCurrentTerminalTheme(
    _TerminalTab tab,
    StoredTerminalTheme entry,
  ) async {
    final theme = entry.theme;
    _setWorkspaceState(() {
      for (final view in tab.rootLayout.views) {
        for (final terminalTab in view.tabs) {
          terminalTab.theme = theme;
        }
      }
      if (terminalFollowAppTheme && _workspaceDark) {
        terminalDarkThemeId = entry.id;
        terminalDarkCustomTheme = theme;
      } else {
        terminalThemeId =
            entry.id == 'default' || entry.id == nysaLightTerminalThemeId
            ? null
            : entry.id;
        terminalCustomTheme = theme;
      }
    });
    terminalConfigNotifier.value++;
    try {
      await NautermConfigStore(NautermPaths.resolve()).saveTerminalTheme(
        themeId: terminalFollowAppTheme && _workspaceDark
            ? terminalDarkThemeId
            : terminalThemeId,
        customThemeJson: theme.toJson(),
        dark: terminalFollowAppTheme && _workspaceDark,
      );
    } on Object {
      _showWorkspaceMessage(
        'Theme applied, but the configuration file could not be updated.',
        type: _WorkspaceNotificationType.error,
      );
    }
  }

  Future<void> _setCurrentTerminalFont(
    _TerminalTab tab,
    TerminalFontConfig font,
  ) async {
    _setWorkspaceState(() {
      tab.font = font;
      terminalFontConfig = font;
    });
    terminalConfigNotifier.value++;
    try {
      await NautermConfigStore(NautermPaths.resolve())
          .saveRuntimeSettings(currentNautermRuntimeSettings());
    } on Object {
      _showWorkspaceMessage(
        'Font applied, but the configuration file could not be updated.',
        type: _WorkspaceNotificationType.error,
      );
    }
  }

  Future<_AiAttachmentPickerResult> _pickAiAttachments(
    int availableSlots,
  ) async {
    if (availableSlots <= 0) {
      return _AiAttachmentPickerResult(
        errors: [
          context.tr(
            'ai.attachment.error.limit',
            args: {'count': AiAttachment.maximumCount},
          ),
        ],
      );
    }
    final files = await _runExclusiveFilePicker(openFiles);
    if (files == null || files.isEmpty) {
      return const _AiAttachmentPickerResult();
    }
    if (!mounted) return const _AiAttachmentPickerResult();
    final l10n = context.l10n;
    final attachments = <AiAttachment>[];
    final errors = <String>[];
    if (files.length > availableSlots) {
      errors.add(
        l10n.tr(
          'ai.attachment.selectionTruncated',
          args: {'count': availableSlots},
        ),
      );
    }
    for (final file in files.take(availableSlots)) {
      try {
        attachments.add(await AiAttachment.fromFile(file));
      } on AiAttachmentException catch (error) {
        errors.add(error.message);
      } on Object {
        errors.add(
          l10n.tr('ai.attachment.error.read', args: {'name': file.name}),
        );
      }
    }
    return _AiAttachmentPickerResult(attachments: attachments, errors: errors);
  }

  _AiAssistantColors _aiAssistantColors(_TerminalTab? tab) {
    if (_workspaceAssistantScope) {
      return _AiAssistantColors(
        canvasBackground: _surface,
        background: _card,
        foreground: _text,
        accent: _blue,
        border: _sidebarDivider,
        muted: _mutedText,
        inputBackground: _surface,
      );
    }
    if (tab == null) {
      return _AiAssistantColors.fromTerminalTheme(defaultTerminalTheme);
    }
    return _AiAssistantColors.fromTerminalTheme(_activeTerminalThemeFor(tab));
  }

  TerminalTheme _activeTerminalThemeFor(_TerminalTab tab) {
    if (_selectedTerminalId == tab.id) {
      final selectedViewId = _selectedTerminalViewId;
      if (selectedViewId != null) {
        final selectedView = tab.rootLayout.viewFor(selectedViewId);
        if (selectedView != null) {
          return selectedView.theme;
        }
      }
    }
    return tab.primaryView.theme;
  }

  // This only controls presentation and page-specific tools. The conversation
  // always belongs to the workspace, including on terminal pages.
  bool get _workspaceAssistantScope =>
      _tab != _WorkspaceTab.sessions ||
      _workspaceOverviewActive ||
      _selectedTerminalTab?.pageMode == _TerminalTabPageMode.sftp;

  bool _aiAssistantAvailable(_TerminalTab? tab) =>
      _workspaceAssistantScope || tab != null;

  bool get _assistantDocked =>
      _selectedWorkspace.aiAssistantOpen && !_aiPlacement.floating;

  bool _saveAiConversationNow(AiConversationController conversation) {
    return _aiConversationRepository.saveNow(conversation);
  }

  Future<List<AiConversationEntry>> _loadAiConversationHistory(
    AiConversationController conversation,
  ) async {
    return _aiConversationRepository.loadHistory(conversation);
  }

  _WorkspaceRuntimeState? _otherAiWorkspace(
    AiConversationController current,
    String? uuid,
  ) {
    final owner = _aiConversationRepository.ownerOf(uuid);
    if (owner == null || identical(owner, current)) return null;
    return _workspaces
        .where((workspace) => identical(owner, workspace.aiConversation))
        .firstOrNull;
  }

  Future<bool> _openAiConversationHistory(
    AiConversationController conversation,
    AiConversationEntry entry,
  ) async {
    final owner = _otherAiWorkspace(conversation, entry.uuid);
    if (owner != null) {
      _selectRuntimeWorkspace(owner.id);
      _setWorkspaceState(() => owner.aiAssistantOpen = true);
      return true;
    }
    return _aiConversationRepository.openHistory(conversation, entry);
  }

  Future<bool?> _deleteAiConversationHistory(
    AiConversationController conversation,
    AiConversationEntry entry,
  ) async {
    final uuid = entry.uuid;
    if (uuid == null || _otherAiWorkspace(conversation, uuid) != null) {
      return false;
    }
    final reviewed = _dataStore?.getAiConversation(uuid);
    if (reviewed == null) return false;
    final confirmed = await _confirmDelete(
      title: 'workspace.dialog.deleteConversation',
      message: 'ai.dialog.deleteConversation.description',
      messageArgs: {'name': reviewed.title},
      colors: _workspaceAssistantScope
          ? null
          : _aiAssistantColors(_selectedTerminalTab),
    );
    if (!confirmed || !mounted) {
      return null;
    }
    return _aiConversationRepository.deleteHistory(conversation, reviewed);
  }

  _TerminalViewTabEntry? _aiTerminalView(_TerminalTab? tab) {
    if (tab == null || tab.replay) return null;
    final selectedViewId = _selectedTerminalViewId;
    final view = selectedViewId == null
        ? tab.primaryView
        : tab.rootLayout.viewFor(selectedViewId) ?? tab.primaryView;
    return view.activeTab;
  }

  TerminalController? _aiTerminalController(_TerminalTab? tab) =>
      _aiTerminalView(tab)?.controller;

  void _initializeAiTerminal(_TerminalTab? tab) {
    final chat = _selectedWorkspace.aiConversation;
    if (!chat.usesCurrentTerminal) return;
    final item = _workspaceAssistantScope ? null : _aiTerminalView(tab);
    if (item == null) {
      chat.initializeWithoutTerminal();
      return;
    }
    chat.initializeTerminal(
      item.aiBinding,
      item.controller,
      includeRecentOutput: aiAssistantConfig.includeRecentTerminalOutput,
    );
  }

  void _toggleAiAssistantFromShortcut() {
    final workspace = _selectedWorkspace;
    _toggleAiAssistant(_selectedTerminalTab);
    if (!workspace.aiAssistantOpen) {
      _aiChatPanelKey.currentState?._composerFocusNode.unfocus(
        disposition: UnfocusDisposition.previouslyFocusedChild,
      );
      return;
    }
    // The composer is mounted on the first frame of the opening animation.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          workspace != _selectedWorkspace ||
          !workspace.aiAssistantOpen) {
        return;
      }
      final focus = _aiChatPanelKey.currentState?._composerFocusNode;
      if (focus != null && focus.context != null && focus.canRequestFocus) {
        focus.requestFocus();
      }
    });
  }

  void _toggleAiAssistant(_TerminalTab? tab) {
    if (!_aiAssistantAvailable(tab)) return;
    final workspace = _selectedWorkspace;
    _setWorkspaceState(
      () => workspace.aiAssistantOpen = !workspace.aiAssistantOpen,
    );
    if (workspace.aiAssistantOpen) _initializeAiTerminal(tab);
  }

  void _toggleTerminalTools(_TerminalTab? tab) {
    if (tab == null || _workspaceAssistantScope) return;
    final opening = !_assistantDocked && !tab.toolsOpen;
    _setWorkspaceState(() {
      if (_assistantDocked) _selectedWorkspace.aiAssistantOpen = false;
      tab.toolsOpen = opening;
    });
    if (opening && tab.toolPanelMode == _TerminalToolPanelMode.shellHistory) {
      final controller = _aiTerminalController(tab);
      if (controller != null) {
        _refreshShellHistoryIfNeeded(controller, force: true);
      }
    }
  }

  void _selectTerminalTool(_TerminalTab tab, _TerminalToolPanelMode mode) {
    if (mode == _TerminalToolPanelMode.ai) {
      if (!_aiPlacement.floating && !_assistantDocked) _toggleAiAssistant(tab);
      return;
    }
    if (!_assistantDocked && tab.toolPanelMode == mode) return;
    _setWorkspaceState(() {
      if (_assistantDocked) _selectedWorkspace.aiAssistantOpen = false;
      tab.toolsOpen = true;
      tab.toolPanelMode = mode;
    });
    if (mode == _TerminalToolPanelMode.shellHistory) {
      final controller = _aiTerminalController(tab);
      if (controller != null) {
        _refreshShellHistoryIfNeeded(controller, force: true);
      }
    }
  }

  void _runTextInTerminal(_TerminalTab tab, String text) {
    final controller = _aiTerminalController(tab);
    final command = text.trim();
    if (controller == null || command.isEmpty) {
      return;
    }
    final normalized = command.replaceAll('\r\n', '\n').replaceAll('\n', '\r');
    controller.sendInput(
      normalized.endsWith('\r') ? normalized : '$normalized\r',
    );
  }

  void _copyTextToTerminalPrompt(_TerminalTab tab, String text) {
    final controller = _aiTerminalController(tab);
    final command = text.trim();
    if (controller == null || command.isEmpty) {
      return;
    }
    controller.sendInput(
      terminalPromptInsertionSequence(
        command,
        controller.snapshot.keyboardMode,
      ),
    );
  }

  Future<FfiHostSystemInfoResult> _loadTerminalSystemInfo(
    SshConnectionProfile profile,
  ) {
    return _spawnHostSystemInfo({
      'host': profile.host,
      'port': profile.port,
      'username': profile.username,
      'knownHostsPath': profile.knownHostsPath,
      'password': profile.password,
      'privateKey': profile.privateKey,
      'certificate': profile.certificate,
      'passphrase': profile.passphrase,
      'sshCompatibilityMode': profile.sshCompatibilityMode,
      'proxy': profile.proxy?.toJson(),
      'hostKeyTrustMode': SshHostKeyTrustMode.strict.wireValue,
    });
  }
}

// main window right pane

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/desktop/widgets/popup_menu.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:window_manager/window_manager.dart';
import 'package:flutter_hbb/models/peer_model.dart';

import '../../common.dart';
import '../../common/formatter/id_formatter.dart';
import '../../common/widgets/peer_tab_page.dart';
import '../../common/widgets/autocomplete.dart';
import '../../models/platform_model.dart';
import '../../desktop/widgets/material_mod_popup_menu.dart' as mod_menu;

class OnlineStatusWidget extends StatefulWidget {
  const OnlineStatusWidget({Key? key, this.onSvcStatusChanged})
      : super(key: key);

  final VoidCallback? onSvcStatusChanged;

  @override
  State<OnlineStatusWidget> createState() => _OnlineStatusWidgetState();
}

/// State for the connection page.
class _OnlineStatusWidgetState extends State<OnlineStatusWidget> {
  final _svcStopped = Get.find<RxBool>(tag: 'stop-service');
  final _svcIsUsingPublicServer = true.obs;
  Timer? _updateTimer;

  double get em => 12.0;
  double? get height => bind.isIncomingOnly() ? null : 32.0;

  void onUsePublicServerGuide() {
    const url = "https://rustdesk.com/pricing";
    canLaunchUrlString(url).then((can) {
      if (can) {
        launchUrlString(url);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _updateTimer = periodic_immediate(Duration(seconds: 1), () async {
      updateStatus();
    });
  }

  @override
  void dispose() {
    _updateTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isIncomingOnly = bind.isIncomingOnly();
    final palette = MinimalPalette.of(context);
    startServiceWidget() => Offstage(
          offstage: !_svcStopped.value,
          child: InkWell(
                  borderRadius: BorderRadius.circular(4),
                  onTap: () async {
                    await start_service(true);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Text(translate("Start service"),
                        style: TextStyle(
                            decoration: TextDecoration.underline,
                            color: palette.secondary,
                            fontSize: 11.5)),
                  ))
              .marginOnly(left: 8),
        );

    networkBadgeWidget() => Offstage(
          offstage: _svcStopped.value ||
              stateGlobal.svcStatus.value != SvcStatus.ready ||
              bind.isDisableSettings(),
          child: InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: () => DesktopSettingPage.switch2page(SettingsTabKey.network),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: palette.hairline, width: 1),
              ),
              child: Text(
                _svcIsUsingPublicServer.value
                    ? translate('ID/Relay Server')
                    : translate('Network'),
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w500,
                  color: palette.muted,
                ),
              ),
            ),
          ),
        );

    basicWidget() => Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              height: 6.5,
              width: 6.5,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _svcStopped.value ||
                        stateGlobal.svcStatus.value == SvcStatus.connecting
                    ? palette.amberDot
                    : (stateGlobal.svcStatus.value == SvcStatus.ready
                        ? palette.online
                        : palette.dangerText),
              ),
            ).marginOnly(left: 16, right: 8),
            Container(
              width: isIncomingOnly ? 226 : null,
              child: _buildConnStatusMsg(palette),
            ),
            if (!isIncomingOnly) startServiceWidget(),
            if (!isIncomingOnly) const Spacer(),
            if (!isIncomingOnly)
              networkBadgeWidget().marginOnly(right: 16),
          ],
        );

    return Container(
      height: height,
      color: palette.canvas,
      child: Obx(() => isIncomingOnly
          ? Column(
              children: [
                basicWidget(),
                Align(
                        child: startServiceWidget(),
                        alignment: Alignment.centerLeft)
                    .marginOnly(top: 2.0, left: 22.0),
              ],
            )
          : basicWidget()),
    ).paddingOnly(right: isIncomingOnly ? 8 : 0);
  }

  _buildConnStatusMsg(MinimalPalette palette) {
    widget.onSvcStatusChanged?.call();
    return Text(
      _svcStopped.value
          ? translate("Service is not running")
          : stateGlobal.svcStatus.value == SvcStatus.connecting
              ? translate("connecting_status")
              : stateGlobal.svcStatus.value == SvcStatus.notReady
                  ? translate("not_ready_status")
                  : translate('Ready'),
      style: TextStyle(fontSize: 11.5, color: palette.muted),
    );
  }

  updateStatus() async {
    final status =
        jsonDecode(await bind.mainGetConnectStatus()) as Map<String, dynamic>;
    final statusNum = status['status_num'] as int;
    if (statusNum == 0) {
      stateGlobal.svcStatus.value = SvcStatus.connecting;
    } else if (statusNum == -1) {
      stateGlobal.svcStatus.value = SvcStatus.notReady;
    } else if (statusNum == 1) {
      stateGlobal.svcStatus.value = SvcStatus.ready;
    } else {
      stateGlobal.svcStatus.value = SvcStatus.notReady;
    }
    _svcIsUsingPublicServer.value = await bind.mainIsUsingPublicServer();
    try {
      stateGlobal.videoConnCount.value = status['video_conn_count'] as int;
    } catch (_) {}
  }
}

/// Connection page for connecting to a remote peer.
class ConnectionPage extends StatefulWidget {
  const ConnectionPage({Key? key}) : super(key: key);

  @override
  State<ConnectionPage> createState() => _ConnectionPageState();
}

/// State for the connection page.
class _ConnectionPageState extends State<ConnectionPage>
    with SingleTickerProviderStateMixin, WindowListener {
  /// Controller for the id input bar.
  final _idController = IDTextEditingController();

  final RxBool _idInputFocused = false.obs;
  final FocusNode _idFocusNode = FocusNode();
  final TextEditingController _idEditingController = TextEditingController();

  String selectedConnectionType = 'Connect';

  bool isWindowMinimized = false;

  final AllPeersLoader _allPeersLoader = AllPeersLoader();

  // https://github.com/flutter/flutter/issues/157244
  Iterable<Peer> _autocompleteOpts = [];

  final _menuOpen = false.obs;

  @override
  void initState() {
    super.initState();
    _allPeersLoader.init(setState);
    _idFocusNode.addListener(onFocusChanged);
    if (_idController.text.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final lastRemoteId = await bind.mainGetLastRemoteId();
        if (lastRemoteId != _idController.id) {
          setState(() {
            _idController.id = lastRemoteId;
          });
        }
      });
    }
    Get.put<TextEditingController>(_idEditingController);
    Get.put<IDTextEditingController>(_idController);
    windowManager.addListener(this);
  }

  @override
  void dispose() {
    _idController.dispose();
    windowManager.removeListener(this);
    _allPeersLoader.clear();
    _idFocusNode.removeListener(onFocusChanged);
    _idFocusNode.dispose();
    _idEditingController.dispose();
    if (Get.isRegistered<IDTextEditingController>()) {
      Get.delete<IDTextEditingController>();
    }
    if (Get.isRegistered<TextEditingController>()) {
      Get.delete<TextEditingController>();
    }
    super.dispose();
  }

  @override
  void onWindowEvent(String eventName) {
    super.onWindowEvent(eventName);
    if (eventName == 'minimize') {
      isWindowMinimized = true;
    } else if (eventName == 'maximize' || eventName == 'restore') {
      if (isWindowMinimized && isWindows) {
        // windows can't update when minimized.
        Get.forceAppUpdate();
      }
      isWindowMinimized = false;
    }
  }

  @override
  void onWindowEnterFullScreen() {
    // Remove edge border by setting the value to zero.
    stateGlobal.resizeEdgeSize.value = 0;
  }

  @override
  void onWindowLeaveFullScreen() {
    // Restore edge border to default edge size.
    stateGlobal.resizeEdgeSize.value = stateGlobal.isMaximized.isTrue
        ? kMaximizeEdgeSize
        : windowResizeEdgeSize;
  }

  @override
  void onWindowClose() {
    super.onWindowClose();
    bind.mainOnMainWindowClose();
  }

  void onFocusChanged() {
    _idInputFocused.value = _idFocusNode.hasFocus;
    if (_idFocusNode.hasFocus) {
      if (_allPeersLoader.needLoad) {
        _allPeersLoader.getAllPeers();
      }

      final textLength = _idEditingController.value.text.length;
      // Select all to facilitate removing text, just following the behavior of address input of chrome.
      _idEditingController.selection =
          TextSelection(baseOffset: 0, extentOffset: textLength);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isOutgoingOnly = bind.isOutgoingOnly();
    final palette = MinimalPalette.of(context);
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 11),
          decoration: BoxDecoration(
            color: palette.canvas,
            border: Border(bottom: BorderSide(color: palette.hairline, width: 1)),
          ),
          child: _buildRemoteIDTextField(context),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: PeerTabPage(),
          ),
        ),
        if (!isOutgoingOnly) Divider(height: 1, color: palette.hairline),
        if (!isOutgoingOnly) OnlineStatusWidget()
      ],
    );
  }

  /// Callback for the connect button.
  /// Connects to the selected peer.
  void onConnect(
      {bool isFileTransfer = false,
      bool isViewCamera = false,
      bool isTerminal = false,
      bool isTcpTunneling = false}) {
    var id = _idController.id;
    connect(context, id,
        isFileTransfer: isFileTransfer,
        isViewCamera: isViewCamera,
        isTerminal: isTerminal,
        isTcpTunneling: isTcpTunneling);
  }

  MenuEntrySubMenu<String> _requestApprovalMenu(BuildContext context) {
    MenuEntryButton<String> action(String title,
            {bool isFileTransfer = false,
            bool isViewCamera = false,
            bool isTerminal = false,
            bool isTcpTunneling = false}) =>
        MenuEntryButton<String>(
          childBuilder: (style) => Text(translate(title), style: style),
          proc: () => connect(context, _idController.id,
              loginMethod: 'request-approval',
              isFileTransfer: isFileTransfer,
              isViewCamera: isViewCamera,
              isTerminal: isTerminal,
              isTcpTunneling: isTcpTunneling),
          padding: EdgeInsets.symmetric(horizontal: kDesktopMenuPadding.left),
          dismissOnClicked: true,
        );

    return MenuEntrySubMenu<String>(
      text: translate('Request approval'),
      dismissParentOnCanceled: true,
      padding: EdgeInsets.symmetric(horizontal: kDesktopMenuPadding.left),
      arrowScale: MenuConfig.iconScale,
      entries: [
        action('Connect'),
        action('Transfer file', isFileTransfer: true),
        if (!isViewCameraMenuHidden()) action('View camera', isViewCamera: true),
        if (!isTerminalMenuHidden())
          action('${translate('Terminal')} (beta)', isTerminal: true),
        if (isDesktop && !isTcpTunnelingMenuHidden())
          action('TCP tunneling', isTcpTunneling: true),
      ],
    );
  }

  /// UI for the remote ID TextField.
  /// Search for a peer.
  Widget _buildRemoteIDTextField(BuildContext context) {
    final palette = MinimalPalette.of(context);
    return Row(
      children: [
        Expanded(
          child: Obx(() => Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(
                    color: _idInputFocused.value
                        ? palette.accent
                        : palette.hairline,
                    width: 1,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.search_rounded,
                      size: 16,
                      color: palette.muted,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: RawAutocomplete<Peer>(
                        optionsBuilder: (TextEditingValue textEditingValue) {
                          if (textEditingValue.text == '') {
                            _autocompleteOpts = const Iterable<Peer>.empty();
                          } else if (_allPeersLoader.peers.isEmpty &&
                              !_allPeersLoader.isPeersLoaded) {
                            Peer emptyPeer = Peer(
                              id: '',
                              username: '',
                              hostname: '',
                              alias: '',
                              platform: '',
                              tags: [],
                              hash: '',
                              password: '',
                              forceAlwaysRelay: false,
                              rdpPort: '',
                              rdpUsername: '',
                              loginName: '',
                              device_group_name: '',
                              note: '',
                            );
                            _autocompleteOpts = [emptyPeer];
                          } else {
                            String textWithoutSpaces =
                                textEditingValue.text.replaceAll(" ", "");
                            if (int.tryParse(textWithoutSpaces) != null) {
                              textEditingValue = TextEditingValue(
                                text: textWithoutSpaces,
                                selection: textEditingValue.selection,
                              );
                            }
                            String textToFind =
                                textEditingValue.text.toLowerCase();
                            _autocompleteOpts = _allPeersLoader.peers
                                .where((peer) =>
                                    peer.id
                                        .toLowerCase()
                                        .contains(textToFind) ||
                                    peer.username
                                        .toLowerCase()
                                        .contains(textToFind) ||
                                    peer.hostname
                                        .toLowerCase()
                                        .contains(textToFind) ||
                                    peer.alias
                                        .toLowerCase()
                                        .contains(textToFind))
                                .toList();
                            _allPeersLoader.queryOnlines(_autocompleteOpts);
                          }
                          return _autocompleteOpts;
                        },
                        focusNode: _idFocusNode,
                        textEditingController: _idEditingController,
                        fieldViewBuilder: (
                          BuildContext context,
                          TextEditingController fieldTextEditingController,
                          FocusNode fieldFocusNode,
                          VoidCallback onFieldSubmitted,
                        ) {
                          updateTextAndPreserveSelection(
                              fieldTextEditingController, _idController.text);
                          return Obx(() => TextField(
                                autocorrect: false,
                                enableSuggestions: false,
                                keyboardType: TextInputType.visiblePassword,
                                focusNode: fieldFocusNode,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ],
                                  fontSize: 13.5,
                                  color: palette.ink,
                                  height: 1.25,
                                ),
                                maxLines: 1,
                                cursorColor: palette.ink,
                                decoration: InputDecoration(
                                  filled: false,
                                  isDense: true,
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  counterText: '',
                                  hintText: _idInputFocused.value
                                      ? null
                                      : translate('Enter Remote ID'),
                                  hintStyle: TextStyle(
                                    fontFamily: null,
                                    fontSize: 13,
                                    color: palette.muted,
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(
                                      vertical: 8),
                                ),
                                controller: fieldTextEditingController,
                                inputFormatters: [IDTextInputFormatter()],
                                onChanged: (v) {
                                  _idController.id = v;
                                },
                                onSubmitted: (_) {
                                  onConnect();
                                },
                              ).workaroundFreezeLinuxMint());
                        },
                        onSelected: (option) {
                          setState(() {
                            _idController.id = option.id;
                            FocusScope.of(context).unfocus();
                          });
                        },
                        optionsViewBuilder: (BuildContext context,
                            AutocompleteOnSelected<Peer> onSelected,
                            Iterable<Peer> options) {
                          options = _autocompleteOpts;
                          double maxHeight = options.length * 50;
                          if (options.length == 1) {
                            maxHeight = 52;
                          } else if (options.length == 3) {
                            maxHeight = 146;
                          } else if (options.length == 4) {
                            maxHeight = 193;
                          }
                          maxHeight = maxHeight.clamp(0, 200);

                          return Align(
                            alignment: Alignment.topLeft,
                            child: Container(
                              margin: const EdgeInsets.only(top: 6),
                              decoration: BoxDecoration(
                                color: palette.surface,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                    color: palette.hairline, width: 1),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withOpacity(0.12),
                                    blurRadius: 12,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: Material(
                                  color: palette.surface,
                                  elevation: 0,
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxHeight: maxHeight,
                                      maxWidth: 360,
                                    ),
                                    child: _allPeersLoader.peers.isEmpty &&
                                            !_allPeersLoader.isPeersLoaded
                                        ? Container(
                                            height: 80,
                                            child: Center(
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: palette.accent,
                                              ),
                                            ),
                                          )
                                        : Padding(
                                            padding: const EdgeInsets.only(
                                                top: 4),
                                            child: ListView(
                                              children: options
                                                  .map((peer) =>
                                                      AutocompletePeerTile(
                                                          onSelect: () =>
                                                              onSelected(peer),
                                                          peer: peer))
                                                  .toList(),
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              )),
        ),
        const SizedBox(width: 8),
        SizedBox(
          height: 34.0,
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              textStyle:
                  const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
            ),
            onPressed: () {
              onConnect();
            },
            child: Text(translate("Connect")),
          ),
        ),
        const SizedBox(width: 6),
        Container(
          height: 34.0,
          width: 32.0,
          decoration: BoxDecoration(
            color: palette.surface,
            border: Border.all(color: palette.hairline),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Center(
            child: StatefulBuilder(
              builder: (context, setState) {
                var offset = Offset(0, 0);
                return Obx(() => InkWell(
                      borderRadius: BorderRadius.circular(5),
                      child: SizedBox(
                        width: 32,
                        height: 34,
                        child: Center(
                          child: _menuOpen.value
                              ? Transform.rotate(
                                  angle: pi,
                                  child: Icon(IconFont.more,
                                      size: 13, color: palette.secondary),
                                )
                              : Icon(IconFont.more,
                                  size: 13, color: palette.secondary),
                        ),
                      ),
                      onTapDown: (e) {
                        offset = e.globalPosition;
                      },
                      onTap: () async {
                        _menuOpen.value = true;
                        final x = offset.dx;
                        final y = offset.dy;
                        await mod_menu
                            .showMenu(
                          context: context,
                          position: RelativeRect.fromLTRB(x, y, x, y),
                          items: [
                            (
                              'Transfer file',
                              () => onConnect(isFileTransfer: true)
                            ),
                            if (!isViewCameraMenuHidden())
                              (
                                'View camera',
                                () => onConnect(isViewCamera: true)
                              ),
                            if (!isTerminalMenuHidden())
                              (
                                '${translate('Terminal')} (beta)',
                                () => onConnect(isTerminal: true)
                              ),
                            if (isDesktop && !isTcpTunnelingMenuHidden())
                              (
                                'TCP tunneling',
                                () => onConnect(isTcpTunneling: true)
                              ),
                          ]
                              .map<MenuEntryBase<String>>(
                                  (e) => MenuEntryButton<String>(
                                        childBuilder: (TextStyle? style) =>
                                            Text(
                                          translate(e.$1),
                                          style: style,
                                        ),
                                        proc: () => e.$2(),
                                        padding: EdgeInsets.symmetric(
                                            horizontal:
                                                kDesktopMenuPadding.left),
                                        dismissOnClicked: true,
                                      ))
                              .followedBy([
                                MenuEntryDivider<String>(),
                                _requestApprovalMenu(context),
                              ])
                              .map((e) => e.build(
                                  context,
                                  const MenuConfig(
                                      commonColor:
                                          CustomPopupMenuTheme.commonColor,
                                      height: CustomPopupMenuTheme.height,
                                      dividerHeight: CustomPopupMenuTheme
                                          .dividerHeight)))
                              .expand((i) => i)
                              .toList(),
                          elevation: 8,
                        )
                            .then((_) {
                          _menuOpen.value = false;
                        });
                      },
                    ));
              },
            ),
          ),
        ),
      ],
    );
  }
}

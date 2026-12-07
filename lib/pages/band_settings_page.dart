import 'dart:async';

import 'package:flutter/material.dart';

import '../models/wearable_device.dart';
import '../services/band_offline_authorization.dart';
import '../services/band_service.dart';
import '../services/service_provider.dart';
import '../services/wear/techpie_wear_data_source.dart';
import '../theme/theme.dart';
import '../widgets/adaptive_alert_dialog.dart';
import '../widgets/adaptive_navigation_scaffold.dart';
import '../widgets/adaptive_page_navigation.dart';
import '../widgets/adaptive_switch.dart';
import '../widgets/app_shell/app_shell_metrics.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/design_system/design_system.dart';
import 'xiaomi_wearable_guide_page.dart';

class BandSettingsPage extends StatelessWidget {
  const BandSettingsPage({super.key, required this.device});
  final WearableDevice device;

  @override
  Widget build(BuildContext context) {
    final services = ServiceProvider.of(context);
    final source = TechPieWearDataSource(
      auth: services.authService,
      accounts: services.thirdPartyAuthService,
      assignments: services.assignmentService,
      campusCard: services.campusCardService,
      timetable: services.scheduleService,
    );
    final authorization = BandOfflineAuthorization(
      auth: services.authService,
      accounts: services.thirdPartyAuthService,
      card: services.campusCardService,
      storage: services.storageService,
      source: source,
    );
    final band = BandService.instance
      ..attach(
        services.scheduleService,
        services.assignmentService,
        onlineCode: () => authorization.phoneImageFor(BandService.instance.nodeId),
        offlineAuthorization: authorization,
      );
    return Scaffold(
      backgroundColor: context.tpColors.canvas,
      extendBodyBehindAppBar: AdaptiveNavigationScaffold.extendsBodyBehindAppBar(),
      appBar: BlurredAppBar(title: Text(device.name)),
      body: BandSettingsContent(device: device, service: band),
    );
  }
}

/// The Xiaomi connection exists only while this page is open.
class BandSettingsContent extends StatefulWidget {
  const BandSettingsContent({super.key, required this.device, required this.service});
  final WearableDevice device;
  final BandService service;

  @override
  State<BandSettingsContent> createState() => _BandSettingsContentState();
}

class _BandSettingsContentState extends State<BandSettingsContent> with WidgetsBindingObserver {
  bool _busy = true;
  bool _confirmingOffline = false;
  BandService get _band => widget.service;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(
      _band.start().whenComplete(() {
        if (mounted) setState(() => _busy = false);
      }),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_run(_band.refresh));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_band.stop());
    super.dispose();
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy || _band.offlineBusy) return;
    setState(() => _busy = true);
    try {
      await operation();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setOfflineEnabled(bool enabled) async {
    if (_confirmingOffline || _busy || _band.offlineBusy) return;
    final binding = _band.offlineConsentBinding;
    if (enabled) {
      setState(() => _confirmingOffline = true);
      bool? accepted;
      try {
        accepted = await showAdaptiveAlertDialog<bool>(
          context: context,
          title: '允许当前手环同步离线授权？',
          message: '将当前校园卡的离线签名凭证保存到这块手环，断开手机后可本地生成校园码。'
              '\n\n请确认是你自己的手环。授权仅适用于当前账号、校园卡和设备。'
              '\n\n关闭后会停止手机后续同步，并向当前连接手环请求清除已同步授权。',
          actions: const [
            AdaptiveAlertAction(label: '取消', value: false),
            AdaptiveAlertAction(label: '确认授权', value: true, isDefault: true),
          ],
        );
      } finally {
        if (mounted) setState(() => _confirmingOffline = false);
      }
      if (accepted != true || !mounted) return;
    }
    await _band.setOfflineEnabled(enabled, expectedBinding: binding);
  }

  @override
  Widget build(BuildContext context) {
    // Scaffold includes the overlaid AppBar in body padding; viewPadding has
    // already had the system top inset removed at this point.
    final top = MediaQuery.paddingOf(context).top + TpTokens.space3;
    return ListenableBuilder(
      listenable: _band,
      builder: (context, _) {
        final matched = matchesConnectedNode(widget.device, _band.nodeName);
        return ListView(
          padding: EdgeInsets.fromLTRB(
            TpTokens.pageHorizontalPadding,
            top,
            TpTokens.pageHorizontalPadding,
            AppShellMetrics.bottomContentPaddingOf(context),
          ),
          children: [
            TpPageBody(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TpStateCard(
                    icon: TpIcons.info,
                    title: '小米穿戴通信（实验）',
                    message: '连接小米运动健康后可同步课表、作业与校园码。离线授权需在下方手动确认；手机课前提醒可直接在设置中开启，无需连接手环。',
                    primaryActionLabel: '连接与使用教程',
                    primaryActionIcon: TpIcons.document,
                    onPrimaryAction: () => unawaited(
                      pushAdaptivePage<void>(
                        context,
                        builder: (_) => const XiaomiWearableGuidePage(),
                      ),
                    ),
                  ),
                  const SizedBox(height: TpTokens.sectionGap),
                  TpSectionCard(
                    title: '连接状态',
                    children: [
                      TpListRow(
                        title: '小米运动健康',
                        value: _band.serviceConnected ? '已连接' : '未连接',
                        showDivider: true,
                      ),
                      TpListRow(
                        title: '当前设备',
                        subtitle: _band.nodeName ?? '请先在小米运动健康中完成配对',
                        showDivider: true,
                      ),
                      TpListRow(
                        title: '通信授权',
                        value: _band.permissionGranted ? '已授权' : '未授权',
                        showDivider: true,
                      ),
                      TpListRow(
                        title: '手环应用',
                        value: switch (_band.wearAppInstalled) {
                          true => '已安装',
                          false => '未安装',
                          null => '未确认',
                        },
                      ),
                    ],
                  ),
                  if (_band.lastError != null) ...[
                    const SizedBox(height: TpTokens.sectionGap),
                    TpStateCard.error(
                      title: '操作未完成',
                      message: _band.lastError,
                      onPrimaryAction: _busy ? null : () => unawaited(_run(_band.refresh)),
                    ),
                  ],
                  if (_band.hasDevice && !matched) ...[
                    const SizedBox(height: TpTokens.sectionGap),
                    const TpStateCard(
                      title: '设备名称与条目不同',
                      icon: TpIcons.warning,
                      message: '设备可能使用英文名或已重命名。下面的操作针对当前连接设备，是否可用取决于设备能力和授权。',
                    ),
                  ],
                  const SizedBox(height: TpTokens.sectionGap),
                  TpSectionCard(
                    title: '通信操作',
                    children: [
                      TpListRow(
                        title: _busy ? '正在连接…' : '刷新连接',
                        icon: TpIcons.refresh,
                        showDivider: true,
                        onTap: _busy || _band.offlineBusy
                            ? null
                            : () => unawaited(_run(_band.refresh)),
                      ),
                      TpListRow(
                        title: '申请通信授权',
                        icon: TpIcons.lock,
                        showDivider: true,
                        onTap: !_busy && !_band.offlineBusy && _band.hasDevice
                            ? () => unawaited(_run(_band.requestPermission))
                            : null,
                      ),
                      TpListRow(
                        title: '发送测试消息',
                        icon: TpIcons.externalLink,
                        showDivider: true,
                        subtitle: '需要已安装并打开的兼容手环应用；收到 pong 才表示消息往返成功',
                        onTap: !_busy &&
                                !_band.offlineBusy &&
                                _band.hasDevice &&
                                _band.permissionGranted
                            ? () => unawaited(_run(_band.sendTest))
                            : null,
                      ),
                      TpListRow(
                        title: '发送测试通知',
                        icon: TpIcons.bellRing,
                        onTap: !_busy &&
                                !_band.offlineBusy &&
                                _band.hasDevice &&
                                _band.permissionGranted
                            ? () => unawaited(_run(_band.sendTestNotification))
                            : null,
                      ),
                    ],
                  ),
                  const SizedBox(height: TpTokens.sectionGap),
                  TpSectionCard(
                    title: '离线校园码授权',
                    children: [
                      TpListRow(
                        title: '手机离线授权',
                        titleMaxLines: null,
                        subtitle: _band.offlineStatus,
                        subtitleMaxLines: null,
                        icon: TpIcons.campusCard,
                        showDivider: true,
                      ),
                      TpListRow(
                        key: const ValueKey('band.offline-consent'),
                        icon: TpIcons.lock,
                        title: '允许同步离线授权',
                        titleMaxLines: null,
                        subtitle: _band.offlineAllowed ? '已允许当前账号、校园卡和这块手环同步' : '默认关闭，确认后仅向当前手环同步',
                        subtitleMaxLines: null,
                        showDivider: true,
                        trailing: AdaptiveSwitch(
                          value: _band.offlineAllowed,
                          enabled: !_busy &&
                              !_confirmingOffline &&
                              !_band.offlineBusy &&
                              (_band.offlineAllowed || _band.offlinePhoneImageAvailable) &&
                              _band.hasDevice &&
                              _band.offlineConsentBinding != null &&
                              _band.permissionGranted &&
                              _band.wearAppInstalled == true,
                          onChanged: (value) => unawaited(_setOfflineEnabled(value)),
                        ),
                      ),
                      TpListRow(
                        key: const ValueKey('band.offline-sync'),
                        title: '同步离线授权',
                        titleMaxLines: null,
                        subtitle: switch (_band.offlineOperation) {
                          BandOfflineOperation.consent => '正在保存授权设置并同步…',
                          BandOfflineOperation.sync => '正在向当前手环发送…',
                          _ => _band.offlineSyncStatus ??
                              (!_band.offlineAllowed
                                  ? '先开启上方授权开关'
                                  : !_band.offlineCredentialSupported
                                      ? _band.offlineStatus
                                      : '保持手环 TechPie 打开，保存结果以手环显示为准'),
                        },
                        subtitleMaxLines: null,
                        leading: _band.offlineOperation == BandOfflineOperation.sync ||
                                _band.offlineOperation == BandOfflineOperation.consent
                            ? const CircularProgressIndicator(strokeWidth: 2)
                            : null,
                        icon: TpIcons.send,
                        showDivider: true,
                        onTap: !_busy &&
                                !_band.offlineBusy &&
                                _band.offlineAllowed &&
                                _band.offlineCredentialSupported
                            ? () => unawaited(_band.pushOfflineCredential())
                            : null,
                      ),
                      TpListRow(
                        key: const ValueKey('band.offline-renew'),
                        title: '续期手机授权',
                        titleMaxLines: null,
                        subtitle: '复用手机已有不限次离线授权；仅在已同意同步时发送给当前手环',
                        icon: TpIcons.refresh,
                        subtitleMaxLines: null,
                        leading: _band.offlineOperation == BandOfflineOperation.renew
                            ? const CircularProgressIndicator(strokeWidth: 2)
                            : null,
                        showDivider: _band.offlineError != null,
                        onTap: !_busy && !_band.offlineBusy && _band.hasDevice
                            ? () => unawaited(_band.renewOfflineAuthorization())
                            : null,
                      ),
                      if (_band.offlineError != null)
                        TpListRow(
                          title: '操作未完成',
                          titleMaxLines: null,
                          subtitle: _band.offlineError,
                          subtitleMaxLines: null,
                          icon: TpIcons.warning,
                        ),
                    ],
                  ),
                  const SizedBox(height: TpTokens.sectionGap),
                  TpCard(
                    child: ExpansionTile(
                      key: const ValueKey('band.recent-communication'),
                      initiallyExpanded: false,
                      title: Text('最近通信', style: TpTypography.itemTitle(context.tpColors)),
                      shape: const Border(),
                      collapsedShape: const Border(),
                      tilePadding: const EdgeInsets.symmetric(
                        horizontal: TpTokens.cardPaddingHorizontal,
                      ),
                      children: [
                        TpListRow(
                          title: '消息往返',
                          value: _band.lastPongAt == null ? '尚未收到 pong' : '已收到 pong',
                        ),
                        for (final message in _band.messages.take(8))
                          TpListRow(title: message, titleMaxLines: null),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

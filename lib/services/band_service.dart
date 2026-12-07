import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../features/campus_card/domain/models/offline_models.dart';
import '../models/assignment.dart';
import '../models/course.dart';
import '../models/custom_course.dart';
import '../utils/platform.dart';
import '../utils/today_courses.dart';
import 'assignment_service.dart';
import 'band_offline_authorization.dart';
import 'schedule_service.dart';
import 'wear/wear_protocol.dart';

enum BandOfflineOperation { consent, sync, renew }

/// 手机端小米手环通信状态（经小米运动健康穿戴服务中转）。
class BandService extends ChangeNotifier {
  BandService({
    MethodChannel? method,
    EventChannel? events,
    Duration timeout = const Duration(seconds: 12),
    Duration permissionTimeout = const Duration(seconds: 125),
  })  : _method = method ?? const MethodChannel('techpie/band'),
        _events = events ?? const EventChannel('techpie/band_events'),
        _timeout = timeout,
        _permissionTimeout = permissionTimeout;

  static final BandService instance = BandService();

  final MethodChannel _method;
  final EventChannel _events;
  final Duration _timeout;
  final Duration _permissionTimeout;
  StreamSubscription<dynamic>? _subscription;
  Future<void>? _starting;
  Future<void>? _stopping;
  bool _started = false;
  bool _wantStarted = false;
  bool _disposed = false;
  int _revision = 0;
  int _lifecycleRevision = 0;
  ScheduleService? _schedule;
  AssignmentService? _assignments;
  Future<Map<String, Object?>> Function()? _onlineCode;
  int _ecardRevision = 0;
  BandOfflineAuthorization? _offline;
  int _offlineEpoch = 0;
  int _offlineStateRevision = 0;
  int _offlineOperationRevision = 0;
  String? _offlineKey;
  bool offlineAllowed = false;
  BandOfflineOperation? offlineOperation;
  bool get offlineBusy => offlineOperation != null;
  bool offlineCredentialSupported = false;
  bool offlinePhoneImageAvailable = false;
  String offlineStatus = '请先登录并确认当前校园卡';
  String? offlineSyncStatus;
  String? offlineError;

  bool serviceConnected = false;
  String? nodeId;
  String? nodeName;
  bool permissionGranted = false;
  bool? wearAppInstalled;
  String? lastError;
  int? lastMessageAt;
  int? lastPongAt;
  List<String> messages = const [];

  bool get hasDevice => nodeId != null;
  String? get offlineConsentBinding => _offlineKey;

  /// Called by the Xiaomi settings page; attaching cached data performs no IPC.
  void attach(
    ScheduleService schedule,
    AssignmentService assignments, {
    Future<Map<String, Object?>> Function()? onlineCode,
    BandOfflineAuthorization? offlineAuthorization,
  }) {
    _schedule = schedule;
    _assignments = assignments;
    _onlineCode = onlineCode;
    _offline = offlineAuthorization;
  }

  Future<void> start() {
    if (!isAndroid() || _disposed) return Future.value();
    _wantStarted = true;
    final stopping = _stopping;
    if (stopping != null) {
      final revision = _lifecycleRevision;
      return stopping.then((_) {
        if (_wantStarted && !_disposed && revision == _lifecycleRevision) return start();
      });
    }
    if (_started) return _starting ?? Future.value();
    _started = true;
    _method.setMethodCallHandler(_onMethodCall);
    _subscription = _events.receiveBroadcastStream().listen(
          _onEvent,
          onError: (Object _) {},
        );
    final starting = refresh();
    _starting = starting;
    unawaited(
      starting.whenComplete(() {
        if (identical(_starting, starting)) _starting = null;
      }),
    );
    return starting;
  }

  Future<void> refresh() => _call('refresh');
  Future<void> requestPermission() => _call('requestPermission');
  Future<void> sendTest() => _call('sendTest');
  Future<void> sendTestNotification() => _call('sendNotification');

  Future<void> stop() {
    // Cancel queued starts even while the previous disconnect is still pending.
    _wantStarted = false;
    _lifecycleRevision++;
    if (_stopping != null) return _stopping!;
    if (!_started) return Future.value();
    _started = false;
    _revision++;
    _starting = null;
    _method.setMethodCallHandler(null);
    final subscription = _subscription;
    _subscription = null;
    _clearConnection();
    _notify();
    return _stopping = _disconnect(subscription).whenComplete(() => _stopping = null);
  }

  Future<void> _disconnect(StreamSubscription<dynamic>? subscription) async {
    try {
      await Future.wait<Object?>([
        if (subscription != null) subscription.cancel(),
        _method.invokeMethod<Object?>('disconnect'),
      ]).timeout(_timeout);
    } on PlatformException {
      // The native connection may already be closed.
    } on MissingPluginException {
      // No native bridge on test hosts.
    } on TimeoutException {
      // Leaving the page must not wait for an unresponsive vendor service.
    }
  }

  Future<void> _call(String method) async {
    if (!_started || _disposed) return;
    final revision = ++_revision;
    try {
      final status = await _method.invokeMapMethod<String, dynamic>(method).timeout(
            method == 'requestPermission' ? _permissionTimeout : _timeout,
          );
      if (_started && !_disposed && revision == _revision && status != null) {
        _apply(status);
        await refreshOfflineState();
      }
    } on PlatformException catch (error) {
      if (!_started || _disposed || revision != _revision) return;
      if (const {'DISCONNECTED', 'SERVICE_UNAVAILABLE'}.contains(error.code) ||
          (method == 'refresh' && error.code != 'BUSY')) {
        _clearConnection();
      } else if (error.code == 'PERMISSION_DENIED') {
        permissionGranted = false;
        wearAppInstalled = null;
      }
      _setError(error.message ?? '小米穿戴通信暂不可用');
    } on MissingPluginException {
      if (revision == _revision) _setError('当前平台不支持小米穿戴通信');
    } on TimeoutException {
      if (!_started || _disposed || revision != _revision) return;
      if (method == 'refresh') _clearConnection();
      _setError(method == 'requestPermission' ? '通信授权等待超时，可重新申请授权' : '小米运动健康未响应，请打开后重试');
    }
  }

  void _clearConnection() {
    _ecardRevision++;
    _resetOfflineState();
    serviceConnected = false;
    nodeId = null;
    nodeName = null;
    permissionGranted = false;
    wearAppInstalled = null;
    lastMessageAt = null;
    lastPongAt = null;
    messages = const [];
  }

  void _resetOfflineState() {
    _offlineEpoch++;
    _offlineStateRevision++;
    _offlineOperationRevision++;
    offlineOperation = null;
    offlineAllowed = false;
    offlineCredentialSupported = false;
    offlinePhoneImageAvailable = false;
    _offlineKey = null;
    offlineStatus = '请先连接并确认当前校园卡';
    offlineSyncStatus = null;
    offlineError = null;
  }

  /// 手环快应用请求课表快照（由 Kotlin 侧经 MethodChannel 反向调用）。
  Future<Object?> _onMethodCall(MethodCall call) async {
    if (call.method == 'ecardRequest') return _ecardSnapshot(call.arguments);
    if (call.method == 'offlineCredentialRequest' || call.method == 'offlineCredRequest') {
      return _offlineSnapshot(call.arguments);
    }
    if (call.method == 'scheduleRequest') {
      final args = call.arguments;
      final date = args is Map ? args['date'] as String? : null;
      final wantWeek = args is Map && args['week'] == true;
      if (wantWeek) {
        final week = _buildWeekSnapshot();
        debugPrint('[BandService] scheduleRequest week -> '
            '${(week['days'] as List?)?.length ?? 0} days');
        return week;
      }
      final snapshot = _buildSnapshot(date);
      debugPrint('[BandService] scheduleRequest $date -> '
          '${(snapshot['courses'] as List?)?.length ?? 0} courses');
      return snapshot;
    }
    if (call.method == 'assignmentsRequest') {
      final snapshot = _buildAssignmentsSnapshot();
      debugPrint('[BandService] assignmentsRequest -> '
          '${(snapshot['items'] as List?)?.length ?? 0} items');
      return snapshot;
    }
    throw MissingPluginException('unknown method ${call.method}');
  }

  Future<Map<String, Object?>> _ecardSnapshot(Object? arguments) async {
    final requestId = arguments is Map ? arguments['requestId'] : null;
    Map<String, Object?> failure(String code, String message) => {
          't': 'ecard.snap',
          'code': code,
          'error': message,
          if (requestId is String && RegExp(r'^[A-Za-z0-9._:-]{1,64}$').hasMatch(requestId))
            'requestId': requestId,
        };
    if (requestId != null &&
        (requestId is! String || !RegExp(r'^[A-Za-z0-9._:-]{1,64}$').hasMatch(requestId))) {
      return failure('INVALID_REQUEST', '在线码请求无效');
    }
    final source = _onlineCode;
    if (!_started || _disposed || !permissionGranted || nodeId == null || source == null) {
      return failure('SERVICE_NOT_READY', '请先打开手机设备设置页并完成通信授权');
    }
    final revision = ++_ecardRevision;
    final lifecycle = _lifecycleRevision;
    final device = nodeId;
    final offlineEpoch = _offlineEpoch;
    final accountScope = _offline?.scope;
    try {
      final response = await source().timeout(_timeout);
      if (!_started ||
          _disposed ||
          !permissionGranted ||
          device != nodeId ||
          lifecycle != _lifecycleRevision ||
          offlineEpoch != _offlineEpoch ||
          accountScope != _offline?.scope ||
          revision != _ecardRevision) {
        return failure('SESSION_MISMATCH', '连接已变化，请重新获取在线码');
      }
      return {
        't': 'ecard.snap',
        for (final key in ['png', 'generatedAt', 'expiresAt', 'code', 'error'])
          if (response.containsKey(key)) key: response[key],
        if (requestId != null) 'requestId': requestId,
      };
    } on WearFailure catch (error) {
      return failure(
        error.code,
        error.code == 'OFFLINE_CONSENT_REQUIRED' ? '请在手机端开启同步离线授权' : '请在手机校园卡页面检查离线授权',
      );
    } catch (_) {
      return failure('ONLINE_CODE_UNAVAILABLE', '在线码暂不可用，请稍后重试');
    }
  }

  bool _offlineCurrent(int epoch, int lifecycle, String node, String scope) =>
      _started &&
      !_disposed &&
      permissionGranted &&
      nodeId == node &&
      _offlineEpoch == epoch &&
      _lifecycleRevision == lifecycle &&
      _offline?.scope == scope;

  Future<void> refreshOfflineState() async {
    final source = _offline;
    final node = nodeId;
    if (source == null || node == null || !_started || !permissionGranted) return;
    final revision = ++_offlineStateRevision;
    final epoch = _offlineEpoch;
    final lifecycle = _lifecycleRevision;
    try {
      final context = await source.context().timeout(_timeout);
      final view = await source.status(context).timeout(_timeout);
      final current = await source.context().timeout(_timeout);
      if (revision != _offlineStateRevision ||
          !_offlineCurrent(epoch, lifecycle, node, context.scope) ||
          current.keyFor(node) != context.keyFor(node)) {
        return;
      }
      _offlineKey = context.keyFor(node);
      offlineAllowed = source.storage.xiaomiOfflineAllowed(_offlineKey!);
      _applyOfflineGrant(view);
    } catch (error) {
      if (revision != _offlineStateRevision ||
          epoch != _offlineEpoch ||
          lifecycle != _lifecycleRevision ||
          !_started) {
        return;
      }
      offlineAllowed = false;
      offlineCredentialSupported = false;
      offlinePhoneImageAvailable = false;
      _offlineKey = null;
      offlineStatus = _offlineFailureMessage(error);
    }
    _notify();
  }

  void _applyOfflineGrant(OfflineAuthorizationView view) {
    final active = view.state == OfflineAuthorizationState.active ||
        view.state == OfflineAuthorizationState.renewalDue;
    offlineCredentialSupported = active && view.authorization?.isLimited != true;
    offlinePhoneImageAvailable = active;
    offlineStatus = switch (view.state) {
      OfflineAuthorizationState.active => '手机离线授权有效',
      OfflineAuthorizationState.renewalDue => '手机离线授权即将到期，可手动续期',
      OfflineAuthorizationState.expired => '手机离线授权已到期，请续期',
      OfflineAuthorizationState.exhausted => '手机离线授权次数已用完，请续期',
      OfflineAuthorizationState.missingCredential => '手机离线凭证不完整，请在校园卡页面检查授权',
      OfflineAuthorizationState.unavailable => '请先在校园卡页面开通离线授权',
    };
    if (view.authorization?.isLimited == true) {
      offlineStatus = '次数受限授权仅支持手机传图，不能下发离线凭证';
    }
  }

  int _beginOfflineOperation(BandOfflineOperation operation) {
    _offlineStateRevision++;
    offlineOperation = operation;
    offlineError = null;
    return ++_offlineOperationRevision;
  }

  void _finishOfflineOperation(int operation) {
    if (operation != _offlineOperationRevision) return;
    offlineOperation = null;
    _notify();
  }

  void _requireOfflineOperation(
    int operation,
    int epoch,
    int lifecycle,
    String node,
    String scope,
  ) {
    if (operation != _offlineOperationRevision || !_offlineCurrent(epoch, lifecycle, node, scope)) {
      throw const WearFailure('SESSION_MISMATCH');
    }
  }

  String _offlineFailureMessage(Object error) {
    final code = switch (error) {
      WearFailure failure => failure.code,
      PlatformException failure => failure.code,
      TimeoutException() => 'TIMEOUT',
      _ => 'UNKNOWN',
    };
    return switch (code) {
      'BUSY' => '正在处理其他通信操作，请稍候再同步',
      'TIMEOUT' => '同步等待超时，请保持手环 TechPie 打开后重试',
      'PERMISSION_DENIED' => '通信授权已失效，请重新申请通信授权',
      'SIGNATURE_NOT_REGISTERED' => '当前手机包签名未通过小米校验，请核对手机与手环版本',
      'DISCONNECTED' ||
      'SERVICE_UNAVAILABLE' ||
      'SERVICE_NOT_READY' ||
      'XMS_FAILED' =>
        '连接暂不可用，请确认小米运动健康与手环 TechPie 已打开后重试',
      'SESSION_MISMATCH' || 'DEVICE_MISMATCH' => '账号、校园卡或设备已变化，请重新确认授权',
      'OFFLINE_GRANT_REQUIRED' => '请先在校园卡页面开通或续期有效的离线授权',
      'OFFLINE_UNLIMITED_REQUIRED' => '次数受限授权仅支持手机传图，不能同步离线凭证',
      'OFFLINE_CONSENT_REQUIRED' => '请先手动开启当前手环的同步授权',
      'CONSENT_NOT_SAVED' => '授权开关未保存，请重试',
      'ACCOUNT_NOT_READY' => '请先登录并确认当前校园卡绑定',
      'PAYLOAD_TOO_LARGE' ||
      'INVALID_CREDENTIAL' ||
      'INVALID_RESPONSE' =>
        '离线凭证格式不适用，请在手机校园卡页面检查授权',
      _ => '操作未完成，请检查手机离线授权及手环连接后重试',
    };
  }

  Future<void> setOfflineEnabled(bool enabled, {String? expectedBinding}) async {
    if (offlineBusy || !_started || _disposed) return;
    final source = _offline;
    final node = nodeId;
    if (source == null || node == null || !permissionGranted || wearAppInstalled != true) {
      offlineError = '请先连接当前手环并完成通信授权';
      _notify();
      return;
    }
    final operation = _beginOfflineOperation(BandOfflineOperation.consent);
    _ecardRevision++;
    final epoch = ++_offlineEpoch;
    final lifecycle = _lifecycleRevision;
    final previousKey = _offlineKey;
    if (!enabled) offlineAllowed = false;
    _notify();
    try {
      // Revocation stops this session before waiting for persistent storage.
      if (!enabled && previousKey != null) {
        await source.storage.setXiaomiOfflineAllowed(previousKey, false);
      }
      final context = await source.context().timeout(_timeout);
      if (!_offlineCurrent(epoch, lifecycle, node, context.scope)) {
        throw const WearFailure('SESSION_MISMATCH');
      }
      final key = context.keyFor(node);
      if (expectedBinding != null && expectedBinding != key) {
        throw const WearFailure('SESSION_MISMATCH');
      }
      if (enabled) {
        final view = await source.status(context).timeout(_timeout);
        _requireOfflineOperation(operation, epoch, lifecycle, node, context.scope);
        if (!(view.state == OfflineAuthorizationState.active ||
            view.state == OfflineAuthorizationState.renewalDue)) {
          throw const WearFailure('OFFLINE_GRANT_REQUIRED');
        }
        _applyOfflineGrant(view);
      }
      await source.storage.setXiaomiOfflineAllowed(key, enabled);
      if (!_offlineCurrent(epoch, lifecycle, node, context.scope) ||
          (await source.context()).keyFor(node) != key) {
        if (enabled) await source.storage.setXiaomiOfflineAllowed(key, false);
        throw const WearFailure('SESSION_MISMATCH');
      }
      _offlineKey = key;
      offlineAllowed = enabled && source.storage.xiaomiOfflineAllowed(key);
      if (enabled) {
        if (!offlineAllowed) throw const WearFailure('CONSENT_NOT_SAVED');
        if (offlineCredentialSupported) {
          await _sendOfflineCredential(node);
          _requireOfflineOperation(operation, epoch, lifecycle, node, context.scope);
          offlineSyncStatus = '已发送离线授权，保存结果请在手环确认';
        } else {
          offlineSyncStatus = '已允许手机传图；次数受限授权不能下发离线凭证';
        }
      } else {
        await _method.invokeMapMethod<String, dynamic>(
          'clearOfflineCredential',
          {'nodeId': node},
        ).timeout(_timeout);
        _requireOfflineOperation(operation, epoch, lifecycle, node, context.scope);
        offlineSyncStatus = '手机已停止同步，已向当前手环请求清除；结果请在手环确认';
      }
    } catch (error) {
      if (operation == _offlineOperationRevision) offlineError = _offlineFailureMessage(error);
    } finally {
      _finishOfflineOperation(operation);
    }
  }

  Future<void> _sendOfflineCredential(String node) => _method
      .invokeMapMethod<String, dynamic>('sendOfflineCred', {'nodeId': node}).timeout(_timeout);

  Future<void> pushOfflineCredential() async {
    final source = _offline;
    final node = nodeId;
    if (!offlineAllowed ||
        offlineBusy ||
        source == null ||
        node == null ||
        !_started ||
        _disposed) {
      return;
    }
    final binding = _offlineKey;
    final epoch = _offlineEpoch;
    final lifecycle = _lifecycleRevision;
    final operation = _beginOfflineOperation(BandOfflineOperation.sync);
    _notify();
    try {
      final context = await source.context().timeout(_timeout);
      _requireOfflineOperation(operation, epoch, lifecycle, node, context.scope);
      if (binding != context.keyFor(node) ||
          !source.storage.xiaomiOfflineAllowed(context.keyFor(node))) {
        throw const WearFailure('SESSION_MISMATCH');
      }
      final view = await source.status(context).timeout(_timeout);
      _requireOfflineOperation(operation, epoch, lifecycle, node, context.scope);
      _applyOfflineGrant(view);
      if (!offlineCredentialSupported) throw const WearFailure('OFFLINE_UNLIMITED_REQUIRED');
      _requireOfflineOperation(operation, epoch, lifecycle, node, context.scope);
      await _sendOfflineCredential(node);
      _requireOfflineOperation(operation, epoch, lifecycle, node, context.scope);
      offlineSyncStatus = '已发送离线授权，保存结果请在手环确认';
    } catch (error) {
      if (operation == _offlineOperationRevision) offlineError = _offlineFailureMessage(error);
    } finally {
      _finishOfflineOperation(operation);
    }
  }

  Future<void> renewOfflineAuthorization() async {
    final source = _offline;
    final node = nodeId;
    if (offlineBusy || source == null || node == null || !_started) return;
    final operation = _beginOfflineOperation(BandOfflineOperation.renew);
    final epoch = ++_offlineEpoch;
    final lifecycle = _lifecycleRevision;
    _notify();
    try {
      final context = await source.context().timeout(_timeout);
      _requireOfflineOperation(operation, epoch, lifecycle, node, context.scope);
      await source.renew(context).timeout(const Duration(seconds: 30));
      if (!_offlineCurrent(epoch, lifecycle, node, context.scope)) {
        throw const WearFailure('SESSION_MISMATCH');
      }
      await refreshOfflineState();
      _requireOfflineOperation(operation, epoch, lifecycle, node, context.scope);
      if (_offlineKey != context.keyFor(node)) throw const WearFailure('SESSION_MISMATCH');
      if (offlineAllowed && offlineCredentialSupported) {
        await _sendOfflineCredential(node);
        _requireOfflineOperation(operation, epoch, lifecycle, node, context.scope);
        offlineSyncStatus = '手机授权已续期并发送，保存结果请在手环确认';
      } else {
        offlineSyncStatus =
            offlineCredentialSupported ? '手机授权已续期；确认开启同步后可发送到手环' : '手机授权已续期；次数受限时仅支持手机传图';
      }
    } catch (error) {
      if (operation == _offlineOperationRevision) offlineError = _offlineFailureMessage(error);
    } finally {
      _finishOfflineOperation(operation);
    }
  }

  Future<Map<String, Object?>> _offlineSnapshot(Object? arguments) async {
    final Map<Object?, Object?> args = arguments is Map ? arguments : const <Object?, Object?>{};
    final requestId = args['requestId'];
    final requestedScope = args['accountScope'];
    final legacy = !args.containsKey('requestId') && !args.containsKey('accountScope');
    final validId = requestId is String && RegExp(r'^[A-Za-z0-9._:-]{1,64}$').hasMatch(requestId);
    final validScope =
        requestedScope is String && requestedScope.isNotEmpty && requestedScope.length <= 128;
    Map<String, Object?> failure(String code) => {
          't': 'offline.cred',
          'code': code,
          'error': '请在手机检查当前设备的离线授权',
          if (validId) 'requestId': requestId,
          if (validScope) 'accountScope': requestedScope,
        };
    if (!legacy && (!validId || !validScope)) return failure('INVALID_REQUEST');
    final source = _offline;
    final node = nodeId;
    if (source == null ||
        node == null ||
        !_started ||
        _disposed ||
        !permissionGranted ||
        wearAppInstalled != true ||
        args['nodeId'] != node) {
      return failure('SERVICE_NOT_READY');
    }
    final epoch = _offlineEpoch;
    final lifecycle = _lifecycleRevision;
    try {
      final context = await source.context().timeout(_timeout);
      if ((!legacy && requestedScope != context.scope) ||
          !_offlineCurrent(epoch, lifecycle, node, context.scope)) {
        return failure('SESSION_MISMATCH');
      }
      final key = context.keyFor(node);
      if (!source.storage.xiaomiOfflineAllowed(key)) {
        return failure('OFFLINE_CONSENT_REQUIRED');
      }
      final credential = await source.export(context).timeout(_timeout);
      if (!_offlineCurrent(epoch, lifecycle, node, context.scope) ||
          !source.storage.xiaomiOfflineAllowed(key) ||
          (await source.context()).keyFor(node) != key) {
        return failure('SESSION_MISMATCH');
      }
      return {
        't': 'offline.cred',
        ...credential,
        if (!legacy) 'requestId': requestId,
        if (!legacy) 'accountScope': context.scope,
      };
    } on WearFailure catch (failureCode) {
      return failure(failureCode.code);
    } catch (_) {
      return failure('OFFLINE_AUTHORIZATION_UNAVAILABLE');
    }
  }

  Map<String, Object?> _buildSnapshot(String? dateArg) {
    final schedule = _schedule;
    if (schedule == null) {
      return {'t': 'schedule.snap', 'error': 'not_ready'};
    }
    final actualNow = DateTime.now();
    final requested = _parseDate(dateArg) ?? actualNow;
    final isToday = _sameDay(requested, actualNow);
    // 非当天用中午判定周次/日期，状态一律视为未开始。
    final day = isToday ? actualNow : DateTime(requested.year, requested.month, requested.day, 12);
    final assignments = _assignments;
    if (assignments == null) return {'t': 'schedule.snap', 'error': 'not_ready'};
    final week = teachingWeekOf(requested, schedule.termBegin) ?? schedule.currentWeek();
    final courses = coursesOnDay(schedule, assignments, day);
    String stateOf(Course course) => isToday ? _courseState(course, actualNow) : 'upcoming';
    Map<String, Object?>? next;
    for (final course in courses) {
      final state = stateOf(course);
      if (!isToday || state == 'soon' || state == 'upcoming') {
        next = {
          'name': course.name,
          'location': course.location,
          'start': course.startTime,
          'end': course.endTime,
          'day': isToday ? '今天' : '当日',
        };
        break;
      }
    }
    return {
      't': 'schedule.snap',
      'date': _fmtDate(requested),
      'isToday': isToday,
      'week': week,
      'now': _fmtClock(actualNow),
      'next': next,
      'courses': [
        for (final course in courses)
          {
            'n': course.name,
            'loc': course.location,
            's': course.startTime,
            'e': course.endTime,
            'st': stateOf(course),
          },
      ],
    };
  }

  /// 整周快照：前 7 天后 6 天，一次同步覆盖手环翻页浏览（手环侧缓存 7 天）。
  Map<String, Object?> _buildWeekSnapshot() {
    if (_schedule == null || _assignments == null) {
      return {'t': 'schedule.week', 'error': 'not_ready'};
    }
    final actualNow = DateTime.now();
    final today = DateTime(actualNow.year, actualNow.month, actualNow.day);
    Map<String, Object?> day(int offset) {
      final snap = _buildSnapshot(
        _fmtDate(DateTime(today.year, today.month, today.day + offset)),
      );
      return {'date': snap['date'], 'courses': snap['courses']};
    }

    return {
      't': 'schedule.week',
      'now': _fmtClock(actualNow),
      'days': [for (var offset = -7; offset <= 6; offset++) day(offset)],
    };
  }

  Map<String, Object?> _buildAssignmentsSnapshot() {
    final now = DateTime.now();
    final items = (_assignments?.visibleAssignments ?? const <Assignment>[])
        .where(
          (item) => !(_assignments?.isCompleted(item) ?? item.submitted) && item.due.isAfter(now),
        )
        .toList()
      ..sort((a, b) => a.due.compareTo(b.due));
    return {
      't': 'assignments.snap',
      'items': [
        for (final item in items.take(10))
          {
            'title': item.title,
            'course': item.course,
            'kind': item.kind.label,
            'due': '${_fmtMonthDay(item.due)} ${_fmtClock(item.due)}',
            'left': _dayLabel(item.due),
          },
      ],
    };
  }

  static String _fmtMonthDay(DateTime time) =>
      '${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';

  static String _dayLabel(DateTime due) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(due.year, due.month, due.day);
    final diff = target.difference(today).inDays;
    if (diff <= 0) return '今天';
    if (diff == 1) return '明天';
    return _fmtMonthDay(due);
  }

  static DateTime? _parseDate(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw);
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static String _fmtDate(DateTime time) =>
      '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';

  static String _fmtClock(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

  void _onEvent(dynamic event) {
    if (!_started || _disposed || event is! Map) return;
    final map = event.cast<String, dynamic>();
    final previousNode = nodeId;
    final previousPermission = permissionGranted;
    final previousInstalled = wearAppInstalled;
    _apply(map);
    if (nodeId != null &&
        permissionGranted &&
        (previousNode != nodeId ||
            previousPermission != permissionGranted ||
            previousInstalled != wearAppInstalled)) {
      unawaited(refreshOfflineState());
    }
  }

  void _apply(Map<String, dynamic> status) {
    if (nodeId != status['nodeId'] || permissionGranted != (status['permissionGranted'] == true)) {
      _ecardRevision++;
      _resetOfflineState();
    }
    serviceConnected = status['serviceConnected'] as bool? ?? false;
    nodeId = status['nodeId'] as String?;
    nodeName = status['nodeName'] as String?;
    permissionGranted = status['permissionGranted'] as bool? ?? false;
    wearAppInstalled = status['wearAppInstalled'] as bool?;
    lastError = status['lastError'] as String?;
    lastMessageAt = (status['lastMessageAt'] as num?)?.toInt();
    lastPongAt = (status['lastPongAt'] as num?)?.toInt();
    final list = status['messages'];
    if (list is List) {
      messages = list.whereType<String>().toList().reversed.toList(growable: false);
    }
    _notify();
  }

  void _setError(String? message) {
    lastError = message;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  static String _courseState(Course course, DateTime now) {
    final start = parseClockMinutes(course.startTime);
    final end = parseClockMinutes(course.endTime);
    final minute = now.hour * 60 + now.minute;
    if (start == null || end == null) return 'upcoming';
    if (minute >= end) return 'past';
    if (minute >= start) return 'ongoing';
    return start - minute <= 15 ? 'soon' : 'upcoming';
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}

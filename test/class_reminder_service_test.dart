import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/models/assignment.dart';
import 'package:techpie/models/course_table.dart';
import 'package:techpie/models/user_session.dart';
import 'package:techpie/services/assignment_service.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/class_reminder_service.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/http_client.dart';
import 'package:techpie/services/schedule_service.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/third_party_auth_service.dart';
import 'package:techpie/services/uni_auth_service.dart';

class _TestAuth extends AuthService {
  _TestAuth(super.storage, super.http, super.uniAuth, {required this.signedIn});

  bool signedIn;

  @override
  bool get isLoggedIn => signedIn;

  @override
  UserSession? get session => signedIn
      ? UserSession(
          userId: '20260001',
          userName: '测试同学',
          schoolName: 'ShanghaiTech',
          createdAt: DateTime(2026, 1, 1),
        )
      : null;

  void setSignedIn(bool value) {
    signedIn = value;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('ClassReminderService schedules upcoming classes and exams and cancels on logout',
      () async {
    final now = DateTime(2026, 11, 30, 8, 0); // Monday 08:00 local
    final calls = <MethodCall>[];
    var permissionGranted = true;
    const channel = MethodChannel('test/class_reminders');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'requestPermission' ? permissionGranted : true;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final termBegin = DateTime(2026, 11, 23); // Week 2 starts 2026-11-30
    final termCalendar = TermCalendar(
      code: 200,
      schoolYearTerm: '2026-2027-1',
      termBegin: termBegin,
      snapshotDate: null,
      snapshotWeekOfTerm: null,
      allTeachWeeks: 16,
      allTermWeeks: 18,
      amClasses: 4,
      pmClasses: 5,
      eveClasses: 4,
    );
    const table = CourseTable(
      periods: [
        CoursePeriod(index: 3, timeRange: '10:00-10:45'),
        CoursePeriod(index: 4, timeRange: '10:55-11:40'),
      ],
      courses: [
        EamsCourse(
          name: '算法设计与分析',
          classroom: 'SIST 1A-101',
          teachers: '张老师',
          weeks: '01111100000000000',
          times: {
            1: [3, 4], // 10:00 - 11:40 on Monday
          },
        ),
      ],
    );
    final exam = ExamAssignment(
      id: 'exam-1',
      title: '计算机系统导论 期末考试',
      course: '计算机系统导论',
      due: DateTime(2026, 12, 1, 13, 30),
      lateDue: DateTime(2026, 12, 1, 15, 30),
      semesterId: 'term1',
      location: 'H1-202 座位 18',
      batchName: '期末考试',
    );

    SharedPreferences.setMockInitialValues({
      'privacy_accepted_v1': true,
      'schedule_selected_semester': 'term1',
      'schedule_term_begin_term1': jsonEncode(termCalendar.toJson()),
      'schedule_course_table_term1': jsonEncode(table.toJson()),
      'cached_assignments': jsonEncode([exam.toJson()]),
    });

    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    final logger = DebugLogger();
    final http = LoggingHttpClient(logger);
    final auth = _TestAuth(storage, http, UniAuthService(), signedIn: true);
    final tpAuth = ThirdPartyAuthService(storage, http);
    final schedule = ScheduleService(storage, http, auth, tpAuth);
    await schedule.loadCachedData();
    final assignments = AssignmentService(storage, http, auth, tpAuth, schedule)
      ..loadCached();
    addTearDown(() {
      schedule.dispose();
      assignments.dispose();
      http.close();
    });

    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final service = ClassReminderService(
        storage,
        auth,
        schedule,
        assignments,
        channel: channel,
        now: () => now,
      );
      addTearDown(service.dispose);

      await service.setEnabled(true);
      expect(calls.map((c) => c.method), ['requestPermission', 'schedule']);
      final scheduledItems =
          ((calls.last.arguments as Map<Object?, Object?>)['items']
                  as List<Object?>)
              .cast<Map<Object?, Object?>>();
      expect(scheduledItems, isNotEmpty);

      final firstCourse = scheduledItems.firstWhere(
        (item) => (item['title'] as String).contains('算法设计与分析'),
      );
      expect(firstCourse['body'], contains('10:00'));
      expect(firstCourse['body'], contains('SIST 1A-101'));
      expect(firstCourse['body'], contains('还有 15 分钟上课'));
      expect(
        DateTime.fromMillisecondsSinceEpoch(firstCourse['fireAt'] as int),
        DateTime(2026, 11, 30, 9, 45),
      );

      final examItem = scheduledItems.firstWhere(
        (item) => (item['title'] as String).contains('计算机系统导论'),
      );
      expect(examItem['body'], contains('H1-202 座位 18'));
      expect(examItem['body'], contains('还有 15 分钟开考'));

      calls.clear();
      await service.setLeadMinutes(20);
      expect(calls.map((call) => call.method), ['permissionGranted', 'schedule']);
      final updatedCourse =
          ((calls.last.arguments as Map<Object?, Object?>)['items']
                  as List<Object?>)
              .cast<Map<Object?, Object?>>()
              .firstWhere(
                (item) => (item['title'] as String).contains('算法设计与分析'),
              );
      expect(
        DateTime.fromMillisecondsSinceEpoch(updatedCourse['fireAt'] as int),
        DateTime(2026, 11, 30, 9, 40),
      );

      calls.clear();
      await service.clearOnLogout();
      expect(calls.single.method, 'cancelAll');

      await service.setEnabled(false);
      calls.clear();
      permissionGranted = false;
      var switchUpdates = 0;
      service.addListener(() => switchUpdates++);
      await service.setEnabled(true);
      expect(service.enabled, isFalse);
      expect(switchUpdates, 1);
      expect(calls.map((call) => call.method), ['requestPermission']);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test('legacy phone reminder preferences migrate without enabling fresh installs', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    expect(storage.classRemindersEnabled, false);
    await prefs.setBool('band_reminder_enabled', true);
    await prefs.setInt('band_reminder_lead_minutes', 10);
    expect(storage.classRemindersEnabled, true);
    expect(storage.classReminderLeadMinutes, 10);
    await storage.setClassRemindersEnabled(false);
    await storage.setClassReminderLeadMinutes(20);
    expect(storage.classRemindersEnabled, false);
    expect(storage.classReminderLeadMinutes, 20);
    await prefs.setString('wearable_devices', 'invalid json');
    expect(storage.storedWearableDevices, isNull);
  });
}

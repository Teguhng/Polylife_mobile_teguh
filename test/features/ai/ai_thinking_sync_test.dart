import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_ver/core/storage/local_storage.dart';
import 'package:mobile_ver/features/ai/models/ai_assistant_preferences.dart';
import 'package:mobile_ver/features/ai/services/ai_chat_service.dart';
import 'package:mobile_ver/features/ai/services/ai_thinking_sync.dart';
import 'package:mobile_ver/features/auth/models/user_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

AiAssistantPreferences _prefs({
  AiThinkingEffort? effort = AiThinkingEffort.low,
  AiThinkingEffort? maxEffort = AiThinkingEffort.max,
}) => AiAssistantPreferences(
  name: 'PolyBot',
  tone: AiAssistantTone.friendlyPeer,
  instructions: null,
  allowedModes: const {AiResponseMode.eco, AiResponseMode.standard},
  defaultMode: AiResponseMode.standard,
  thinkingEffort: effort,
  maxThinkingEffort: maxEffort,
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LocalStorage.resetMemoryCacheForTest();
  });

  test('AiThinkingEffort.clampTo clamps higher tiers to active max', () {
    expect(AiThinkingEffort.max.clampTo(AiThinkingEffort.low), AiThinkingEffort.low);
    expect(AiThinkingEffort.high.clampTo(AiThinkingEffort.high), AiThinkingEffort.high);
    expect(AiThinkingEffort.off.clampTo(AiThinkingEffort.low), AiThinkingEffort.off);
    expect(_prefs(effort: AiThinkingEffort.max, maxEffort: AiThinkingEffort.high).effectiveThinkingEffort, AiThinkingEffort.high);
    expect(_prefs(effort: AiThinkingEffort.low, maxEffort: null).effectiveThinkingEffort, isNull);
  });

  testWidgets('restores dirty per-account preference and debounces sync at 4s', (
    tester,
  ) async {
    final synced = <AiThinkingEffort>[];
    await LocalStorage.saveUser(User.fromJson({'id': 11}));
    final accountKey = 'polylife.ai.thinking.test.11';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      accountKey,
      jsonEncode({
        'value': 'high',
        'dirty': true,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      }),
    );

    final controller = AiThinkingSyncController(
      syncRemote: (effort) async {
        synced.add(effort);
        return AiThinkingSyncResult(
          effort: effort,
          maxEffort: AiThinkingEffort.max,
        );
      },
      resolveStorageKey: () async {
        final user = await LocalStorage.getCachedUser();
        return user == null ? null : 'polylife.ai.thinking.test.${user.id}';
      },
    );
    addTearDown(controller.dispose);

    await controller.configureFromPreferences(
      _prefs(effort: AiThinkingEffort.low, maxEffort: AiThinkingEffort.max),
    );
    expect(controller.currentEffort, AiThinkingEffort.high);
    expect(controller.isDirty, isTrue);
    expect(controller.isGlowActive, isTrue);

    // Selecting back and forth coalesces into a single 4s sync.
    controller.select(AiThinkingEffort.off);
    controller.select(AiThinkingEffort.max);
    await tester.pump(const Duration(seconds: 3));
    expect(synced, isEmpty);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(synced, [AiThinkingEffort.max]);
    expect(controller.isDirty, isFalse);
    expect(controller.isGlowActive, isFalse);
    expect(prefs.getString(accountKey), isNull);

    // Account isolation: switching account 12 does not reuse account 11's draft.
    await LocalStorage.saveUser(User.fromJson({'id': 12}));
    await controller.configureFromPreferences(
      _prefs(effort: AiThinkingEffort.low, maxEffort: AiThinkingEffort.high),
    );
    expect(controller.currentEffort, AiThinkingEffort.low);
    expect(controller.isDirty, isFalse);
  });

  testWidgets('cancels pending debounce on chat submit and syncs on accept', (
    tester,
  ) async {
    var remotePatchCount = 0;
    await LocalStorage.saveUser(User.fromJson({'id': 21}));

    final controller = AiThinkingSyncController(
      syncRemote: (effort) async {
        remotePatchCount++;
        return AiThinkingSyncResult(effort: effort, maxEffort: AiThinkingEffort.max);
      },
    );
    addTearDown(controller.dispose);

    await controller.configureFromPreferences(
      _prefs(effort: AiThinkingEffort.low, maxEffort: AiThinkingEffort.max),
    );

    controller.select(AiThinkingEffort.high);
    expect(controller.isDirty, isTrue);

    final pendingEffort = controller.prepareForChatSend();
    expect(pendingEffort, AiThinkingEffort.high);

    await tester.pump(const Duration(seconds: 5));
    expect(remotePatchCount, 0);

    await controller.confirmChatSubmitted(pendingEffort);
    expect(controller.isDirty, isFalse);
    expect(controller.lastSyncedEffort, AiThinkingEffort.high);
    expect(controller.isGlowActive, isFalse);
  });

  testWidgets('handles 429 with silent backoff and 403 by reverting', (
    tester,
  ) async {
    var calls = 0;
    var failMode = 429;
    await LocalStorage.saveUser(User.fromJson({'id': 31}));

    final controller = AiThinkingSyncController(
      syncRemote: (effort) async {
        calls++;
        if (failMode == 429 && calls == 1) {
          throw const AiChatApiException('Too Many Requests', statusCode: 429);
        }
        if (failMode == 403) {
          throw const AiChatApiException(
            'Tier tidak mendukung.',
            statusCode: 403,
            code: 'thinking_effort_not_allowed',
          );
        }
        return AiThinkingSyncResult(effort: effort, maxEffort: AiThinkingEffort.max);
      },
    );
    addTearDown(controller.dispose);

    await controller.configureFromPreferences(
      _prefs(effort: AiThinkingEffort.low, maxEffort: AiThinkingEffort.max),
    );

    controller.select(AiThinkingEffort.high);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(calls, 1);
    expect(controller.isRateLimited, isTrue);
    expect(controller.errorMessage, isNull);
    expect(controller.isGlowActive, isFalse);
    expect(controller.isDirty, isTrue);

    // Silent backoff retries after 15s and clears dirty state.
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(calls, 2);
    expect(controller.isRateLimited, isFalse);
    expect(controller.isDirty, isFalse);

    // 403 entitlement rejection reverts to last synced value and surfaces error.
    failMode = 403;
    controller.select(AiThinkingEffort.max);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(controller.currentEffort, AiThinkingEffort.high);
    expect(controller.isDirty, isFalse);
    expect(controller.errorMessage, 'Tier tidak mendukung.');
  });

  testWidgets('flushes dirty value on pause and dispose without throwing', (
    tester,
  ) async {
    final synced = <AiThinkingEffort>[];
    await LocalStorage.saveUser(User.fromJson({'id': 41}));

    final controller = AiThinkingSyncController(
      syncRemote: (effort) async {
        synced.add(effort);
        return AiThinkingSyncResult(effort: effort, maxEffort: AiThinkingEffort.max);
      },
    );

    await controller.configureFromPreferences(
      _prefs(effort: AiThinkingEffort.low, maxEffort: AiThinkingEffort.max),
    );

    controller.select(AiThinkingEffort.high);
    await controller.flush();
    expect(synced, [AiThinkingEffort.high]);

    controller.select(AiThinkingEffort.max);
    final pendingDisposeFlush = controller.flushOnDispose();
    controller.dispose();
    await pendingDisposeFlush;
    expect(synced, [AiThinkingEffort.high, AiThinkingEffort.max]);
  });
}

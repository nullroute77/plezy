import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:plezy/focus/card_focus_scope.dart';
import 'package:plezy/focus/input_mode_tracker.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/ids.dart';
import 'package:plezy/media/live_tv_support.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_server_client.dart';
import 'package:plezy/media/server_capabilities.dart';
import 'package:plezy/focus/dpad_navigator.dart';
import 'package:plezy/focus/dpad_select_long_press_controller.dart';
import 'package:plezy/models/livetv_channel.dart';
import 'package:plezy/models/livetv_program.dart';
import 'package:plezy/screens/livetv/tabs/guide_tab.dart';
import 'package:plezy/screens/livetv/tv_guide_program_info.dart';
import 'package:plezy/providers/multi_server_provider.dart';
import 'package:plezy/services/multi_server_manager.dart';
import 'package:plezy/theme/mono_theme.dart';
import 'package:plezy/utils/platform_detector.dart';
import 'package:plezy/widgets/app_icon.dart';
import 'package:plezy/widgets/optimized_media_image.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/multi_server_fixtures.dart';

const _selectDown = KeyDownEvent(
  physicalKey: PhysicalKeyboardKey.enter,
  logicalKey: LogicalKeyboardKey.enter,
  timeStamp: Duration.zero,
);

LiveTvChannel _channel({String key = 'channel/7'}) =>
    LiveTvChannel(key: key, identifier: 'station-7', callSign: 'SEVEN', serverId: 'server-a', liveDvrKey: 'dvr-a');

LiveTvProgram _program({String ratingKey = 'program/42', int beginsAt = 1_800_000_000, int endsAt = 1_800_003_600}) =>
    LiveTvProgram(
      ratingKey: ratingKey,
      title: 'Evening News',
      beginsAt: beginsAt,
      endsAt: endsAt,
      channelIdentifier: 'station-7',
      serverId: 'server-a',
      liveDvrKey: 'dvr-a',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('en'));
  setUp(() {
    LocaleSettings.setLocaleSync(AppLocale.en);
    TvDetectionService.debugSetAppleTVOverride(false);
  });
  tearDown(() {
    SelectKeyUpSuppressor.clearSuppression();
    TvDetectionService.debugSetAppleTVOverride(null);
  });

  test('SELECT hold survives equivalent fresh guide objects and opens details once', () {
    fakeAsync((async) {
      final controller = DpadSelectLongPressController();
      var focusedChannel = _channel();
      var focusedProgram = _program();
      final pressedIdentity = guideAiringIdentity(focusedChannel, focusedProgram);
      var detailsOpened = 0;

      controller.handleKeyEvent(
        _selectDown,
        isOwnerActive: () => guideAiringIdentity(focusedChannel, focusedProgram) == pressedIdentity,
        onShortPress: () {},
        onLongPress: () {
          controller.reset();
          detailsOpened++;
        },
      );

      async.elapse(const Duration(milliseconds: 250));
      final replacementChannel = _channel();
      final replacementProgram = _program();
      expect(identical(replacementChannel, focusedChannel), isFalse);
      expect(identical(replacementProgram, focusedProgram), isFalse);
      focusedChannel = replacementChannel;
      focusedProgram = replacementProgram;

      async.elapse(const Duration(milliseconds: 249));
      expect(detailsOpened, 0);
      async.elapse(const Duration(milliseconds: 1));
      expect(detailsOpened, 1);

      async.elapse(const Duration(seconds: 1));
      expect(detailsOpened, 1);
      controller.dispose();
    });
  });

  test('SELECT hold does not open details after focus moves to a different airing', () {
    fakeAsync((async) {
      final controller = DpadSelectLongPressController();
      final focusedChannel = _channel();
      var focusedProgram = _program();
      final pressedIdentity = guideAiringIdentity(focusedChannel, focusedProgram);
      var detailsOpened = 0;

      controller.handleKeyEvent(
        _selectDown,
        isOwnerActive: () => guideAiringIdentity(focusedChannel, focusedProgram) == pressedIdentity,
        onShortPress: () {},
        onLongPress: () => detailsOpened++,
      );

      async.elapse(const Duration(milliseconds: 250));
      focusedProgram = _program(beginsAt: 1_800_003_600, endsAt: 1_800_007_200);
      expect(guideAiringIdentity(focusedChannel, focusedProgram), isNot(pressedIdentity));

      async.elapse(const Duration(milliseconds: 250));
      expect(detailsOpened, 0);
      async.elapse(const Duration(seconds: 1));
      expect(detailsOpened, 0);
      controller.dispose();
    });
  });

  testWidgets('superseded guide load keeps one interval and cannot replace current programs', (tester) async {
    final harness = _GuideHarness.twoServers();
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await harness.completeInitial(tester);

    final rightButton = _rightTimeButton();
    expect(rightButton, findsOneWidget);
    await tester.tap(rightButton);
    await tester.tap(rightButton);

    expect(harness.serverA.schedule.requests, hasLength(3));
    final older = harness.serverA.schedule.requests[1];
    final newer = harness.serverA.schedule.requests[2];
    expect(older.to.difference(older.from), const Duration(hours: 6));
    expect(newer.to.difference(newer.from), const Duration(hours: 6));
    expect(newer.from.difference(older.from), const Duration(hours: 2));

    harness.serverA.schedule.complete(2, 'Current A');
    await tester.pump();
    expect(harness.serverB!.schedule.requests, hasLength(2));
    final currentB = harness.serverB!.schedule.requests[1];
    expect(currentB.from, newer.from);
    expect(currentB.to, newer.to);

    harness.serverB!.schedule.complete(1, 'Current B');
    await tester.pumpAndSettle();
    expect(find.text('Current A'), findsOneWidget);
    expect(find.text('Current B'), findsOneWidget);

    harness.serverA.schedule.complete(1, 'Obsolete A');
    await tester.pump();
    await tester.pump();
    expect(harness.serverB!.schedule.requests, hasLength(2));
    expect(find.text('Obsolete A'), findsNothing);
    expect(find.text('Current A'), findsOneWidget);
    expect(find.text('Current B'), findsOneWidget);
  });

  testWidgets('obsolete completion cannot clear loading owned by a newer guide request', (tester) async {
    final harness = _GuideHarness.oneServer();
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await harness.completeInitial(tester);

    final rightButton = _rightTimeButton();
    await tester.tap(rightButton);
    await tester.tap(rightButton);
    expect(harness.serverA.schedule.requests, hasLength(3));

    harness.serverA.schedule.complete(1, 'Obsolete');
    await tester.pump();
    await tester.pump();
    // In-session reloads keep the guide mounted: the indicator is the
    // lightweight overlay rather than a full-screen spinner, and the guide
    // Focus + day chip stay in the tree so D-pad navigation survives.
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(
      find.byWidgetPredicate((widget) => widget is Focus && widget.focusNode?.debugLabel == 'guide_tab'),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate((widget) => widget is AppIcon && widget.icon == Symbols.arrow_drop_down_rounded),
      findsOneWidget,
    );
    expect(find.text('Obsolete'), findsNothing);
  });

  testWidgets('picking a day applies it immediately and slot-menu dismissal keeps it', (tester) async {
    final harness = _GuideHarness.oneServer();
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await harness.completeInitial(tester);

    _guideTabFocusNode(tester).requestFocus();
    await tester.pump();

    await _openDayPicker(tester);
    // The day menu labels tomorrow via the translation.
    expect(find.text(t.liveTv.tomorrow), findsOneWidget);
    await _selectTomorrowInDayMenu(tester);

    // The picked day is applied right away: a fetch for it already went out,
    // keeping the current window's time-of-day.
    final requests = harness.serverA.schedule.requests;
    expect(requests, hasLength(2));
    final first = requests[0];
    final dayRequest = requests[1];
    final gridStartLocal = first.from.toLocal();
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day).add(const Duration(days: 1));
    final expectedFrom = DateTime(
      tomorrow.year,
      tomorrow.month,
      tomorrow.day,
      gridStartLocal.hour,
      gridStartLocal.minute,
    ).toUtc();
    expect(dayRequest.from, expectedFrom);
    expect(dayRequest.to, expectedFrom.add(const Duration(hours: 6)));

    // Dismissing the refinement menu keeps the already-applied day, and the
    // day chip renders the picked day via the translation too.
    await tester.tapAt(const Offset(1270, 700));
    await _pumpMenuTransition(tester);
    expect(harness.serverA.schedule.requests, hasLength(2));
    expect(find.text(t.liveTv.tomorrow), findsOneWidget);
  });

  testWidgets('picking a slot after the day refines the window to that slot', (tester) async {
    final harness = _GuideHarness.oneServer();
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await harness.completeInitial(tester);

    _guideTabFocusNode(tester).requestFocus();
    await tester.pump();
    await _openDayPicker(tester);
    await _selectTomorrowInDayMenu(tester);
    expect(harness.serverA.schedule.requests, hasLength(2));

    await tester.tap(find.text(t.liveTv.morning));
    await _pumpMenuTransition(tester);

    final requests = harness.serverA.schedule.requests;
    expect(requests, hasLength(3));
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day).add(const Duration(days: 1));
    final expectedFrom = DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 6).toUtc();
    expect(requests[2].from, expectedFrom);
    expect(requests[2].to, expectedFrom.add(const Duration(hours: 6)));
  });

  testWidgets('after a day change completes the guide keeps D-pad focus', (tester) async {
    final harness = _GuideHarness.oneServer();
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await harness.completeInitial(tester);

    _guideTabFocusNode(tester).requestFocus();
    await tester.pump();
    await _openDayPicker(tester);
    await _selectTomorrowInDayMenu(tester);

    // Dismiss the refinement menu without picking: focus returns to the guide.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _pumpMenuTransition(tester);
    expect(_guideTabFocusNode(tester).hasFocus, isTrue);

    // Completing the day fetch must not drop focus (the remote stays alive).
    harness.serverA.schedule.complete(1, 'Tomorrow Programs');
    await tester.pumpAndSettle();
    expect(_guideTabFocusNode(tester).hasFocus, isTrue);
    expect(find.text('Tomorrow Programs'), findsOneWidget);
  });

  testWidgets('horizontal guide virtualization keeps the D-pad focus target rendered', (tester) async {
    final harness = _GuideHarness.oneServer();
    addTearDown(harness.dispose);
    await harness.pump(tester);

    harness.serverA.schedule.completeSlots(0, 12);
    await tester.pumpAndSettle();
    expect(find.text('Slot 12'), findsNothing);

    final guideFocus = tester.widget<Focus>(
      find.byWidgetPredicate((widget) => widget is Focus && widget.focusNode?.debugLabel == 'guide_tab'),
    );
    guideFocus.focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();

    for (var index = 0; index < 12; index++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }

    final primary = Theme.of(tester.element(find.byType(GuideTab))).colorScheme.primary;
    final focusedMaterial = find.byWidgetPredicate((widget) => widget is Material && widget.color == primary);
    expect(find.text('Slot 1'), findsNothing);
    expect(find.text('Slot 12'), findsOneWidget);
    expect(find.ancestor(of: find.text('Slot 12'), matching: focusedMaterial), findsOneWidget);
  });

  testWidgets('vertical navigation follows displayed source-group order, not flat channel order', (tester) async {
    // Flat list mirrors live_tv_screen ordering: number-sorted across servers,
    // which interleaves the two source groups when numbers overlap.
    final harness = _GuideHarness.twoServersWithChannels([
      _guideChannel(serverId: 'server-a', stationId: 'st-a1', callSign: 'A1', number: '1'),
      _guideChannel(serverId: 'server-a', stationId: 'st-a2', callSign: 'A2', number: '2'),
      _guideChannel(serverId: 'server-b', stationId: 'st-b21', callSign: 'B21', number: '2.1'),
      _guideChannel(serverId: 'server-a', stationId: 'st-a3', callSign: 'A3', number: '3'),
      _guideChannel(serverId: 'server-a', stationId: 'st-a4', callSign: 'A4', number: '4'),
      _guideChannel(serverId: 'server-b', stationId: 'st-b41', callSign: 'B41', number: '4.1'),
      _guideChannel(serverId: 'server-b', stationId: 'st-b43', callSign: 'B43', number: '4.3'),
      _guideChannel(serverId: 'server-b', stationId: 'st-b44', callSign: 'B44', number: '4.4'),
      _guideChannel(serverId: 'server-a', stationId: 'st-a5', callSign: 'A5', number: '5'),
      _guideChannel(serverId: 'server-b', stationId: 'st-b51', callSign: 'B51', number: '5.1'),
    ]);
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await harness.completeInitialEmpty(tester);

    await _focusGrid(tester);
    _expectFocusedChannel(tester, 'A1');

    const displayOrder = ['A1', 'A2', 'A3', 'A4', 'A5', 'B21', 'B41', 'B43', 'B44', 'B51'];
    for (final callSign in displayOrder.skip(1)) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      _expectFocusedChannel(tester, callSign);
    }

    // Down on the last displayed row is a no-op.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    _expectFocusedChannel(tester, 'B51');

    for (final callSign in displayOrder.reversed.skip(1)) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      _expectFocusedChannel(tester, callSign);
    }
  });

  testWidgets('down reaches the last displayed row when the flat-last channel sits mid-guide', (tester) async {
    // Flat order: 1 (A), 2 (B), 10 (A). Displayed order groups by source:
    // A1, A10, then B2 — the flat-last channel is not the displayed-last row.
    final harness = _GuideHarness.twoServersWithChannels([
      _guideChannel(serverId: 'server-a', stationId: 'st-a1', callSign: 'A1', number: '1'),
      _guideChannel(serverId: 'server-b', stationId: 'st-b2', callSign: 'B2', number: '2'),
      _guideChannel(serverId: 'server-a', stationId: 'st-a10', callSign: 'A10', number: '10'),
    ]);
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await harness.completeInitialEmpty(tester);

    await _focusGrid(tester);
    _expectFocusedChannel(tester, 'A1');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    _expectFocusedChannel(tester, 'A10');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    _expectFocusedChannel(tester, 'B2');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    _expectFocusedChannel(tester, 'B2');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    _expectFocusedChannel(tester, 'A10');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    _expectFocusedChannel(tester, 'A1');

    // Up on the first displayed row exits the grid to the time navigation.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_focusedCellFinder(tester), findsNothing);
  });

  testWidgets('up/down in the program column keeps the focused time', (tester) async {
    final harness = _GuideHarness.twoServers();
    addTearDown(harness.dispose);
    await harness.pump(tester);
    harness.serverA.schedule.completeSlots(0, 12);
    await tester.pump();
    harness.serverB!.schedule.completeSlots(0, 12);
    await tester.pumpAndSettle();

    await _focusGrid(tester);
    _expectFocusedChannel(tester, 'A');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    // The first slot begins at the current half-hour.
    expect(find.ancestor(of: find.text('Slot 1'), matching: _focusedCellFinder(tester)), findsOneWidget);
    for (var i = 0; i < 7; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    expect(find.ancestor(of: find.text('Slot 8'), matching: _focusedCellFinder(tester)), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();

    final focusedSlot8 = find.ancestor(of: find.text('Slot 8'), matching: _focusedCellFinder(tester));
    expect(focusedSlot8, findsOneWidget);
    // It is channel B's block, and it was scrolled into view.
    expect(tester.getCenter(focusedSlot8).dy, closeTo(tester.getCenter(find.text('B')).dy, 20));
    expect(tester.getRect(focusedSlot8).overlaps(tester.getRect(find.byType(GuideTab))), isTrue);
  });

  testWidgets('moving into a row with no programs focuses its channel cell', (tester) async {
    final harness = _GuideHarness.twoServers();
    addTearDown(harness.dispose);
    await harness.pump(tester);
    harness.serverA.schedule.completeSlots(0, 12);
    await tester.pump();
    harness.serverB!.schedule.completeEmpty(0);
    await tester.pumpAndSettle();

    await _focusGrid(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.ancestor(of: find.text('Slot 1'), matching: _focusedCellFinder(tester)), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    _expectFocusedChannel(tester, 'B');
  });

  testWidgets('the context-menu key toggles the focused channel favorite once per press', (tester) async {
    final toggled = <String?>[];
    final harness = _GuideHarness.oneServer();
    addTearDown(harness.dispose);
    await harness.pump(tester, onToggleFavorite: (channel) => toggled.add(channel.callSign));
    await harness.completeInitialEmpty(tester);

    await _focusGrid(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.gameButtonX);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.gameButtonX);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.gameButtonX);
    await tester.pump();

    expect(toggled, ['A']);
  });

  for (final scenario in [
    (favorites: [1, 3], selected: 1, expected: 3),
    (favorites: [1, 3], selected: 3, expected: 1),
    (favorites: [1], selected: 1, expected: 0),
    (favorites: [0], selected: 0, expected: 1),
    (favorites: [0, 1, 2], selected: 3, expected: 2),
    (favorites: [1], selected: 0, expected: 2),
    (favorites: [1], selected: 3, expected: 2),
  ]) {
    testWidgets('favorite regrouping keeps the vacated group row: $scenario', (tester) async {
      TvDetectionService.debugSetAppleTVOverride(true);
      final channels = [
        for (var i = 0; i < 4; i++)
          _guideChannel(serverId: 'server-a', stationId: i == 0 ? 'station-a' : 'station-$i', callSign: 'Channel $i'),
      ];
      final harness = _GuideHarness._create(includeServerB: false, channels: channels);
      addTearDown(harness.dispose);
      var favorites = [for (final index in scenario.favorites) channels[index]];
      void toggle(LiveTvChannel channel) {
        favorites = favorites.contains(channel)
            ? favorites.where((c) => c != channel).toList()
            : [...favorites, channel];
      }

      await harness.pump(tester, favoriteChannels: favorites, onToggleFavorite: toggle);
      await harness.completeInitial(tester);
      await _focusGrid(tester);
      _expectFocusedChannel(tester, 'Channel ${scenario.favorites.first}');
      tester.state<GuideTabState>(find.byType(GuideTab)).jumpToChannel(channels[scenario.selected]);
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 500));
      await harness.pump(tester, favoriteChannels: favorites, onToggleFavorite: toggle);
      await tester.pumpAndSettle();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      _expectFocusedChannel(tester, 'Channel ${scenario.expected}');
      for (var i = 0; i < 4; i++) {
        expect(find.descendant(of: find.byType(CardFocusScope), matching: find.text('Channel $i')), findsOneWidget);
      }
      expect(harness.serverA.schedule.requests, hasLength(1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('TV Favorites heading reorder is reachable from the first channel by remote and pointer', (tester) async {
    TvDetectionService.debugSetAppleTVOverride(true);
    final channels = [
      _guideChannel(serverId: 'server-a', stationId: 'station-a', callSign: 'A'),
      _guideChannel(serverId: 'server-a', stationId: 'station-b', callSign: 'B'),
    ];
    final harness = _GuideHarness._create(includeServerB: false, channels: channels);
    addTearDown(harness.dispose);
    var reorders = 0;
    await harness.pump(
      tester,
      size: const Size(854, 480),
      favoriteChannels: channels.reversed.toList(),
      onReorderFavorites: () => reorders++,
    );
    await harness.completeInitial(tester);
    await _focusGrid(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(reorders, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    _expectFocusedChannel(tester, 'B');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(reorders, 2);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(t.liveTv.reorderFavorites));
    expect(reorders, 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets('on TV a SELECT hold on a channel cell toggles its favorite', (tester) async {
    TvDetectionService.debugSetAppleTVOverride(true);
    final toggled = <String?>[];
    final harness = _GuideHarness.oneServer();
    addTearDown(harness.dispose);
    await harness.pump(tester, onToggleFavorite: (channel) => toggled.add(channel.callSign));
    await harness.completeInitialEmpty(tester);

    await _focusGrid(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();

    expect(toggled, ['A']);
  });

  testWidgets('guide-search jump during load is stashed, wins over default anchoring, and lands focus', (tester) async {
    final harness = _GuideHarness.twoServers();
    addTearDown(harness.dispose);
    await harness.pump(tester);

    // Keyboard mode while the initial load is still in flight; the jump is
    // stashed and replayed once the load commits.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    tester.state<GuideTabState>(find.byType(GuideTab)).jumpToChannel(harness.channels[1]);

    await harness.completeInitialEmpty(tester);

    _expectFocusedChannel(tester, 'B');
  });

  testWidgets('jumpToProgram shifts the guide window to the airing and lands focus on its block', (tester) async {
    final harness = _GuideHarness.oneServer();
    addTearDown(harness.dispose);
    await harness.pump(tester);
    await harness.completeInitial(tester);

    await _focusGrid(tester);
    _expectFocusedChannel(tester, 'A');

    // An airing 8 hours past the window start, outside the visible 6 hours.
    final initial = harness.serverA.schedule.requests[0];
    final beginEpoch = initial.from.millisecondsSinceEpoch ~/ 1000 + 8 * 3600;
    final target = LiveTvProgram(
      ratingKey: 'search-target',
      title: 'Search Target',
      beginsAt: beginEpoch,
      endsAt: beginEpoch + 1800,
      channelIdentifier: 'station-a',
      serverId: 'server-a',
    );

    final state = tester.state<GuideTabState>(find.byType(GuideTab));
    unawaited(state.jumpToProgram(harness.channels.single, target));
    await tester.pump();

    // A fresh 6-hour window anchored one slot before the airing was requested.
    expect(harness.serverA.schedule.requests, hasLength(2));
    final shifted = harness.serverA.schedule.requests[1];
    final expectedFrom = DateTime.fromMillisecondsSinceEpoch((beginEpoch - 1800) * 1000, isUtc: true);
    expect(shifted.from, expectedFrom);
    expect(shifted.to, expectedFrom.add(const Duration(hours: 6)));

    // Slot 2 of the completed window begins exactly at the airing's start, so
    // the jump re-resolves onto it and lands D-pad focus on the block.
    harness.serverA.schedule.completeSlots(1, 2);
    await tester.pumpAndSettle();
    expect(find.ancestor(of: find.text('Slot 2'), matching: _focusedCellFinder(tester)), findsOneWidget);
  });

  testWidgets('Now anchors to the local half-hour and future windows can move back to it', (tester) async {
    final now = DateTime(2026, 11, 24, 23, 47, 9);
    await withClock(Clock.fixed(now), () async {
      final harness = _GuideHarness.oneServer();
      addTearDown(harness.dispose);
      await harness.pump(tester);
      final requests = harness.serverA.schedule.requests;
      final floor = DateTime(2026, 11, 24, 23, 30).toUtc();
      expect(requests.single.from, floor);
      await harness.completeInitial(tester);

      final guide = tester.state<GuideTabState>(find.byType(GuideTab));
      final leftButton = find.ancestor(
        of: find.byWidgetPredicate((widget) => widget is AppIcon && widget.icon == Symbols.chevron_left_rounded),
        matching: find.byType(IconButton),
      );
      await tester.tap(leftButton);
      expect(requests, hasLength(1));

      await tester.tap(_rightTimeButton());
      expect(requests.last.from, DateTime(2026, 11, 25, 1, 30).toUtc());
      harness.serverA.schedule.complete(1, 'Tomorrow');
      await tester.pumpAndSettle();
      guide.onRefreshTick();
      await tester.pump();
      expect(requests, hasLength(2));
      await tester.tap(leftButton);
      expect(requests.last.from, floor);
      harness.serverA.schedule.complete(2, 'Back at Now');
      await tester.pumpAndSettle();
      expect(find.text('Back at Now'), findsOneWidget);
    });
  });

  testWidgets('returning from playback before the old resume threshold refreshes and aligns to live', (tester) async {
    var now = DateTime(2026, 11, 24, 20, 27);
    await withClock(Clock(() => now), () async {
      final harness = _GuideHarness.oneServer();
      addTearDown(harness.dispose);
      await harness.pump(tester);
      final requests = harness.serverA.schedule.requests;
      expect(requests.single.from, DateTime(2026, 11, 24, 20).toUtc());
      harness.serverA.schedule.completeSlots(0, 2);
      await tester.pumpAndSettle();

      final guide = tester.state<GuideTabState>(find.byType(GuideTab));
      now = DateTime(2026, 11, 24, 20, 36);
      guide.onLiveTvPlaybackClosed();
      await tester.pump();
      expect(requests, hasLength(2));
      expect(requests.last.from, DateTime(2026, 11, 24, 20, 30).toUtc());
      harness.serverA.schedule.completeSlots(1, 2);
      await tester.pumpAndSettle();

      final horizontal = tester
          .stateList<ScrollableState>(find.byType(Scrollable))
          .where((state) => axisDirectionToAxis(state.axisDirection) == Axis.horizontal);
      expect(horizontal, isNotEmpty);
      for (final scroll in horizontal) {
        expect(scroll.position.pixels, closeTo(36, 1));
      }
    });
  });

  test('half-hour rounding preserves the repeated local hour on fall-back', () {
    final first = DateTime.utc(2026, 11, 1, 6, 47, 9, 123, 456).toLocal();
    final second = first.add(const Duration(hours: 1));
    for (final instant in [first, second]) {
      final boundary = guideHalfHourStart(instant);
      expect(boundary.minute % 30, 0);
      expect(boundary.second, 0);
      expect(boundary.millisecond, 0);
      expect(boundary.microsecond, 0);
      expect(instant.difference(boundary).inMinutes, instant.minute % 30);
      expect(boundary.timeZoneOffset, instant.timeZoneOffset);
    }
  });

  for (final tv in [false, true]) {
    testWidgets('ended airings stay visible and navigable in the loaded window (TV=$tv)', (tester) async {
      TvDetectionService.debugSetAppleTVOverride(tv);
      final now = DateTime(2026, 11, 24, 20, 17);
      final started = tester.binding.clock.now();
      await withClock(Clock(() => now.add(tester.binding.clock.now().difference(started))), () async {
        final harness = _GuideHarness.oneServer();
        addTearDown(harness.dispose);
        await harness.pump(tester);
        final epoch = now.millisecondsSinceEpoch ~/ 1000;
        LiveTvProgram airing(String title, int start, int end) => LiveTvProgram(
          title: title,
          beginsAt: epoch + start,
          endsAt: epoch + end,
          channelIdentifier: 'station-a',
          serverId: 'server-a',
        );
        final ended = airing('Just Ended', -1000, -120);
        final outsideWindow = airing('Before This Window', -2400, -1200);
        harness.serverA.schedule.requests.single.completer.complete([
          outsideWindow,
          ended,
          airing('Still Airing', -120, 3),
          airing('Next Up', 3, 1800),
        ]);
        final guideGrid = find.byWidgetPredicate(
          (widget) => widget is CustomScrollView && widget.physics is! NeverScrollableScrollPhysics,
        );
        Finder tile(String title) => find.descendant(of: guideGrid, matching: find.text(title));
        Finder focusedTile(String title) => find.ancestor(of: tile(title), matching: _focusedCellFinder(tester));
        await tester.pumpAndSettle();
        expect(tile('Just Ended'), findsOneWidget);
        expect(tile('Before This Window'), findsNothing);
        await _focusGrid(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(focusedTile('Still Airing'), findsOneWidget);

        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(focusedTile('Still Airing'), findsOneWidget);
        expect(tile('Next Up'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        expect(focusedTile('Just Ended'), findsOneWidget);
        final guide = tester.state<GuideTabState>(find.byType(GuideTab));
        await guide.jumpToProgram(harness.channels.single, ended);
        await tester.pumpAndSettle();
        expect(focusedTile('Just Ended'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        expect(navigator.canPop(), isTrue);
        expect(find.text(t.common.play), findsNothing);
        expect(find.text(t.liveTv.watchChannel), findsNothing);
        expect(find.text(t.liveTv.record), findsNothing);
        navigator.pop();
        await tester.pumpAndSettle();

        await guide.jumpToProgram(harness.channels.single, outsideWindow);
        await tester.pumpAndSettle();
        expect(harness.serverA.schedule.requests, hasLength(1));
        _expectFocusedChannel(tester, 'A');
      });
    });
  }

  for (final (size, scale, count) in [
    (const Size(854, 430), 1.0, 5),
    (const Size(854, 480), 1.0, 5),
    (const Size(960, 540), 1.0, 5),
    (const Size(1280, 640), 1.0, 5),
    (const Size(1920, 1000), 1.0, 5),
    (const Size(1280, 640), 1.5, 5),
  ]) {
    testWidgets(
      'TV guide fits $count equal-height channel rows across Favorites and source groups ($size, text scale $scale)',
      (tester) async {
        TvDetectionService.debugSetAppleTVOverride(true);
        final channels = [
          for (var i = 1; i <= 8; i++)
            _guideChannel(
              serverId: i < 4 ? 'server-a' : 'server-b',
              stationId: 'ch-$i',
              callSign: 'Channel $i',
              number: '$i',
            ),
        ];
        final harness = _GuideHarness.twoServersWithChannels(channels);
        addTearDown(harness.dispose);
        await harness.pump(tester, size: size, textScale: scale, favoriteChannels: [channels.first]);
        await harness.completeInitialEmpty(tester);
        _expectVisibleTvRows(tester, first: 1, count: count, total: channels.length);
        expect(find.byType(TvGuideProgramInfo), findsOneWidget);
      },
    );
  }

  testWidgets('TV vertical navigation keeps two rows on each side of the focused channel or program', (tester) async {
    TvDetectionService.debugSetAppleTVOverride(true);
    final now = DateTime(2026, 11, 24, 20, 17);
    await withClock(Clock.fixed(now), () async {
      final channels = [
        for (var i = 1; i <= 9; i++)
          _guideChannel(serverId: i < 5 ? 'server-a' : 'server-b', stationId: 'ch-$i', callSign: 'Channel $i'),
      ];
      final harness = _GuideHarness.twoServersWithChannels(channels);
      addTearDown(harness.dispose);
      await harness.pump(tester, size: const Size(1280, 640), favoriteChannels: [channels.first]);
      final start = now.subtract(const Duration(minutes: 20)).millisecondsSinceEpoch ~/ 1000;
      final end = now.add(const Duration(minutes: 20)).millisecondsSinceEpoch ~/ 1000;

      List<LiveTvProgram> programsFor(String serverId) => [
        for (final channel in channels.where((channel) => channel.serverId == serverId))
          LiveTvProgram(
            title: 'Airing on ${channel.displayName}',
            beginsAt: start,
            endsAt: end,
            channelIdentifier: channel.identifier,
            serverId: serverId,
          ),
      ];
      harness.serverA.schedule.requests.single.completer.complete(programsFor('server-a'));
      await tester.pump();
      harness.serverB!.schedule.requests.single.completer.complete(programsFor('server-b'));
      await tester.pumpAndSettle();

      await _focusGrid(tester);
      _expectFocusedChannel(tester, 'Channel 1');
      expect(find.text(t.liveTv.favorites), findsOneWidget);
      _expectVisibleTvRows(tester, first: 1, count: 5, total: channels.length);

      Future<void> move(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      for (var i = 0; i < 3; i++) {
        await move(LogicalKeyboardKey.arrowDown);
      }
      _expectFocusedChannel(tester, 'Channel 4');
      expect(find.text('server-a'), findsOneWidget);
      _expectVisibleTvRows(tester, first: 2, count: 5, total: channels.length);

      await move(LogicalKeyboardKey.arrowRight);
      await move(LogicalKeyboardKey.arrowDown);
      final programGrid = find.byWidgetPredicate(
        (widget) => widget is CustomScrollView && widget.physics is! NeverScrollableScrollPhysics,
      );
      final selectedAiring = find.descendant(of: programGrid, matching: find.text('Airing on Channel 5'));
      expect(find.ancestor(of: selectedAiring, matching: _focusedCellFinder(tester)), findsOneWidget);
      expect(find.text('server-b'), findsOneWidget);
      _expectVisibleTvRows(tester, first: 3, count: 5, total: channels.length);

      for (var i = 0; i < 4; i++) {
        await move(LogicalKeyboardKey.arrowDown);
      }
      _expectVisibleTvRows(tester, first: 5, count: 5, total: channels.length);
      for (var i = 0; i < 3; i++) {
        await move(LogicalKeyboardKey.arrowUp);
      }
      _expectVisibleTvRows(tester, first: 4, count: 5, total: channels.length);
    });
  });

  testWidgets('short TV guide reserves room for title and description above grouped channels', (tester) async {
    TvDetectionService.debugSetAppleTVOverride(true);
    final now = DateTime(2026, 11, 24, 20, 17);
    await withClock(Clock.fixed(now), () async {
      final channels = [
        for (var i = 1; i <= 8; i++)
          _guideChannel(serverId: i < 4 ? 'server-a' : 'server-b', stationId: 'ch-$i', callSign: 'Channel $i'),
      ];
      final harness = _GuideHarness.twoServersWithChannels(channels);
      addTearDown(harness.dispose);
      await harness.pump(tester, size: const Size(854, 480), favoriteChannels: [channels.first]);
      final title = 'A long program title with enough words to wrap across two lines in the guide';
      const summary = 'The contestants return for a new challenge.';
      const episode = 'The final round';
      final epoch = now.millisecondsSinceEpoch ~/ 1000;
      harness.serverA.schedule.requests.single.completer.complete([
        LiveTvProgram(
          title: title,
          episodeTitle: episode,
          summary: summary,
          premiere: true,
          beginsAt: epoch - 600,
          endsAt: epoch + 600,
          channelIdentifier: 'ch-1',
          serverId: 'server-a',
        ),
      ]);
      await tester.pump();
      harness.serverB!.schedule.completeEmpty(0);
      await tester.pumpAndSettle();

      final panel = find.byType(TvGuideProgramInfo);
      final bounds = tester.getRect(panel);
      expect(bounds.height, greaterThanOrEqualTo(144));
      for (final content in [title, summary, t.liveTv.premiereBadge]) {
        final text = find.descendant(of: panel, matching: find.text(content));
        expect(text, findsOneWidget);
        final rect = tester.getRect(text);
        expect(rect.top, greaterThan(bounds.top));
        expect(rect.bottom, lessThanOrEqualTo(bounds.bottom));
      }
      final programGrid = find.byWidgetPredicate(
        (widget) => widget is CustomScrollView && widget.physics is! NeverScrollableScrollPhysics,
      );
      final episodeInGrid = find.descendant(of: programGrid, matching: find.text(episode));
      final gridBounds = tester.getRect(programGrid);
      expect(episodeInGrid, findsOneWidget);
      expect(tester.getRect(episodeInGrid).bottom, lessThan(gridBounds.top + gridBounds.height / 5));
      expect(find.text(t.liveTv.favorites).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('channel logos use the poster outline on hover and keep their original colors on focus', (tester) async {
    final harness = _GuideHarness.oneServer(
      channels: [LiveTvChannel(key: 'channel-a', callSign: 'A', serverId: 'server-a', thumb: '/channel-logo.png')],
    );
    addTearDown(harness.dispose);
    await harness.pump(tester, palette: MonoPalette.light);
    await harness.completeInitialEmpty(tester);

    final logo = find.byType(OptimizedMediaImage);
    final border = find.ancestor(of: logo, matching: find.byType(CardFocusBorder));
    final animatedBorder = find.descendant(of: border, matching: find.byType(AnimatedContainer));
    final ink = find.ancestor(of: logo, matching: find.byType(InkWell));
    final surface = find.descendant(of: border, matching: find.byType(Material));
    final normalSurface = tester.widget<Material>(surface).color;
    final colorScheme = Theme.of(tester.element(logo)).colorScheme;
    Color outlineColor() {
      final decoration = tester.widget<AnimatedContainer>(animatedBorder).foregroundDecoration! as BoxDecoration;
      return (decoration.border! as Border).top.color;
    }

    expect(outlineColor(), Colors.transparent);
    expect(tester.widget<OptimizedMediaImage>(logo).logoToneTarget, isNull);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(logo));
    await tester.pumpAndSettle();

    expect(outlineColor(), colorScheme.primary);
    expect(tester.widget<InkWell>(ink).hoverColor, Colors.transparent);
    expect(tester.widget<Material>(surface).color, normalSurface);
    expect(find.ancestor(of: logo, matching: find.byType(AnimatedOpacity)), findsNothing);
    expect(tester.widget<OptimizedMediaImage>(logo).logoToneTarget, isNull);

    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(outlineColor(), Colors.transparent);

    await _focusGrid(tester);
    expect(outlineColor(), colorScheme.primary);
    expect(tester.widget<Material>(surface).color, normalSurface);
    expect(tester.widget<OptimizedMediaImage>(logo).logoToneTarget, isNull);
  });

  testWidgets('TV panel follows card hover and keyboard focus while cards keep title-only metadata', (tester) async {
    TvDetectionService.debugSetAppleTVOverride(true);
    final now = DateTime(2026, 11, 24, 20, 17);
    await withClock(Clock.fixed(now), () async {
      final harness = _GuideHarness.oneServer();
      addTearDown(harness.dispose);
      await harness.pump(tester);
      final epoch = now.millisecondsSinceEpoch ~/ 1000;
      harness.serverA.schedule.requests.single.completer.complete([
        LiveTvProgram(
          title: 'Heat Day',
          grandparentTitle: 'Cooking Contest',
          parentIndex: 1,
          index: 9,
          beginsAt: epoch - 1800,
          endsAt: epoch + 1200,
          channelIdentifier: 'station-a',
          serverId: 'server-a',
        ),
        LiveTvProgram(
          title: 'Episode 2000: Two Thousand',
          grandparentTitle: 'Science Tonight',
          parentIndex: 1,
          index: 2000,
          beginsAt: epoch + 1200,
          endsAt: epoch + 3000,
          channelIdentifier: 'station-a',
          serverId: 'server-a',
        ),
      ]);
      await tester.pumpAndSettle();
      final panel = find.byType(TvGuideProgramInfo);
      Finder inPanel(String title) => find.descendant(of: panel, matching: find.text(title));
      expect(inPanel('S1E9 Heat Day'), findsOneWidget);
      expect(find.text('Heat Day'), findsOneWidget);
      final cardTiming = find.textContaining(RegExp(r'\d:\d\d.* · .*min'));
      expect(cardTiming, findsOneWidget);
      expect(find.descendant(of: panel, matching: cardTiming), findsOneWidget);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(find.text('Episode 2000: Two Thousand')));
      await tester.pumpAndSettle();
      expect(inPanel('S1E2000 Episode 2000: Two Thousand'), findsOneWidget);
      await mouse.removePointer();
      await tester.pumpAndSettle();
      expect(inPanel('S1E9 Heat Day'), findsOneWidget);
      await _focusGrid(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(inPanel('S1E2000 Episode 2000: Two Thousand'), findsOneWidget);
    });
  });
}

Finder _rightTimeButton() {
  final icon = find.byWidgetPredicate((widget) => widget is AppIcon && widget.icon == Symbols.chevron_right_rounded);
  return find.ancestor(of: icon, matching: find.byType(IconButton));
}

Future<void> _focusGrid(WidgetTester tester) async {
  final guideFocus = tester.widget<Focus>(
    find.byWidgetPredicate((widget) => widget is Focus && widget.focusNode?.debugLabel == 'guide_tab'),
  );
  guideFocus.focusNode!.requestFocus();
  await tester.pump();
  // Enters the grid from the time navigation zone.
  await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
  await tester.pumpAndSettle();
}

Finder _focusedCellFinder(WidgetTester tester) {
  final primary = Theme.of(tester.element(find.byType(GuideTab))).colorScheme.primary;
  return find.byWidgetPredicate((widget) => widget is Material && widget.color == primary);
}

void _expectFocusedChannel(WidgetTester tester, String callSign) {
  expect(
    find.ancestor(
      of: find.text(callSign),
      matching: find.byWidgetPredicate((widget) => widget is CardFocusScope && widget.showFocus),
    ),
    findsOneWidget,
    reason: 'expected focused channel $callSign',
  );
}

void _expectVisibleTvRows(WidgetTester tester, {required int first, required int count, required int total}) {
  final channelScroll = find.byWidgetPredicate(
    (widget) => widget is CustomScrollView && widget.physics is NeverScrollableScrollPhysics,
  );
  final viewport = tester.getRect(channelScroll);
  final visible = <int>[];
  double? rowHeight;
  for (var i = 1; i <= total; i++) {
    final row = find.ancestor(
      of: find.descendant(of: channelScroll, matching: find.text('Channel $i')),
      matching: find.byType(CardFocusScope),
    );
    if (row.evaluate().isEmpty) continue;
    final rect = tester.getRect(row);
    if (!viewport.overlaps(rect)) continue;
    rowHeight ??= rect.height;
    expect(rect.height, closeTo(rowHeight, 0.01), reason: 'Channel $i has the same height as every other row');
    expect(rect.top, greaterThanOrEqualTo(viewport.top - 0.01), reason: 'Channel $i starts in the viewport');
    expect(rect.bottom, lessThanOrEqualTo(viewport.bottom + 0.01), reason: 'Channel $i ends in the viewport');
    visible.add(i);
  }
  expect(visible, [for (var i = first; i < first + count; i++) i]);
}

FocusNode _guideTabFocusNode(WidgetTester tester) {
  final guideFocus = tester.widget<Focus>(
    find.byWidgetPredicate((widget) => widget is Focus && widget.focusNode?.debugLabel == 'guide_tab'),
  );
  return guideFocus.focusNode!;
}

/// Opens the day picker menu via SELECT on the focused time-nav day chip.
Future<void> _openDayPicker(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

/// Selects 'Tomorrow' in the open day menu by tapping its entry; the slot
/// refinement menu opens on top. The keyboard open/close paths are covered by
/// the focus test; menu entry taps keep this selection deterministic.
Future<void> _selectTomorrowInDayMenu(WidgetTester tester) async {
  await tester.tap(find.text(t.liveTv.tomorrow));
  await _pumpMenuTransition(tester);
}

/// Pumps through a menu open/close transition (120ms). Cannot pumpAndSettle:
/// while a guide load is in flight the overlay's indeterminate spinner keeps
/// scheduling frames forever.
Future<void> _pumpMenuTransition(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

final class _GuideHarness {
  _GuideHarness._({required this.serverA, required this.serverB, required this.provider, required this.channels});

  factory _GuideHarness.oneServer({List<LiveTvChannel>? channels}) =>
      _GuideHarness._create(includeServerB: false, channels: channels);

  factory _GuideHarness.twoServers() => _GuideHarness._create(includeServerB: true);

  factory _GuideHarness.twoServersWithChannels(List<LiveTvChannel> channels) =>
      _GuideHarness._create(includeServerB: true, channels: channels);

  factory _GuideHarness._create({required bool includeServerB, List<LiveTvChannel>? channels}) {
    final serverA = _FakeMediaServerClient(serverId: 'server-a', stationId: 'station-a');
    final serverB = includeServerB ? _FakeMediaServerClient(serverId: 'server-b', stationId: 'station-b') : null;
    final manager = MultiServerManager()..debugRegisterClientForTesting(serverA);
    if (serverB != null) manager.debugRegisterClientForTesting(serverB);
    final provider = testMultiServerProvider(manager)
      ..debugSetLiveTvServersForTesting([
        LiveTvServerInfo(serverId: 'server-a', dvrKey: 'dvr-a'),
        if (serverB != null) LiveTvServerInfo(serverId: 'server-b', dvrKey: 'dvr-b'),
      ]);
    return _GuideHarness._(
      serverA: serverA,
      serverB: serverB,
      provider: provider,
      channels:
          channels ??
          [
            _guideChannel(serverId: 'server-a', stationId: 'station-a', callSign: 'A'),
            if (serverB != null) _guideChannel(serverId: 'server-b', stationId: 'station-b', callSign: 'B'),
          ],
    );
  }

  final _FakeMediaServerClient serverA;
  final _FakeMediaServerClient? serverB;
  final MultiServerProvider provider;
  final List<LiveTvChannel> channels;

  Future<void> pump(
    WidgetTester tester, {
    void Function(LiveTvChannel)? onToggleFavorite,
    Size size = const Size(1280, 720),
    MonoPalette palette = MonoPalette.dark,
    double textScale = 1.0,
    List<LiveTvChannel> favoriteChannels = const [],
    VoidCallback? onReorderFavorites,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    await tester.pumpWidget(
      TranslationProvider(
        child: InputModeTracker(
          child: ChangeNotifierProvider<MultiServerProvider>.value(
            value: provider,
            child: MaterialApp(
              theme: monoTheme(palette),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
                child: child!,
              ),
              home: Scaffold(
                body: GuideTab(
                  channels: channels,
                  favoriteChannels: List.of(favoriteChannels),
                  onToggleFavorite: onToggleFavorite,
                  onReorderFavorites: onReorderFavorites,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(serverA.schedule.requests, hasLength(1));
  }

  Future<void> completeInitial(WidgetTester tester) async {
    serverA.schedule.complete(0, 'Initial A');
    await tester.pump();
    final serverB = this.serverB;
    if (serverB != null) {
      expect(serverB.schedule.requests, hasLength(1));
      serverB.schedule.complete(0, 'Initial B');
    }
    await tester.pumpAndSettle();
    final grids = find.byType(CustomScrollView);
    expect(find.descendant(of: grids, matching: find.text('Initial A')), findsOneWidget);
    if (serverB != null) {
      expect(find.descendant(of: grids, matching: find.text('Initial B')), findsOneWidget);
    }
  }

  Future<void> completeInitialEmpty(WidgetTester tester) async {
    serverA.schedule.completeEmpty(0);
    await tester.pump();
    final serverB = this.serverB;
    if (serverB != null) {
      expect(serverB.schedule.requests, hasLength(1));
      serverB.schedule.completeEmpty(0);
    }
    await tester.pumpAndSettle();
  }

  void dispose() => provider.dispose();
}

LiveTvChannel _guideChannel({
  required String serverId,
  required String stationId,
  required String callSign,
  String? number,
}) => LiveTvChannel(
  key: 'channel-$stationId',
  identifier: stationId,
  callSign: callSign,
  serverId: serverId,
  liveDvrKey: 'dvr-$serverId',
  number: number,
);

final class _FakeMediaServerClient implements MediaServerClient {
  _FakeMediaServerClient({required String serverId, required String stationId})
    : serverId = ServerId(serverId),
      schedule = _ControllableLiveTvSupport(serverId: serverId, stationId: stationId);

  @override
  final ServerId serverId;
  final _ControllableLiveTvSupport schedule;

  @override
  LiveTvSupport get liveTv => schedule;

  @override
  String get serverName => serverId.value;

  @override
  MediaBackend get backend => MediaBackend.plex;

  @override
  ServerCapabilities get capabilities => const ServerCapabilities(liveTv: true);

  @override
  String thumbnailUrl(String? path, {int? width, int? height, bool cover = true}) => '';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _ControllableLiveTvSupport implements LiveTvSupport {
  _ControllableLiveTvSupport({required this.serverId, required this.stationId});

  final String serverId;
  final String stationId;
  final List<_ScheduleRequest> requests = [];

  @override
  LiveTvDvrSupport? get dvr => null;

  @override
  Future<List<LiveTvProgram>> fetchSchedule({DateTime? from, DateTime? to}) {
    final request = _ScheduleRequest(from: from!, to: to!);
    requests.add(request);
    return request.completer.future;
  }

  void complete(int index, String title) {
    final request = requests[index];
    final beginsAt = request.from.millisecondsSinceEpoch ~/ 1000 + 600;
    request.completer.complete([
      LiveTvProgram(
        ratingKey: '$serverId-$index',
        title: title,
        beginsAt: beginsAt,
        endsAt: beginsAt + 3600,
        channelIdentifier: stationId,
        serverId: serverId,
      ),
    ]);
  }

  void completeEmpty(int index) => requests[index].completer.complete(const []);

  void completeSlots(int index, int count) {
    final request = requests[index];
    final startEpoch = request.from.millisecondsSinceEpoch ~/ 1000;
    request.completer.complete([
      for (var slot = 0; slot < count; slot++)
        LiveTvProgram(
          ratingKey: '$serverId-$index-$slot',
          title: 'Slot ${slot + 1}',
          beginsAt: startEpoch + slot * 30 * 60,
          endsAt: startEpoch + (slot + 1) * 30 * 60,
          channelIdentifier: stationId,
          serverId: serverId,
        ),
    ]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _ScheduleRequest {
  _ScheduleRequest({required this.from, required this.to});

  final DateTime from;
  final DateTime to;
  final Completer<List<LiveTvProgram>> completer = Completer<List<LiveTvProgram>>();
}
